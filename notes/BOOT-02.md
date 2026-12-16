# BOOT-02: Makefile, Linux CI and check_pr.py

Status: done
Owner: Claude Code session, supervised by KHa321Z
Pull request: see the BOOT-02 pull request (no GitHub issue existed to link when it was opened; `BOOT-04` creates them)
Human hours spent: not recorded (planned: 5)

## What was built
- Root `Makefile` with every target of `AGENTS.md` Section 6, plus `ci-<lane>` for all 15 lanes, `ci-lanes` and `check-pr`. Each recipe is one or two plain commands.
- Placeholder Python packages, each with one passing test: `ml/` (`anchor_ml`), `server/` (`anchor_server`), `eval/` (`anchor_eval`), `tools/mat/` (`anchor_mat`). Stub entry points: `anchor_ml.export`, `anchor_mat`, `tools/blender/build_assets.py`, `anchor_pyref.replay`.
- `.github/workflows/ci.yml`: a matrix job per Python lane with tests (`make ci-<lane>`), `ci-core` in the Swift container, and one `ci` job that passes only if all passed. It replaces `core-tests.yml` and `ref-tests.yml`. `ios-build.yml` is unchanged.
- `scripts/check_pr.py`, `scripts/void_approval.py` and `.github/workflows/check-pr.yml`, with 186 tests in `scripts/tests/`.
- `.github/CODEOWNERS`: the two reviewer accounts own `.github/`, `scripts/` and the `Makefile`; the commented lane map is unchanged.

## How to run it
On Linux, macOS or WSL2:

    make setup          # pinned ruff and pytest, then every package in editable mode
    make ci-ml          # or any lane: boot ml ref srv ev as core ...
    make check-pr       # check_pr.py on this branch against origin/main

**On Windows without make**, pick one:

1. Git Bash plus GNU make: `winget install ezwinports.make`, then run `make <target>` from Git Bash (make needs a POSIX `sh`, which Git Bash provides; it does not work from PowerShell or cmd).
2. WSL2, which the team already needs for Core ML export.
3. No make at all: `make -n <target>` on any machine prints the commands, and most are one line. The common ones in PowerShell:

        python -m pip install -r requirements-dev.txt
        python -m pip install -e "./ml[test]"      # likewise pyref, server, eval, tools/mat
        python -m pytest -q ml/tests              # likewise pyref/tests, server/tests, eval/tests, tools/mat/tests, scripts/tests
        python -m ruff check scripts ml pyref server eval tools
        python -m ruff format --check scripts ml pyref server eval tools
        python scripts/check_pr.py --base origin/main

`make test-core` and `make lint-swift` (which lints `core/Sources` and `core/Tests`) need a Swift 6.1 toolchain (Swift for Windows works); otherwise CI covers `core/`.

## Results
None: this task produces no numbers. Local runs, Windows 11, Python 3.12.4 (CI uses 3.11.18): `ci-boot` 100 passed, `ci-ref` 16, and `ci-ml`, `ci-srv`, `ci-ev` and `ci-as` 1 each; ruff clean. `core/` was not built locally (no Swift toolchain); CI builds it.

