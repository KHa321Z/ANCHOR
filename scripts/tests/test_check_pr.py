"""Tests for scripts/check_pr.py: one group per rule, run on throwaway git repos."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import check_pr

REPO_ROOT = Path(__file__).resolve().parents[2]

PLAN = """\
# Plan

## 3. How the work is organised

| Lane | What it builds | Paths it owns | Human owner | Hours |
| --- | --- | --- | --- | --- |
| BOOT | Bootstrap | repo root, `contracts/`, `scripts/`, `.github/` | all three | 21 |
| CORE | Guidance logic | `core/` | H-SYS | 63 |
| ML | Models | `ml/` | H-ML | 84 |
| REF | Reference pipeline | `pyref/` | H-ML | 44 |
| SRV | Server | `server/` except the two folders below | H-SYS | 20 |
| GR | Graphs | `server/graph_builder/`, `graphs/`, `resources/` | H-SYS | 47 |
| EV | Evaluation | `eval/`, `results/` | H-SYS | 28 |
| HW | Hardware | `docs/hardware.md`, `docs/vlm-costs.md` | H-APP | 15 |
| DATA | Recordings | `docs/recording/`, `data-manifests/` (raw data stays out) | H-ML | 70 |
| INT | Integration | no code of its own; fixes go to the owning lane | H-APP | 22 |
| | **Total** | | | **414** |

