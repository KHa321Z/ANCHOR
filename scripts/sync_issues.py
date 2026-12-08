"""Keep one GitHub issue per task in PLAN.md (task BOOT-04).

The script reads the task tables in PLAN.md Section 8, the waves in Section 9,
the gates in Section 7 and the Needs tags in Section 3. It then reads the
repository's issues, merged pull requests and labels through the `gh` CLI, and
works out what would make GitHub match the plan:

- one issue per task ID, titled `<ID>: <task>`, whose body holds the row;
- labels `lane:<LANE>`, `wave:<n>`, `who:<Who>` and one per Needs tag;
- a `ready` label on an open task whose After tasks are done and whose gates
  have passed (AGENTS.md Section 3, PLAN.md Section 7).

It prints the changes and writes nothing unless `--apply` is given. A second
run after `--apply` finds nothing to change.

Rules it keeps:

- A task's issue is the one whose body carries the marker
  `<!-- sync_issues:begin <ID> -->`. An issue that only has `<ID>:` in its
  title (a bug report, say) is never taken for the task's issue.
- Two marked issues for one ID are reported and neither is touched.
- An open issue whose task has left PLAN.md loses `ready` and is reported
  until a person closes it. The script never closes or deletes an issue.
- If PLAN.md changes the task of an ID whose issue is closed, or whose pull
  request has merged, the script cannot tell new wording from a reused ID. It
  reports the issue, leaves it alone and counts the task as not done until a
  person says which: `--reworded <ID>` on one run takes the new wording, and
  changing the issue's marker from `sync_issues:begin` to `sync_issues:retired`
  retires it, so the next run makes a new issue.
- A merged pull request whose title or branch names a task counts as done for
  it. For a retired ID, only one opened after the task's current issue counts,
  so the old task's pull requests never make the new task done.
- Only the block between the markers in the body is rewritten. Text outside it,
  comments, assignees and the open or closed state are never changed.
- Only managed labels are added or removed, including a Needs label the plan
  has dropped. Process labels (`in-progress`, `blocked`, `needs-human-check`,
  `gate-passed`) are created if missing, so people can apply them, but never
  put on or taken off an issue.
- A gate that waits for a task which itself waits for that gate is warned about
  on every run.

Problems make the run exit 1, so `--check` fails until a person fixes them.
Warnings do not change the exit code.

Usage:

    python scripts/sync_issues.py              # dry run
    python scripts/sync_issues.py --apply      # write
    python scripts/sync_issues.py --check      # exit 1 if anything would change
    python scripts/sync_issues.py --reworded CORE-03 --apply   # see above
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from collections import Counter
from collections.abc import Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from urllib.parse import quote

REPO_ROOT = Path(__file__).resolve().parent.parent

TASK_ID = r"[A-Z]+-\d{2}"
TASK_ID_RE = re.compile(rf"\b{TASK_ID}\b")
CODE_TASK_ID_RE = re.compile(rf"`({TASK_ID})`")  # How the plan's prose marks a task.
TITLE_ID_RE = re.compile(rf"^({TASK_ID}):")
BRANCH_ID_RE = re.compile(rf"^task/({TASK_ID})-")
MARKER_BEGIN_RE = re.compile(rf"<!-- sync_issues:begin ({TASK_ID}) -->")
MARKER_END = "<!-- sync_issues:end -->"
MARKER_RETIRED_RE = re.compile(rf"<!-- sync_issues:retired ({TASK_ID}) -->")
RECORDED_TASK_RE = re.compile(r"^\*\*Task:\*\* (.*?)\s*$", re.MULTILINE)
GATE_MENTION_RE = re.compile(r"\b[Gg]ate (\w+)")
LANE_HEADING_RE = re.compile(r"^### ([A-Z]+): (.+?)\s*$")

WHO_VALUES = ("Agent", "Pair", "Human")
TITLE_MAX = 256  # GitHub's limit on issue titles.
LABEL_DESCRIPTION_MAX = 100  # GitHub's limit on label descriptions.

READY = "ready"
GATE_PASSED = "gate-passed"
# Labels from AGENTS.md that people (or agents claiming a task) set. The script
# creates them if they are missing and never adds them to or removes them from
# an issue.
PROCESS_LABELS = {
    "in-progress": (
        "5319e7",
        "Claimed: someone is working on this task (AGENTS.md Section 4)",
    ),
    "blocked": (
        "b60205",
        "Waiting on another task or on hardware (AGENTS.md Section 14)",
    ),
    "needs-human-check": (
        "d93f0b",
        "Merged; a person must still check it on hardware (AGENTS.md 12)",
    ),
    GATE_PASSED: (
        "006b75",
        "Set by a human only: this gate has passed (PLAN.md Section 7)",
    ),
}
COLOR_LANE = "1d76db"
COLOR_WAVE = "c5def5"
COLOR_WHO = "bfdadc"
COLOR_NEEDS = "fbca04"
COLOR_READY = "0e8a16"

GATE_SCOPES = ("ancestors", "after")


class PlanError(Exception):
    """PLAN.md could not be parsed, or its tables disagree with each other."""


class GhError(Exception):
    """A `gh` command failed."""


# --------------------------------------------------------------------------
# Plan


@dataclass(frozen=True)
class Task:
    id: str
    lane: str
    task: str
    who: str
    needs: tuple[str, ...]
    after: tuple[str, ...]
    hours: str
    done_when: str
    record: str


@dataclass(frozen=True)
class Plan:
    tasks: dict[str, Task]  # In the order of PLAN.md Section 8.
    lanes: dict[str, str]  # Lane code to lane name, in plan order.
    waves: dict[str, int]  # Task ID to wave.
    gates: dict[str, str]  # Gate task ID to gate name, for example "REF-05": "GA".
    needs_tags: dict[str, str]  # Tag to its meaning, from Section 3.
    # Gate task ID to the other tasks the gate's pass depends on: those named in
    # its "Passes when" cell, and those whose Done-when names the gate.
    gate_conditions: dict[str, tuple[str, ...]] = field(default_factory=dict)


def _section(text: str, number: int) -> str:
    """Return the body of `## <number>. ...` up to the next `## ` heading."""
    match = re.search(rf"^## {number}\. .*$", text, re.MULTILINE)
    if match is None:
        raise PlanError(f"PLAN.md has no Section {number}")
    rest = text[match.end() :]
    end = re.search(r"^## ", rest, re.MULTILINE)
    return rest[: end.start()] if end else rest


def _cells(line: str) -> list[str]:
    inner = line.strip()
    inner = inner.removeprefix("|")
    inner = inner.removesuffix("|")
    return [cell.strip() for cell in re.split(r"(?<!\\)\|", inner)]


def _tables(block: str) -> list[tuple[list[str], list[tuple[str, list[str]]]]]:
    """Return each Markdown table in `block` as (header, [(heading, row)]).

    `heading` is the last `###` heading above the row, so rows can be tied to
    the lane they sit under.
    """
    tables: list[tuple[list[str], list[tuple[str, list[str]]]]] = []
    heading = ""
    lines = block.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("### "):
            heading = line
        is_header = (
            line.startswith("|")
            and i + 1 < len(lines)
            and re.fullmatch(r"\|(\s*:?-+:?\s*\|)+", lines[i + 1].strip())
        )
        if not is_header:
            i += 1
            continue
        header = _cells(line)
        rows: list[tuple[str, list[str]]] = []
        i += 2
        while i < len(lines) and lines[i].startswith("|"):
            rows.append((heading, _cells(lines[i])))
            i += 1
        tables.append((header, rows))
    return tables


def _strip_code(cell: str) -> str:
    return cell.strip().strip("`").strip()


def _ids(cell: str) -> tuple[str, ...]:
    return tuple(TASK_ID_RE.findall(cell))


def parse_plan(text: str) -> Plan:
    problems: list[str] = []

    needs_tags: dict[str, str] = {}
    for header, rows in _tables(_section(text, 3)):
        if header[:2] == ["Tag", "Meaning"]:
            for _, row in rows:
                needs_tags[_strip_code(row[0])] = row[1]
    if not needs_tags:
        raise PlanError("Section 3 has no Needs tag table (| Tag | Meaning |)")

    tasks: dict[str, Task] = {}
    lanes: dict[str, str] = {}
    task_header = ["ID", "Task", "Who", "Needs", "After", "h", "Done when", "Record"]
    for header, rows in _tables(_section(text, 8)):
        if header != task_header:
            continue
        for heading, row in rows:
            lane_match = LANE_HEADING_RE.match(heading)
            if lane_match is None:
                raise PlanError(f"Task row outside a lane heading: {row[:1]}")
            lane, lane_name = lane_match.groups()
            lanes.setdefault(lane, lane_name)
            if len(row) != len(task_header):
                problems.append(
                    f"{row[0]}: {len(row)} cells, expected {len(task_header)}"
                )
                continue
            task_id = _strip_code(row[0])
            if not re.fullmatch(TASK_ID, task_id):
                problems.append(f"Bad task ID {row[0]!r}")
                continue
            if task_id in tasks:
                problems.append(f"{task_id}: listed twice")
                continue
            if task_id.split("-")[0] != lane:
                problems.append(f"{task_id}: sits under lane {lane}")
            who = row[2]
            if who not in WHO_VALUES:
                problems.append(f"{task_id}: unknown Who {who!r}")
            needs = () if row[3] in ("-", "") else tuple(row[3].split())
            for tag in needs:
                if tag not in needs_tags:
                    problems.append(f"{task_id}: unknown Needs tag {tag!r}")
            after = () if row[4] in ("-", "") else _ids(row[4])
            if row[4] not in ("-", "") and not after:
                problems.append(f"{task_id}: After {row[4]!r} names no task")
            if not re.fullmatch(r"\d+(\.\d+)?", row[5]):
                problems.append(f"{task_id}: hours {row[5]!r} is not a number")
            tasks[task_id] = Task(
                id=task_id,
                lane=lane,
                task=row[1],
                who=who,
                needs=needs,
                after=after,
                hours=row[5],
                done_when=row[6],
                record=row[7],
            )
    if not tasks:
        raise PlanError("Section 8 has no task tables")

    waves: dict[str, int] = {}
    for header, rows in _tables(_section(text, 9)):
        if not header or header[0] != "Wave":
            continue
        for _, row in rows:
            wave = int(row[0])
            for task_id in _ids(row[1]):
                if task_id in waves:
                    problems.append(f"{task_id}: in waves {waves[task_id]} and {wave}")
                waves[task_id] = wave

    gates: dict[str, str] = {}
    conditions: dict[str, list[str]] = {}
    for header, rows in _tables(_section(text, 7)):
        if header[:3] != ["Gate", "Closes", "Passes when"]:
            continue
        for _, row in rows:
            # Task IDs are in backticks; requirement IDs such as NFR-02 are not.
            gate_ids = tuple(CODE_TASK_ID_RE.findall(row[2]))
            if not gate_ids:
                problems.append(f"Gate {row[0]} names no task")
                continue
            gates[gate_ids[0]] = row[0]
            conditions[gate_ids[0]] = list(dict.fromkeys(gate_ids[1:]))
    if not gates:
        problems.append("Section 7 has no gate table")
    gate_task_of = {name: task_id for task_id, name in gates.items()}
    for task in tasks.values():
        for mention in GATE_MENTION_RE.finditer(task.done_when):
            gate_task = gate_task_of.get(mention.group(1))
            if (
                gate_task not in (None, task.id)
                and task.id not in conditions[gate_task]
            ):
                conditions[gate_task].append(task.id)

    for task in tasks.values():
        for dep in task.after:
            if dep not in tasks:
                problems.append(f"{task.id}: After task {dep} does not exist")
            elif task.id in waves and dep in waves and waves[dep] >= waves[task.id]:
                problems.append(
                    f"{task.id} (wave {waves[task.id]}) is after {dep} "
                    f"(wave {waves[dep]})"
                )
        if task.id not in waves:
            problems.append(f"{task.id}: in no wave in Section 9")
    for task_id in waves:
        if task_id not in tasks:
            problems.append(f"Section 9 lists {task_id}, which is not a task")
    for task_id, gate in gates.items():
        if task_id not in tasks:
            problems.append(f"Section 7 gate task {task_id} is not a task")
        for condition in conditions.get(task_id, ()):
            if condition not in tasks:
                problems.append(f"Gate {gate} names {condition}, which is not a task")

    if problems:
        raise PlanError("PLAN.md does not parse cleanly:\n  " + "\n  ".join(problems))
    return Plan(
        tasks=tasks,
        lanes=lanes,
        waves=waves,
        gates=gates,
        needs_tags=needs_tags,
        gate_conditions={gate: tuple(ids) for gate, ids in conditions.items()},
    )


# --------------------------------------------------------------------------
# What a task's issue should look like


def lane_label(lane: str) -> str:
    return f"lane:{lane}"


def wave_label(wave: int) -> str:
    return f"wave:{wave}"


def who_label(who: str) -> str:
    return f"who:{who}"


def issue_title(task: Task) -> str:
    """`<ID>: <task>`, cut at a word to GitHub's limit. The body has the full text."""
    title = f"{task.id}: {task.task}"
    if len(title) <= TITLE_MAX:
        return title
    cut = title[: TITLE_MAX - 1]
    if " " in cut:
        cut = cut[: cut.rindex(" ")]
    if cut.count("`") % 2:  # Do not leave a code span open.
        cut = cut[: cut.rindex("`")]
    return cut.rstrip(" ,;:(") + "…"


