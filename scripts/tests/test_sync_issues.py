"""Tests for scripts/sync_issues.py (BOOT-04). No network: GitHub is faked."""

from __future__ import annotations

import importlib.util
import json
import re
import sys
from collections.abc import Sequence
from pathlib import Path
from urllib.parse import unquote

import pytest

SCRIPTS = Path(__file__).resolve().parents[1]
REPO_ROOT = SCRIPTS.parent
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "sync_issues"

_spec = importlib.util.spec_from_file_location(
    "sync_issues", SCRIPTS / "sync_issues.py"
)
assert _spec is not None and _spec.loader is not None
sync = importlib.util.module_from_spec(_spec)
sys.modules["sync_issues"] = sync
_spec.loader.exec_module(sync)


# --------------------------------------------------------------------------
# Helpers


def small_plan():
    return sync.parse_plan((FIXTURES / "plan_small.md").read_text(encoding="utf-8"))


def real_plan():
    return sync.parse_plan((REPO_ROOT / "PLAN.md").read_text(encoding="utf-8"))


def mixed_raw() -> dict:
    return json.loads((FIXTURES / "github_mixed.json").read_text(encoding="utf-8"))


def mixed_state():
    raw = mixed_raw()
    return sync.RepoState.from_api(raw["issues"], raw["pulls"], raw["labels"])


CLOSED_AT = "2026-12-02T00:00:00Z"  # After MERGED_AT, as when a PR closes it.
MERGED_AT = "2026-12-01T00:00:00Z"


def issue(number, title, state="open", labels=(), body=""):
    return {
        "number": number,
        "title": title,
        "body": body,
        "state": state,
        "labels": [{"name": name} for name in labels],
        "closed_at": CLOSED_AT if state == "closed" else None,
    }


def task_issue(plan, number, task_id, state="open", labels=()):
    """An issue as the script writes it: its title and its marked block."""
    task = plan.tasks[task_id]
    return issue(
        number,
        sync.issue_title(task),
        state,
        labels,
        body=sync.issue_block(task, plan),
    )


def pull(number, title, head, merged=True, merged_at=MERGED_AT):
    return {
        "number": number,
        "title": title,
        "head": {"ref": head},
        "merged_at": merged_at if merged else None,
    }


def label_items(labels):
    """Repository labels as the API gives them, from names or (name, description)."""
    items = []
    for label in labels:
        name, description = (label, "") if isinstance(label, str) else label
        items.append({"name": name, "description": description})
    return items


def state_of(issues=(), pulls=(), labels=()):
    return sync.RepoState.from_api(list(issues), list(pulls), label_items(labels))


def snapshot(fake):
    """What a run leaves on GitHub, independent of issue numbers."""
    issues = sorted(
        (i["title"], i["body"], i["state"], sorted(x["name"] for x in i["labels"]))
        for i in fake.issues.values()
    )
    return issues, sorted(label["name"] for label in fake.labels)


class FakeGh:
    """Answers the `gh api` calls the script makes, from an in-memory repository."""

    def __init__(self, issues=(), pulls=(), labels=(), fail_at=None):
        self.issues: dict[int, dict] = {item["number"]: dict(item) for item in issues}
        self.pulls = list(pulls)
        self.labels = label_items(labels)
        self.calls: list[list[str]] = []
        self.fail_at = fail_at  # The write (1-based) that fails, as GitHub might.
        self.next_number = (
            max([0, *self.issues, *(p["number"] for p in self.pulls)]) + 1
        )

    @property
    def writes(self) -> list[list[str]]:
        return [call for call in self.calls if "-X" in call]

    def __call__(self, args: Sequence[str], stdin: str | None) -> str:
        args = list(args)
        self.calls.append(args)
        if args[:2] == ["repo", "view"]:
            return "o/r\n"
        assert args[0] == "api"
        if "--paginate" in args:
            path = args[-1].split("?")[0].removeprefix("repos/o/r/")
            items = {
                "issues": list(self.issues.values()),
                "pulls": self.pulls,
                "labels": self.labels,
            }
            return json.dumps([items[path]])
        if self.fail_at is not None and len(self.writes) == self.fail_at:
            raise sync.GhError("gh api: HTTP 502: Server Error")
        method = args[args.index("-X") + 1]
        path = args[args.index("-X") + 2].removeprefix("repos/o/r/")
        payload = json.loads(stdin) if stdin else {}
        if method == "POST" and path == "labels":
            self.labels.append(
                {"name": payload["name"], "description": payload["description"]}
            )
            return "{}"
        if method == "POST" and path == "issues":
            number = self.next_number
            self.next_number += 1
            self.issues[number] = issue(
                number, payload["title"], body=payload["body"], labels=payload["labels"]
            )
            return json.dumps({"number": number})
        match = re.fullmatch(r"issues/(\d+)(/labels(?:/(.+))?)?", path)
        assert match, path
        target = self.issues[int(match.group(1))]
        names = [label["name"] for label in target["labels"]]
        if method == "PATCH":
            target.update(payload)
        elif method == "POST":
            target["labels"] = [
                {"name": n}
                for n in names + [n for n in payload["labels"] if n not in names]
            ]
        elif method == "DELETE":
            gone = unquote(match.group(3))
            target["labels"] = [{"name": n} for n in names if n != gone]
        return "{}"


