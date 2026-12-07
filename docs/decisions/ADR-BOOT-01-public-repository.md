# ADR-BOOT-01: The repository is public; the licence is still open

Status: proposed
Date: 2026-12-08
Task: BOOT-01

## Context

`PLAN.md` decision D11 makes the repository public at `KHa321Z/ANCHOR`. D3 depends on it: GitHub-hosted runners, macOS included, are free for public repositories, and the app is built only by macOS CI because the team has no Mac. Ultralytics, used for every detector, is AGPL-3.0.

## Options

1. Public now, licence chosen later. Free macOS CI from the first build. Until a licence file exists, the code is visible but all rights are reserved.
2. Public now under AGPL-3.0. Compatible with Ultralytics, but commits the team before the supervisor and the university have been asked.
3. Private. macOS minutes count ten times against the free plan's 2,000, which leaves about 200 a month (`PLAN.md` Section 2.2).

## Decision

Option 1. The repository stays public. No `LICENSE` file is added until the team chooses one; AGPL-3.0 is the likely choice because of Ultralytics.

## Consequences

- Everything committed is public at once and stays in the history. Datasets, recordings, model weights, manuals, API keys and participant recordings never enter git (`AGENTS.md` Section 10); `.gitignore` blocks the common file types.
- The report PDF in `docs/report/` is public, with the team's names.
- Revisit the licence before the final report, or earlier if anyone outside the team asks to reuse the code.