def issue_block(task: Task, plan: Plan) -> str:
    """The managed part of the issue body. It depends only on PLAN.md."""
    after = ", ".join(f"`{dep}`" for dep in task.after) or "-"
    needs = " ".join(f"`{tag}`" for tag in task.needs) or "-"
    rows = [
        ("Lane", f"`{task.lane}` ({plan.lanes[task.lane]})"),
        ("Wave", str(plan.waves[task.id])),
        ("Who", task.who),
        ("Needs", needs),
        ("After", after),
        ("Hours", task.hours),
    ]
    if task.id in plan.gates:
        rows.append(
            (
                "Gate",
                f"{plan.gates[task.id]}: a human adds `{GATE_PASSED}` when it passes",
            )
        )
    lines = [
        f"<!-- sync_issues:begin {task.id} -->",
        (
            "_Written by `scripts/sync_issues.py` from `PLAN.md` Section 8. "
            "Change the plan, not this block; text below the block is kept._"
        ),
        "",
        f"**Task:** {task.task}",
        "",
        "| Field | Value |",
        "| --- | --- |",
        *(f"| {name} | {value} |" for name, value in rows),
        "",
        f"**Done when:** {task.done_when}",
        "",
        f"**Record:** {task.record}",
        MARKER_END,
    ]
    return "\n".join(lines)