# --------------------------------------------------------------------------
# Parsing PLAN.md itself


def test_real_plan_has_102_tasks_in_15_lanes():
    plan = real_plan()
    assert len(plan.tasks) == 102
    assert list(plan.lanes) == [
        "BOOT", "HW", "CORE", "ML", "REF", "SRV", "GR", "VLM",
        "AS", "DATA", "EV", "IOS", "INT", "ST", "DOC",
    ]  # fmt: skip


def test_real_plan_ids_match_every_table():
    text = (REPO_ROOT / "PLAN.md").read_text(encoding="utf-8")
    plan = real_plan()
    section8 = sync._section(text, 8)
    row_ids = re.findall(r"^\| `([A-Z]+-\d{2})` \|", section8, re.MULTILINE)
    assert list(plan.tasks) == row_ids  # Same IDs, same order, no duplicates.
    assert set(plan.waves) == set(plan.tasks)  # Section 9 lists each task once.
    assert {task.id.split("-")[0] for task in plan.tasks.values()} == set(plan.lanes)


def test_real_plan_hours_match_the_lane_table():
    text = (REPO_ROOT / "PLAN.md").read_text(encoding="utf-8")
    plan = real_plan()
    lane_hours = {
        row[0]: int(row[4])
        for header, rows in sync._tables(sync._section(text, 3))
        if header[0] == "Lane"
        for _, row in rows
        if row[0]
    }
    for lane in plan.lanes:
        total = sum(float(t.hours) for t in plan.tasks.values() if t.lane == lane)
        assert total == lane_hours[lane], lane
    assert sum(float(t.hours) for t in plan.tasks.values()) == 673


def test_real_plan_gates_are_the_agents_md_gate_tasks():
    plan = real_plan()
    agents = (REPO_ROOT / "AGENTS.md").read_text(encoding="utf-8")
    line = next(line for line in agents.splitlines() if "if it is a gate task" in line)
    assert set(plan.gates) == set(re.findall(r"`([A-Z]+-\d{2})`", line))
    assert plan.gates["REF-05"] == "GA"
    assert plan.gates["INT-02"] == "GF"
    assert plan.gates["ST-02"] == "G4"


def test_real_plan_row_fields():
    plan = real_plan()
    boot04 = plan.tasks["BOOT-04"]
    assert boot04.lane == "BOOT"
    assert boot04.who == "Agent"
    assert boot04.needs == ()
    assert boot04.after == ("BOOT-01",)
    assert boot04.hours == "1"
    assert boot04.done_when.startswith("Every task ID has an issue")
    assert plan.waves["BOOT-04"] == 2
    assert plan.tasks["ML-07"].needs == ("GPU", "LAPTOPS")
    assert plan.tasks["HW-03"].after == ("AS-01", "HW-07")
    assert set(plan.needs_tags) == {
        "MAC",
        "PHONE",
        "LAPTOPS",
        "KIT",
        "MAT",
        "GPU",
        "DATA",
        "KEYS",
        "PEOPLE",
    }


def test_real_plan_titles_fit_github():
    plan = real_plan()
    titles = [sync.issue_title(task) for task in plan.tasks.values()]
    assert all(len(title) <= sync.TITLE_MAX for title in titles)
    assert len(set(titles)) == len(titles)
    long = plan.tasks["BOOT-01"]
    assert sync.issue_title(long).endswith("…")
    assert (
        sync.issue_title(plan.tasks["BOOT-04"])
        == f"BOOT-04: {plan.tasks['BOOT-04'].task}"
    )


def test_real_plan_label_descriptions_fit_github():
    for name, (color, description) in sync.label_definitions(real_plan()).items():
        assert len(description) <= sync.LABEL_DESCRIPTION_MAX, name
        assert re.fullmatch(r"[0-9a-f]{6}", color), name


# --------------------------------------------------------------------------
# Parsing errors


@pytest.mark.parametrize(
    ("old", "new", "message"),
    [
        (
            "| GPU | AA-01 | 3 |",
            "| GPU | AA-09 | 3 |",
            "AA-02: After task AA-09 does not exist",
        ),
        ("| 5 | `BB-02` |", "| 5 | - |", "BB-02: in no wave"),
        (
            "| Agent | GPU | AA-01 |",
            "| Agent | GPX | AA-01 |",
            "unknown Needs tag 'GPX'",
        ),
        ("| Pair | - | - |", "| Robot | - | - |", "unknown Who 'Robot'"),
        (
            "| 1 | `AA-01` |",
            "| 3 | `AA-01` |",
            "AA-02 (wave 2) is after AA-01 (wave 3)",
        ),
        (
            "| Right after the gate | Agent | - | AA-03 | 1 |",
            "| x | Agent | - | AA-03 | one |",
            "not a number",
        ),
        ("`BB-01` | Right", "`AA-04` | Right", "AA-04: sits under lane BB"),
    ],
)
def test_parse_errors_are_reported(old, new, message):
    text = (FIXTURES / "plan_small.md").read_text(encoding="utf-8")
    assert old in text
    with pytest.raises(sync.PlanError, match=re.escape(message)):
        sync.parse_plan(text.replace(old, new, 1))


