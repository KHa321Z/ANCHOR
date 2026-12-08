"""Check a pull request against the repository rules (BOOT-02).

Each rule comes from AGENTS.md:

- ``branch``: the branch is ``task/<ID>-<short-name>``, ``plan/<name>`` or
  ``import/<name>`` (Section 4).
- ``lane-paths``: a task branch changes only its lane's paths (PLAN.md Section 3)
  and the shared exceptions of Section 5. A plan branch changes only the plan
  files. An import branch stays inside one lane.
- ``append-only``: docs/measurements.md, docs/report-deltas.md and docs/risks.md
  only grow at the end (Section 5).
- ``note``: a task branch carries ``notes/<ID>.md`` (Sections 4 and 15).
- ``core-imports``: Swift files in ``core/`` import Foundation only (Section 7).
- ``threshold-literal``: no tuning numbers written into code (Section 7).
- ``data``: no datasets, recordings, weights, manuals or keys (Section 10).

A reviewer may add the ``scope-approved`` label to a pull request whose paths go
beyond its lane on purpose, for example a new optional contract field approved by
the lane owner. The out-of-lane paths are then listed as notices, not errors. The
label counts only if its latest ``labeled`` event came from a person other than
the pull request's author, after the latest push to the head (see
``scope_approval``). It never approves the gate files (``GATE_FILES``), and no
label relaxes the data, import or literal rules.

Run it on your branch before you push:

    python scripts/check_pr.py                # this branch against origin/main
    python scripts/check_pr.py --base main --branch task/CORE-03-gate

CI runs the base branch's copy of this file, with the base branch's PLAN.md, on
every pull request (.github/workflows/check-pr.yml, on pull_request_target). The
pull request's head is only read with git show and git diff, never run, so a pull
request cannot relax the rules for itself.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from datetime import datetime
from pathlib import PurePosixPath

# --- Rules that PLAN.md does not spell out as data -------------------------------

PLAN_FILES = ("PLAN.md", "AGENTS.md", "CLAUDE.md")
# What a plan branch may change (PLAN.md Section 13, and the plan revisions so far),
# including the review protocol and the pull request template that follows it.
PLAN_BRANCH_FILES = (
    *PLAN_FILES,
    "REVIEW.md",
    ".github/pull_request_template.md",
    "docs/implementation-plan.md",
)
PLAN_BRANCH_DIRS = ("docs/report/",)
# Shared, append-only, union-merged (AGENTS.md Section 5, PLAN.md Section 11).
APPEND_ONLY = ("docs/measurements.md", "docs/report-deltas.md", "docs/risks.md")
# PLAN.md Section 3 does not list config/. BOOT-03 writes it (PLAN.md Section 5, C3)
# and README.md gives it to BOOT.
EXTRA_OWNED = {"BOOT": ("config/",)}
ROOT = ""  # marks "repo root": the files at the top of the repository
SCOPE_LABEL = "scope-approved"
# Files that control the gate itself: CI, review ownership and this check. The
# scope-approved label never approves them; only a BOOT task changes them, as its
# own lane. A lane's own .github/workflows/<lane>-*.yml stays the lane's (AGENTS.md
# Section 5), but the label cannot approve another lane's.
GATE_FILES = (
    ".github/CODEOWNERS",
    "scripts/check_pr.py",
    "scripts/void_approval.py",
    "Makefile",
)
# Runs for these pull request actions never count the label (check-pr.yml removes
# it then): new code arrived, or may have while the pull request was closed.
VOID_ACTIONS = ("synchronize", "reopened")
GATE_DIRS = (".github/workflows/",)

TASK_BRANCH = re.compile(r"^task/(?P<id>[A-Z]+-\d+)(?:-[A-Za-z0-9._-]+)?$")

# --- Data, weights and secrets (AGENTS.md Section 10) ----------------------------

MAX_BYTES = 1 << 20
# Only report PDFs may exceed MAX_BYTES; any other file there keeps the limit.
LARGE_PDFS_OK = ("docs/report/", "docs/deliverables/")
IGNORED_DIRS = {"data", "weights", "runs"}  # as in .gitignore
WEIGHT_EXT = {
    ".pt", ".pth", ".ckpt", ".safetensors", ".onnx", ".mlmodel", ".mlpackage",
    ".tflite", ".h5", ".keras", ".pb", ".engine", ".weights", ".bin", ".gguf",
    ".npy", ".npz", ".pkl", ".pickle", ".joblib",
}  # fmt: skip
MODEL_DIR_EXT = (".mlpackage", ".mlmodelc")
MEDIA_EXT = {
    ".mp4", ".mov", ".avi", ".mkv", ".m4v", ".webm", ".heic", ".exr", ".bag",
    ".mcap", ".r3d", ".ply", ".pcd",
}  # fmt: skip
ARCHIVE_EXT = {".zip", ".tar", ".gz", ".tgz", ".7z", ".rar", ".xz", ".bz2", ".zst"}
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".tif", ".tiff", ".bmp", ".webp", ".gif"}
IMAGES_OK = ("docs/", "ios/", "assets/", "contracts/", "results/")
PDFS_OK = ("docs/",)
RECORDING_FILES = {"odometry.csv", "camera_matrix.csv", "imu.csv"}  # Stray Scanner

# --- Threshold literals (AGENTS.md Section 7, report Table 6.3) ------------------

# Report Table 6.3 names, as AGENTS.md and pyref write them. The keys of
# config/anchor.default.json are added at run time once BOOT-03 has written it.
REPORT_NAMES = (
    "tau_ssim", "t_conf", "min_time", "h_touch", "c_high", "c_low", "occ_share",
    "touch_share", "min_inliers", "max_error", "widget_limit", "call_limit",
)  # fmt: skip
# A name is also a threshold if one of its words (snake_case or camelCase) starts
# with one of the prefixes or is one of the words, or if it starts with "tau"
# (tau_ssim, tauW5). "install" is not "stall".
THRESHOLD_PREFIXES = ("thresh", "cutoff", "heartbeat", "cooldown")
THRESHOLD_WORDS = ("stall",)
ALLOW_MARKER = "allow-literal"
NUMBER = r"[-+]?(?:\d[\d_]*(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?"
FLOAT = r"[-+]?(?:\d+\.\d*|\.\d+)(?:[eE][-+]?\d+)?"
OPERATOR = r"(?<![-<>=!])(?:<=?|>=?)(?![<>=])"
COMPARISON = re.compile(
    rf"{OPERATOR}\s*(?P<a>{FLOAT})(?![\w.])|(?<![\w.])(?P<b>{FLOAT})\s*{OPERATOR}"
)
# Overlapping matches (inside a lookahead), so that "case .a: cHigh = 0.6" still
# finds cHigh after trying "a".
_NAME = r"(?<!\w)[\"']?(?P<name>[A-Za-z_]\w*)[\"']?"
ASSIGNMENT = re.compile(
    rf"(?=({_NAME}(?:\s*:\s*[A-Za-z_][\w.\[\], |]*?)?\s*=\s*(?P<num>{NUMBER})(?![\w.])))"
)
LABEL = re.compile(rf"(?=({_NAME}\s*:\s*(?P<num>{NUMBER})(?![\w.])))")
CODE_EXT = {".py": "py", ".swift": "swift"}

# --- Swift imports in core/ (AGENTS.md Section 7) --------------------------------

SWIFT_IMPORT = re.compile(
    r"^[ \t]*(?:@\w+(?:\([^)]*\))?[ \t]+)*import[ \t]+"
    r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)[ \t]+)?"
    r"(?P<module>[A-Za-z_]\w*)",
    re.MULTILINE,
)
SWIFT_TARGET = re.compile(
    r"\.(?:target|executableTarget|testTarget)\(\s*name:\s*\"(?P<name>[^\"]+)\""
)
TEST_MODULES = {"XCTest", "Testing"}


@dataclass(frozen=True)
class Finding:
    level: str  # "error", "warning" or "notice"
    rule: str
    message: str
    path: str | None = None
    line: int | None = None


@dataclass(frozen=True)
class Change:
    status: str  # A, M, D or T, from git diff --name-status --no-renames
    path: str


@dataclass(frozen=True)
class Plan:
    lanes: dict[str, tuple[str, ...]]
    tasks: frozenset[str]

    def owner_of(self, path: str) -> str | None:
        """The lane owning ``path``: the longest owned prefix wins."""
        best, best_len = None, -1
        for lane, owned in self.lanes.items():
            for prefix in owned:
                if prefix == ROOT:
                    hit, length = "/" not in path, 0
                elif prefix.endswith("/"):
                    hit, length = path.startswith(prefix), len(prefix)
                else:
                    hit, length = path == prefix, len(prefix)
                if hit and length > best_len:
                    best, best_len = lane, length
        return best

    def workflow_lane(self, path: str) -> str | None:
        """The lane of a lane workflow file, ``.github/workflows/<lane>-*.yml``."""
        m = re.fullmatch(r"\.github/workflows/([a-z]+)-[^/]+\.ya?ml", path)
        if m and m.group(1).upper() in self.lanes:
            return m.group(1).upper()
        return None


class PlanError(Exception):
    pass


def parse_plan(text: str) -> Plan:
    """Read the lane table (Section 3) and the task IDs (Section 8) of PLAN.md."""
    lines = text.splitlines()
    start = next(
        (i for i, s in enumerate(lines) if s.startswith("|") and "Paths it owns" in s),
        None,
    )
    if start is None:
        raise PlanError("PLAN.md has no lane table with a 'Paths it owns' column")
    header = [c.strip() for c in lines[start].strip().strip("|").split("|")]
    col = header.index("Paths it owns")
    lanes: dict[str, tuple[str, ...]] = {}
    for row in lines[start + 2 :]:
        if not row.startswith("|"):
            break
        cells = [c.strip() for c in row.strip().strip("|").split("|")]
        lane = cells[0].strip("*` ")
        if not re.fullmatch(r"[A-Z]+", lane):
            continue
        owned = [
            p for p in re.findall(r"`([^`]+)`", cells[col]) if "/" in p or "." in p
        ]
        if "repo root" in cells[col]:
            owned.append(ROOT)
        owned.extend(EXTRA_OWNED.get(lane, ()))
        lanes[lane] = tuple(owned)
    if not lanes:
        raise PlanError("the lane table in PLAN.md has no lanes")
    tasks = frozenset(re.findall(r"^\| `([A-Z]+-\d+)` \|", text, re.MULTILINE))
    return Plan(lanes, tasks)


class Git:
    """The few git queries the checks need, run in one repository."""

    def __init__(self, cwd: str = ".") -> None:
        self.cwd = cwd

    def run(self, *args: str) -> str:
        out = subprocess.run(
            ["git", *args], cwd=self.cwd, capture_output=True, check=True
        )
        return out.stdout.decode("utf-8", errors="replace")

    def show(self, rev: str, path: str) -> str | None:
        try:
            return self.run("show", f"{rev}:{path}")
        except subprocess.CalledProcessError:
            return None

    def size(self, rev: str, path: str) -> int:
        return int(self.run("cat-file", "-s", f"{rev}:{path}"))

    def merge_base(self, base: str, head: str) -> str:
        return self.run("merge-base", base, head).strip()

    def current_branch(self) -> str:
        return self.run("rev-parse", "--abbrev-ref", "HEAD").strip()

    def changes(self, base: str, head: str) -> list[Change]:
        out = self.run("diff", "--name-status", "--no-renames", "-z", base, head)
        parts = out.split("\0")
        return [Change(parts[i][0], parts[i + 1]) for i in range(0, len(parts) - 1, 2)]

    def added_lines(self, base: str, head: str, path: str) -> set[int]:
        out = self.run(
            "diff", "-U0", "--no-color", "--no-ext-diff", base, head, "--", path
        )
        lines: set[int] = set()
        for m in re.finditer(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", out, re.MULTILINE):
            start, count = int(m.group(1)), int(m.group(2) or 1)
            lines.update(range(start, start + count))
        return lines


# --- Paths ------------------------------------------------------------------------


def branch_kind(branch: str) -> tuple[str, str | None]:
    m = TASK_BRANCH.match(branch)
    if m:
        return "task", m.group("id")
    for kind in ("plan", "import"):
        if branch.startswith(f"{kind}/") and len(branch) > len(kind) + 1:
            return kind, None
    return "other", None


def append_only_problem(git: Git, base: str, head: str, path: str) -> str | None:
    """None if ``path`` only grew at its end between ``base`` and ``head``."""
    old, new = git.show(base, path), git.show(head, path)
    if old is None:
        return None
    if new is None:
        return f"{path} is append-only and must not be deleted (AGENTS.md Section 5)"
    old_lines, new_lines = old.splitlines(), new.splitlines()
    if new_lines[: len(old_lines)] != old_lines:
        return (
            f"{path} is append-only: add your entry at the end and change no "
            "existing line (AGENTS.md Section 5)"
        )
    return None


def check_task_paths(
    git: Git,
    plan: Plan,
    base: str,
    head: str,
    changes: Sequence[Change],
    task_id: str,
    approved: bool,
) -> list[Finding]:
    lane = task_id.split("-")[0]
    findings = []
    for ch in changes:
        p, owner = ch.path, plan.owner_of(ch.path)
        problem = None
        if p in PLAN_FILES:
            problem = (
                f"{p} changes only on a plan/ branch; propose the change in "
                f"notes/{task_id}.md under 'Follow-ups proposed' (AGENTS.md Section 5)"
            )
        elif p in APPEND_ONLY:
            msg = append_only_problem(git, base, head, p)
            if msg:
                findings.append(Finding("error", "append-only", msg, p))
            continue
        elif (
            owner == lane
            or plan.workflow_lane(p) == lane
            or p == f"notes/{task_id}.md"
            or re.fullmatch(rf"docs/decisions/ADR-{re.escape(task_id)}-[^/]+\.md", p)
            or (p.startswith(f"results/{task_id}-") and ch.status == "A")
            or (p.startswith("data-manifests/") and ch.status == "A")
            # BOOT bootstraps: it may add new files in any lane, never edit them.
            or (lane == "BOOT" and ch.status == "A")
        ):
            continue
        elif p.startswith(("contracts/", "config/")):
            problem = (
                f"{p} is a contract or configuration file: a new optional field needs "
                f"the lane owner's approval, shown by the {SCOPE_LABEL} label; a change "
                "to an existing field goes in its own pull request (AGENTS.md Section 5)"
            )
        elif p == "Makefile" or p.startswith("scripts/"):
            problem = (
                f"{p} belongs to BOOT; propose a new target in notes/{task_id}.md "
                "(AGENTS.md Section 5)"
            )
        else:
            where = f"lane {owner}" if owner else "no lane"
            problem = (
                f"{p} belongs to {where}, not to {lane} (PLAN.md Section 3, "
                "AGENTS.md Section 5)"
            )
        if is_gate(p):
            problem += (
                f"; it controls the gate, which the {SCOPE_LABEL} label never approves"
            )
        if approved and p not in PLAN_FILES and not is_gate(p):
            findings.append(
                Finding("notice", "lane-paths", f"approved out of lane: {problem}", p)
            )
        else:
            findings.append(Finding("error", "lane-paths", problem, p))
    return findings


def check_plan_paths(
    git: Git, base: str, head: str, changes: Sequence[Change], approved: bool
) -> list[Finding]:
    findings = []
    for ch in changes:
        p = ch.path
        if p in APPEND_ONLY:
            msg = append_only_problem(git, base, head, p)
            if msg:
                findings.append(Finding("error", "append-only", msg, p))
        elif p not in PLAN_BRANCH_FILES and not p.startswith(PLAN_BRANCH_DIRS):
            gate = is_gate(p)
            level = "notice" if approved and not gate else "error"
            findings.append(
                Finding(
                    level,
                    "lane-paths",
                    f"a plan branch changes only {', '.join(PLAN_BRANCH_FILES)}, "
                    f"docs/report/ and the append-only docs, not {p} "
                    "(PLAN.md Section 13)"
                    + (
                        f"; {p} controls the gate, only a BOOT task changes it"
                        if gate
                        else ""
                    ),
                    p,
                )
            )
    return findings


def check_import_paths(
    git: Git,
    plan: Plan,
    base: str,
    head: str,
    changes: Sequence[Change],
    approved: bool,
) -> list[Finding]:
    findings, by_lane = [], {}
    for ch in changes:
        p = ch.path
        if p in APPEND_ONLY:
            msg = append_only_problem(git, base, head, p)
            if msg:
                findings.append(Finding("error", "append-only", msg, p))
            continue
        lane = None if p in PLAN_FILES else plan.workflow_lane(p) or plan.owner_of(p)
        if is_gate(p) and plan.workflow_lane(p) is None:
            findings.append(
                Finding(
                    "error",
                    "lane-paths",
                    f"{p} controls the gate: only a BOOT task changes it, and the "
                    f"{SCOPE_LABEL} label never approves it",
                    p,
                )
            )
            continue
        by_lane.setdefault(lane, []).append(p)
    if len(by_lane) > 1 or None in by_lane:
        # Another lane's workflow is a gate file: the label cannot approve it.
        gate = any(is_gate(p) for paths in by_lane.values() for p in paths)
        level = "notice" if approved and not gate else "error"
        spread = "; ".join(
            f"{lane or 'no lane'}: {', '.join(paths[:3])}"
            + (f" and {len(paths) - 3} more" if len(paths) > 3 else "")
            for lane, paths in sorted(by_lane.items(), key=lambda kv: kv[0] or "")
        )
        findings.append(
            Finding(
                level,
                "lane-paths",
                f"an import branch stays inside one lane's paths; this one touches {spread}",
            )
        )
    return findings


def check_note(git: Git, head: str, task_id: str, draft: bool) -> list[Finding]:
    path = f"notes/{task_id}.md"
    text = git.show(head, path)
    if text is None:
        level = "warning" if draft else "error"
        return [
            Finding(
                level,
                "note",
                f"{path} is missing; add it from the template in AGENTS.md Section 15"
                + (" before the pull request leaves draft" if draft else ""),
                path,
            )
        ]
    first = next((s for s in text.splitlines() if s.strip()), "")
    if not first.startswith(f"# {task_id}"):
        return [
            Finding(
                "error",
                "note",
                f"{path} should start with '# {task_id}: <task title>' "
                "(AGENTS.md Section 15)",
                path,
                1,
            )
        ]
    return []


# --- Data -------------------------------------------------------------------------


def data_problem(path: str) -> str | None:
    """Why ``path`` looks like data, weights, a recording or a secret, if it does."""
    pp = PurePosixPath(path)
    name, ext = pp.name, pp.suffix.lower()
    dirs = pp.parts[:-1]
    if IGNORED_DIRS & set(dirs):
        return (
            "data/, weights/ and runs/ stay out of git; commit a manifest with hashes"
        )
    if name == ".env" or (name.startswith(".env.") and name != ".env.example"):
        return "API keys and secrets live only in .env on the server"
    if ext in WEIGHT_EXT or any(d.endswith(MODEL_DIR_EXT) for d in dirs):
        return "model weights and arrays stay out of git; commit a model card instead"
    if ext in MEDIA_EXT or name in RECORDING_FILES:
        return "recordings stay out of git; commit a manifest with hashes"
    if ext in ARCHIVE_EXT:
        return "archives usually hold datasets; keep them out of git"
    if ext in IMAGE_EXT and not path.startswith(IMAGES_OK):
        return (
            "images belong only in docs/, ios/, assets/, contracts/ or results/; "
            "test images are generated in code"
        )
    if ext == ".pdf" and not path.startswith(PDFS_OK):
        return "manuals and other PDFs stay out of git; resources/ holds an index only"
    return None


def check_data(git: Git, head: str, changes: Sequence[Change]) -> list[Finding]:
    findings = []
    for ch in changes:
        if ch.status == "D":
            continue
        msg = data_problem(ch.path)
        big_pdf_ok = ch.path.startswith(LARGE_PDFS_OK) and ch.path.endswith(".pdf")
        if msg is None and not big_pdf_ok:
            size = git.size(head, ch.path)
            if size > MAX_BYTES:
                msg = (
                    f"{size / (1 << 20):.1f} MiB is over the {MAX_BYTES >> 20} MiB limit "
                    "for one file; data and weights stay out of git"
                )
        if msg:
            findings.append(
                Finding("error", "data", f"{msg} (AGENTS.md Section 10)", ch.path)
            )
    return findings


# --- Source scanning ----------------------------------------------------------------


def _spaces(s: str) -> str:
    return re.sub(r"[^\n]", " ", s)


def blank_comments_and_strings(text: str, lang: str) -> str:
    """``text`` with comments and string contents replaced by spaces.

    Lines and columns are kept. A short string that is a bare identifier, such
    as a dictionary key, is kept, so ``{"c_high": 0.6}`` can still be found.
    """
    line_comment = "#" if lang == "py" else "//"
    quotes = "\"'" if lang == "py" else '"'
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith(line_comment, i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(_spaces(text[i:j]))
            i = j
        elif lang == "swift" and text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append(_spaces(text[i:j]))
            i = j
        elif text[i] in quotes:
            q = text[i : i + 3] if text[i : i + 3] in ('"""', "'''") else text[i]
            j = i + len(q)
            while j < n and not text.startswith(q, j):
                if text[j] == "\\":
                    j += 2
                    continue
                if len(q) == 1 and text[j] == "\n":
                    break
                j += 1
            j = min(j, n)
            end = j + len(q) if text.startswith(q, j) else j
            body = text[i + len(q) : j]
            if len(q) == 1 and re.fullmatch(r"[A-Za-z_]\w*", body):
                out.append(text[i:end])
            else:
                out.append(text[i : i + len(q)] + _spaces(body) + text[j:end])
            i = end
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def is_test_path(path: str) -> bool:
    pp = PurePosixPath(path)
    name = pp.name
    return (
        any(part.lower() in ("tests", "test") for part in pp.parts[:-1])
        or name.startswith("test_")
        or name.endswith(("_test.py", "Tests.swift"))
        or name == "conftest.py"
    )