def managed_label(
    name: str, plan: Plan, descriptions: Mapping[str, str] | None = None
) -> bool:
    """A label the script owns: it adds and removes these to match the plan.

    A Needs tag the plan has dropped still counts, by the description the
    script gave its label ("Needs <TAG>: ..."), so it comes off the issues.
    """
    folded = name.casefold()
    if folded.startswith(("lane:", "wave:", "who:")) or folded == READY:
        return True
    if folded in {tag.casefold() for tag in plan.needs_tags}:
        return True
    description = (descriptions or {}).get(name, "")
    return bool(re.fullmatch(r"[A-Z]+", name)) and description.startswith(
        f"Needs {name}:"
    )


def static_labels(task: Task, plan: Plan) -> list[str]:
    return [
        lane_label(task.lane),
        wave_label(plan.waves[task.id]),
        *task.needs,
        who_label(task.who),
    ]


def label_definitions(plan: Plan) -> dict[str, tuple[str, str]]:
    """Every label the script may use, with its colour and description."""
    defs: dict[str, tuple[str, str]] = {}
    for lane, name in plan.lanes.items():
        defs[lane_label(lane)] = (
            COLOR_LANE,
            f"Lane {lane}: {name} (PLAN.md Section 3)",
        )
    for wave in sorted(set(plan.waves.values())):
        defs[wave_label(wave)] = (COLOR_WAVE, f"Wave {wave} in PLAN.md Section 9")
    for who in WHO_VALUES:
        defs[who_label(who)] = (COLOR_WHO, f"Who: {who} (PLAN.md Section 3)")
    for tag, meaning in plan.needs_tags.items():
        defs[tag] = (COLOR_NEEDS, f"Needs {tag}: {meaning}")
    defs[READY] = (
        COLOR_READY,
        "After tasks merged and gates passed; set by scripts/sync_issues.py",
    )
    for name, (color, description) in PROCESS_LABELS.items():
        defs[name] = (color, description)
    return {
        name: (color, _clip(description, LABEL_DESCRIPTION_MAX))
        for name, (color, description) in defs.items()
    }