# --------------------------------------------------------------------------
# Readiness


def test_ready_needs_every_after_task_closed_or_merged():
    plan = small_plan()
    empty = sync.plan_sync(plan, state_of())
    assert empty.ready == ["AA-01"]

    closed = sync.plan_sync(
        plan, state_of(issues=[task_issue(plan, 1, "AA-01", "closed")])
    )
    assert closed.ready == ["AA-02"]

    merged = sync.plan_sync(
        plan, state_of(pulls=[pull(9, "AA-01: start", "task/AA-01-start")])
    )
    assert merged.ready == [
        "AA-02"
    ]  # AA-01 itself is merged, so it is no longer ready.

    unmerged = sync.plan_sync(
        plan, state_of(pulls=[pull(9, "AA-01: start", "task/AA-01-x", merged=False)])
    )
    assert unmerged.ready == ["AA-01"]


def test_pull_request_matched_by_branch_when_title_has_no_id():
    plan = small_plan()
    result = sync.plan_sync(
        plan, state_of(pulls=[pull(9, "start the lane", "task/AA-01-start")])
    )
    assert result.ready == ["AA-02"]


def test_gate_must_carry_gate_passed():
    plan = small_plan()
    done = [
        task_issue(plan, 1, "AA-01", "closed"),
        task_issue(plan, 2, "AA-02", "closed"),
    ]
    gate_open = state_of([*done, task_issue(plan, 3, "AA-03", "closed")])
    assert "BB-01" not in sync.plan_sync(plan, gate_open).ready

    gate_passed = state_of(
        [*done, task_issue(plan, 3, "AA-03", "closed", labels=["gate-passed"])]
    )
    assert "BB-01" in sync.plan_sync(plan, gate_passed).ready

    merged_only = state_of(done, pulls=[pull(9, "AA-03: gate", "task/AA-03-gate")])
    assert "BB-01" not in sync.plan_sync(plan, merged_only).ready


@pytest.mark.parametrize(("scope", "ready"), [("ancestors", False), ("after", True)])
def test_gate_scope_readings(scope, ready):
    # BB-02 sits two steps after gate AA-03. Its own After tasks are done, but the
    # gate has not passed. PLAN.md Section 7 ("any gate before it") holds it back;
    # the literal AGENTS.md Section 3 reading (gates among the After tasks) does not.
    plan = small_plan()
    state = state_of(
        [
            task_issue(plan, 1, "AA-01", "closed"),
            task_issue(plan, 2, "AA-02", "closed"),
            task_issue(plan, 3, "AA-03", "closed"),
            task_issue(plan, 4, "BB-01", "closed"),
        ]
    )
    assert ("BB-02" in sync.plan_sync(plan, state, scope).ready) is ready
    assert sync.gate_tasks_before("BB-02", plan, "ancestors") == ["AA-03"]
    assert sync.gate_tasks_before("BB-02", plan, "after") == []
    assert sync.gate_tasks_before("BB-01", plan, "after") == ["AA-03"]


def test_real_plan_gate_ancestors():
    plan = real_plan()
    assert sync.gate_tasks_before("INT-01", plan, "ancestors") == [
        "REF-05",
        "IOS-05",
        "IOS-11",
        "IOS-13",
    ]
    assert sync.gate_tasks_before("INT-01", plan, "after") == []
    assert sync.gate_tasks_before("BOOT-04", plan, "ancestors") == []


# --------------------------------------------------------------------------
# Diffing against the mixed fixture