def _camel(name: str) -> str:
    head, *rest = name.split("_")
    return head + "".join(w[:1].upper() + w[1:] for w in rest)


def config_names(text: str | None) -> set[str]:
    """Leaf keys with number values in config/anchor.default.json."""
    if not text:
        return set()
    try:
        data = json.loads(text)
    except ValueError:
        return set()
    names: set[str] = set()

    def walk(node: object) -> None:
        if isinstance(node, dict):
            for key, value in node.items():
                if isinstance(value, int | float) and not isinstance(value, bool):
                    names.add(str(key).rsplit(".", 1)[-1])
                walk(value)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(data)
    # Keys of one or two characters (L, W5) are too common as code names.
    return {n for n in names if re.fullmatch(r"[A-Za-z_]\w{2,}", n)}


def threshold_names(extra_names: Iterable[str] = ()) -> frozenset[str]:
    """The report's setting names and the configuration keys, in both cases."""
    names = set(REPORT_NAMES) | set(extra_names)
    return frozenset(names | {_camel(n) for n in names})


def is_threshold_name(name: str, names: frozenset[str]) -> bool:
    if name in names:
        return True
    words = [w.lower() for w in re.findall(r"[A-Z]?[a-z0-9]+|[A-Z]+(?![a-z])", name)]
    return bool(words) and (
        any(w.startswith(THRESHOLD_PREFIXES) or w in THRESHOLD_WORDS for w in words)
        or (words[0] == "tau" and len(words) > 1)
    )


