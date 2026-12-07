# ADR-BOOT-03: VLM calls go through the server (confirms D10)

Status: proposed; D10 is confirmed when all three humans approve the BOOT-03 pull request
Date: 2026-12-08
Task: BOOT-03

## Context

Report 6.3 places the VLM adapter in the app. `PLAN.md` D10 proposes routing calls through the team server so that no provider key ships in a sideloaded app on a public repository, and asks BOOT-03 to confirm it. `docs/report-deltas.md` already lists the change.

## Decision

- C5 defines `POST /v1/vlm/ask`. The app still decides when to call (CORE-07: reasons of Table 5.9, cooldown, calls per minute, urgency order) and what to ask; the server holds the keys in its `.env`, calls the provider named in `vlm.in_session` (C3), checks the answer against the request's allowed lists, and returns it.
- The request carries one reason, the crops or the frame that reason needs, a text summary, the task context, and the allowed widget classes, step ids and mistake kinds (report 5.8.3). Schema rules make a part question carry crops and the values to verify, and a scene question carry the frame.
- The answer always carries `model`, `prompt_version` and `latency_ms` for the log (Table 4.10). A provider that does not answer in time gives `outcome: timed_out` with HTTP 200, so the app follows report 5.8.4 without special error handling. The server's own budget (`docs/vlm-costs.md`) gives HTTP 429 with `Retry-After`.
- Every route needs the server's `X-API-Key`, which is not a provider key.

## Consequences

- One extra network hop per call; the server and the phone are on the same tailnet.
- The app works with the VLM only when the server is reachable. Hazard warnings never wait on the network (invariant 6): a hazard starts from the assumed value, and only clearing it needs the VLM.
- Provider changes are server configuration only.
