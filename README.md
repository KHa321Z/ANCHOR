# ANCHOR

State-aware AR guidance for novice laptop repair, on a LiDAR iPhone. Final Year Project F26-151, FAST-NUCES Lahore.

- `PLAN.md`: what to build, in what order, and the decisions (Section 2.1).
- `AGENTS.md`: how to work in this repository, for people and AI agents alike.
- `docs/report/`: the design report, which defines the method.

| Folder | What it holds | Lane |
| --- | --- | --- |
| `core/` | AnchorCore: guidance logic in pure Swift, built and tested on Linux | CORE |
| `ios/` | The iPhone app, generated from `ios/project.yml` and built by macOS CI | IOS |
| `pyref/` | Python reference pipeline that runs on recordings; the oracle for the iOS port | REF |
| `ml/` | Datasets, training, evaluation and export | ML |
| `server/` | Server on the GPU PC: outlines, graph builder, VLM proxy | SRV, GR, VLM |
| `contracts/`, `config/` | Interfaces between lanes and every tunable value | BOOT |
| `docs/` | Report, decisions (ADRs), hardware, measurements, report deltas, risks | all |

The other folders are described in `PLAN.md` Section 4 and in their own README files.