def _clip(text: str, limit: int) -> str:
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


# --------------------------------------------------------------------------
# GitHub state


@dataclass(frozen=True)
class Issue:
    number: int
    title: str
    body: str
    state: str  # "open" or "closed"
    labels: frozenset[str]
    closed_at: str | None = None  # ISO 8601, as GitHub gives it.

    @property
    def task_id(self) -> str | None:
        """The task this issue is for, from the script's marker only."""
        marker = MARKER_BEGIN_RE.search(self.body)
        return marker.group(1) if marker else None

    @property
    def retired_task_id(self) -> str | None:
        """The task ID a person retired this issue from, after the ID was reused."""
        marker = MARKER_RETIRED_RE.search(self.body)
        return marker.group(1) if marker else None

    @property
    def title_task_id(self) -> str | None:
        """A task ID at the start of the title, which proves nothing on its own."""
        title = TITLE_ID_RE.match(self.title)
        return title.group(1) if title else None

    @property
    def recorded_task(self) -> str | None:
        """The task text in the issue's block, as the script last wrote it."""
        begin = MARKER_BEGIN_RE.search(self.body)
        if begin is None:
            return None
        end = self.body.find(MARKER_END, begin.end())
        block = self.body[begin.end() : end if end != -1 else len(self.body)]
        found = RECORDED_TASK_RE.search(block.replace("\r\n", "\n"))
        return found.group(1) if found else None


@dataclass(frozen=True)
class PullRequest:
    number: int
    title: str
    head: str
    merged_at: str | None  # ISO 8601; None if the pull request was not merged.

    @property
    def merged(self) -> bool:
        return self.merged_at is not None

    @property
    def task_id(self) -> str | None:
        for regex, text in ((TITLE_ID_RE, self.title), (BRANCH_ID_RE, self.head)):
            match = regex.match(text)
            if match:
                return match.group(1)
        return None


@dataclass(frozen=True)
class RepoState:
    issues: tuple[Issue, ...]
    pulls: tuple[PullRequest, ...]
    labels: Mapping[str, str]  # Repository label name to its description.

    @staticmethod
    def from_api(
        issues: Iterable[dict], pulls: Iterable[dict], labels: Iterable[dict]
    ) -> RepoState:
        """Build the state from raw REST items, skipping pull requests."""
        return RepoState(
            issues=tuple(
                Issue(
                    number=item["number"],
                    title=item["title"],
                    body=item.get("body") or "",
                    state=item["state"],
                    labels=frozenset(label["name"] for label in item.get("labels", [])),
                    closed_at=item.get("closed_at"),
                )
                for item in issues
                if "pull_request" not in item
            ),
            pulls=tuple(
                PullRequest(
                    number=item["number"],
                    title=item["title"],
                    head=item["head"]["ref"],
                    merged_at=item.get("merged_at"),
                )
                for item in pulls
            ),
            labels={label["name"]: label.get("description") or "" for label in labels},
        )


# --------------------------------------------------------------------------
# Diff


@dataclass(frozen=True)
class Action:
    kind: str  # create-label, create-issue, edit-issue, add-labels, remove-labels
    task_id: str | None = None
    number: int | None = None
    title: str | None = None
    body: str | None = None
    labels: tuple[str, ...] = ()
    color: str | None = None
    description: str | None = None

    def describe(self) -> str:
        if self.kind == "create-label":
            return f"create label {self.title!r} (#{self.color}): {self.description}"
        if self.kind == "create-issue":
            return f"create issue {self.title!r} with labels {', '.join(self.labels)}"
        where = f"#{self.number} ({self.task_id})"
        if self.kind == "edit-issue":
            changed = [
                name
                for name, value in (("title", self.title), ("body", self.body))
                if value
            ]
            return f"edit {where}: {' and '.join(changed)}"
        if self.kind == "add-labels":
            return f"add labels to {where}: {', '.join(self.labels)}"
        if self.kind == "remove-labels":
            return f"remove labels from {where}: {', '.join(self.labels)}"
        raise ValueError(self.kind)


