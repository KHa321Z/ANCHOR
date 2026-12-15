# BOOT-01: Repository skeleton

Status: needs-human-check
Owner: Claude Code session, supervised by KHa321Z
Pull request: to be opened
Human hours spent: not recorded (planned: 3)

## What was built
The folders of `PLAN.md` Section 4, each with a README naming its lane and owner role. `.gitignore` (data, weights, keys, generated Xcode project), `.gitattributes` (union merge for the three append-only docs), PR template, CODEOWNERS with the lane map (roles still placeholders), `CLAUDE.md` pointing to `AGENTS.md`, the Deliverable III PDF in `docs/report/` (the team made Deliverable III the design authority on 8 December 2026), and the shared docs: `hardware.md`, `measurements.md`, `report-deltas.md` (seeded from `PLAN.md` Section 11), `risks.md`. `core/` holds a placeholder AnchorCore package with one test, and `.github/workflows/core-tests.yml` runs `swift test` on Linux.

## How to run it
    cd core && swift test

## Results
None.

## Decisions
`docs/decisions/ADR-BOOT-01-public-repository.md` (proposed).

## Departures from the report or the plan
- `docs/report/` holds Deliverable III, not Deliverable II as `PLAN.md` and `AGENTS.md` still say. A plan revision updates both files and re-checks `docs/report-deltas.md` and the section numbers against Deliverable III.
- `core-tests.yml` is a lane workflow that `BOOT-02` can fold into `make ci-core`.

## What the next task needs to know
- No Makefile yet: `BOOT-02` owns it and `scripts/check_pr.py`.
- `contracts/` and `config/` hold only READMEs until `BOOT-03`.
- No Swift toolchain was available locally, so the core package is checked only by CI.
- Hashed files check out with LF (added after the skeleton, from review finding R5 on PR #117). `.gitattributes` sets `eol=lf` on `config/`, `contracts/`, `data-manifests/` and `assets/`: plain `text` on `config/`, `text=auto` on the other three, so a binary file there stays binary. A hash of their bytes is then the same on Windows with `core.autocrlf` on as on Linux. `scripts/tests/test_gitattributes.py` fails if a rule is dropped. A checkout made before the rule keeps CRLF copies until they are rewritten. This PowerShell line rewrites them, and stops without changing anything if a tracked file in those folders has local edits (commit or stash them first):

      if (git status --porcelain --untracked-files=no -- config contracts data-manifests assets) { throw 'Local edits in config, contracts, data-manifests or assets: commit or stash them first. Nothing was changed.' } else { git ls-files -- config contracts data-manifests assets | ForEach-Object { Remove-Item -LiteralPath $_ }; git checkout -- config contracts data-manifests assets }

## Human checks still needed
- Turn on branch protection for `main` (repository settings).
- Fill in CODEOWNERS once H-SYS, H-ML and H-APP have names (deferred by the team).

## Follow-ups proposed
None.

## Record
ADR: the repository is public (D11); the licence is still open.