def find_literals(code_line: str, names: frozenset[str]) -> list[str]:
    """Threshold literals in one line whose comments and strings are blanked."""
    found = []
    for pattern in (ASSIGNMENT, LABEL):
        for m in pattern.finditer(code_line):
            if is_threshold_name(m.group("name"), names):
                found.append(f"{m.group('num')} set as {m.group('name')}")
    for m in COMPARISON.finditer(code_line):
        num = m.group("a") or m.group("b")
        if float(num) not in (0.0, 1.0):
            found.append(f"{num} in a comparison")
    return found


def check_literals(
    git: Git, base: str, head: str, changes: Sequence[Change], *, as_warnings: bool
) -> list[Finding]:
    names = threshold_names(config_names(git.show(head, "config/anchor.default.json")))
    findings = []
    for ch in changes:
        lang = CODE_EXT.get(PurePosixPath(ch.path).suffix)
        if ch.status == "D" or lang is None or is_test_path(ch.path):
            continue
        if PurePosixPath(ch.path).name == "Package.swift":
            continue
        text = git.show(head, ch.path) or ""
        raw = text.splitlines()
        code = blank_comments_and_strings(text, lang).splitlines()
        for n in sorted(git.added_lines(base, head, ch.path)):
            if n > len(code) or ALLOW_MARKER in raw[n - 1]:
                continue
            for what in find_literals(code[n - 1], names):
                findings.append(
                    Finding(
                        "warning" if as_warnings else "error",
                        "threshold-literal",
                        f"threshold literal {what}: read it from "
                        "config/anchor.default.json by name (AGENTS.md Section 7). "
                        f"If it is not a tunable value, say why in a comment containing "
                        f"'{ALLOW_MARKER}'",
                        ch.path,
                        n,
                    )
                )
    return findings