@dataclass
class SyncPlan:
    actions: list[Action] = field(default_factory=list)
    problems: list[str] = field(default_factory=list)  # Block a clean run; fix by hand.
    warnings: list[str] = field(
        default_factory=list
    )  # Worth a look; nothing is blocked.
    final_labels: dict[str, frozenset[str]] = field(
        default_factory=dict
    )  # Task ID to labels.
    ready: list[str] = field(default_factory=list)
    merged_open: list[tuple[str, int]] = field(
        default_factory=list
    )  # (task, PR) with issue open.


def merged_tasks(state: RepoState) -> dict[str, int]:
    """Task ID to the number of its first merged pull request that counts.

    A merged pull request whose title or branch names the task counts, even one
    merged before the task had an issue (the first run). A retired ID is the
    exception: only a pull request opened after the ID's current issue counts.
    GitHub numbers issues and pull requests from one sequence, so the old task's
    pull requests, all opened before the new issue, never count for the new
    task, and until the new issue exists none counts.
    """
    current = issues_by_task(state)
    retired = {i.retired_task_id for i in state.issues if i.retired_task_id}
    merged: dict[str, int] = {}
    for pull in sorted(state.pulls, key=lambda p: p.number):
        task_id = pull.task_id
        if not pull.merged or task_id is None or task_id in merged:
            continue
        if task_id in retired:
            newest = current[task_id][-1].number if task_id in current else None
            if newest is None or pull.number < newest:
                continue
        merged[task_id] = pull.number
    return merged


def early_pulls(state: RepoState, merged: Mapping[str, int]) -> list[str]:
    """Warnings for skipped pull requests of a retired ID that may be the new task's.

    merged_tasks skips every pull request of a retired ID opened before the ID's
    current issue. One merged at or before the retired issue closed is the old
    task's, and is skipped in silence. One merged later may have done the new
    task's work, opened before the sync made the new issue. It never counts, so
    the task stays not done until a person closes its issue: say so.
    """
    current = issues_by_task(state)
    retired_closed: dict[str, list[str | None]] = {}
    for issue in state.issues:
        if issue.retired_task_id:
            retired_closed.setdefault(issue.retired_task_id, []).append(issue.closed_at)
    warnings = []
    for pull in sorted(state.pulls, key=lambda p: p.number):
        task_id = pull.task_id
        if task_id not in retired_closed or task_id in merged or not pull.merged_at:
            continue
        issue = current[task_id][-1] if task_id in current else None
        if issue is not None and issue.state == "closed":
            continue  # Done by its issue: the pull request changes nothing.
        closed = retired_closed[task_id]
        if None not in closed and datetime.fromisoformat(pull.merged_at) <= max(
            datetime.fromisoformat(at) for at in closed if at
        ):
            continue  # The old task's.
        where = (
            f"before {task_id}'s issue #{issue.number}, so it does not count"
            if issue
            else f"before {task_id} had a new issue, so it will never count"
        )
        fix = f"#{issue.number}" if issue else f"{task_id}'s new issue when it is made"
        warnings.append(
            f"Pull request #{pull.number} for {task_id} merged after {task_id}'s "
            f"retired issue was closed, but was opened {where} as done. If it did "
            f"the new task's work, close {fix}; that settles it"
        )
    return warnings


def issues_by_task(state: RepoState) -> dict[str, list[Issue]]:
    found: dict[str, list[Issue]] = {}
    for issue in sorted(state.issues, key=lambda i: i.number):
        task_id = issue.task_id
        if task_id:
            found.setdefault(task_id, []).append(issue)
    return found


def gate_tasks_before(task_id: str, plan: Plan, scope: str) -> list[str]:
    """Gate tasks that must carry `gate-passed` before `task_id` is ready.

    scope "ancestors" (default): every gate task anywhere upstream, which is how
    PLAN.md Section 7 reads ("any gate before it has passed").
    scope "after": only gate tasks named in the task's own After column, which
    is the literal reading of AGENTS.md Section 3.
    """
    if scope == "after":
        return [dep for dep in plan.tasks[task_id].after if dep in plan.gates]
    if scope != "ancestors":
        raise ValueError(scope)
    seen: set[str] = set()
    stack = list(plan.tasks[task_id].after)
    while stack:
        dep = stack.pop()
        if dep in seen:
            continue
        seen.add(dep)
        stack.extend(plan.tasks[dep].after)
    return [dep for dep in plan.tasks if dep in seen and dep in plan.gates]


def is_ready(
    task_id: str,
    plan: Plan,
    issues: dict[str, Issue],
    merged: dict[str, int],
    scope: str = "ancestors",
    not_done: frozenset[str] = frozenset(),
) -> bool:
    """AGENTS.md Section 3: every After task done and every gate before it passed.

    A task that is itself closed or merged is not ready: there is nothing left
    to take. A task in `not_done` (reworded or reused, not yet settled; see
    plan_sync) never counts as done, whatever its issue or pull request says.
    """
    own = issues.get(task_id)
    if (own is not None and own.state == "closed") or task_id in merged:
        return False

    def done(dep: str) -> bool:
        if dep in not_done:
            return False
        issue = issues.get(dep)
        return (issue is not None and issue.state == "closed") or dep in merged

    if not all(done(dep) for dep in plan.tasks[task_id].after):
        return False
    for gate in gate_tasks_before(task_id, plan, scope):
        issue = issues.get(gate)
        if issue is None or GATE_PASSED not in {
            name.casefold() for name in issue.labels
        }:
            return False
    return True