## 8. Tasks

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `BOOT-02` | Makefile | Agent | - | BOOT-01 | 5 | CI | Versions |
| `CORE-03` | Gate | Agent | - | BOOT-03 | 6 | Traces | - |
| `ML-12` | Export | Agent | GPU | ML-04 | 4 | Parity | Cards |
| `INT-01` | Full system | Pair | MAC | IOS-14 | 12 | G3 | Defects |
"""

PACKAGE_SWIFT = """\
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AnchorCore",
    targets: [
        .target(name: "AnchorCore"),
        .testTarget(name: "AnchorCoreTests", dependencies: ["AnchorCore"]),
    ]
)
"""


class Repo:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.git("init", "-q", "-b", "main")

    def git(self, *args: str) -> str:
        out = subprocess.run(
            ["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
            cwd=self.path,
            capture_output=True,
            check=True,
        )
        return out.stdout.decode()

    def write(self, rel: str, text: str | bytes = "x\n") -> None:
        f = self.path / rel
        f.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(text, bytes):
            f.write_bytes(text)
        else:
            f.write_text(text, encoding="utf-8", newline="\n")

    def remove(self, rel: str) -> None:
        self.git("rm", "-q", rel)

    def commit(self, message: str = "change") -> None:
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)

    def branch(self, name: str) -> None:
        self.git("checkout", "-q", "-b", name)

    def check(self, branch: str | None = None, **kw) -> list[check_pr.Finding]:
        branch = branch or self.git("rev-parse", "--abbrev-ref", "HEAD").strip()
        return check_pr.check(
            check_pr.Git(str(self.path)), "main", "HEAD", branch, **kw
        )


AUTHOR = "KHa321Z"
REVIEWER = "MusaKlair"
LONG_AGO = "2000-01-01T00:00:00Z"
LATER = "2999-01-01T00:00:00Z"


def label_event(
    who: str, when: str = LATER, event: str = "labeled", kind: str = "User"
) -> dict:
    return {
        "event": event,
        "created_at": when,
        "actor": {"login": who, "type": kind},
        "label": {"name": "scope-approved", "color": "ededed"},
    }


PUSHED = "2026-06-01T00:00:00Z"  # GitHub's record of the head's push


def suite(when: str = PUSHED) -> dict:
    return {"id": 1, "head_sha": "abc", "created_at": when, "app": {"slug": "x"}}


APPROVED = {
    "labels": ["scope-approved"],
    "label_events": [label_event(REVIEWER)],
    "author": AUTHOR,
    "check_suites": [suite()],
}


@pytest.fixture
def repo(tmp_path: Path) -> Repo:
    r = Repo(tmp_path)
    r.write("PLAN.md", PLAN)
    r.write("AGENTS.md", "# Agents\n")
    r.write("docs/risks.md", "# Risks\n\n- first risk\n")
    r.write("core/Package.swift", PACKAGE_SWIFT)
    r.write("ml/train.py", "LR = 0.01\nif score > 0.5:\n    pass\n")
    r.write("notes/README.md", "# notes\n")
    r.commit("base")
    return r


def task(repo: Repo, task_id: str = "CORE-03", note: bool = True) -> None:
    """Start a task branch, with its note unless note=False."""
    repo.branch(f"task/{task_id}-work")
    if note:
        repo.write(f"notes/{task_id}.md", f"# {task_id}: title\n\nStatus: done\n")


def errors(findings, rule: str | None = None) -> list[check_pr.Finding]:
    return [
        f for f in findings if f.level == "error" and (rule is None or f.rule == rule)
    ]


def paths(findings) -> set[str | None]:
    return {f.path for f in findings}


# --- PLAN.md ------------------------------------------------------------------


def test_real_plan_has_every_lane_and_task():
    plan = check_pr.parse_plan((REPO_ROOT / "PLAN.md").read_text(encoding="utf-8"))
    assert set(plan.lanes) == {
        "BOOT", "HW", "CORE", "ML", "REF", "SRV", "GR", "VLM", "AS", "DATA", "EV",
        "IOS", "INT", "ST", "DOC",
    }  # fmt: skip
    assert {"BOOT-02", "CORE-03", "IOS-16", "DOC-03", "ML-15"} <= plan.tasks
    assert plan.lanes["INT"] == ()


@pytest.mark.parametrize(
    ("path", "lane"),
    [
        ("Makefile", "BOOT"),
        ("scripts/check_pr.py", "BOOT"),
        ("contracts/graph.schema.json", "BOOT"),
        ("config/anchor.default.json", "BOOT"),
        ("core/Sources/AnchorCore/Gate.swift", "CORE"),
        ("server/app.py", "SRV"),
        ("server/graph_builder/build.py", "GR"),
        ("server/vlm/adapter.py", "VLM"),
        ("tools/mat/anchor_mat/__main__.py", "AS"),
        ("docs/hardware.md", "HW"),
        ("docs/recording/protocol.md", "DATA"),
        ("results/EV-01-a/metrics.json", "EV"),
        ("docs/risks.md", None),
        ("notes/CORE-03.md", None),
    ],
)
def test_owner_of_follows_the_real_lane_table(path, lane):
    plan = check_pr.parse_plan((REPO_ROOT / "PLAN.md").read_text(encoding="utf-8"))
    assert plan.owner_of(path) == lane


def test_plan_without_lane_table_is_an_error():
    with pytest.raises(check_pr.PlanError):
        check_pr.parse_plan("# Plan\n\nNo table here.\n")


# --- Branch names -------------------------------------------------------------


@pytest.mark.parametrize(
    ("branch", "kind", "task_id"),
    [
        ("task/CORE-03-gate", "task", "CORE-03"),
        ("task/CORE-03", "task", "CORE-03"),
        ("plan/2026-12-08-d3-design-authority", "plan", None),
        ("import/pyref-v0", "import", None),
        ("claude/boot-02", "other", None),
        ("task/core-03-gate", "other", None),
        ("plan/", "other", None),
    ],
)
def test_branch_kind(branch, kind, task_id):
    assert check_pr.branch_kind(branch) == (kind, task_id)


def test_other_branch_names_fail(repo):
    repo.branch("feature/x")
    repo.write("core/Sources/AnchorCore/X.swift", "import Foundation\n")
    repo.commit()
    assert errors(repo.check(), "branch")


def test_unknown_task_id_fails(repo):
    task(repo, "CORE-99")
    repo.commit()
    found = errors(repo.check(), "branch")
    assert found and "CORE-99" in found[0].message


# --- Lane paths ---------------------------------------------------------------


def test_task_inside_its_lane_passes(repo):
    task(repo)
    repo.write("core/Sources/AnchorCore/Gate.swift", "import Foundation\n")
    repo.write("docs/decisions/ADR-CORE-03-gate-runs.md", "# ADR\n")
    repo.write(".github/workflows/core-extra.yml", "name: x\n")
    repo.commit()
    assert errors(repo.check()) == []


def test_task_outside_its_lane_fails(repo):
    task(repo)
    repo.write("ml/model.py", "x = 1\n")
    repo.write(".github/workflows/ml-train.yml", "name: x\n")
    repo.write("Makefile", "all:\n")
    repo.commit()
    found = errors(repo.check(), "lane-paths")
    assert paths(found) == {"ml/model.py", ".github/workflows/ml-train.yml", "Makefile"}
    assert any("lane ML" in f.message for f in found)


def test_task_may_add_shared_records(repo):
    task(repo, "ML-12")
    repo.write("results/ML-12-run1/metrics.json", "{}\n")
    repo.write("data-manifests/screws-v1.csv", "file,sha256\n")
    repo.commit()
    assert errors(repo.check()) == []


def test_task_may_not_edit_another_tasks_results(repo):
    repo.write("results/EV-01-run1/metrics.json", "{}\n")
    repo.commit("results")
    task(repo, "ML-12")
    repo.write("results/ML-12-run1/metrics.json", "{}\n")
    repo.write("results/EV-01-run1/metrics.json", '{"x": 1}\n')
    repo.commit()
    assert paths(errors(repo.check(), "lane-paths")) == {
        "results/EV-01-run1/metrics.json"
    }


def test_plan_files_fail_on_a_task_branch_even_with_the_label(repo):
    task(repo)
    repo.write("PLAN.md", PLAN + "\nmore\n")
    repo.commit()
    found = errors(repo.check(**APPROVED), "lane-paths")
    assert paths(found) == {"PLAN.md"}


def test_contracts_need_the_scope_label(repo):
    task(repo)
    repo.write("contracts/graph.schema.json", "{}\n")
    repo.write("config/anchor.default.json", "{}\n")
    repo.commit()
    found = errors(repo.check(), "lane-paths")
    assert paths(found) == {"contracts/graph.schema.json", "config/anchor.default.json"}
    approved = repo.check(**APPROVED)
    assert errors(approved) == []
    assert {f.level for f in approved} == {"notice"}


def test_boot_may_add_files_in_other_lanes_but_not_edit_them(repo):
    task(repo, "BOOT-02")
    repo.write("server/anchor_server/__init__.py", '"""Placeholder."""\n')
    repo.write("ml/train.py", "LR = 0.02\n")
    repo.commit()
    assert paths(errors(repo.check(), "lane-paths")) == {"ml/train.py"}


def test_deleting_another_lanes_file_fails(repo):
    task(repo)
    repo.remove("ml/train.py")
    repo.commit()
    assert paths(errors(repo.check(), "lane-paths")) == {"ml/train.py"}


def test_int_lane_has_no_paths_of_its_own(repo):
    task(repo, "INT-01")
    repo.write("core/Sources/AnchorCore/Fix.swift", "import Foundation\n")
    repo.commit()
    assert paths(errors(repo.check(), "lane-paths")) == {
        "core/Sources/AnchorCore/Fix.swift"
    }


# --- Append-only docs ---------------------------------------------------------


def test_appending_to_a_shared_doc_passes(repo):
    task(repo)
    repo.write("docs/risks.md", "# Risks\n\n- first risk\n- a new risk\n")
    repo.commit()
    assert errors(repo.check()) == []


def test_editing_a_shared_doc_fails(repo):
    task(repo)
    repo.write("docs/risks.md", "# Risks\n\n- first risk, reworded\n- a new risk\n")
    repo.commit()
    assert paths(errors(repo.check(), "append-only")) == {"docs/risks.md"}


def test_deleting_a_shared_doc_fails(repo):
    task(repo)
    repo.remove("docs/risks.md")
    repo.commit()
    assert paths(errors(repo.check(), "append-only")) == {"docs/risks.md"}


# --- Plan and import branches -------------------------------------------------


def test_plan_branch_may_change_the_plan(repo):
    repo.branch("plan/2026-12-08-revision")
    repo.write("PLAN.md", PLAN + "\nrevised\n")
    repo.write("AGENTS.md", "# Agents, revised\n")
    repo.write("docs/implementation-plan.md", "# Background\n")
    repo.write("docs/report/README.md", "# Report\n")
    repo.write("docs/risks.md", "# Risks\n\n- first risk\n- plan risk\n")
    repo.commit()
    assert errors(repo.check()) == []


@pytest.mark.parametrize("path", ["REVIEW.md", ".github/pull_request_template.md"])
def test_plan_branch_may_change_the_review_protocol(repo, path):
    repo.write(path, "# Before\n")
    repo.commit("review protocol")
    repo.branch("plan/2026-12-08-review-protocol")
    repo.write(path, "# After\n")
    repo.commit()
    assert repo.check() == []


@pytest.mark.parametrize("path", ["REVIEW.md", ".github/pull_request_template.md"])
def test_task_branch_may_not_change_the_review_protocol(repo, path):
    task(repo)
    repo.write(path, "# Changed\n")
    repo.commit()
    assert paths(errors(repo.check(), "lane-paths")) == {path}


def test_plan_branch_may_not_change_code(repo):
    repo.branch("plan/2026-12-08-revision")
    repo.write("PLAN.md", PLAN + "\nrevised\n")
    repo.write("core/Sources/AnchorCore/X.swift", "import Foundation\n")
    repo.commit()
    assert paths(errors(repo.check(), "lane-paths")) == {
        "core/Sources/AnchorCore/X.swift"
    }


def test_import_branch_in_one_lane_passes_with_literal_warnings(repo):
    repo.branch("import/pyref-v0")
    repo.write("pyref/anchor_pyref/config.py", "c_high = 0.6\n")
    repo.write(".github/workflows/ref-tests.yml", "name: ref\n")
    repo.commit()
    found = repo.check()
    assert errors(found) == []
    assert [f.rule for f in found if f.level == "warning"] == ["threshold-literal"]


def test_import_branch_across_lanes_fails(repo):
    repo.branch("import/mixed")
    repo.write("pyref/anchor_pyref/x.py", "x = 1\n")
    repo.write("server/app.py", "x = 1\n")
    repo.commit()
    found = errors(repo.check(), "lane-paths")
    assert len(found) == 1 and "REF" in found[0].message and "SRV" in found[0].message


# --- Note ---------------------------------------------------------------------


def test_missing_note_fails(repo):
    task(repo, note=False)
    repo.write("core/Sources/AnchorCore/Gate.swift", "import Foundation\n")
    repo.commit()
    assert paths(errors(repo.check(), "note")) == {"notes/CORE-03.md"}


def test_missing_note_is_a_warning_on_a_draft(repo):
    task(repo, note=False)
    repo.commit()
    found = repo.check(draft=True)
    assert errors(found) == []
    assert [f.rule for f in found if f.level == "warning"] == ["note"]


def test_note_must_start_with_its_task_id(repo):
    task(repo, note=False)
    repo.write("notes/CORE-03.md", "# Gate\n")
    repo.commit()
    assert errors(repo.check(), "note")


# --- core/ imports -------------------------------------------------------------


def test_core_imports_foundation_and_own_targets_only(repo):
    task(repo)
    repo.write(
        "core/Sources/AnchorCore/Gate.swift",
        "import Foundation\nimport struct Foundation.Date\n"
        '// import UIKit, only in a comment\nlet s = "import ARKit"\n',
    )
    repo.write(
        "core/Tests/AnchorCoreTests/GateTests.swift",
        "import XCTest\n@testable import AnchorCore\n",
    )
    repo.commit()
    assert errors(repo.check()) == []


@pytest.mark.parametrize("module", ["UIKit", "ARKit", "simd", "CoreML", "Glibc"])
def test_core_apple_or_platform_imports_fail(repo, module):
    task(repo)
    repo.write(
        "core/Sources/AnchorCore/Gate.swift", f"import Foundation\nimport {module}\n"
    )
    repo.commit()
    found = errors(repo.check(), "core-imports")
    assert [(f.line, module in f.message) for f in found] == [(2, True)]


def test_xctest_is_for_tests_only(repo):
    task(repo)
    repo.write("core/Sources/AnchorCore/Gate.swift", "import XCTest\n")
    repo.commit()
    assert errors(repo.check(), "core-imports")


# --- Threshold literals -------------------------------------------------------

NAMES = check_pr.threshold_names()


@pytest.mark.parametrize(
    "line",
    [
        "if score > 0.35:",
        "if 0.35 <= score:",
        "c_high = 0.6",
        "self.c_high = 0.6",
        "c_high: float = 0.6",
        "gate = Gate(c_high=0.6)",
        'defaults = {"c_low": 0.3}',
        "let tConf: Double = 0.5",
        "Gate(cHigh: 0.6)",
        "change_threshold = 0.2",
        "stall_timer_s = 45",
        "let tauW5 = 0.10",
        "case .a: cHigh = 0.6",
        "guard p >= 0.5 else { return }",
    ],
)
def test_threshold_literals_are_found(line):
    assert check_pr.find_literals(line, NAMES)


@pytest.mark.parametrize(
    "line",
    [
        "x = 0.5 * (a + b)",
        "if 0.0 <= score <= 1.0:",
        "if len(items) > 3:",
        "def f() -> float:",
        "c_high = cfg.c_high",
        "install_dir = 3",
        "theta = 0.25",
        "let mask = a << 2",
        "for i in 0..<10 {",
    ],
)
def test_ordinary_numbers_are_not_thresholds(line):
    assert check_pr.find_literals(line, NAMES) == []


def test_config_keys_become_threshold_names():
    names = check_pr.threshold_names(
        check_pr.config_names(
            '{"gate": {"occ_frac": 0.5, "on": true}, "x": "s", "L": 6, "W5": 0.1}'
        )
    )
    assert check_pr.find_literals("occ_frac = 0.4", names)
    assert check_pr.find_literals("let occFrac = 0.4", names)
    assert check_pr.find_literals("L = 6", names) == []
    assert "W5" not in names


def test_comments_and_strings_are_blanked():
    text = 'a = 1  # c_high = 0.6\ns = "if x > 0.5"\nd = """\nc_low = 0.2\n"""\n'
    blanked = check_pr.blank_comments_and_strings(text, "py")
    assert len(blanked) == len(text)
    assert all(
        check_pr.find_literals(line, NAMES) == [] for line in blanked.split("\n")
    )
    swift = "let a = 1 /* cHigh = 0.6 */\n// tConf = 0.5\n"
    blanked = check_pr.blank_comments_and_strings(swift, "swift")
    assert check_pr.find_literals(blanked, NAMES) == []


def test_only_added_lines_are_checked(repo):
    task(repo, "ML-12")
    repo.write("ml/train.py", "LR = 0.01\nif score > 0.5:\n    pass\nc_low = 0.3\n")
    repo.commit()
    found = errors(repo.check(), "threshold-literal")
    assert [(f.path, f.line) for f in found] == [("ml/train.py", 4)]


def test_allow_marker_and_tests_are_exempt(repo):
    task(repo, "ML-12")
    repo.write("ml/metrics.py", "hit = iou >= 0.5  # allow-literal: AP50 is IoU 0.5\n")
    repo.write("ml/tests/test_gate.py", "c_high = 0.6\nassert x > 0.5\n")
    repo.commit()
    assert errors(repo.check()) == []


def test_swift_threshold_literal_fails(repo):
    task(repo)
    repo.write(
        "core/Sources/AnchorCore/Gate.swift",
        "import Foundation\nstruct Gate {\n    let cHigh: Double = 0.6\n}\n",
    )
    repo.commit()
    found = errors(repo.check(), "threshold-literal")
    assert [(f.path, f.line) for f in found] == [
        ("core/Sources/AnchorCore/Gate.swift", 3)
    ]


# --- Data, weights and secrets ------------------------------------------------


@pytest.mark.parametrize(
    "path",
    [
        "weights/screws.pt",
        "ml/models/screws.onnx",
        "ml/export/Tool.mlpackage/Manifest.json",
        "data/clips/a.txt",
        "pyref/tests/fixtures/rgb.mp4",
        "pyref/tests/fixtures/odometry.csv",
        "ml/datasets.zip",
        "server/.env",
        "ml/tests/crop.png",
        "resources/manual.pdf",
    ],
)
def test_data_weights_and_secrets_fail(path):
    assert check_pr.data_problem(path)


@pytest.mark.parametrize(
    "path",
    [
        ".env.example",
        "docs/hardware/screwdriver.jpg",
        "ios/Assets.xcassets/AppIcon.png",
        "docs/report/F26-151-D3.pdf",
        "data-manifests/screws-v1.csv",
        "results/ML-13-a/reliability.png",
        "ml/anchor_ml/train.py",
    ],
)
def test_ordinary_files_pass_the_data_rule(path):
    assert check_pr.data_problem(path) is None


def test_large_file_fails(repo):
    task(repo)
    repo.write("core/Tests/AnchorCoreTests/big.json", b"0" * (check_pr.MAX_BYTES + 1))
    repo.commit()
    assert paths(errors(repo.check(), "data")) == {
        "core/Tests/AnchorCoreTests/big.json"
    }


def test_data_rule_applies_on_every_branch_kind(repo):
    repo.branch("plan/with-weights")
    repo.write("PLAN.md", PLAN + "\nx\n")
    repo.write("docs/report/model.pt", b"\0\1")
    repo.commit()
    assert paths(errors(repo.check(), "data")) == {"docs/report/model.pt"}


# --- Command line -------------------------------------------------------------


def test_labels_parse_from_json_or_commas():
    assert check_pr.parse_labels('["scope-approved", "ready"]') == [
        "scope-approved",
        "ready",
    ]
    assert check_pr.parse_labels("a, b,") == ["a", "b"]
    assert check_pr.parse_labels("") == []


def test_main_exit_code(repo, capsys):
    task(repo)
    repo.write("ml/model.py", "x = 1\n")
    repo.commit()
    argv = ["--repo", str(repo.path), "--base", "main", "--branch", "task/CORE-03-x"]
    assert check_pr.main(argv) == 1
    assert "lane-paths" in capsys.readouterr().out
    repo.git("checkout", "-q", "main")
    repo.git("checkout", "-q", "-b", "task/CORE-03-y")
    repo.write("notes/CORE-03.md", "# CORE-03: gate\n")
    repo.commit()
    assert check_pr.main(["--repo", str(repo.path), "--base", "main"]) == 0


# --- Review round 1 (R3, R4, R7) ------------------------------------------------


@pytest.mark.parametrize(
    ("title", "ok"),
    [
        ("CORE-03: gate (Algorithm 2)", True),
        ("CORE-03:", True),
        ("BOOT-02: gate", False),
        ("CORE-031: gate", False),
        ("gate for CORE-03", False),
        ("", False),
    ],
)
def test_task_pr_title_must_name_the_branch_task(repo, title, ok):
    task(repo)
    repo.commit()
    found = errors(repo.check(title=title), "branch")
    assert (found == []) == ok


def test_title_is_not_checked_when_absent_or_on_plan_branches(repo):
    task(repo)
    repo.commit()
    assert errors(repo.check()) == []
    repo.git("checkout", "-q", "main")
    repo.branch("plan/2026-12-09-x")
    repo.write("PLAN.md", PLAN + "\nx\n")
    repo.commit()
    assert errors(repo.check(title="PLAN: anything")) == []


@pytest.mark.parametrize(
    "path",
    [
        "docs/report/pytorch_model.bin",
        "docs/report/model.gguf",
        "ml/models/model.safetensors",
        "ml/models/model.pth",
        "ml/models/model.tflite",
        "ml/models/model.mlmodel",
    ],
)
def test_more_weight_formats_fail(path):
    assert check_pr.data_problem(path)


def test_size_exemption_covers_report_pdfs_only(repo):
    repo.branch("plan/2026-12-09-report")
    big = b"0" * (check_pr.MAX_BYTES + 1)
    repo.write("docs/report/F26-151-D4.pdf", big)
    repo.write("docs/report/appendix.txt", big)
    repo.write("docs/deliverables/final.pdf", big)
    repo.commit()
    found = repo.check()
    assert paths(errors(found, "data")) == {"docs/report/appendix.txt"}


@pytest.mark.parametrize("label", [False, True])
def test_label_on_plan_branch(repo, label):
    repo.branch("plan/2026-12-09-x")
    repo.write("PLAN.md", PLAN + "\nx\n")
    repo.write("core/Sources/AnchorCore/X.swift", "import Foundation\n")
    repo.commit()
    found = repo.check(**(APPROVED if label else {}))
    lane = [f for f in found if f.rule == "lane-paths"]
    assert [f.level for f in lane] == ["notice" if label else "error"]
    assert errors(found) == ([] if label else lane)


@pytest.mark.parametrize("label", [False, True])
def test_label_on_import_branch(repo, label):
    repo.branch("import/mixed")
    repo.write("pyref/anchor_pyref/x.py", "x = 1\n")
    repo.write("server/app.py", "x = 1\n")
    repo.commit()
    found = repo.check(**(APPROVED if label else {}))
    lane = [f for f in found if f.rule == "lane-paths"]
    assert [f.level for f in lane] == ["notice" if label else "error"]
    assert errors(found) == ([] if label else lane)


# --- R2: who may approve scope, and the gate files ----------------------------------


def contract_change(repo):
    task(repo)
    repo.write("contracts/graph.schema.json", "{}\n")
    repo.commit()


def approval(
    repo, events, labels=("scope-approved",), author=AUTHOR, suites=None, action=None
):
    found = repo.check(
        labels=list(labels),
        label_events=events,
        author=author,
        check_suites=[suite()] if suites is None else suites,
        action=action,
    )
    return {f.level for f in found if f.rule == "lane-paths"}, [
        f for f in found if f.rule == "scope-label"
    ]


def test_label_from_another_account_counts(repo):
    contract_change(repo)
    levels, why = approval(repo, [label_event(REVIEWER)])
    assert levels == {"notice"}
    assert [(f.level, f.message) for f in why] == [
        ("notice", "scope approved by MusaKlair")
    ]


@pytest.mark.parametrize("who", [AUTHOR, AUTHOR.lower()])
def test_label_from_the_author_is_ignored(repo, who):
    contract_change(repo)
    levels, why = approval(repo, [label_event(who)])
    assert levels == {"error"}
    assert why[0].level == "warning" and "author" in why[0].message


def test_label_from_a_bot_is_ignored(repo):
    contract_change(repo)
    levels, why = approval(repo, [label_event("github-actions[bot]", kind="Bot")])
    assert levels == {"error"} and "not by a person" in why[0].message


def test_label_added_before_the_latest_push_is_ignored(repo):
    contract_change(repo)
    levels, why = approval(repo, [label_event(REVIEWER, LONG_AGO)])
    assert levels == {"error"} and "before the latest push" in why[0].message


def test_a_force_push_after_the_label_voids_it(repo):
    contract_change(repo)
    events = [
        label_event(REVIEWER, "2998-01-01T00:00:00Z"),
        {"event": "head_ref_force_pushed", "created_at": LATER, "actor": {}},
    ]
    levels, _ = approval(repo, events)
    assert levels == {"error"}


def test_the_latest_label_event_decides(repo):
    contract_change(repo)
    # Reviewer added it, removed it, then the author added it again: ignored.
    events = [
        label_event(AUTHOR, "2998-03-01T00:00:00Z"),
        label_event(REVIEWER, "2998-01-01T00:00:00Z"),
        label_event(REVIEWER, "2998-02-01T00:00:00Z", event="unlabeled"),
    ]
    assert approval(repo, events)[0] == {"error"}
    # Author's label removed, reviewer's added last: counts.
    events = [
        label_event(AUTHOR, "2998-01-01T00:00:00Z"),
        label_event(AUTHOR, "2998-02-01T00:00:00Z", event="unlabeled"),
        label_event(REVIEWER, "2998-03-01T00:00:00Z"),
    ]
    assert approval(repo, events)[0] == {"notice"}


def test_other_labels_events_do_not_count(repo):
    contract_change(repo)
    other = label_event(REVIEWER)
    other["label"] = {"name": "ready"}
    levels, why = approval(repo, [other])
    assert levels == {"error"} and "no event shows" in why[0].message


@pytest.mark.parametrize("kw", [{"events": None}, {"author": None}, {"author": ""}])
def test_label_without_event_data_is_ignored(repo, kw):
    contract_change(repo)
    events = kw.get("events", [label_event(REVIEWER)])
    author = kw.get("author", AUTHOR)
    levels, why = approval(repo, events, author=author)
    assert levels == {"error"} and why[0].level == "warning"


def test_no_label_means_no_scope_finding(repo):
    contract_change(repo)
    levels, why = approval(repo, [label_event(REVIEWER)], labels=())
    assert levels == {"error"} and why == []


@pytest.mark.parametrize(
    "path",
    [
        ".github/workflows/ci.yml",
        ".github/workflows/check-pr.yml",
        ".github/workflows/ml-train.yml",
        ".github/CODEOWNERS",
        "scripts/check_pr.py",
        "Makefile",
    ],
)
def test_the_label_never_approves_gate_files_on_a_task_branch(repo, path):
    repo.write(path, "x\n")
    repo.commit("base gate file")
    task(repo)
    repo.write(path, "changed\n")
    repo.commit()
    found = errors(repo.check(**APPROVED), "lane-paths")
    assert paths(found) == {path}
    assert "gate" in found[0].message


@pytest.mark.parametrize("path", [".github/workflows/ci.yml", "Makefile"])
def test_the_label_never_approves_gate_files_on_a_plan_branch(repo, path):
    repo.branch("plan/2026-12-09-x")
    repo.write(path, "x\n")
    repo.commit()
    assert paths(errors(repo.check(**APPROVED), "lane-paths")) == {path}


@pytest.mark.parametrize(
    "path", ["scripts/check_pr.py", ".github/CODEOWNERS", ".github/workflows/ci.yml"]
)
def test_import_branches_never_change_gate_files(repo, path):
    repo.branch("import/x")
    repo.write(path, "x\n")
    repo.commit()
    for kw in ({}, APPROVED):
        assert paths(errors(repo.check(**kw), "lane-paths")) == {path}


def test_import_branch_with_another_lanes_workflow_is_not_approvable(repo):
    repo.branch("import/x")
    repo.write("pyref/anchor_pyref/x.py", "x = 1\n")
    repo.write(".github/workflows/core-tests2.yml", "x\n")
    repo.commit()
    assert errors(repo.check(**APPROVED), "lane-paths")


def test_lanes_keep_their_own_workflow_and_boot_keeps_the_gate(repo):
    task(repo)  # CORE-03
    repo.write(".github/workflows/core-extra.yml", "x\n")
    repo.commit()
    assert errors(repo.check(), "lane-paths") == []
    repo.git("checkout", "-q", "main")
    task(repo, "BOOT-02")
    for path in ("Makefile", "scripts/check_pr.py", ".github/CODEOWNERS"):
        repo.write(path, "x\n")
    repo.write(".github/workflows/ci.yml", "x\n")
    repo.commit()
    assert errors(repo.check(), "lane-paths") == []


@pytest.mark.parametrize(
    ("text", "count"),
    [
        ("[]", 0),
        ("", 0),
        ('[{"event": "labeled"}, {"event": "closed"}]', 2),
        ('[{"event": "labeled"}]\n[{"event": "unlabeled"}]\n', 2),  # gh --paginate
        ('[[{"event": "labeled"}], [{"event": "x"}]]', 2),  # jq -s
        ('[1, "x", null, {"event": "labeled"}]', 1),
    ],
)
def test_parse_events(text, count):
    assert len(check_pr.parse_events(text)) == count


def test_parse_events_keeps_order():
    text = '[{"n": 1}, {"n": 2}]\n[{"n": 3}]'
    assert [e["n"] for e in check_pr.parse_events(text)] == [1, 2, 3]


def test_main_reads_author_and_label_events(repo, tmp_path, capsys, monkeypatch):
    contract_change(repo)
    events = tmp_path / "events.json"
    events.write_text(json.dumps([label_event(REVIEWER)]), encoding="utf-8")
    suites = tmp_path / "suites.json"
    suites.write_text(json.dumps({"check_suites": [suite()]}), encoding="utf-8")
    monkeypatch.delenv("GITHUB_ACTIONS", raising=False)
    args = ["--repo", str(repo.path), "--base", "main", "--labels", "scope-approved"]
    args += ["--check-suites", str(suites)]
    assert (
        check_pr.main([*args, "--author", AUTHOR, "--label-events", str(events)]) == 0
    )
    assert "scope approved by MusaKlair" in capsys.readouterr().out
    assert (
        check_pr.main([*args, "--author", REVIEWER, "--label-events", str(events)]) == 1
    )


# --- R9: GitHub's push time, reopen, failed removal ----------------------------------


@pytest.mark.parametrize(
    ("label_at", "counts"),
    [
        ("2026-05-31T23:59:59Z", False),
        (PUSHED, False),
        ("2026-06-01T00:00:01Z", True),
    ],
)
def test_label_against_githubs_push_time(repo, label_at, counts):
    contract_change(repo)
    levels, _ = approval(repo, [label_event(REVIEWER, label_at)])
    assert levels == ({"notice"} if counts else {"error"})


def test_the_earliest_check_suite_is_the_push_time(repo):
    contract_change(repo)
    # A suite created after the label (another app, a re-run) does not hide the
    # push: the label came after the first suite, so it counts.
    suites = [suite("2026-07-01T00:00:00Z"), suite(PUSHED)]
    events = [label_event(REVIEWER, "2026-06-15T00:00:00Z")]
    assert approval(repo, events, suites=suites)[0] == {"notice"}


def test_commit_dates_are_never_the_push_time(repo):
    # The commit is made now; a label after it but before GitHub saw the push
    # (the reviewer's case (a)) must not count.
    contract_change(repo)
    events = [label_event(REVIEWER, "2998-01-01T00:00:00Z")]
    levels, _ = approval(repo, events, suites=[suite("2998-06-01T00:00:00Z")])
    assert levels == {"error"}


@pytest.mark.parametrize("suites", [[], [{"id": 1}], [{"created_at": ""}]])
def test_missing_push_time_ignores_the_label(repo, suites):
    contract_change(repo)
    levels, why = approval(repo, [label_event(REVIEWER)], suites=suites)
    assert levels == {"error"} and "no push time" in why[0].message


def test_no_check_suites_given_ignores_the_label(repo):
    contract_change(repo)
    found = repo.check(
        labels=["scope-approved"], label_events=[label_event(REVIEWER)], author=AUTHOR
    )
    assert {f.level for f in found if f.rule == "lane-paths"} == {"error"}


@pytest.mark.parametrize(
    ("action", "counts"),
    [
        ("synchronize", False),
        ("reopened", False),
        ("labeled", True),
        ("edited", True),
        (None, True),
    ],
)
def test_runs_for_a_push_or_reopen_ignore_the_label(repo, action, counts):
    contract_change(repo)
    levels, why = approval(repo, [label_event(REVIEWER)], action=action)
    assert levels == ({"notice"} if counts else {"error"})
    if not counts:
        assert action in why[0].message


def test_parse_check_suites():
    pages = (
        '{"total_count": 3, "check_suites": [{"created_at": "a"}, {"created_at": "b"}]}'
        '\n{"total_count": 3, "check_suites": [{"created_at": "c"}]}\n'
    )
    found = check_pr.parse_events(pages, key="check_suites")
    assert [c["created_at"] for c in found] == ["a", "b", "c"]
    assert (
        check_pr.parse_events(
            '{"total_count": 0, "check_suites": []}', key="check_suites"
        )
        == []
    )
    assert check_pr.parse_events('{"check_suites": null}', key="check_suites") == []


def test_main_reads_check_suites_and_action(repo, tmp_path, capsys, monkeypatch):
    contract_change(repo)
    events = tmp_path / "events.json"
    events.write_text(json.dumps([label_event(REVIEWER)]), encoding="utf-8")
    suites = tmp_path / "suites.json"
    suites.write_text(json.dumps({"check_suites": [suite()]}), encoding="utf-8")
    monkeypatch.delenv("GITHUB_ACTIONS", raising=False)
    args = [
        "--repo",
        str(repo.path),
        "--base",
        "main",
        "--labels",
        "scope-approved",
        "--author",
        AUTHOR,
        "--label-events",
        str(events),
    ]
    assert check_pr.main([*args, "--check-suites", str(suites)]) == 0
    assert check_pr.main([*args]) == 1
    capsys.readouterr()
    assert (
        check_pr.main([*args, "--check-suites", str(suites), "--action", "reopened"])
        == 1
    )
    assert "'reopened'" in capsys.readouterr().out


def test_void_approval_is_a_gate_file():
    assert check_pr.is_gate("scripts/void_approval.py")