def test_mixed_fixture_diff():
    plan = small_plan()
    result = sync.plan_sync(plan, mixed_state())
    by_kind: dict[str, list] = {}
    for action in result.actions:
        by_kind.setdefault(action.kind, []).append(action)

    # Labels: LANE:AA exists under another case, in-progress exists already.
    created = [a.title for a in by_kind["create-label"]]
    assert "lane:AA" not in created and "in-progress" not in created
    assert created == [
        "lane:BB", "wave:1", "wave:2", "wave:3", "wave:4", "wave:5",
        "who:Agent", "who:Pair", "who:Human", "GPU", "PHONE",
        "ready", "blocked", "needs-human-check", "gate-passed",
    ]  # fmt: skip

    # AA-01 (#1, closed, same task): new title and block, the hand-written text
    # kept, wave and who added, ready removed, the human's "bug" label kept.
    edit = next(a for a in by_kind["edit-issue"] if a.task_id == "AA-01")
    assert edit.number == 1 and edit.title == "AA-01: Start the lane"
    assert edit.body.startswith("<!-- sync_issues:begin AA-01 -->")
    assert edit.body.endswith("\n\nWritten by hand before the script existed.")
    add = next(a for a in by_kind["add-labels"] if a.task_id == "AA-01")
    assert add.labels == ("wave:1", "who:Pair")
    remove = next(a for a in by_kind["remove-labels"] if a.task_id == "AA-01")
    assert remove.labels == ("ready",)
    assert result.final_labels["AA-01"] == {"lane:AA", "wave:1", "who:Pair", "bug"}

    # R4: #3 is titled AA-02 but has no marker. It is not AA-02's issue: no
    # duplicate, and #2 is updated as usual.
    assert not [p for p in result.problems if "AA-02" in p]
    assert [a.kind for a in result.actions if a.task_id == "AA-02"] == [
        "edit-issue",
        "add-labels",
        "remove-labels",
    ]
    assert all(a.number == 2 for a in result.actions if a.task_id == "AA-02")

    # R1: ZZ-01 left the plan. Its open issue loses ready and fails the run;
    # it is not closed or edited.
    assert [(a.kind, a.labels) for a in result.actions if a.number == 4] == [
        ("remove-labels", ("ready",))
    ]
    assert any("#4" in p and "ZZ-01" in p for p in result.problems)

    # BB-02 has two marked issues: reported, and neither is touched.
    assert any("BB-02 has 2 issues (#11, #12)" in p for p in result.problems)
    assert not [a for a in result.actions if a.task_id == "BB-02"]

    # #5 is a pull request; #6 is no task; #3 is not a task issue.
    assert not [a for a in result.actions if a.number in (3, 5, 6)]

    # AA-03 is merged (PR #5) and has no issue: created, not ready, flagged for closing.
    assert [a.task_id for a in by_kind["create-issue"]] == ["AA-03", "BB-01"]
    assert ("AA-03", 5) in result.merged_open
    # BB-01 follows gate AA-03, which has no issue yet, so no gate-passed: not ready.
    assert result.ready == ["AA-02"]


def test_edit_keeps_text_outside_the_block():
    plan = small_plan()
    raw = mixed_raw()
    raw["issues"] = [i for i in raw["issues"] if i["number"] in (1, 2)]
    state = sync.RepoState.from_api(raw["issues"], raw["pulls"], raw["labels"])
    result = sync.plan_sync(plan, state)
    mine = [a for a in result.actions if a.task_id == "AA-02"]
    edit = next(a for a in mine if a.kind == "edit-issue")
    assert edit.title is None  # The title already matches.
    assert edit.body.startswith(
        "Notes above the block.\r\n\r\n<!-- sync_issues:begin AA-02 -->"
    )
    assert edit.body.endswith("<!-- sync_issues:end -->\r\n\r\nNotes below the block.")
    assert "stale block" not in edit.body
    add = next(a for a in mine if a.kind == "add-labels")
    assert add.labels == (
        "wave:2",
        "GPU",
        "who:Agent",
        "ready",
    )  # AA-01 (#1) is closed.
    remove = next(a for a in mine if a.kind == "remove-labels")
    assert remove.labels == ("PHONE", "wave:9")  # in-progress is a process label: kept.


def test_block_with_windows_line_endings_is_current():
    plan = small_plan()
    task = plan.tasks["AA-01"]
    body = (
        "Above\r\n\r\n"
        + sync.issue_block(task, plan).replace("\n", "\r\n")
        + "\r\nBelow"
    )
    assert sync.merged_body(body, sync.issue_block(task, plan)) is None


def test_issue_matched_by_marker_after_a_title_change():
    plan = small_plan()
    block = sync.issue_block(plan.tasks["AA-01"], plan)
    renamed = issue(
        1,
        "Renamed by a person",
        labels=["lane:AA", "wave:1", "who:Pair", "ready"],
        body=block,
    )
    result = sync.plan_sync(plan, state_of([renamed]))
    assert not [
        a for a in result.actions if a.kind == "create-issue" and a.task_id == "AA-01"
    ]
    edit = next(a for a in result.actions if a.kind == "edit-issue")
    assert (
        edit.number == 1 and edit.title == "AA-01: Start the lane" and edit.body is None
    )


def test_long_title_is_cut_at_a_word():
    plan = small_plan()
    task = plan.tasks["AA-01"]
    long = sync.Task(**{**task.__dict__, "task": "word " * 80})
    title = sync.issue_title(long)
    assert len(title) <= sync.TITLE_MAX
    assert title.endswith("word…")

    # A cut inside a code span drops the open span rather than leave a lone backtick.
    spanned = sync.Task(
        **{**task.__dict__, "task": "word " * 47 + "`one two three four`"}
    )
    assert len(f"AA-01: {spanned.task}") > sync.TITLE_MAX
    assert (
        "`one two" in f"AA-01: {spanned.task}"[: sync.TITLE_MAX - 1]
    )  # The cut is in the span.
    title = sync.issue_title(spanned)
    assert title.count("`") == 0
    assert title.endswith("word…")


# --------------------------------------------------------------------------
# Applying through the fake gh, and running again