def check_core_imports(git: Git, head: str, changes: Sequence[Change]) -> list[Finding]:
    own = set(SWIFT_TARGET.findall(git.show(head, "core/Package.swift") or ""))
    own = {t.replace("-", "_") for t in own}
    findings = []
    for ch in changes:
        p = ch.path
        if ch.status == "D" or not p.startswith("core/") or not p.endswith(".swift"):
            continue
        allowed = {"Foundation"} | own
        if p == "core/Package.swift":
            allowed.add("PackageDescription")
        if p.startswith("core/Tests/"):
            allowed |= TEST_MODULES
        code = blank_comments_and_strings(git.show(head, p) or "", "swift")
        for m in SWIFT_IMPORT.finditer(code):
            module = m.group("module")
            if module not in allowed:
                findings.append(
                    Finding(
                        "error",
                        "core-imports",
                        f"core/ imports Foundation only, not {module}: it must build on "
                        "Linux without Apple frameworks (AGENTS.md Section 7)",
                        p,
                        code.count("\n", 0, m.start()) + 1,
                    )
                )
    return findings


# --- The scope-approved label -----------------------------------------------------


def is_gate(path: str) -> bool:
    return path in GATE_FILES or path.startswith(GATE_DIRS)


def _when(value: str) -> datetime:
    return datetime.fromisoformat(value)  # 3.11 reads the trailing Z


