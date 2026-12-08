<!-- Title: `<task ID>: summary`, for example `CORE-03: gate (Algorithm 2)`. One task, one pull request (AGENTS.md Section 4). -->

## Task

<!-- `Closes #n`, or `Refs #n` if the task still waits for a human check on hardware (AGENTS.md Section 12). -->

## Paths touched

<!-- Only your lane's paths, plus the exceptions in AGENTS.md Section 5. -->

-

## Test evidence

<!-- The commands you ran and their result. Numbers only from committed scripts, with the configuration hash and the data manifest hash (AGENTS.md Section 11). -->

## Note file

<!-- `notes/<ID>.md`, from the template in AGENTS.md Section 15. -->

## Review

<!-- REVIEW.md. Kind: code, ci, contract or docs (more than one if needed). Agentic review: `needed, <effort>` (medium for code and CI, high or xhigh for contracts and architecture), or `not needed: <one-line reason>`. -->

- Kind:
- Agentic review:

## Checklist

- [ ] Every After task in `PLAN.md` is merged
- [ ] Tests for my lane pass
- [ ] No data, weights, recordings or keys committed
- [ ] No threshold literals in code; values come from `config/anchor.default.json`
- [ ] Departures from the report are recorded in `docs/report-deltas.md` or an ADR
