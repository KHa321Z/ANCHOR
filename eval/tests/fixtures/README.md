# Synthetic fixtures (EV-01)

Written by hand to test the metrics. **No device, clip or app made these numbers, and no result may quote them.** Each folder has the C4 layout: `<clip_id>/events.jsonl` (labels), beside the C6 log of a pretended replay.

- `synthetic-clean/`: 120 s, six labelled steps: one confirmed by the VLM, one by a tap, one never recognised; one hazard.
- `synthetic-mistakes/`: 60 s, three staged wrong actions, the last with no warning; two hazards, the first warned about too late; one labelled step.

`tests/test_metrics.py` works each expected value out by hand.