def parse_events(text: str, key: str | None = None) -> list[dict]:
    """Objects from a GitHub REST listing, as ``gh api --paginate`` prints it.

    Accepts one JSON value or several (one per page), flattens arrays, and keeps
    only objects. With ``key``, an object that has that key contributes the items
    of its array instead (``check_suites`` in ``commits/<sha>/check-suites``).
    """
    decoder, pos, out = json.JSONDecoder(), 0, []
    text = text.strip()
    while pos < len(text):
        value, pos = decoder.raw_decode(text, pos)
        while pos < len(text) and text[pos].isspace():
            pos += 1
        stack = [value]
        while stack:
            v = stack.pop(0)
            if isinstance(v, list):
                stack[:0] = v
            elif isinstance(v, dict) and key is not None and key in v:
                stack[:0] = v[key] if isinstance(v[key], list) else []
            elif isinstance(v, dict):
                out.append(v)
    return out


def scope_approval(
    labels: set[str],
    events: Sequence[dict] | None,
    author: str | None,
    pushed_at: datetime | None,
    action: str | None = None,
) -> tuple[bool, Finding | None]:
    """Whether the scope-approved label counts, and a finding that says why.

    It counts only if its latest ``labeled`` event came from a user other than
    the pull request's author, and after the latest push to the head
    (``pushed_at``, from GitHub; None means unknown, and the label does not count).
    Every pull request goes out under the author's account, and agents act through
    it too, so "a person approved it" can only mean "another account did". A run
    for a push or a reopen (``action``) never counts it: CI removes the label then
    (check-pr.yml, scripts/void_approval.py).
    """
    if SCOPE_LABEL not in labels:
        return False, None

    def ignored(why: str) -> tuple[bool, Finding]:
        return False, Finding(
            "warning", "scope-label", f"the {SCOPE_LABEL} label is ignored: {why}"
        )

    if action in VOID_ACTIONS:
        return ignored(f"this run is for '{action}', which removes it")
    if events is None or not author:
        return ignored("no label events or author were given (CI passes them)")
    mine = [
        e
        for e in events
        if e.get("event") in ("labeled", "unlabeled")
        and (e.get("label") or {}).get("name") == SCOPE_LABEL
        and e.get("created_at")
    ]
    if not mine:
        return ignored("no event shows who added it")
    last = max(mine, key=lambda e: _when(e["created_at"]))
    if last["event"] != "labeled":
        return ignored("its latest event removed it")
    actor = last.get("actor") or {}
    who = str(actor.get("login") or "")
    if not who or actor.get("type", "User") != "User":
        return ignored(f"it was added by '{who or 'unknown'}', not by a person")
    if who.lower() == author.lower():
        return ignored(f"it was added by the pull request's author, {who}")
    added = _when(last["created_at"])
    if pushed_at is None:
        return ignored("GitHub reports no push time for the head (no check suite yet)")
    if added <= pushed_at:
        return ignored(
            f"{who} added it at {last['created_at']}, before the latest push "
            f"({pushed_at.isoformat()}); a push voids it"
        )
    return True, Finding("notice", "scope-label", f"scope approved by {who}")


