# eval/

Metrics, tuning and ablations over replays and bench sessions.

Lane: EV. Owner: H-SYS. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.

## Metrics from session logs (EV-01)

```
python -m anchor_eval.report --out <folder> \
    --session <replay log> <clips>/<clip_id>/events.jsonl \
    --session <another log>
```

Each `--session` is one C6 log and, optionally, the labels of the clip it replays: `events.jsonl` in the clip's own folder, as contract C4 defines it (`contracts/recording.md`). It writes `metrics.md` and `metrics.json`, both stamped with the configuration hash in the logs' headers, and refuses to pool logs with different hashes.

| Requirement | Needs labels | C4 events it reads |
| --- | --- | --- |
| NFR-01 hazard recall | yes | `hazard_start`, `hazard_end`, with the rule |
| NFR-02 next step latency | yes | `step_visible`, with the step |
| NFR-03 step recognition | yes | `step_visible`, with the step |
| NFR-09 VLM calls a minute | no | |
| NFR-10 warning latency | yes | `wrong_action_start`, with the step and the mistake kind |

The definitions are in `anchor_eval/metrics.py` and in every report. `notes/EV-01.md` says what they cannot show yet.