CI on this pull request (#8): every lane green after one fix. The first run failed `ci-core` only on `swift format lint`, which asked to drop a trailing comma in `core/Package.swift`; Swift lint now covers `core/Sources` and `core/Tests`, not the manifest. Swift 6.1.2 built `core/` and ran its test.

Deliberately bad throwaway branch, `task/CORE-03-throwaway-bad-demo` (PR #9 into this branch, so `check-pr` ran the base branch's copy of the script; closed and deleted afterwards): `check_pr` failed with 7 errors, one or more from each rule: `append-only` (an edited line in `docs/risks.md`), `lane-paths` (`ml/model.py` and `weights/screws.pt` from a CORE task), `note` (no `notes/CORE-03.md`), `data` (`weights/screws.pt`), `core-imports` (`import UIKit`) and `threshold-literal` (`let cHigh: Double = 0.6`). Its `ci-core` failed too, since UIKit does not exist on Linux.

With #7 (`BOOT-04`) merged into this branch locally, `make ci-boot` ran all 130 tests green, but ruff 0.17.6 reports 4 lint errors in `scripts/sync_issues.py` (FURB188 twice, ISC004 twice; two are auto-fixable). Whichever of the two merges second fixes them.

`check_pr.py` on earlier branches, as a sanity check: the D19 plan branch (#6) and `task/BOOT-04-sync-issues` (#7) pass; `import/pyref-v0` passes with 9 threshold-literal warnings (pyref v0's `config.py`); `task/HW-04-ios-shell` fails, rightly by the rules: it changed `ios/` (IOS lane) from an HW task, and `ARSessionView.swift:60` compares to `0.5` (a frame-rate display window, the kind of line the `allow-literal` comment is for).

## Pinned tool versions

| Tool | Version | Where |
| --- | --- | --- |
| Python | 3.11.18 | `ci.yml`, `check-pr.yml`; packages say `>=3.11`, ruff targets `py311` |
| ruff | 0.17.6 (its default rule set) | `requirements-dev.txt`, settings in `ruff.toml` |
| pytest | 9.2.0 | `requirements-dev.txt` |
| Swift image | `swift:6.1.2-noble`, pinned by digest | `ci.yml`. Was `swift:6.0`; 6.1.2 is the compiler in Xcode 16.4, which `ios-build.yml` uses, so Linux and iOS compile `core/` alike |
| swift-format | the one in the Swift 6.1.2 toolchain | `make lint-swift`, settings in `.swift-format` |
| Ubuntu runner | `ubuntu-24.04` | both workflows |
| Actions | `actions/checkout@v7`, `actions/setup-python@v7` | both workflows |
| setuptools (build backend) | 84.2.1 | `[build-system]` of `ml/`, `server/`, `eval/` and `tools/mat/`. Not `pyref/`: it is a REF-lane file on `main`, which BOOT may not edit, so pinning it belongs to the next REF task |

## Decisions
No ADR. Choices a reviewer should confirm:
- **Lanes come from `PLAN.md` itself.** `check_pr.py` parses the Section 3 table (longest path prefix wins, so `server/graph_builder/` is GR and the rest of `server/` is SRV) and the Section 8 task IDs, from the base branch. "Repo root" means the files at the top level. `config/` is added to BOOT: the table does not list it, `README.md` gives it to BOOT, and `BOOT-03` writes it.
- **BOOT may add files in any lane, never edit them.** That is what bootstrapping needs (this task's placeholders), and it protects lanes' existing work.
- **A `scope-approved` label** turns out-of-lane paths into notices: contracts and configuration (the lane owner's approval in `AGENTS.md` Section 5) and cross-lane tasks such as HW-04. It never relaxes the data, import or literal rules, and never allows `PLAN.md` or `AGENTS.md` on a task branch.
- **Only a non-author may approve scope (review R2, team decision; R9).** Every pull request goes out under KHa321Z's account and agents act through it, so "a human approved it" is enforced as "another account approved it" (today MusaKlair or SyedAbdullah156). The label counts only if its latest `labeled` event came from a user account other than the pull request's author, after the latest push. `check-pr.yml` fetches the pull request's issue events (`pull-requests: read`) and the head commit's check suites (`checks: read`) and passes both to `check_pr.py` (`--label-events`, `--check-suites`, `--author`, `--action`), so the rule is tested offline. **Push time** is GitHub's, since GitHub does not report the time of an ordinary push: the earliest `created_at` of the head's check suites, or a later force push from the issue events. The commit's dates are never used, because the pusher sets them. No check suite means no push time, and the label does not count. (Edge case: a commit first pushed to another branch has an older first suite; the removal below covers it.) **Removal:** on every `synchronize` and `reopened` (a push to a closed pull request fires no `synchronize`), the `void-approval` job runs `scripts/void_approval.py` from the base (`pull-requests: write`, base checkout only). Success and 404 pass; any other answer (403, 5xx, network) fails the job loudly. The check run for those two actions ignores the label. Neither job has secrets or touches head code. An ignored label is a `scope-label` warning that says why.
- **Gate files** (`GATE_FILES`, `GATE_DIRS` in `check_pr.py`): `.github/workflows/*`, `.github/CODEOWNERS`, `scripts/check_pr.py`, `scripts/void_approval.py` and the `Makefile`. The label never approves them on any branch; only a BOOT task changes them, as its own lane, and import branches never do. One exception, from `AGENTS.md` Section 5, which outranks the review: a lane still changes its own `.github/workflows/<lane>-*.yml` without the label; the label cannot approve another lane's. Code-owner review of `.github/` covers those files too. `PLAN.md` and `AGENTS.md`, which also steer the check, already change only on plan branches.
- **Plan branches** may change `PLAN.md`, `AGENTS.md`, `CLAUDE.md`, `REVIEW.md`, `.github/pull_request_template.md`, `docs/implementation-plan.md`, `docs/report/` and append to the three shared docs; no note. **Import branches** must stay inside one lane (its paths plus its `<lane>-*.yml` workflows); threshold literals are warnings there, because imported code is kept unchanged. Any other branch name fails.
- **Threshold literals** are found on added lines of non-test `.py` and `.swift` files: a decimal compared with `<`, `<=`, `>`, `>=` (except 0.0 and 1.0), or a number given to a threshold name (report Table 6.3 names, the keys of `config/anchor.default.json` once it exists, and names with the words thresh, cutoff, heartbeat, stall, cooldown or a leading tau). Comments and strings are ignored. A comment containing `allow-literal` and the reason exempts a line.
- **Data rule**: anything under `data/`, `weights/` or `runs/`; weights and arrays (`.pt`, `.pth`, `.safetensors`, `.bin`, `.gguf`, `.onnx`, `.tflite`, `.mlmodel`, `.mlpackage`, `.npy`, `.pkl` and others); recordings (`.mp4`, `.ply`, Stray Scanner `odometry.csv` and others); archives; `.env` files; images outside `docs/`, `ios/`, `assets/`, `contracts/`, `results/`; PDFs outside `docs/`; any file over 1 MiB, except PDFs under `docs/report/` and `docs/deliverables/`.
- **A missing note** is a warning while the pull request is a draft, an error once it is ready for review.
- **Task pull request titles** must start with the branch's task ID and a colon (`CORE-03: ...` on `task/CORE-03-gate`). The workflow passes the title with `--title`; without it the rule is skipped.
- **`check-pr.yml` runs on `pull_request_target` and never runs the pull request's code.** It checks out the base commit only, with `contents: read` and no secrets, and runs the base branch's `check_pr.py` with the base branch's `PLAN.md`. The head is fetched as data (`refs/pull/<n>/head`) and read only through `git show` and `git diff`; nothing from it is checked out, installed, sourced or executed. So a pull request cannot weaken the check for itself, and the earlier fallback to a pull request's own copy of the script is gone. **Consequence for #8 itself:** `pull_request_target` uses the workflow file on `main`, which has none yet, so `check_pr` cannot run on this pull request; it runs on every pull request opened or updated after #8 merges. Its tests run here in `ci-boot`.

## Departures from the report or the plan
None from the report. `pyref/ruff.toml` excludes the eight pyref v0 files from lint, because they fail ruff today; the first REF task that touches each file cleans it and removes it from the list (`pyref/README.md` already planned this).

## What the next task needs to know
- **Stubs.** `make mat` (AS-01), `make assets` (AS-02), `make replay` (REF-05), `make export` (ML-12), `make ci-gr` (GR-01), `make ci-vlm` (VLM-01) and `make ci-ios` (IOS-01; the app builds in `ios-build.yml`) stop with "not implemented yet: <task ID>". `make ios-gen` works on macOS with XcodeGen and stops elsewhere. `ci-hw`, `ci-data`, `ci-int`, `ci-st` and `ci-doc` succeed with "nothing to check".
- **A new Python lane joins CI by itself.** GR and VLM: add `server/graph_builder/` (or `server/vlm/`) with a `pyproject.toml` and a `tests/` folder; `make ci-lanes` then lists the lane and `ci.yml` runs it. No BOOT change is needed.
- `make test-ml` and the `mat`, `replay` and `export` entry points need `make setup` first (editable installs). Placeholder tests also run without it (`pythonpath = ["."]`).
- Run each package's tests in its own pytest call, as the Makefile does; test files in different lanes may share a name.
- `.gitignore` ignores a folder named `data`, `weights` or `runs` at any depth, and `check_pr.py` does the same; do not name a Python subpackage `data`.
- `BOOT-03`: `check_pr.py` reads the keys of `config/anchor.default.json` (leaf keys with number values, three characters or more) as threshold names. Its schema check can be added to `ci-boot` or to its own `boot-contracts.yml`.

## Human checks still needed
- After merging: in branch protection for `main`, require the checks `ci` and `check_pr`, and remove `swift test on Linux` and `pytest on Python 3.11` (the old workflows) if they were required.
- Create the `scope-approved` label (or add it to `BOOT-04`'s label list). Only MusaKlair or SyedAbdullah156 adding it counts.
- After #8 merges, watch the first pull request's `check-pr` run: `void-approval` should remove the label with `pull-requests: write` (a failure is now red, not silent), the events and check-suites fetches should succeed, and the `check_pr` status should land on the head. A throwaway pull request can confirm the push and reopen cases.
- `.github/CODEOWNERS` is enforced only once the "Protect main" ruleset requires code-owner review. Turn that on; until then the owners are only requested as reviewers.

## Follow-ups proposed
- `BOOT-04`: add `scope-approved` to the labels `sync_issues.py` manages.
- Next REF task: pin `setuptools==84.2.1` in `pyref/pyproject.toml` (it still says `>=68`), to match the other packages.
- IOS lane: run `swift format lint` on `ios/` in `ios-build.yml`; `make lint` covers `core/` only.
- `AGENTS.md` Section 5 (plan change): name the `scope-approved` label and the BOOT add-only rule, so the written rules match `check_pr.py`.

## Record
Pinned tool versions: the table above.

## Follow-up: C6 log schema in the required check (2026-12-16)
Review R1 on #125 (CORE-08), deferred to BOOT: `core-log-schema.yml` was not a required check, so a pull request that broke C6 in `core/Tests/SessionLog/*.jsonl`, or a contract change that tightened C6, could merge with it red.
- `make check-log-schema` runs ruff on `core/Tests/SessionLog` and the CORE lane's `check_schema.py` (self-test against `contracts/fixtures/log/invalid.yaml`, then every committed `.jsonl` line against `contracts/log.schema.json`).
- `ci.yml` runs it as a step of the `ci-boot` job. The boot lane is always in the matrix (`scripts/tests` exists), so it runs on every pull request and push to `main`, contracts-only ones included, and `ci` (`all-green`) fails with it. `ci-core` runs in a Swift container without Python, so it cannot host the check.
- `.github/workflows/core-log-schema.yml` is removed: it ran the same three commands. `.github/` is BOOT's path, so `check_pr.py` allows it.
- For the CORE lane: the docstring of `core/Tests/SessionLog/check_schema.py` still says CI runs it in `core-log-schema.yml`; the next CORE task touching it can say `make check-log-schema` (in `ci.yml`).