def test_apply_then_rerun_changes_nothing_on_the_real_plan():
    plan = real_plan()
    # The repository as it stood when BOOT-04 was written: BOOT-01 and HW-04
    # merged, no issues, GitHub's default labels.
    fake = FakeGh(
        pulls=[
            pull(3, "BOOT-01: repository skeleton", "task/BOOT-01-skeleton"),
            pull(
                4, "HW-04: iOS app shell and unsigned CI build", "task/HW-04-ios-shell"
            ),
            pull(5, "REF: import pyref v0 from Deliverable III", "import/pyref-v0"),
        ],
        labels=["bug", "documentation", "question"],
    )
    github = sync.GitHub("o/r", run=fake)
    first = sync.plan_sync(plan, github.read_state())
    assert sum(a.kind == "create-issue" for a in first.actions) == 102
    assert first.ready == [
        "BOOT-02", "BOOT-03", "BOOT-04",
        "HW-01", "HW-05", "HW-06", "HW-07", "HW-08",
        "AS-01",
    ]  # fmt: skip
    assert first.merged_open == [("BOOT-01", 3), ("HW-04", 4)]
    for action in first.actions:
        github.apply(action)

    assert len(fake.issues) == 102
    titles = sorted(i["title"].split(":")[0] for i in fake.issues.values())
    assert titles == sorted(plan.tasks)
    second = sync.plan_sync(plan, github.read_state())
    assert second.actions == []
    assert second.problems == []
    assert second.ready == first.ready
    assert second.final_labels == first.final_labels


def test_dry_run_reads_but_never_writes(capsys):
    fake = FakeGh()
    code = sync.main(
        ["--plan", str(FIXTURES / "plan_small.md"), "--repo", "o/r"], run=fake
    )
    assert code == 0
    assert fake.writes == []
    out = capsys.readouterr().out
    assert "Dry run: nothing was written" in out
    assert "Ready (1): AA-01" in out


def test_apply_writes_and_check_then_passes(capsys):
    fake = FakeGh()
    args = ["--plan", str(FIXTURES / "plan_small.md"), "--repo", "o/r", "--delay", "0"]
    assert sync.main([*args, "--check"], run=fake) == 1  # Changes pending.
    assert sync.main([*args, "--apply"], run=fake) == 0
    assert len(fake.issues) == 5
    writes = len(fake.writes)
    assert sync.main([*args, "--check"], run=fake) == 0
    assert sync.main([*args, "--apply"], run=fake) == 0
    assert len(fake.writes) == writes  # The second apply wrote nothing.
    assert "No changes: GitHub matches PLAN.md." in capsys.readouterr().out


def test_gh_commands():
    fake = FakeGh(issues=[task_issue(small_plan(), 7, "AA-01", labels=["lane:AA"])])
    github = sync.GitHub("o/r", run=fake)
    github.apply(
        sync.Action("remove-labels", task_id="AA-01", number=7, labels=("lane:AA",))
    )
    github.apply(
        sync.Action("add-labels", task_id="AA-01", number=7, labels=("wave:1",))
    )
    github.apply(sync.Action("edit-issue", task_id="AA-01", number=7, title="AA-01: y"))
    assert fake.writes == [
        ["api", "-X", "DELETE", "repos/o/r/issues/7/labels/lane%3AAA"],
        ["api", "-X", "POST", "repos/o/r/issues/7/labels", "--input", "-"],
        ["api", "-X", "PATCH", "repos/o/r/issues/7", "--input", "-"],
    ]
    assert fake.issues[7]["title"] == "AA-01: y"
    assert [label["name"] for label in fake.issues[7]["labels"]] == ["wave:1"]


def test_duplicates_make_the_run_fail(capsys):
    raw = mixed_raw()
    fake = FakeGh(
        issues=raw["issues"],
        pulls=raw["pulls"],
        labels=[label["name"] for label in raw["labels"]],
    )
    code = sync.main(
        ["--plan", str(FIXTURES / "plan_small.md"), "--repo", "o/r"], run=fake
    )
    assert code == 1
    assert "BB-02 has 2 issues" in capsys.readouterr().out


# --------------------------------------------------------------------------
# Review round 1


def test_open_orphan_loses_ready_and_fails_check():
    # R1: a task that left PLAN.md must not keep inviting work.
    plan_path = str(FIXTURES / "plan_small.md")
    orphan = issue(
        9,
        "ZZ-01: gone",
        labels=["lane:ZZ", "ready", "bug"],
        body="<!-- sync_issues:begin ZZ-01 -->\nold\n<!-- sync_issues:end -->",
    )
    fake = FakeGh(issues=[orphan])
    args = ["--plan", plan_path, "--repo", "o/r", "--delay", "0"]
    assert sync.main([*args, "--apply"], run=fake) == 1
    after = fake.issues[9]
    assert [label["name"] for label in after["labels"]] == ["lane:ZZ", "bug"]
    assert after["state"] == "open" and after["title"] == "ZZ-01: gone"
    assert after["body"] == orphan["body"]
    assert sync.main([*args, "--check"], run=fake) == 1  # Until a human closes it.
    fake.issues[9]["state"] = "closed"
    assert sync.main([*args, "--check"], run=fake) == 0


def test_closed_orphan_loses_ready_without_a_problem():
    plan = small_plan()
    body = "<!-- sync_issues:begin ZZ-01 -->\nold\n<!-- sync_issues:end -->"
    closed = issue(9, "ZZ-01: gone", "closed", labels=["ready"], body=body)
    result = sync.plan_sync(plan, state_of([closed]))
    assert [(a.kind, a.labels) for a in result.actions if a.number == 9] == [
        ("remove-labels", ("ready",))
    ]
    assert result.problems == []