def _normalise(text: str) -> str:
    return text.replace("\r\n", "\n").strip()


def merged_body(existing: str, block: str) -> str | None:
    """The new body with `block` in place, or None if the block is already current."""
    begin = MARKER_BEGIN_RE.search(existing)
    end = existing.find(MARKER_END, begin.end()) if begin else -1
    if begin and end != -1:
        current = existing[begin.start() : end + len(MARKER_END)]
        if _normalise(current) == _normalise(block):
            return None
        return existing[: begin.start()] + block + existing[end + len(MARKER_END) :]
    rest = existing.strip()
    return block + ("\n\n" + rest if rest else "")


def gate_cycles(plan: Plan, scope: str) -> list[str]:
    """Warnings for gates that can never pass under `scope`.

    A gate passes only when its condition tasks are done (PLAN.md Section 7). If
    a condition task waits for that same gate's `gate-passed`, neither can move.
    """
    warnings = []
    for gate_task, conditions in plan.gate_conditions.items():
        stuck = [
            task_id
            for task_id in conditions
            if gate_task in gate_tasks_before(task_id, plan, scope)
        ]
        if stuck:
            names = ", ".join(stuck)
            warnings.append(
                f"Gate {plan.gates[gate_task]} cannot pass: it needs {names}, which "
                f"wait for {GATE_PASSED} on its gate task {gate_task} (PLAN.md "
                f"Section 7, AGENTS.md Section 3). They will never be {READY} "
                "until the plan changes."
            )
    return warnings


def _has(labels: Iterable[str], name: str) -> bool:
    return name.casefold() in {label.casefold() for label in labels}


def plan_sync(
    plan: Plan,
    state: RepoState,
    scope: str = "ancestors",
    reworded: frozenset[str] = frozenset(),
) -> SyncPlan:
    """Work out every change that makes GitHub match the plan. Pure: no I/O.

    `reworded` holds the IDs a person has said only changed wording (the
    `--reworded` option): their done issue or pull request takes the new text.
    """
    result = SyncPlan()
    found = issues_by_task(state)
    merged = merged_tasks(state)
    issues = {task_id: matches[0] for task_id, matches in found.items()}
    result.warnings += gate_cycles(plan, scope)
    result.warnings += early_pulls(state, merged)

    skip: set[str] = set()  # Tasks the script must not touch until a person acts.
    not_done: set[str] = set()  # Reworded or reused? Not done until settled.
    settled: set[str] = set()  # IDs in `reworded` that had something to settle.
    orphan_actions: list[Action] = []
    for task_id, matches in found.items():
        numbers = ", ".join(f"#{issue.number}" for issue in matches)
        if task_id not in plan.tasks:
            for issue in matches:
                if _has(issue.labels, READY):
                    ready_label = next(
                        name for name in issue.labels if name.casefold() == READY
                    )
                    orphan_actions.append(
                        Action(
                            "remove-labels",
                            task_id=task_id,
                            number=issue.number,
                            labels=(ready_label,),
                        )
                    )
                if issue.state == "open":
                    result.problems.append(
                        f"#{issue.number} is the issue of {task_id}, which is no "
                        f"longer in PLAN.md; close it by hand ({READY} is removed)"
                    )
        elif len(matches) > 1:
            result.problems.append(
                f"{task_id} has {len(matches)} issues ({numbers}); "
                "close the extra ones by hand"
            )
            skip.add(task_id)
        elif (matches[0].state == "closed" or task_id in merged) and (
            (matches[0].recorded_task or "").strip() != plan.tasks[task_id].task.strip()
        ):
            # Something says the task is done, but it was recorded under other text.
            if task_id in reworded:
                settled.add(task_id)  # A person said: same task, new wording.
                continue
            issue = matches[0]
            done_by = (
                "is closed"
                if issue.state == "closed"
                else f"has merged pull request #{merged[task_id]}"
            )
            result.problems.append(
                f"#{issue.number} ({task_id}) {done_by} but records a different "
                f"task from the one PLAN.md now gives for {task_id}, so the script "
                "cannot tell new wording from a reused ID. If only the wording "
                f"changed, run once with --reworded {task_id}. If the ID was reused, "
                f"change `sync_issues:begin` to `sync_issues:retired` in "
                f"#{issue.number} and close it, then run the script before opening the "
                "new task's pull request: the next run makes a new issue, and pull "
                "requests opened before that issue do not count. Until then "
                f"{task_id} counts as not done"
            )
            skip.add(task_id)
            not_done.add(task_id)

    for task_id in sorted(reworded - settled):
        result.warnings.append(
            f"--reworded {task_id} changed nothing: no closed or merged issue of "
            f"{task_id} records other wording than PLAN.md"
        )

    for issue in state.issues:
        title_id = issue.title_task_id
        if (
            issue.task_id is None
            and issue.retired_task_id is None
            and title_id in plan.tasks
            and title_id not in found
        ):
            result.warnings.append(
                f"#{issue.number} is titled {title_id} but has no sync_issues marker, "
                f"so it is not taken for {title_id}'s issue; the script makes its own"
            )

    # Labels first, so issues never get GitHub's default grey ones.
    existing = {name.casefold() for name in state.labels}
    for name, (color, description) in label_definitions(plan).items():
        if name.casefold() not in existing:
            result.actions.append(
                Action("create-label", title=name, color=color, description=description)
            )
    result.actions += orphan_actions

    frozen_not_done = frozenset(not_done)
    for task in plan.tasks.values():
        issue = issues.get(task.id)
        if task.id in skip:  # Left as it is: report what it carries now.
            result.final_labels[task.id] = issue.labels if issue else frozenset()
            continue
        ready = is_ready(task.id, plan, issues, merged, scope, frozen_not_done)
        desired = static_labels(task, plan) + ([READY] if ready else [])
        title = issue_title(task)
        block = issue_block(task, plan)
        if ready:
            result.ready.append(task.id)
        if task.id in merged and (issue is None or issue.state == "open"):
            result.merged_open.append((task.id, merged[task.id]))

        if issue is None:
            result.actions.append(
                Action(
                    "create-issue",
                    task_id=task.id,
                    title=title,
                    body=block,
                    labels=tuple(desired),
                )
            )
            result.final_labels[task.id] = frozenset(desired)
            continue

        have = {name.casefold(): name for name in issue.labels}
        want = {name.casefold() for name in desired}
        add = tuple(name for name in desired if name.casefold() not in have)
        remove = tuple(
            sorted(
                original
                for folded, original in have.items()
                if managed_label(original, plan, state.labels) and folded not in want
            )
        )
        result.final_labels[task.id] = frozenset(
            [name for name in issue.labels if name not in remove] + list(add)
        )
        new_title = title if issue.title != title else None
        new_body = merged_body(issue.body, block)
        if new_title or new_body:
            result.actions.append(
                Action(
                    "edit-issue",
                    task_id=task.id,
                    number=issue.number,
                    title=new_title,
                    body=new_body,
                )
            )
        if add:
            result.actions.append(
                Action("add-labels", task_id=task.id, number=issue.number, labels=add)
            )
        if remove:
            result.actions.append(
                Action(
                    "remove-labels", task_id=task.id, number=issue.number, labels=remove
                )
            )
    return result


