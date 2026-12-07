# scripts/

Repository tooling: `check_pr.py` (`BOOT-02`) and `sync_issues.py` (`BOOT-04`). Tests are in `scripts/tests/`; `make ci-boot` runs them with ruff.

`check_pr.py` checks a branch against `AGENTS.md` Sections 5, 7 and 10: lane paths from the branch name, `core/` imports, threshold literals, the task note, and data or weights. CI runs it on every pull request (`.github/workflows/check-pr.yml`). Run it before you push:

    python scripts/check_pr.py --base origin/main

The rules and the `scope-approved` label are described in its docstring and in `notes/BOOT-02.md`.

Lane: BOOT. Owner: all three. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