def latest_push(
    check_suites: Sequence[dict] | None, events: Sequence[dict] | None
) -> datetime | None:
    """When the head was pushed, by GitHub's clock, or None if GitHub has no record.

    GitHub does not report the time of an ordinary push. The nearest record it
    keeps is the head commit's check suites, created when the commit reaches the
    repository; the earliest one is taken. A later force push (issue events)
    counts too. The commit's own dates are never used: the pusher sets them.
    """
    suites = [_when(c["created_at"]) for c in check_suites or () if c.get("created_at")]
    if not suites:
        return None
    forced = [
        _when(e["created_at"])
        for e in events or ()
        if e.get("event") == "head_ref_force_pushed" and e.get("created_at")
    ]
    return max([min(suites), *forced])


# --- Driver -----------------------------------------------------------------------


def check(
    git: Git,
    base: str,
    head: str,
    branch: str,
    *,
    draft: bool = False,
    labels: Iterable[str] = (),
    title: str | None = None,
    label_events: Sequence[dict] | None = None,
    author: str | None = None,
    check_suites: Sequence[dict] | None = None,
    action: str | None = None,
) -> list[Finding]:
    """Check ``head`` against ``base``. The lane rules come from the base only.

    ``title`` is the pull request title; on a task branch it must start with the
    branch's task ID (AGENTS.md Section 4). None skips that check (local runs).
    ``label_events`` (the pull request's issue events) and ``author`` (its
    author's login) decide whether the scope-approved label counts, with
    ``check_suites`` (the head's, for the push time) and ``action`` (the event).
    """
    labels = set(labels)
    merge_base = git.merge_base(base, head)
    findings: list[Finding] = []
    approved, why = scope_approval(
        labels,
        label_events,
        author,
        latest_push(check_suites, label_events),
        action,
    )
    if why:
        findings.append(why)
    plan_text = git.show(base, "PLAN.md") or ""
    try:
        plan = parse_plan(plan_text)
    except PlanError as e:
        return [Finding("error", "branch", f"cannot read the lanes: {e}", "PLAN.md")]
    changes = git.changes(merge_base, head)
    kind, task_id = branch_kind(branch)
    if kind == "task" and task_id is not None:
        lane = task_id.split("-")[0]
        if task_id not in plan.tasks or lane not in plan.lanes:
            findings.append(
                Finding(
                    "error",
                    "branch",
                    f"{task_id} is not a task in PLAN.md Section 8; name the branch "
                    "task/<ID>-<short-name> after a real task ID (AGENTS.md Section 4)",
                )
            )
        else:
            findings += check_task_paths(
                git, plan, merge_base, head, changes, task_id, approved
            )
            findings += check_note(git, head, task_id, draft)
            if title is not None and not re.match(
                rf"{re.escape(task_id)}:(\s|$)", title.strip()
            ):
                findings.append(
                    Finding(
                        "error",
                        "branch",
                        f"the pull request title must start with '{task_id}: ', the "
                        f"task of branch {branch} (AGENTS.md Section 4); it is "
                        f"'{title.strip()}'",
                    )
                )
    elif kind == "plan":
        findings += check_plan_paths(git, merge_base, head, changes, approved)
    elif kind == "import":
        findings += check_import_paths(git, plan, merge_base, head, changes, approved)
    else:
        findings.append(
            Finding(
                "error",
                "branch",
                f"branch '{branch}' is not task/<ID>-<short-name>, plan/<name> or "
                "import/<name> (AGENTS.md Section 4)",
            )
        )
    findings += check_data(git, head, changes)
    findings += check_core_imports(git, head, changes)
    findings += check_literals(
        git, merge_base, head, changes, as_warnings=(kind == "import")
    )
    return findings