# --------------------------------------------------------------------------
# gh


Runner = Callable[[Sequence[str], str | None], str]


def run_gh(args: Sequence[str], stdin: str | None = None) -> str:
    gh = shutil.which("gh")
    if gh is None:
        raise GhError("the gh CLI is not on PATH")
    completed = subprocess.run(
        [gh, *args],
        input=stdin,
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )
    if completed.returncode != 0:
        raise GhError(f"gh {' '.join(args)}: {completed.stderr.strip()}")
    return completed.stdout


class GitHub:
    """The few REST calls the script needs, made through `gh api`."""

    def __init__(self, repo: str, run: Runner = run_gh, delay: float = 0.0):
        self.repo = repo
        self.run = run
        self.delay = delay

    def _get_all(self, path: str) -> list[dict]:
        out = self.run(
            ["api", "--paginate", "--slurp", f"repos/{self.repo}/{path}"], None
        )
        pages = json.loads(out) if out.strip() else []
        return [item for page in pages for item in page]

    def _write(self, method: str, path: str, payload: dict | None = None) -> str:
        args = ["api", "-X", method, f"repos/{self.repo}/{path}"]
        stdin = None
        if payload is not None:
            args += ["--input", "-"]
            stdin = json.dumps(payload)
        out = self.run(args, stdin)
        if self.delay:
            time.sleep(self.delay)  # Stay under GitHub's limits on content creation.
        return out

    def read_state(self) -> RepoState:
        return RepoState.from_api(
            issues=self._get_all("issues?state=all&per_page=100"),
            pulls=self._get_all("pulls?state=closed&per_page=100"),
            labels=self._get_all("labels?per_page=100"),
        )

    def apply(self, action: Action) -> str:
        """Carry out one action and return a line saying what was done."""
        if action.kind == "create-label":
            self._write(
                "POST",
                "labels",
                {
                    "name": action.title,
                    "color": action.color,
                    "description": action.description,
                },
            )
            return f"created label {action.title}"
        if action.kind == "create-issue":
            out = self._write(
                "POST",
                "issues",
                {
                    "title": action.title,
                    "body": action.body,
                    "labels": list(action.labels),
                },
            )
            number = json.loads(out).get("number") if out.strip() else None
            return f"created issue #{number} for {action.task_id}"
        if action.kind == "edit-issue":
            payload = {
                key: value
                for key, value in (("title", action.title), ("body", action.body))
                if value
            }
            self._write("PATCH", f"issues/{action.number}", payload)
            return f"edited #{action.number}"
        if action.kind == "add-labels":
            self._write(
                "POST",
                f"issues/{action.number}/labels",
                {"labels": list(action.labels)},
            )
            return f"labelled #{action.number}: {', '.join(action.labels)}"
        if action.kind == "remove-labels":
            for name in action.labels:
                self._write(
                    "DELETE", f"issues/{action.number}/labels/{quote(name, safe='')}"
                )
            return f"unlabelled #{action.number}: {', '.join(action.labels)}"
        raise ValueError(action.kind)


def default_repo(run: Runner = run_gh) -> str:
    return run(
        ["repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner"], None
    ).strip()