def test_reused_id_on_a_closed_issue_is_reported_not_rewritten():
    # R2: the closed issue records another task under the same ID.
    plan = small_plan()
    old = sync.Task(**{**plan.tasks["AA-01"].__dict__, "task": "An older task"})
    closed = issue(
        1, "AA-01: An older task", "closed", body=sync.issue_block(old, plan)
    )
    old_pull = pull(9, "AA-01: the older task", "task/AA-01-older")
    result = sync.plan_sync(plan, state_of([closed], pulls=[old_pull]))
    assert not [a for a in result.actions if a.task_id == "AA-01"]
    assert any("#1" in p and "AA-01" in p for p in result.problems)
    # The new AA-01 is not done, so AA-02 is not ready.
    assert "AA-02" not in result.ready


def test_changed_task_text_on_an_open_issue_is_a_plain_update():
    plan = small_plan()
    old = sync.Task(**{**plan.tasks["AA-01"].__dict__, "task": "Old wording"})
    open_issue = issue(1, "AA-01: Old wording", body=sync.issue_block(old, plan))
    result = sync.plan_sync(plan, state_of([open_issue]))
    edit = next(a for a in result.actions if a.kind == "edit-issue")
    assert edit.title == "AA-01: Start the lane" and "Start the lane" in edit.body
    assert result.problems == []


def _small_plan_with_a_gate_cycle():
    text = (FIXTURES / "plan_small.md").read_text(encoding="utf-8")
    old = "| BB-01, AA-01 | 1 | Works | - |"
    assert old in text
    return text.replace(old, "| BB-01, AA-01 | 1 | Gate GX | - |")


@pytest.mark.parametrize(("scope", "warned"), [("ancestors", True), ("after", False)])
def test_gate_cycle_is_warned(scope, warned):
    # R3: BB-02's Done-when is gate GX, but BB-02 waits for GX's gate task AA-03.
    # Under "after", BB-02 does not wait for AA-03's gate-passed, so no cycle.
    plan = sync.parse_plan(_small_plan_with_a_gate_cycle())
    result = sync.plan_sync(plan, state_of(), scope)
    cycle = [w for w in result.warnings if "GX" in w]
    assert bool(cycle) is warned
    if warned:
        assert "AA-03" in cycle[0] and "BB-02" in cycle[0]
    assert not [w for w in sync.plan_sync(small_plan(), state_of(), scope).warnings]


@pytest.mark.parametrize("scope", sync.GATE_SCOPES)
def test_real_plan_has_no_gate_cycle(scope):
    # PLAN.md Section 7: G4 was split into GF on INT-02 and G4 on ST-02 on
    # 2026-12-10, so no gate waits for a task that waits for it.
    result = sync.plan_sync(real_plan(), state_of(), scope)
    assert [w for w in result.warnings if "gate" in w.casefold()] == []


def test_dry_run_prints_the_gate_cycle(tmp_path, capsys):
    plan_file = tmp_path / "PLAN.md"
    plan_file.write_text(_small_plan_with_a_gate_cycle(), encoding="utf-8")
    code = sync.main(["--plan", str(plan_file), "--repo", "o/r"], run=FakeGh())
    assert code == 0  # A warning, not a problem.
    out = capsys.readouterr().out
    assert "Warnings:" in out and "GX" in out


def test_title_only_issue_is_not_a_task_issue():
    # R4: a bug report titled with a task ID is neither a duplicate nor adopted.
    plan = small_plan()
    real = task_issue(plan, 1, "AA-01", labels=["lane:AA", "wave:1", "who:Pair"])
    bug = issue(2, "AA-01: crash on empty input", labels=["bug"])
    result = sync.plan_sync(plan, state_of([real, bug]))
    assert result.problems == []
    assert not [a for a in result.actions if a.number == 2]
    assert not [
        a for a in result.actions if a.kind == "create-issue" and a.task_id == "AA-01"
    ]


def test_title_only_issue_without_a_task_issue_gets_a_warning():
    plan = small_plan()
    by_hand = issue(2, "AA-01: made by hand", body="Notes")
    result = sync.plan_sync(plan, state_of([by_hand]))
    assert not [a for a in result.actions if a.number == 2]
    assert (
        next(a.task_id for a in result.actions if a.kind == "create-issue") == "AA-01"
    )
    assert any("#2" in w and "AA-01" in w for w in result.warnings)


def test_retired_needs_label_comes_off():
    # R5: PHONE is no longer a Needs tag in the plan; the script made the label.
    text = (FIXTURES / "plan_small.md").read_text(encoding="utf-8")
    text = text.replace("| PHONE | The iPhone in hand |\n", "")
    text = text.replace("| Pair | GPU PHONE | AA-02 |", "| Pair | GPU | AA-02 |")
    plan = sync.parse_plan(text)
    assert "PHONE" not in plan.needs_tags
    labels = ["lane:AA", "wave:3", "GPU", "PHONE", "who:Pair", "URGENT"]
    state = state_of(
        [task_issue(plan, 3, "AA-03", labels=labels)],
        labels=[
            ("PHONE", "Needs PHONE: The iPhone in hand"),
            ("URGENT", "Look at this first"),
        ],
    )
    result = sync.plan_sync(plan, state)
    removed = [a.labels for a in result.actions if a.kind == "remove-labels"]
    assert removed == [("PHONE",)]  # URGENT is not the script's: it stays.