def report(findings: Sequence[Finding], github: bool = False) -> int:
    for f in findings:
        where = ":".join(str(x) for x in (f.path, f.line) if x)
        where = f"{where}: " if where else ""
        print(f"{f.level.upper():7} [{f.rule}] {where}{f.message}")
        if github:
            loc = "".join(
                f",{k}={v}" for k, v in (("file", f.path), ("line", f.line)) if v
            )
            print(f"::{f.level} title=check_pr {f.rule}{loc}::{f.message}")
    errors = sum(f.level == "error" for f in findings)
    warnings = sum(f.level == "warning" for f in findings)
    print(f"check_pr: {errors} error(s), {warnings} warning(s)")
    return 1 if errors else 0


def parse_labels(value: str) -> list[str]:
    value = value.strip()
    if value.startswith("["):
        return [str(x) for x in json.loads(value)]
    return [s.strip() for s in value.split(",") if s.strip()]


def main(argv: Sequence[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--repo", default=".", help="repository folder (default: .)")
    ap.add_argument("--base", default="origin/main", help="base revision")
    ap.add_argument("--head", default="HEAD", help="head revision")
    ap.add_argument("--branch", help="head branch name (default: the current branch)")
    ap.add_argument("--draft", action="store_true", help="the pull request is a draft")
    ap.add_argument("--labels", default="", help="labels, comma-separated or JSON")
    ap.add_argument("--title", help="pull request title (CI passes it)")
    ap.add_argument("--author", help="pull request author's login (CI passes it)")
    ap.add_argument(
        "--label-events",
        help="file with the pull request's issue events as JSON (CI fetches it)",
    )
    ap.add_argument(
        "--check-suites",
        help="file with the head commit's check suites as JSON (CI fetches it)",
    )
    ap.add_argument("--action", help="the pull request event's action (CI passes it)")
    args = ap.parse_args(argv)
    events = suites = None
    if args.label_events:
        with open(args.label_events, encoding="utf-8") as f:
            events = parse_events(f.read())
    if args.check_suites:
        with open(args.check_suites, encoding="utf-8") as f:
            suites = parse_events(f.read(), key="check_suites")
    git = Git(args.repo)
    branch = args.branch or git.current_branch()
    findings = check(
        git,
        args.base,
        args.head,
        branch,
        draft=args.draft,
        labels=parse_labels(args.labels),
        title=args.title,
        label_events=events,
        author=args.author,
        check_suites=suites,
        action=args.action,
    )
    return report(findings, github=os.environ.get("GITHUB_ACTIONS") == "true")


if __name__ == "__main__":
    sys.exit(main())