# --------------------------------------------------------------------------
# Report


def label_counts(plan: Plan, sync: SyncPlan) -> list[tuple[str, int]]:
    """How many task issues carry each label after the sync, in a readable order."""
    counts = Counter(name for labels in sync.final_labels.values() for name in labels)
    order = [lane_label(lane) for lane in plan.lanes]
    order += [wave_label(wave) for wave in sorted(set(plan.waves.values()))]
    order += [who_label(who) for who in WHO_VALUES]
    order += list(plan.needs_tags)
    order += [READY, *PROCESS_LABELS]
    ranked = [(name, counts[name]) for name in order if counts.get(name)]
    ranked += sorted((name, n) for name, n in counts.items() if name not in order)
    return ranked


def report(plan: Plan, state: RepoState, sync: SyncPlan, repo: str) -> str:
    task_issues = [i for i in state.issues if i.task_id in plan.tasks]
    merged = merged_tasks(state)
    lines = [
        f"Repository: {repo}",
        (
            f"Plan: {len(plan.tasks)} tasks in {len(plan.lanes)} lanes, "
            f"{len(set(plan.waves.values()))} waves, {len(plan.gates)} gates "
            f"({', '.join(f'{g} {t}' for t, g in plan.gates.items())})"
        ),
        f"Found: {len(task_issues)} task issues "
        f"({sum(i.state == 'open' for i in task_issues)} open), "
        f"{len(merged)} tasks with a merged pull request"
        + (f" ({', '.join(f'{t} #{n}' for t, n in merged.items())})" if merged else ""),
        "",
    ]
    kinds = Counter(action.kind for action in sync.actions)
    if not sync.actions:
        lines.append("No changes: GitHub matches PLAN.md.")
    for kind in (
        "create-label",
        "create-issue",
        "edit-issue",
        "add-labels",
        "remove-labels",
    ):
        group = [a for a in sync.actions if a.kind == kind]
        if group:
            lines.append(f"{kind} ({len(group)}):")
            lines += [f"  {action.describe()}" for action in group]
            lines.append("")
    if sync.problems:
        lines.append("Problems (fix by hand; the run exits 1 until they are gone):")
        lines += [f"  {p}" for p in sync.problems]
        lines.append("")
    if sync.warnings:
        lines.append("Warnings:")
        lines += [f"  {w}" for w in sync.warnings]
        lines.append("")
    lines.append("Labels on task issues after the sync:")
    lines += [f"  {name:<20} {count}" for name, count in label_counts(plan, sync)]
    lines.append("")
    lines.append(f"Ready ({len(sync.ready)}): {', '.join(sync.ready) or 'none'}")
    if sync.merged_open:
        lines.append(
            "Merged but the issue is (or will be) open; close it, or label it "
            "needs-human-check: "
            + ", ".join(f"{t} (PR #{n})" for t, n in sync.merged_open)
        )
    lines.append("")
    lines.append(
        "Totals: "
        + (", ".join(f"{kinds[k]} {k}" for k in kinds) if kinds else "nothing to do")
    )
    return "\n".join(lines)


# --------------------------------------------------------------------------
# Command line


def main(argv: Sequence[str] | None = None, run: Runner = run_gh) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument(
        "--plan", type=Path, default=REPO_ROOT / "PLAN.md", help="path to PLAN.md"
    )
    parser.add_argument(
        "--repo", help="OWNER/NAME; default: the repository gh sees from here"
    )
    parser.add_argument(
        "--apply", action="store_true", help="write the changes (default: dry run)"
    )
    parser.add_argument(
        "--check", action="store_true", help="exit 1 if anything would change"
    )
    parser.add_argument(
        "--gate-scope",
        choices=GATE_SCOPES,
        default="ancestors",
        help="which gates must pass before a task is ready (see gate_tasks_before)",
    )
    parser.add_argument(
        "--reworded",
        action="append",
        default=[],
        metavar="ID",
        help="only the wording of ID's task changed: its closed or merged issue "
        "takes the new text (repeatable; see the problem the run reports)",
    )
    parser.add_argument(
        "--delay",
        type=float,
        default=1.0,
        help="seconds between writes (GitHub content limits)",
    )
    args = parser.parse_args(argv)

    try:
        plan = parse_plan(args.plan.read_text(encoding="utf-8"))
        repo = args.repo or default_repo(run)
        github = GitHub(repo, run=run, delay=args.delay if args.apply else 0.0)
        state = github.read_state()
    except (PlanError, GhError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    sync = plan_sync(plan, state, args.gate_scope, frozenset(args.reworded))
    print(report(plan, state, sync, repo))

    if not args.apply:
        if sync.actions:
            print("\nDry run: nothing was written. Run with --apply to write.")
        return 1 if (sync.problems or (args.check and sync.actions)) else 0

    print("\nApplying:")
    for action in sync.actions:
        try:
            print(f"  {github.apply(action)}", flush=True)
        except GhError as error:
            print(f"error: {error}", file=sys.stderr)
            print(
                "Stopped. Running the script again picks up where it stopped.",
                file=sys.stderr,
            )
            return 1
    print(f"Done: {len(sync.actions)} changes written.")
    return 1 if sync.problems else 0


if __name__ == "__main__":
    sys.exit(main())