@pytest.mark.parametrize("fail_at", [10, 19])
def test_apply_stops_on_a_failed_write_and_a_rerun_finishes(capsys, fail_at):
    # R6: write 10 creates a label, write 19 the second issue.
    args = ["--plan", str(FIXTURES / "plan_small.md"), "--repo", "o/r", "--delay", "0"]
    clean = FakeGh()
    assert sync.main([*args, "--apply"], run=clean) == 0

    broken = FakeGh(fail_at=fail_at)
    assert sync.main([*args, "--apply"], run=broken) == 1
    err = capsys.readouterr().err
    assert "HTTP 502" in err
    assert "Running the script again picks up where it stopped." in err
    assert len(broken.writes) == fail_at  # Nothing was tried after the failure.
    assert snapshot(broken) != snapshot(clean)

    broken.fail_at = None
    assert sync.main([*args, "--apply"], run=broken) == 0
    assert snapshot(broken) == snapshot(clean)
    assert sync.main([*args, "--check"], run=broken) == 0


# --------------------------------------------------------------------------
# Review round 2


def _old_block(plan, task_id, text):
    """The block the script wrote when PLAN.md gave `task_id` another task."""
    old = sync.Task(**{**plan.tasks[task_id].__dict__, "task": text})
    return sync.issue_block(old, plan)


def _labels(fake, number):
    return [label["name"] for label in fake.issues[number]["labels"]]


def _number_of(fake, title):
    return next(n for n, i in fake.issues.items() if i["title"] == title)


def test_old_merged_pull_does_not_count_once_the_old_issue_is_retired(capsys):
    # R7: the old AA-01 closed as #1, with PR #2. PLAN.md now gives AA-01 another
    # task. After a person retires #1, PR #2 must not make the new AA-01 done.
    args = ["--plan", str(FIXTURES / "plan_small.md"), "--repo", "o/r", "--delay", "0"]
    plan = small_plan()
    old = issue(
        1,
        "AA-01: An older task",
        "closed",
        body=_old_block(plan, "AA-01", "An older task"),
    )
    old_pull = pull(2, "AA-01: An older task", "task/AA-01-older")
    fake = FakeGh(issues=[old], pulls=[old_pull])

    assert sync.main([*args, "--apply"], run=fake) == 1  # R2: reported, not rewritten.
    out = capsys.readouterr().out
    assert "sync_issues:retired" in out and "--reworded AA-01" in out
    aa02 = _number_of(fake, "AA-02: Second step, on the GPU")
    assert "ready" not in _labels(fake, aa02)

    fake.issues[1]["body"] = old["body"].replace(
        "sync_issues:begin", "sync_issues:retired"
    )
    assert sync.main([*args, "--apply"], run=fake) == 0
    out = capsys.readouterr().out
    new = _number_of(fake, "AA-01: Start the lane")
    assert new not in (1, 2)
    assert "ready" not in _labels(fake, aa02)  # The new AA-01 is not done.
    assert "AA-01 #2" not in out and "PR #2" not in out
    assert "#1 is titled" not in out  # A retired issue is not a stray one.
    assert fake.issues[1]["body"] == old["body"].replace(
        "sync_issues:begin", "sync_issues:retired"
    )
    assert fake.issues[1]["state"] == "closed"
    assert sync.main([*args, "--check"], run=fake) == 0

    # A pull request for the new task, opened after its issue, does count.
    fake.pulls.append(pull(fake.next_number, "AA-01: Start the lane", "task/AA-01"))
    fake.next_number += 1
    assert sync.main([*args, "--apply"], run=fake) == 0
    assert "ready" in _labels(fake, aa02)


def test_old_merged_pull_does_not_count_before_the_new_issue_exists():
    # R7: the run right after the retirement, before the new issue is made.
    plan = small_plan()
    body = _old_block(plan, "AA-01", "An older task")
    retired = issue(
        1,
        "AA-01: An older task",
        "closed",
        body=body.replace("sync_issues:begin", "sync_issues:retired"),
    )
    state = state_of([retired], pulls=[pull(2, "AA-01: An older task", "x")])
    assert sync.merged_tasks(state) == {}
    result = sync.plan_sync(plan, state)
    assert "AA-02" not in result.ready
    assert result.merged_open == []
    assert not [w for w in result.warnings if "#1" in w]


def test_pull_merged_before_its_issue_existed_still_counts():
    # R7's rule must not undo the first run: BOOT-01 and HW-04 merged before
    # any issue existed, and nothing about them was retired.
    plan = small_plan()
    state = state_of(
        [task_issue(plan, 5, "AA-01")],
        pulls=[pull(2, "AA-01: Start the lane", "task/AA-01-start")],
    )
    result = sync.plan_sync(plan, state)
    assert "AA-02" in result.ready
    assert result.merged_open == [("AA-01", 2)]


