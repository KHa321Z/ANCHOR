# BOOT-04: `scripts/sync_issues.py`

Status: needs-human-check (the script is done; a human must approve and run `--apply` before the Done-when holds)
Owner: Claude Code session, supervised by KHa321Z
Pull request: `BOOT-04: sync_issues.py` (number in the pull request's own page)
Human hours spent: not recorded (planned: 1)

## What was built
`scripts/sync_issues.py` parses `PLAN.md`: tasks (Section 8), waves (Section 9), gates (Section 7) and Needs tags (Section 3). It cross-checks the tables (unknown After IDs, tasks in no wave or two waves, an After task in the same or a later wave, unknown Who or Needs) and refuses to run if they disagree. It reads issues, merged pull requests and labels with `gh api`, works out the changes, prints them, and writes only with `--apply`. Tests in `scripts/tests/test_sync_issues.py` run against `PLAN.md` itself and against fixtures, through a fake `gh`; no network.

## How to run it
    python scripts/sync_issues.py                 # dry run: prints what it would do
    python scripts/sync_issues.py --apply         # writes (about 3 minutes: 1 s between writes)
    python scripts/sync_issues.py --check         # exit 1 if anything would change
    python -m pytest scripts/tests                # needs pytest; ruff check and ruff format pass

Python 3.11 or later, standard library only. Needs the `gh` CLI logged in with repo scope. `--repo OWNER/NAME` overrides the repository gh sees from the working directory.

## Results
Dry run on 2026-12-08 against `KHa321Z/ANCHOR` (main at `f439128`), nothing written:

- Plan: 102 tasks in 15 lanes, 17 waves, 6 gates (GA `REF-05`, G0 `IOS-05`, G1 `IOS-11`, G2 `IOS-13`, G3 `INT-01`, G4 `INT-02`).
- Found: 0 task issues; 2 tasks with a merged pull request (`BOOT-01` #3, `HW-04` #4).
- Would create 49 labels and 102 issues. Nothing to edit.
- Labels on task issues after the sync:
  - lane: BOOT 4, HW 8, CORE 11, ML 15, REF 7, SRV 5, GR 7, VLM 3, AS 5, DATA 7, EV 5, IOS 16, INT 2, ST 4, DOC 3
  - wave: 1: 7, 2: 5, 3: 12, 4: 16, 5: 14, 6: 12, 7: 12, 8: 6, 9: 4, 10: 3, 11: 2, 12: 1, 13: 2, 14: 3, 15: 1, 16: 1, 17: 1
  - who: Agent 59, Pair 22, Human 21
  - Needs: MAC 19, PHONE 27, LAPTOPS 12, KIT 5, MAT 4, GPU 15, DATA 18, KEYS 8, PEOPLE 2
  - ready 9
- Ready: `BOOT-02`, `BOOT-03`, `BOOT-04`, `HW-01`, `HW-05`, `HW-06`, `HW-07`, `HW-08`, `AS-01`.
- Merged but the issue would be open: `BOOT-01` (PR #3) and `HW-04` (PR #4). Both notes say needs-human-check, so label them `needs-human-check` rather than close them.

The who and wave counts agree with `PLAN.md` Sections 3 and 9.

## Decisions
No ADR. Choices made in the script, each documented in its docstring:

- An issue is matched by the marker `<!-- sync_issues:begin <ID> -->` in its body, else by the title prefix `<ID>:`. Two issues for one ID are reported, both are left alone, and the run exits 1.
- Only the marked block of the body is rewritten. Text outside it, comments, assignees and open or closed state are never touched.
- Managed labels (`lane:*`, `wave:*`, `who:*`, the Needs tags, `ready`) are added and removed to match the plan. Other labels stay. The process labels from `AGENTS.md` (`in-progress`, `blocked`, `needs-human-check`, `gate-passed`) are created if missing, so people can use them, but never put on or taken off an issue.
- A task is `ready` when its issue is open, it has no merged pull request of its own, every After task's issue is closed or has a merged pull request, and every gate task upstream of it carries `gate-passed`. A pull request belongs to a task by its title (`<ID>:`) or its branch (`task/<ID>-`).
- Titles longer than GitHub's 256 characters are cut at a word (5 tasks); the body always holds the full task text.
- The body names After tasks by ID, not by issue number, so a second run after the first `--apply` changes nothing.

## Departures from the report or the plan
None from the report. One reading of the plan is a named option: which gates must pass before a task is ready.

- `--gate-scope ancestors` (default): every gate task anywhere upstream. `PLAN.md` Section 7: "any gate before it has passed"; "Tasks after a gate are not ready until then".
- `--gate-scope after`: only gate tasks in the task's own After column, the literal text of `AGENTS.md` Section 3.

The two differ only when a task after an unpassed gate has been merged anyway. Tests cover both.

## What the next task needs to know
- The script has no CI job yet. `BOOT-02` owns CI and `make`; `scripts/tests/` should be in its pytest run. The tests need only pytest.
- Code is formatted with ruff's default style (88 columns) because the repository has no ruff configuration yet. If `BOOT-02` sets another line length, run `ruff format scripts/`.
- The file is about 970 lines after formatting, with 570 lines of tests, above the 600-line guide in `AGENTS.md` Section 4. It is one module with one job; splitting it would not make review easier.
- GitHub limits content creation to about 80 writes a minute. `--delay` (default 1 s) keeps the first run under it. If a write fails, the run stops; running it again picks up where it stopped.
- Run the script again whenever `PLAN.md` changes or a pull request merges, so that `ready` stays current. A scheduled workflow could do it; see Follow-ups.

## Human checks still needed
1. Approve, then run `python scripts/sync_issues.py --apply` with `gh` logged in as the repo owner. Expected: 49 labels and 102 issues created, the summary above.
2. Run `python scripts/sync_issues.py --check`. Expected: "No changes: GitHub matches PLAN.md." and exit 0. That is the Done-when.
3. Label `BOOT-01` and `HW-04` `needs-human-check`. Assign `BOOT-02`, `BOOT-03` and `BOOT-04` to the sessions working on them and add `in-progress` (`AGENTS.md` Section 4). Add `Refs #<BOOT-04 issue>` to this pull request.

## Follow-ups proposed
- Gate G4 may deadlock. `AGENTS.md` Section 3 names `INT-02` as G4's gate task, so `EV-04`, `EV-05` and `ST-02` wait for `gate-passed` on `INT-02`. But G4 passes only when `EV-05` has reported and the `ST-02` pilot has run (`PLAN.md` Section 7), and `ST-02`'s Done-when is "Gate G4". Either G4's gate task is `ST-02`, or `gate-passed` on `INT-02` means only "configuration frozen". The lane owners should decide; the script follows whatever `PLAN.md` Section 7 says.
- A scheduled workflow, `.github/workflows/boot-sync-issues.yml`, that runs `--apply` daily and on pushes to `main` that touch `PLAN.md`, once the first run has been checked by hand. It needs a token with issue write access.

## Dependencies
None new. Standard library only. Tests use pytest (MIT). The `gh` CLI (MIT) is a tool the person running the script has installed.

## Record
None required by the task row.