def test_changed_text_on_an_open_issue_with_a_merged_pull_is_asked():
    # R7 by another door: rewriting the open issue as the new task would let the
    # old task's merged pull request make the new one done.
    plan = small_plan()
    open_issue = issue(
        1, "AA-01: An older task", body=_old_block(plan, "AA-01", "An older task")
    )
    state = state_of([open_issue], pulls=[pull(2, "AA-01: An older task", "x")])
    result = sync.plan_sync(plan, state)
    assert not [a for a in result.actions if a.task_id == "AA-01"]
    assert any("#1" in p and "AA-01" in p for p in result.problems)
    assert "AA-02" not in result.ready


def test_reworded_closed_task_is_settled_by_one_flagged_run():
    # R8: only the wording of AA-01 changed. One run with --reworded updates the
    # closed issue's block, leaves it closed, and AA-02 keeps ready.
    args = ["--plan", str(FIXTURES / "plan_small.md"), "--repo", "o/r", "--delay", "0"]
    plan = small_plan()
    closed = issue(
        1,
        "AA-01: Begin the lane",
        "closed",
        labels=["lane:AA", "wave:1", "who:Pair"],
        body=_old_block(plan, "AA-01", "Begin the lane"),
    )
    aa02 = task_issue(
        plan, 2, "AA-02", labels=["lane:AA", "wave:2", "who:Agent", "GPU", "ready"]
    )

    result = sync.plan_sync(
        plan, state_of([closed, aa02]), reworded=frozenset({"AA-01"})
    )
    assert result.problems == []
    assert "AA-02" in result.ready
    assert not [a for a in result.actions if a.number == 2]
    edit = next(a for a in result.actions if a.number == 1)
    assert edit.kind == "edit-issue" and edit.title == "AA-01: Start the lane"

    fake = FakeGh(issues=[closed, aa02])
    assert sync.main([*args, "--reworded", "AA-01", "--apply"], run=fake) == 0
    assert fake.issues[1]["state"] == "closed"
    assert fake.issues[1]["title"] == "AA-01: Start the lane"
    assert "ready" in _labels(fake, 2)
    assert sync.main([*args, "--check"], run=fake) == 0  # No flag needed again.


def test_reworded_with_nothing_to_settle_is_warned():
    plan = small_plan()
    state = state_of([task_issue(plan, 1, "AA-01", "closed")])
    result = sync.plan_sync(plan, state, reworded=frozenset({"AA-01", "ZZ-09"}))
    assert result.problems == []
    for task_id in ("AA-01", "ZZ-09"):
        assert any(task_id in w and "--reworded" in w for w in result.warnings)


# --------------------------------------------------------------------------
# Review round 3


def _retired(plan, number, task_id, text):
    body = _old_block(plan, task_id, text)
    retired = body.replace("sync_issues:begin", "sync_issues:retired")
    return issue(number, f"{task_id}: {text}", "closed", body=retired)


@pytest.mark.parametrize("new_issue", [True, False])
def test_early_pull_for_a_retired_id_is_warned(new_issue):
    # R9: #3 was opened for the new AA-01 before the sync made its issue, so the
    # number rule skips it. That must be said, not silent. The old task's #2,
    # merged before its issue #1 closed, is skipped without a word.
    plan = small_plan()
    issues = [_retired(plan, 1, "AA-01", "An older task")]
    if new_issue:
        issues.append(task_issue(plan, 4, "AA-01"))
    pulls = [
        pull(2, "AA-01: An older task", "task/AA-01-older"),
        pull(
            3, "AA-01: Start the lane", "task/AA-01", merged_at="2026-12-05T00:00:00Z"
        ),
    ]
    result = sync.plan_sync(plan, state_of(issues, pulls))
    assert "AA-01" not in sync.merged_tasks(state_of(issues, pulls))
    assert "AA-02" not in result.ready  # Still errs towards not done.
    warned = [w for w in result.warnings if "#3" in w]
    assert len(warned) == 1
    assert "AA-01" in warned[0] and "close" in warned[0]
    assert ("#4" in warned[0]) is new_issue
    assert not [w for w in result.warnings if "#2 " in w or "#2," in w]


def test_early_pull_is_not_warned_once_the_new_issue_is_closed():
    plan = small_plan()
    issues = [
        _retired(plan, 1, "AA-01", "An older task"),
        task_issue(plan, 4, "AA-01", "closed"),
    ]
    late = pull(
        3, "AA-01: Start the lane", "task/AA-01", merged_at="2026-12-05T00:00:00Z"
    )
    result = sync.plan_sync(plan, state_of(issues, [late]))
    assert not [w for w in result.warnings if "#3" in w]
    assert "AA-02" in result.ready  # Closing the issue by hand settles it.


def test_retire_advice_says_to_sync_before_the_new_pull_request():
    # R9, part 2: the problem text heads the early pull request off.
    plan = small_plan()
    old = issue(
        1,
        "AA-01: An older task",
        "closed",
        body=_old_block(plan, "AA-01", "An older task"),
    )
    (problem,) = sync.plan_sync(plan, state_of([old])).problems
    assert "sync_issues:retired" in problem
    assert "before opening" in problem and "pull request" in problem
