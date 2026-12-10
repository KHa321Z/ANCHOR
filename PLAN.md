# ANCHOR build plan

This file says what to build, in what order, who can do it, and what each piece of work must leave behind. It holds 102 tasks in 15 lanes, sized at 673 human hours.

- Design authority: the Deliverable III report in `docs/report/` (D19). If this plan and the report disagree, stop and raise it.
- Working rules for anyone (human or AI agent) who touches the repo: `AGENTS.md`.
- Background and reasoning: `docs/implementation-plan.md`. Where it differs from this file, this file wins.
- This file changes rarely. Live status is in GitHub Issues (one per task) and in `notes/`. Nobody edits this file to mark progress.

Last planned: 2026-11-11. Revised: 2026-11-12 (decisions D2, D3, D7, D9 and D11 to D14; review fixes; `ML-15` added). Revised: 2026-11-16 (D15 to D17: state reading, model split, tool model output; `REF-07` added; D18 proposed). Revised: 2026-12-08 (D19: Deliverable III is the design authority; report citations checked against it; Section 1 brought up to date from it. The team's answers of the same day: D10 rejected, so the app calls the VLM directly; screw reading reopened in D15; D18 left open; D20 proposed; a light-coloured cover added to D1's criteria; 2.3 corrected; the register of inconsistencies started in `docs/report-deltas.md`). Revised again: 2026-12-08 (the detector lab's findings added as prior evidence, Section 2.5, with notes on the task rows they affect and register entries INC-29 to INC-31; `VLM-01`, `VLM-03` and `IOS-12` rewritten for the direct VLM route, so `VLM-01` no longer waits for `SRV-01`). Revised: 2026-12-10 (gate G4 moved from `INT-02` to `ST-02`, and a freeze gate GF added on `INT-02`, so the two no longer wait on each other).

## 1. Where we are

As reported in Deliverable III (20 November 2026). Every number below is the report's, with the section it comes from. All timings are from a desktop workstation; nothing has been timed on the phone.

| Exists | State |
| --- | --- |
| Deliverable III report | The design authority (D19). Deliverable II's design (capabilities, requirements, procedure graph, gate, sequencer, recovery, trigger policy, architecture), revised, plus the FYP-I implementation (Chapter 7), the detector results (Chapter 9) and the FYP-II plan (Chapter 10) |
| Screw detector | YOLO26n at 1280 px, classes screw and screw hole. On a Dell laptop bottom cover (120 frames): 0.924 AP50 [0.901, 0.945] for screws, 0.823 for empty holes; 0.728 on the WEEE test. It found no screw on any frame of a silver cover (Table 9.3, Section 9.8) |
| Component detector | YOLO26n at 640 px, ten classes, trained on images from inside real laptops: 0.929 AP50 [0.890, 0.959] on a combined test of 210 images from four sources. On repair videos of three laptops not in training, judged by eye: precision 0.83, recall about 0.42 (Tables 9.4 and 9.6) |
| Tool detector | YOLO26n at 640 px: screwdriver, plastic pry tool, metal pry tool, tweezers. 0.810 AP50 [0.767, 0.864] on a combined test of 313 images; tools in use on the unseen videos were mostly missed (Sections 9.6 and 9.8) |
| Segmenter | MobileSAM: mask IoU 0.655 from exact boxes against 0.651 for SAM ViT-B, at 55 ms against 560 ms per image; not needed for screws, which get rings (Section 9.2) |
| Speed and export | CPU time through ONNX: 779 ms for the screw model, about 200 ms each for the other two. All three exported to ONNX; Core ML export is pending (Table 9.5, Section 7.1.4) |
| Reference code | A Python package that reads screw slots from the screw detector's boxes, finds tool tips, skips unchanged frames by SSIM and runs the gate of Algorithm 2, with 15 unit tests and untuned thresholds (Section 7.1.5). It is `pyref/` v0, imported by pull request #5 |
| Detector lab | Prior evidence, not from this repository: 20 trainings and 16 scoring-only runs on the RTX A4000, in a sandbox beside the FYP-I project, between 2026-11-19 and 2026-12-07. Its numbers are not yet reproduced by committed scripts; Section 2.5 summarises them and says which task reproduces each one the plan relies on |
| Concept demo | Click-through HTML over support footage. No perception (Section 7.1) |
| Not started | Registration, tracking, hand masks, the sequencer and recovery, the graph builder, the VLM adapter, the server, the app, bench recordings and test cases (Section 10.3) |

### Architecture in brief

- **App, on the iPhone.** Tier A runs every frame: ARKit pose and depth, mat pose, change check, hand mask, drawing. Tier B runs on changed frames: crop embeddings compared with stored references, the tool model, LiDAR depth checks, contacts, the gate. Then the sequencer, the trigger policy and the widgets.
- **Server, on the GPU PC.** Graph builder and stores, MobileSAM outlines, optional part localisation. This is tier C: events only.
- **Hosted VLM.** One narrow question per exception, also tier C. The app calls it directly (D10 rejected; report 6.3). The server calls it only to build graphs.
- An expected step never leaves the device.

## 2. Decisions and constraints

### 2.1 Decisions

| # | Decision | Status on 2026-12-08 | What it blocks |
| --- | --- | --- | --- |
| D1 | The three study laptops | Open. The team will send the model numbers; an agent then finds the manuals | Every task tagged LAPTOPS; `HW-02` |
| D2 | LiDAR device | iPhone 13 Pro Max | Nothing; it meets NFR-08 |
| D3 | macOS access | Decided 2026-11-12, for now: no Mac. CI builds the app on the public repository's free macOS runners, and it is sideloaded with a free Apple account. The paid Apple Developer Program is the fallback; see 2.2 | Every task tagged MAC, which is 153 of 673 hours |
| D4 | Movement widgets in 3D | Yes, in scope | - |
| D5 | Mat and anchoring | Decided here: printed marker mat, 6-DoF mat pose, the report's two homographies as fallback; see 2.4 | - |
| D6 | VLM providers | Chosen by measured cost and accuracy in `VLM-02` | In-session VLM calls, graph building |
| D7 | Server and GPU | One of two PCs, whichever is available: RTX 4070 Super (12 GB) or RTX A4000 (16 GB), behind a private tunnel. Never both at once; see 2.3. During the detector lab the A4000 ran at 98 °C with thermal slowdown and restarted uncleanly six times (2.5, L7; `docs/risks.md`) | - |
| D8 | FYP-II calendar | Starts early 2027. Phases 0 and A run before it | - |
| D9 | May the study use hand-reviewed graphs | Decided 2026-11-12: no, it is an extra step. The study uses built graphs as they are. Revisit only if `GR-06` shows that accuracy suffers | Study design |
| D10 | VLM calls go through the server, so API keys never ship in the app | Rejected 2026-12-08: the server hop only adds latency. The app calls the hosted VLM directly, as report 6.3 and Table 6.1 have it; the server still calls it to build graphs. Consequences: the VLM API key never enters the repository and is never built into the `.ipa`, because Actions artifacts on this public repository can be downloaded by any logged-in GitHub user; the key is entered on the phone and stored in the Keychain; the app writes the VLM fields of the session log (report Table 4.10). Register INC-06 | Nothing. `VLM-01`, `VLM-03` and `IOS-12` were rewritten for the direct route in the second revision of 2026-12-08 |
| D11 | Repository | Public, at `KHa321Z/ANCHOR`. Licence open (AGPL-3.0 is likely, because Ultralytics is AGPL-3.0). The report PDF goes in the repository | `BOOT-01` |
| D12 | Recording each study laptop to train its detector (enrolment) | Open. Decide once component fine-tuning has been tested in depth (`ML-07`, `ML-10`, `ML-11`). Until then enrolment is the working path. Lab evidence (2.5, L4) points the same way: nothing trained on the existing data beat the original component model, and the gap is on laptops not in training, which only new labelled frames from such laptops can close | Report deltas |
| D13 | Unseen laptop | A fourth laptop, from a maker not among the study laptops, is brought in when the unseen test is due. It is never recorded for training or tuning | `ML-10` |
| D14 | Agent workflow | Decided 2026-11-12: a task may start once its After tasks are merged, except after a gate; a new optional contract or configuration key needs one owner's approval. Recording days per laptop: open | `AGENTS.md` |
| D15 | State reading | Decided 2026-11-16: no trained per-state classifiers. Screws reopened 2026-12-08 (register INC-01): open, decided by experiment. The detector route (report 7.1.5.1: read each slot from the screw detector's `screw` and `screw hole` boxes) is being tried first; YOLO26-s and YOLO26-n trained on a large dataset still miss some screws, and low-rank adaptation, knowledge distillation and other methods are under test. If they do not close the gap, the fallback reads crops: change of the slot crop from its stored reference, plus a tool-contact event (tip in the slot, then lift); backup: a count of loose screws in the mat's screw-tray zone. What decides it: slot-level present/absent accuracy on held-out laptops, and the route's cost against the G0 budget. Either way a screw reading is as D20 defines. Memory and drives: crop change plus LiDAR depth (raised or out). Cover: rise of the face plane (LiDAR) plus a large change across the face; `released` is no longer read by the camera, and pry-tool contact at the seam covers prying. Battery connector: a change raises the question, the VLM always confirms, and a tap never clears the hazard. When signals disagree: the VLM on the crop, then a tap. More facts are recorded as inferred. Lab evidence (2.5, L5), which leaves this open: a warm-start fine-tune of the screw model at 1280 px overfit, and screw distillation was never run | `ML-04`, `ML-05`, `ML-08`, `ML-15`, `REF-04`, `REF-07`, `IOS-05` |
| D16 | Models | Decided 2026-11-16: kept separate. Screw detector (1280 px, once per face), part detector (640 px, once per interior face, trained per laptop while D12 is open), tool model (every changed frame), and one shared frozen crop embedder (MobileNetV3 class) for every change check. MobileSAM stays on the server. A merged model would run at 1280 px on every changed frame (about four times the cost), need every class labelled in every image, and tie the retraining of one model to the others. Re-checked 2026-12-08: this stands unless D15's detector route wins for screws and has to run on changed frames (register INC-01). The lab's best tool model is a YOLO26s, about four times the nano's compute on every changed frame (2.5, L1; register INC-29) | `ML-12`, `IOS-05` |
| D17 | Tool model output | Open: YOLO26n-seg or YOLO26n-pose (tip and handle keypoints). An ADR inside `ML-09` decides. The detector lab trained boxes only, so it says nothing about segmentation against pose. Model size (nano or small) is a separate open point, register INC-29 | `ML-09`, `DATA-04` |
| D18 | Part classes and face detection | Proposed 2026-11-16, not confirmed: add `wifi_card` and `sata_drive` to the part classes; decide which face is up by a rule over detections, not a model. Nothing in Section 8 depends on it yet. Re-checked 2026-12-08, still open (register INC-04): report Table 7.2 already has Wi-Fi card and HDD classes, but the component classes are detected poorly (recall about 0.42 on unseen laptops, report Table 9.6), and the battery connector is hard to detect. One idea under consideration: segment the laptop's interior first, then identify the segments | `ML-03` |
| D19 | Design authority | Decided 2026-12-08: the Deliverable III report (`docs/report/F26-151-D3.pdf`, 20 Nov 2026) replaces Deliverable II as the design authority. It keeps Deliverable II's section, table, algorithm and requirement numbers, adds NFR-10 and Chapters 7 to 10, and revises the text; the plan's citations were checked against it. The report deltas were re-checked against it on the same day (`docs/report-deltas.md`) | Nothing |
| D20 | What a screw reading is | Proposed 2026-12-08, not confirmed. It holds whichever route D15 settles on. The fastener fact has two values the camera reads, present and absent; there are no other screw-state classes. Each slot gets one reading per frame, with the evidence for present, the evidence for absent, the visible fraction (how much a hand or tool hides it) and the source (detector or crop). The report's third outcome, covered (5.4.2), becomes low visibility: no evidence either way, not a state. A missing detection is never evidence of absence; only an empty hole is (report 5.4.2). Captive screws never show an empty hole, so the user's tap confirms them: that is the report's `loosened` (Table 5.3, 5.4.5), a tap-only value, not a camera class. C9 and `AGENTS.md` invariant 15 follow it. Register INC-02 | `BOOT-03` (C2, C9), `ML-15`, `REF-04` |

Laptop criteria for D1: not Apple; two from one maker and one from another; available for the whole project with a spare bottom cover; a public service manual for the exact model number; an internal battery with a connector; between them a memory slot, an M.2 or 2.5-inch drive, and at least one screw hidden under a foot or label; and, if one can be obtained, a light-coloured bottom cover, a key test point for screw reading, since the screw detector found no screw on a silver cover (report 9.8, 9.9.2 and 10.2; register INC-03). The unseen laptop (D13) also needs a public service manual and an internal battery connector.

### 2.2 No Mac: what works

An iOS app can only be compiled and signed by Xcode on macOS. There is no way around that, but there are several ways to get macOS, and most of this project does not need it.

| Route | What it gives | Limits | Verdict |
| --- | --- | --- | --- |
| A used Apple-silicon Mac mini, or regular access to a lab Mac | Xcode, a debugger on the phone, Instruments, installs with a free Apple account (each lasts 7 days) | Cost or access | Best, but not available now |
| GitHub Actions macOS runners plus TestFlight | Builds, signs and delivers the app with no Mac | Needs the paid Apple Developer Program. No debugger, no Instruments. Every change costs a CI build | Works. The fallback if sideloading breaks; worth a second look before the study |
| Rented cloud Mac over remote desktop | The Xcode interface for signing setup and Reality Composer Pro | The phone cannot be plugged in, so installs still go through TestFlight | Occasional setup only |
| CI build plus Windows sideloading with a free Apple account | Installs a CI-built, unsigned app without the paid programme | Unofficial tool, 7-day expiry, at most three apps, no debugger | Chosen for now (D3) |
| macOS on non-Apple hardware | - | Against Apple's licence terms; unreliable with Xcode | Do not use |
| Switch to Android and ARCore | Builds on Windows and Linux | Contradicts NFR-08 and the LiDAR contact check; a redesign | Last resort |

CI cost: the repository is public (D11), and standard GitHub-hosted runners, macOS included, are free for public repositories. If it ever goes private on the free plan, macOS minutes count ten times, so the 2,000 free minutes become about 200.

Rules for the sideload route: use an Apple account made for the project, not a personal one; check that the tool supports the phone's iOS version, and do not update iOS during the project; re-install before each bench or study week, because an install lasts 7 days.

What needs no Mac at all: every Python package, `core/` (the Swift toolchain runs on Linux, WSL2 and Windows), assets (Blender), recordings (the Stray Scanner app writes RGB video, LiDAR depth, camera poses and intrinsics), Core ML export (Ultralytics supports it on macOS or x86 Linux, so use WSL2 or CI on a Windows PC), and checking USDZ assets (AR Quick Look on the phone).

The plan is built around this:

1. All guidance logic lives in `core/`, pure Swift, built and tested on Linux.
2. Every perception and registration algorithm is first written in `pyref/` and proven on recordings. The iOS code is a port with parity tests against it.
3. The Xcode project is generated from `ios/project.yml`, so project structure is edited as text.
4. A benchmark screen, a debug overlay and exportable logs replace the debugger.

Result: 520 of 673 hours carry no MAC tag. `HW-04` proves the D3 route with a hello-world install.

### 2.3 The server

Either PC is enough (D7). The server's work is light: MobileSAM for outlines, the graph builder (which mostly calls the hosted VLM), two small stores, and optionally one localisation model. In-session VLM calls go from the app to the hosted VLM and never pass through the server (D10 rejected).

- Software: Linux or WSL2, NVIDIA drivers, Python, FastAPI. No public IP and no router port forwarding.
- Exposure: Tailscale on the PC and on the iPhone. The phone reaches the PC from any network, nothing is open to the internet, and Tailscale provides the HTTPS certificate iOS expects. The free personal plan is enough. If an examiner's device must reach it without Tailscale, add Cloudflare Tunnel then.
- Keep an API key on every route regardless.
- Operations: the PC must be on and awake during sessions. Never train while a bench or study session is using the server. All FYP-I training ran on the RTX A4000 workstation, where two runs failed for lack of memory (report Table 7.1 and 10.3); the 4070 Super PC has not been used yet (register INC-05). The detector lab then lost about 60 GPU hours on the A4000 to overheating, unclean restarts and a sign-out, and a sync client wrote into the project folder (2.5, L7): long runs must checkpoint and resume, and no sync client may watch `data/`, `weights/` or `.env`.
- Only one PC is in use at a time, and `docs/hardware.md` names it. When access to one ends, `data/`, `weights/` and `.env` move to the other, and the manifest hashes are checked before work resumes.
- Every timing in a note names the PC it was measured on.
- If the server is unreachable, the app keeps working as the report specifies: cached graphs, boxes instead of outlines, hazard banners that stay up. VLM calls do not need the server.

### 2.4 The mat

The mat is a printed sheet that the laptop sits on, with square black-and-white markers at known positions. From any frame that shows a few markers, the app knows where the mat is in 3D and how large a millimetre is. That is what keeps widgets locked to screws while hands cover the laptop.

- `AS-01` generates the print file. Nothing to design by hand.
- A2 sheet, matte. A laptop outline in the centre, a ring of markers just outside it, four corner markers, and a marked screw-tray zone where removed screws are placed (D15).
- Print at 100% scale and check the printed 100 mm bar (`HW-03`). For early tests, print the tiled A4 version and tape it to a board.

### 2.5 Detector lab evidence (prior, not yet reproduced)

Between 2026-11-19 and 2026-12-07 a research sandbox on the RTX A4000 PC tried to improve the three FYP-I detectors, in two sessions (19 to 22 November and 3 to 7 December): 20 trainings (19 finished) and 16 scoring-only runs. Its report is kept by the team, outside this repository; its weights, data copies and run folders stay on that PC. It re-scored the three original models first and matched Deliverable III (tools 0.810, components 0.929, screws 0.924 AP50).

**Status of these numbers.** They come from the lab's own scripts, not from scripts committed here, so under `AGENTS.md` Section 11 they are prior evidence only. They may steer where a task starts; no note, result or report may quote them as this project's results until a committed script has produced them again. `ML-02` re-scores the lab's checkpoints that the plan relies on, and `ML-09` retrains the tool candidates. Every number below is AP50 with a 95% interval from 1,000 image-bootstrap resamples, compared with the original model by a paired bootstrap, as in report 7.1.3.

- **L1. Tools: what helped.**
  - The real failure is a tool held in a hand. The lab built a held-out hand-held screwdriver test from the Roboflow Universe set `interaction-detection` (3,056 frames, 930 with a held screwdriver). The original YOLO26n scores 0.223 on it; the original tools test has almost no held tools.
  - Best model: YOLO26s trained on `tools4d` (the original data, plus 1,311 hand-held screwdriver images, plus 2,847 images of hands holding other tools as negatives). Main test 0.852 (seed 42) and 0.828 (seed 7); hand-held 0.333 on both seeds; exported to ONNX, 0.856 and 0.333, so the export loses nothing. It costs about four times the nano's compute, on every changed frame (D16, register INC-29). Lab checkpoint: `best\tools_t_s_tools4d.pt`.
  - Best nano: YOLO26n on `tools4d`, distilled from a YOLO26s teacher. Hand-held 0.340 (seed 42) and 0.310 (seed 7), but main 0.830 and 0.780, so it is unstable across seeds. The lab report's summary says it loses about 0.010 on export, but its appendix marks that export run as stopped with no score, so the loss is unconfirmed (`ML-02`). On video it found screwdrivers lying flat in 1 of 14 frames, against 14 of 14 for the original. Lab checkpoint: `best\tools_t_n_tools4d_kd.pt`.
  - Merging the original nano and the distilled nano with weighted box fusion keeps the lying screwdrivers (main 0.839, hand-held 0.304), at two nano passes per frame. Its main-test gain is within seed noise (L3).
- **L2. Tools: what failed or is untested.**
  - Pasting real hand cut-outs over tools (3,048 copies) failed: main 0.782, hand-held 0.220. Fake grips do not look like real ones. This is evidence against hand-occlusion augmentation in `ML-09`; copy-paste of tools and the `AS-04` renders were not tested.
  - Test-time augmentation and two-model merges help, but cost several passes per frame.
  - Not done: a video check of the YOLO26s on lying screwdrivers; images of screwdrivers lying flat added to `tools4d`; Core ML export; any timing on the iPhone; deployment thresholds set on the exported model; segmentation or pose (D17).
- **L3. Method.**
  - Retraining the original tools recipe with only the seed changed moved the main test by −0.040 and the hand-held test by +0.032, both with intervals that exclude zero. The image bootstrap does not include training luck, so a single-run difference under about 0.04 proves nothing, however it is marked. Report 7.1.3 counts a difference as real when its paired interval excludes zero (register INC-30).
  - The `.pt` scores, in the lab and in Deliverable III, use YOLO26's one-to-many head with non-maximum suppression. The exported model that runs on the phone uses the one-to-one head without it. Exported, the original tools model scored 0.002 above its `.pt` and the original component model 0.001 above; the original screw model was not scored exported, and the distilled nano's export run stopped without a score. Score the exported model (register INC-31).
- **L4. Components.** The labelled test is saturated (about 0.93; two to five missed boxes per class), and nothing beat the original model by a margin that matters on the phone: YOLO26s, distillation, 832 px input and the distilled-COCO start stayed within noise, and test-time augmentation gained 0.008 (interval excluding zero) at several passes per frame. The real gap is laptops not in training (recall about 0.42 by eye on video, report Table 9.6), which only new labelled frames from such laptops can close. That is evidence for D12 and for `ML-10` and `ML-11`. The battery connector and segmenting the interior first (D18, register INC-04) were not tested. Starting point: the original component model (run D).
- **L5. Screws.** A warm-start fine-tune of the original model at 1280 px kept the main score (0.923) but overfit: worse on laptops not in training (Lenovo −0.062, WEEE −0.030). Tiling and test-time augmentation gave mixed results (Lenovo screws +0.030 and +0.047, but WEEE screws −0.030 with test-time augmentation and Lenovo holes −0.051 with tiling), and neither is a phone option. Screw distillation was never run, so D15 stays open. Starting point: the original screw model.
- **L6. Data.** New Roboflow Universe sets, each leak-checked by dHash against test and validation: `tools4` (all hand-held sets, including surgical tweezers, which hurt the tweezers class; its hand-held score is invalid because the test source leaked into training), `tools4c`, `tools4d`, `tools_handocc`, and the hand-held test. None has a dataset card with source and licence yet (`ML-01`).
- **L7. The GPU PC.** The A4000 reached 98 °C with thermal slowdown. There were six unclean restarts and a Windows Update restart, and a sign-out killed jobs; about 60 GPU hours were lost. The MEGA sync client starts at every boot and once wrote files into the FYP-I project folder, which is a risk to the rule that `data/` and `weights/` never leave the machine (`AGENTS.md` Section 10). Both are in `docs/risks.md`.

## 3. How the work is organised

Work is split into lanes. A lane owns folders, and only tasks in that lane change those folders. Lanes meet at the contracts in Section 5 and nowhere else. That is what lets several people and agents work at once.

| Lane | What it builds | Paths it owns | Human owner | Hours |
| --- | --- | --- | --- | --- |
| BOOT | Bootstrap | repo root, `contracts/`, `scripts/`, `.github/` | all three | 21 |
| HW | Hardware and accounts | `docs/hardware.md`, `docs/vlm-costs.md` | H-APP | 15 |
| CORE | Guidance logic (Swift, builds on Linux) | `core/` | H-SYS | 63 |
| ML | Models and datasets (Python) | `ml/` | H-ML | 84 |
| REF | Reference pipeline on recordings (Python) | `pyref/` | H-ML | 44 |
| SRV | Server | `server/` except the two folders below | H-SYS | 20 |
| GR | Procedure graphs | `server/graph_builder/`, `graphs/`, `resources/` | H-SYS | 47 |
| VLM | VLM prompts, answer lists and the server's adapter; the app's own client is `IOS-12` | `server/vlm/` | H-SYS | 17 |
| AS | Assets and mat | `assets/`, `tools/mat/`, `tools/blender/` | H-APP | 16 |
| DATA | Recordings and labels | `docs/recording/`, `data-manifests/` (raw data stays out of git) | H-ML | 70 |
| EV | Evaluation | `eval/`, `results/` | H-SYS | 28 |
| IOS | iOS app | `ios/` | H-APP | 123 |
| INT | Integration | no code of its own; fixes go to the owning lane | H-APP | 22 |
| ST | User study | `docs/study/` | all three | 58 |
| DOC | Reports | `docs/deliverables/` | all three | 45 |
| | **Total** | | | **673** |

Each lane also owns its own workflow files, `.github/workflows/<lane>-*.yml`, and the entry point that its stub target in the root Makefile calls (`AGENTS.md` Section 5).

Three human roles, placeholders until they are assigned to names: **H-SYS** (logic, server, graphs, evaluation), **H-ML** (models, data, reference pipeline), **H-APP** (iOS, assets, hardware). Each owner reviews and merges the work in their lanes.

**Who** column:

- **Agent**: an AI coding agent does the work end to end; the lane's human owner reviews and merges. 59 tasks, 344 hours of human time for specifying, reviewing and checking.
- **Pair**: a human at the keyboard or bench with an agent. 156 hours.
- **Human**: cannot be delegated: buying, printing, recording, auditing labels, the study. 173 hours.

**Needs** column, the hardware and access tags:

| Tag | Meaning |
| --- | --- |
| MAC | The CI build and sideload route (D3) |
| PHONE | The iPhone 13 Pro Max in hand |
| LAPTOPS | The study laptops in hand (D1) |
| KIT | The tool kit in hand |
| MAT | The printed mat |
| GPU | The active GPU PC (D7), one job at a time. `data/` lives there, so a GPU task can also read data |
| DATA | Reads recordings, datasets or manuals, which are not in git. It runs where `data/` is: the active GPU PC |
| KEYS | VLM API keys on the server, in its `.env`. The app's own key is not a KEYS tag: it is entered on the phone and kept in the Keychain (D10, `AGENTS.md` Section 10) |
| PEOPLE | Study participants |

An agent may write code for any tagged task. For GPU, DATA and KEYS it can also run the task when its session is on the active GPU PC (`AGENTS.md` Section 17). For the other tags, only a human with the hardware can close the task.

Review is the bottleneck, not writing. Each human keeps at most three agent pull requests open for review at a time.

## 4. Repository layout

```
anchor/
  PLAN.md  AGENTS.md  Makefile
  contracts/        C1 to C10: schemas, OpenAPI file, fixtures
  core/             AnchorCore Swift package (no Apple-only imports)
  ml/               datasets, training, evaluation, export
  pyref/            Python reference pipeline that runs on recordings
  server/           FastAPI app; graph_builder/ and vlm/ are separate lanes
  graphs/           built and reference procedure graphs
  resources/        index of manuals and guides (files stay out of git)
  assets/           USDZ and GLB models, manifest
  tools/            mat/ and blender/ generators
  ios/              project.yml, AnchorApp, AnchorAR, AnchorPerception
  eval/             metrics, tuning, ablations
  results/          metric files stamped with configuration and data hashes
  config/           anchor.default.json: every tunable value
  data-manifests/   file lists and hashes of datasets and recordings
  notes/            one hand-off note per finished task
  docs/             report/, decisions/, recording/, study/, deliverables/,
                    hardware.md, measurements.md, report-deltas.md, risks.md,
                    implementation-plan.md
  scripts/          repo tooling
```

Datasets, recordings, model weights and API keys never enter git.

## 5. Contracts

`BOOT-03` writes these first. After that, a change to an existing field goes through a pull request that touches `contracts/` alone, bumps its version, and is approved by every lane owner who uses it. A new optional field or key may go in the task's own pull request with one owner's approval (D14).

| # | Contract | File | Used by |
| --- | --- | --- | --- |
| C1 | Procedure graph: schema from report Section 4.9, plus the structured motion field | `contracts/graph.schema.json` | CORE, GR, IOS |
| C2 | Observations: fact readings with scores and hidden share, the source of each reading (change, contact, depth, tray, VLM or tap; for a screw slot, detector or crop, as D20 defines), contacts, registration trust, timestamps | `contracts/observations.schema.json` | REF, CORE, IOS, EV |
| C3 | Configuration: every setting in report Table 6.3, with provisional values | `config/anchor.default.json` and its schema | all |
| C4 | Recording: a clip folder with RGB, depth, poses, intrinsics, events, metadata, and an optional occluder mask. Stray Scanner clips convert into it | `contracts/recording.md` | DATA, REF, IOS, ML |
| C5 | Server API: graphs, outlines, configuration. In-session VLM calls do not pass through it (D10 rejected) | `contracts/server.openapi.yaml` | SRV, GR, VLM, IOS |
| C6 | Session log: one JSON line per event. The app writes the VLM fields of report Table 4.10 (model, prompt version, latency) for each call it makes | `contracts/log.schema.json` | CORE, EV, IOS |
| C7 | Model card: name, input size, classes, output decoding, export settings | `contracts/model-card.schema.json` | ML, REF, IOS |
| C8 | Asset manifest: tool names, the detector class of each tool (C9), files, tip offset, allowed motions | `contracts/asset-manifest.schema.json` | AS, GR, IOS |
| C9 | Class sheet: component and tool classes with one definition each, plus the names of the change signals (D15). A screw is present or absent and nothing else, with no other screw-state classes (D20) | `contracts/classes.yaml` | ML, DATA, REF |
| C10 | Widget commands: what the trigger policy hands the renderer | `contracts/widget-commands.schema.json` | CORE, IOS |

`BOOT-03` also answers, in its list of open questions, four report points that every agent would otherwise stop on:

1. A step's hazard note is shown as W5 (report 5.9.1), and any W5 dims the other widgets (6.6.1). Say what is dimmed during such a step and what confidence the note carries.
2. Whether an unknown frame ends a gate run or only pauses it (report Table 5.15). Make it a configuration option.
3. Whether "every step before the cover refit must be done" (report 5.2.3) is a precondition in the graph or a rule in the sequencer.
4. How the graph's 0-to-1 layout becomes millimetres on the face.

## 6. Where to start

1. **Today, humans, all at once.** Start `HW-01` (laptops), `HW-04` (build and sideload test), `HW-05` (server PC), `HW-06` (VLM keys), `HW-07` (Stray Scanner test clip), `HW-08` (phone mount). None depends on anything.
2. **Today, one human with an agent.** `BOOT-01`, the repository skeleton.
3. **Next, in parallel.** Agents take `BOOT-02`, `BOOT-04` and `AS-01`. One human pairs on `BOOT-03`, the contracts. All three humans review it. Nothing in Phase A starts before it merges.
4. **The first wave.** When `BOOT-03` merges, nine tasks open at once: `CORE-01`, `CORE-03`, `CORE-11`, `ML-01`, `SRV-01`, `AS-02`, `AS-03`, `EV-01`, `DATA-01`. They sit in different lanes, or in separate modules of one lane. `REF-01` joins them as soon as the `HW-07` test clip exists, and `VLM-01` as soon as `HW-06` has the keys.
5. **Then follow each lane downward.** Section 8 lists every lane in order; Section 9 shows what can run together.
6. **When the mat is printed and laptop 1 is in hand.** Record `DATA-02`. That unlocks registration (`REF-03`), enrolment (`ML-07`) and the first end-to-end replay (`REF-05`).
7. **Gate GA** closes Phase A. Only then is on-device work worth starting.

```mermaid
flowchart LR
  BOOT[Phase 0<br/>bootstrap and contracts] --> CORE[core: logic]
  BOOT --> ML[ml: models]
  BOOT --> SRV[server, graphs, VLM]
  BOOT --> AS[assets and mat]
  HW[hardware: laptops, mat, kit] --> REC[recordings]
  AS --> REC
  ML --> REF[pyref: reference pipeline]
  REC --> REF
  CORE --> GA{GA<br/>offline proof}
  REF --> GA
  GA --> B[Phase B<br/>device bring-up]
  MAC[macOS route] --> B
  B --> G0{G0<br/>device timing}
  G0 --> C[Phase C<br/>tap slice, camera slice]
  SRV --> C
  C --> D[Phase D<br/>full system]
  D --> E[Phase E<br/>tune, pilot, study, report]
```

## 7. Phases and gates

| Phase | Content | Hours | Tasks |
| --- | --- | --- | --- |
| 0 | Bootstrap, hardware and accounts | 38 | 13 |
| A | Work that needs no Apple build tools | 285 | 53 |
| B | Device bring-up | 53 | 7 |
| C | Slices | 47 | 6 |
| D | Full system | 132 | 14 |
| E | Tune, study, report | 118 | 9 |

Phases are a calendar view. They are not a fence and not a label on a task: a task may start as soon as its After tasks are merged and any gate before it has passed, whatever phase it was planned in. The aim is to finish as much as possible before FYP-II.

Phases 0 and A run before FYP-II. Phases B to E map onto its sixteen weeks: B in weeks 1 to 2, C in weeks 3 to 6, D in weeks 7 to 10, E in weeks 11 to 16. If the macOS route is ready early, start Phase B early.

| Gate | Closes | Passes when | If it fails |
| --- | --- | --- | --- |
| GA | Phase A | `REF-05`: on laptop 1's two clean-run clips, the offline pipeline recognises at least 90% of steps | Fix perception in `pyref/` first. Do not port a pipeline that does not work offline |
| G0 | Phase B | `IOS-05`: the tool model plus the crop embeddings together take at most 150 ms per processed frame on the iPhone 13 Pro Max | Fewer crops per batch, smaller tool model, lower processing rate |
| G1 | Phase C, first half | `IOS-11`: a person completes laptop 1's storage task guided by taps; rings within 5 mm of the screws | Fix registration and rendering before adding the camera |
| G2 | Phase C | `IOS-13`: the same task driven by the camera meets NFR-02 (next step within 2 s, 95th percentile) on the bench; `ML-07` at 0.85 AP50 or better | Hold scope at one laptop and one task until it passes |
| G3 | Phase D | `INT-01`: three laptops by three tasks run on the bench with all six widgets | Cut optional items first: `SRV-05` and FR-17 (which has no task yet). `GR-07` is not optional: FR-21 is a Must |
| GF | Tuning, before the test split | `INT-02`: the bench session is done, a human has checked it on the bench, and the configuration hash recorded in its note is final | Finish the bench session. Do not run the test split |
| G4 | Before the main study | `ST-02`: the pilot shows novices make mistakes with the manual alone; `EV-05` reports every NFR on the test split | Choose a harder task or laptop (report risk R-04) |

A gate's gate task is the first task named in its **Passes when** cell. A gate has passed only when a human adds the `gate-passed` label to the gate task's issue. Tasks after a gate are not ready until then (`AGENTS.md` Section 3).

GF and G4 were one gate, G4, on `INT-02`, until 2026-12-10. That gate could only pass once `EV-05` and `ST-02` were done, but both waited for it, so neither could ever start. The configuration freeze now has its own gate, GF, on `INT-02`. `INT-02` needs the Mac, the phone and the laptops, so its pull request may merge before its bench session is over (`AGENTS.md` Section 12), and the test split is run once, on the final configuration (`AGENTS.md` Section 10). `EV-04`, `EV-05` and `ST-02` therefore wait for GF, and `EV-05` runs on the configuration hash that `INT-02` recorded. G4 is on `ST-02`, which runs alongside `EV-05`: a human adds `gate-passed` to the issue of `ST-02` once the pilot and `EV-05` are both done. Only the main study (`ST-03`) and what follows wait for G4.

## 8. Tasks

Columns: **Who** and **Needs** as in Section 3. **After** lists the tasks that must be merged first. **h** is human hours. **Done when** is the acceptance test. **Record** is what the hand-off note must contain beyond the standard template.

Acceptance numbers are this plan's proposals, not report requirements, except where a requirement ID is quoted.

### BOOT: Bootstrap

Paths: repo root, `contracts/`, `scripts/`, `.github/`. Human owner: all three. Lane total: 21 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `BOOT-01` | Repository skeleton: folders from Section 4, ignore rules, PR template, CODEOWNERS (lane paths to owners, filled in when the roles have names), `.gitattributes` with the union merge rule for the three shared docs, `notes/`, `docs/decisions/`, this file, AGENTS.md, `docs/implementation-plan.md`, the report PDF under `docs/report/` | Pair | - | - | 3 | Skeleton on `main`; branch protection on; a pointer file for any tool that expects a different name than AGENTS.md | ADR: the repository is public (D11); the licence is still open |
| `BOOT-02` | Makefile and Linux CI: every target in `AGENTS.md` Section 6, the later ones as stubs that call a lane-owned entry point; `make ci-<lane>`; `scripts/check_pr.py` (lane paths from the branch name, forbidden imports in `core/`, threshold literals, note present, no data or weights) | Agent | - | BOOT-01 | 5 | CI is green on placeholder tests for the Swift package and the Python packages (`ml/`, `pyref/`, `server/`, `eval/`, `tools/`); `check_pr.py` fails a pull request that breaks a rule | Pinned tool versions |
| `BOOT-03` | Contracts v0 (C1 to C10, Section 5) with fixtures | Pair | - | BOOT-01 | 12 | Every schema validates its fixtures in CI; all three humans approve the PR | One ADR per non-obvious choice; the four points under the table in Section 5 answered; a list of the questions still open |
| `BOOT-04` | `scripts/sync_issues.py`: one GitHub issue per task in this file, labelled by lane, wave and hardware tags; it also sets a `ready` label on a task whose After tasks are merged and whose gates have passed | Agent | - | BOOT-01 | 1 | Every task ID has an issue; re-running the script changes nothing | - |

### HW: Hardware and accounts

Paths: `docs/hardware.md`, `docs/vlm-costs.md`. Human owner: H-APP. Lane total: 15 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `HW-01` | Choose the three laptops and get spare bottom covers | Human | - | - | 3 | `docs/hardware.md` lists exact model numbers, service-manual links, screw types, and whether the battery has an internal connector | How each laptop meets the criteria in Section 2.1 |
| `HW-02` | Buy two identical tool kits | Human | - | HW-01 | 1 | Kits in hand; a photo and caliper measurements of each tool in `docs/hardware.md` | Measurements (they feed AS-02) |
| `HW-03` | Print the mat on matte stock at 100% scale; record a 30-second moving clip of the empty mat, and one with hands over some markers | Human | PHONE | AS-01, HW-07 | 1 | The printed 100 mm bar measures 100 mm within 0.5 mm; both clips hold the files `HW-07` lists | Measured bar length; print shop settings |
| `HW-04` | Prove the D3 route (Section 2.2): a hello-world app built by CI on the public repository and sideloaded from Windows with a project Apple account | Human | PHONE | - | 3 | ADR merged; the hello-world build runs on the iPhone 13 Pro Max | ADR; tool and iOS version; minutes per build and install; what failed, if anything |
| `HW-05` | Prepare the active GPU PC (D7) as the server: Linux or WSL2, NVIDIA drivers, Tailscale on the PC and the iPhone; write the steps for handing over to the other PC. Check the PC's cooling under a long training load, stop Windows Update restarts and sign-outs from killing jobs, and make sure no sync client (the A4000 PC starts MEGA at boot) watches `data/`, `weights/` or `.env` (2.5, L7) | Pair | GPU | - | 4 | The iPhone, on mobile data, loads an HTTPS hello page served from the PC | Which PC is active; OS, RAM, how the PC is kept awake; GPU temperature under a long training load; the sync clients found and what was done about them; the GPU lock file path, the session calendar and the handover steps (sync `data/`, `weights/` and `.env`, then check the manifest hashes), all in `docs/hardware.md` |
| `HW-06` | VLM accounts, API keys, a monthly spending cap and a call budget for each KEYS task; server keys only in `.env` on the server; the app's key is entered on the phone once the app exists and kept in its Keychain, never in the repository or an app build (D10) | Human | - | - | 1 | A test call succeeds from the server for each candidate provider | Current prices, the cap and the per-task budgets in `docs/vlm-costs.md` |
| `HW-07` | Install Stray Scanner; record and transfer a 30-second test clip, plus a short clip of a hand and a tool hovering and touching at 1, 3 and 5 cm over any laptop (an early look at report risk R-09) | Human | PHONE | - | 1 | The clip folder has `rgb.mp4`, `depth/`, `odometry.csv` and `camera_matrix.csv` | Transfer method that worked; whether hovering and touching look different in the depth files |
| `HW-08` | Phone mount over the mat (overhead arm or gooseneck) | Human | PHONE | - | 1 | Both hands are free; the whole laptop and at least four mat markers are in view | Camera height and what is in view |

### CORE: Guidance logic (Swift, builds on Linux)

Paths: `core/`. Human owner: H-SYS. Lane total: 63 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `CORE-01` | Graph model with Codable structs; fact kinds and action types as enums (report Tables 5.3, 5.4) | Agent | - | BOOT-03 | 4 | Fixture graphs round-trip through JSON unchanged | - |
| `CORE-02` | Validator (report Algorithm 1), code-added structure (reversal steps, reassembly phase, safety rules, pending fixes), and the `anchor-validate` command | Agent | - | CORE-01 | 9 | The valid fixture passes; one broken fixture per error kind fails with that error | Any rule in the report that proved ambiguous |
| `CORE-03` | Gate (report Algorithm 2, Section 5.5) | Agent | - | BOOT-03 | 6 | Synthetic score traces behave as specified: flicker, occlusion, slow change, skipped frames | - |
| `CORE-04` | Sequencer, state and labels, including dismissal of a W6 (FR-11) (report Section 5.6) | Agent | - | CORE-01, CORE-03 | 10 | One scripted scenario per label passes; only the sequencer writes the state | - |
| `CORE-05` | Recovery planner, path length at most 6 (report Section 5.7) | Agent | - | CORE-04 | 6 | Each kind of mistake in report Table 5.8 yields the fix that table names: a searched path for a transposition caught as it starts, a damage check, a pending entry, a typed fix from the mocked VLM, or the right tool | - |
| `CORE-06` | Hazard rules, trigger policy and widget commands (C10) | Agent | - | CORE-04 | 6 | Table-driven tests cover the three thresholds, the priority order and the four-widget limit | - |
| `CORE-07` | Timers, VLM request and answer types, cooldown, rate limiter and urgency order (report 5.8.5) (logic only) | Agent | - | CORE-04 | 4 | Simulated-clock tests: stall 45 s, heartbeat 40 s, at most three calls per minute, waiting calls leave in urgency order | - |
| `CORE-08` | Session log writer (C6) | Agent | - | CORE-01 | 2 | Log lines validate against the schema | - |
| `CORE-09` | `anchor-replay` command: graph plus observations (and taps) in, log and widget timeline out | Agent | - | CORE-05, CORE-06, CORE-07, CORE-08 | 5 | Identical output on repeated runs over fixture streams | - |
| `CORE-10` | Scenario suite, including the demo's step-3 case (screws removed before the cable) | Agent | - | CORE-09 | 6 | All scenarios run in CI | Scenarios that exposed a gap in the report's rules |
| `CORE-11` | Tracker in pure Swift, in the style of ByteTrack | Agent | - | BOOT-03 | 5 | Identities match a reference ByteTrack run on at least 95% of fixture frames | Identity switches per minute on the fixtures |

### ML: Models and datasets (Python)

Paths: `ml/`. Human owner: H-ML. Lane total: 84 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `ML-01` | Dataset tooling: converters, manifests with hashes, split-by-source enforcement, class sheet (C9) | Agent | DATA | BOOT-03 | 5 | Existing screw and component sets load through the tooling; a frame-level split is rejected | Dataset cards with source and licence, including the optional pre-training sets noted on 2026-11-16: Roboflow `presence_absence`, the Fraunhofer connector set (Zenodo record 18267392) and BusyHands; and the detector lab's Roboflow Universe sets (2.5, L6): `tools4`, `tools4c`, `tools4d`, `tools_handocc` and the hand-held screwdriver test from `interaction-detection`. Licences differ from one Universe project to the next, so each card names its project and licence, and says whether any image comes from iFixit (`AGENTS.md` Section 10) |
| `ML-02` | Evaluation harness: AP50, bootstrap intervals, per class and per source, paired tests. It also scores an exported model (ONNX, the one-to-one head the phone runs) beside its `.pt`, and reports a seed repeat next to the image-bootstrap interval (2.5, L3; registers INC-30, INC-31). Re-score the detector lab's checkpoints that the plan relies on (2.5): the original tools model and the two `tools4d` candidates of L1, both seeds, on the tools test and the hand-held test, `.pt` and exported; the tools recipe retrained on seed 7; the pasted-hands run of L2; the merge of two nanos of L1; the component alternatives of L4 against the original component model; the screw fine-tune of L5 on the Lenovo and WEEE tests | Agent | GPU | ML-01 | 5 | Reproduces the phase-2 screenshots: YOLO26n screws 0.734 and the component table | Any number that does not reproduce, and why. Each lab number re-scored, beside the lab's value, marked reproduced or not |
| `ML-03` | Relabel the 176 component test images; add SSD and battery-connector classes; one definition per class. The detector lab found the current test saturated (about 0.93, two to five missed boxes per class), so it no longer ranks models, and it did not test the battery connector (2.5, L4) | Pair | DATA | ML-01 | 4 | Every visible part is boxed; class sheet updated | AP before and after, standard and federated |
| `ML-04` | Crop change detector v0 (D15): a frozen embedder (MobileNetV3 class) and the distance of a crop to its stored reference; tested on Lenovo head and hole pairs and on pasted occluders | Agent | GPU | ML-01 | 5 | AUROC of change against no change reported on a held-out source | Score distributions; a sheet of failure crops; the embedder chosen |
| `ML-05` | Laptop screw detector: fine-tune YOLO26n from the WEEE checkpoint. Compare against the original screw model on laptops not in training: in the detector lab a warm-start fine-tune at 1280 px kept the main score but lost on the Lenovo and WEEE tests (2.5, L5). Tiling and test-time augmentation are not phone options | Agent | GPU | ML-02 | 4 | AP50 with interval on held-out laptop screws | Recall on recessed and dark-on-dark screws |
| `ML-06` | Enrolment tool: one click per clip, video-segmenter propagation, boxes and masks, review export | Agent | GPU | ML-01 | 8 | A 60-second clip is labelled with at most five minutes of human time | Minutes of human time per clip |
| `ML-07` | Enrol laptop 1's components and fine-tune YOLO26n, starting from the original component model (run D): in the detector lab nothing trained on the existing data beat it (2.5, L4) | Pair | GPU LAPTOPS | ML-06, DATA-03 | 4 | AP50 at least 0.85 on a held-out recording day | AP per class |
| `ML-08` | State readers (D15): change from the stored reference with the shared embedder, plus LiDAR depth for raised or out and for cover lift; no per-kind classifiers | Agent | GPU | ML-07, ML-12 | 6 | F1 at least 0.90 for changed against unchanged on a held-out recording day; the battery connector is routed to the VLM; the `ML-07` detector exported with the `ML-12` command and a model card | Which states still need the VLM |
| `ML-09` | Tool model: YOLO26n-seg or YOLO26n-pose (tip and handle keypoints), chosen by an ADR in this task (D17); copy-paste and synthetic augmentation. Start from the detector lab's findings (2.5, L1 and L2): train on `tools4d`, if its `ML-01` dataset card allows, plus this project's tool clips; compare a YOLO26s variant and the distilled nano with the nano (register INC-29, open: the ADR and `IOS-05`'s G0 timing decide it); add images of tools lying flat; drop pasted hands, which failed in the lab, and keep the `AS-04` renders only if they measure better. Train each candidate on two seeds and score it exported (INC-30, INC-31) | Agent | GPU KIT | ML-06, DATA-04, AS-04, ML-12 | 12 | AP50 at least 0.90 per class; median tip error at most 5 mm; plastic and metal confused in at most 5% of confident detections; exported with the `ML-12` command and a model card | ADR: segmentation or pose, and nano or small; tip error distribution; hover-against-touch separation; AP50 on the hand-held screwdriver test; lying-flat screwdrivers found on video; both seeds; exported against `.pt` |
| `ML-10` | Enrol laptops 2 and 3; leave-one-laptop-out study with augmentation; a test on the unseen laptop (D13) once it arrives | Pair | GPU LAPTOPS | ML-07, DATA-06, ML-12 | 8 | A curve of unseen-laptop AP50 against the number of training laptops; the models for laptops 2 and 3 exported with model cards | The result, whichever way it goes; it feeds D12. The detector lab expects new labelled frames from unseen laptops, not more training on the same data, to close the gap (2.5, L4) |
| `ML-11` | Compare large localisation models on the relabelled test set | Agent | GPU KEYS | ML-03, HW-06 | 8 | A table of model by AP50, latency and cost. Its gate: every task-relevant part is localised in at least 80% of registration attempts on a laptop not in training | Whether perception can work without enrolment; it feeds D12. The detector lab found the gap on laptops not in training untouched by more training on the same data (2.5, L4) |
| `ML-12` | Export command (`make export`): any model to ONNX and Core ML on x86 Linux, with a model card (C7). Run it on the screw detector, and on stand-ins for the tool model and the crop embedder (the embedder itself once `ML-04` has chosen it), so that G0 can be timed. The tool stand-ins are the detector lab's nano and YOLO26s checkpoints (2.5, L1), so G0 times both sizes (register INC-29). Score each export with the `ML-02` harness, and set its deployment thresholds on the exported model (INC-31). The lab never tried Core ML export | Agent | GPU | ML-04, ML-05 | 4 | ONNX and PyTorch disagree on at most 1% of 200 inputs | Input size, classes and decode steps per model; exported AP50 beside `.pt` AP50 |
| `ML-13` | Calibration (D15): tune the change thresholds (embedding distance, depth difference) and the rule that fuses the signals, then propose `c_high` and `c_low`; temperature scaling for the tool model only | Agent | DATA | ML-04, ML-08, ML-09 | 4 | Reliability diagrams committed | Proposed values in `docs/measurements.md` |
| `ML-14` | MobileSAM on components | Agent | GPU | ML-07 | 2 | Mask IoU on 100 reviewed component masks | - |
| `ML-15` | Screw-fact fusion on the study laptops (D15): slot change, tool event and tray count together decide present or absent. A crop classifier is the fallback, with no hours here (added 2026-11-12, repurposed 2026-11-16) | Agent | DATA | ML-04, REF-03, DATA-02 | 5 | Screw facts scored on a held-out recording day; false hole readings counted per clip | Every false hole reading: one would unlock prying early |

### REF: Reference pipeline on recordings (Python)

Paths: `pyref/`. Human owner: H-ML. Lane total: 44 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `REF-01` | Recording loader, Stray Scanner converter to C4, sync check, viewer | Agent | DATA | BOOT-03, HW-07 | 5 | The test clip loads; RGB, depth and pose line up within one frame | RGB resolution and frame rate of the clips |
| `REF-02` | Mat pose: ArUco detection and pose solve in the odometry world frame | Agent | DATA | REF-01, HW-03 | 8 | Median reprojection error of mat corners at most 2 px on a moving clip | Jitter when markers are partly covered |
| `REF-03` | Face plane, rigid 2D registration with RANSAC, slot projection, drift metric, on the cover face (the interior face comes in `REF-04`) | Agent | DATA | REF-02, ML-05, DATA-02 | 10 | Sticker reprojection error: median at most 3 mm, 95th percentile at most 5 mm | `min_inliers` and `max_error` values that worked |
| `REF-04` | Perception runner that writes observations (C2): change and depth readings for slots, cover and components, each with its source; interior-face registration from the `ML-07` landmarks; an occluder mask for the hidden share; SSIM skip | Agent | DATA | REF-03, ML-08, ML-15 | 8 | Observations validate against C2 on three clips | Per-stage time per frame on the PC; ADR naming the offline occluder source (for example height above the face plane from depth, or an open hand model) |
| `REF-05` | End-to-end replay: recording to observations to `anchor-replay` to metrics | Agent | DATA | REF-04, REF-07, CORE-09, EV-01, GR-03 | 4 | Both clean-run clips of laptop 1 yield a step-recognition report (gate GA) | The first end-to-end numbers; which VLM answers were scripted |
| `REF-06` | Add tools, tips and contacts to the runner (LiDAR height against the face plane); tool-contact events also feed the screw-removal inference (D15) | Agent | DATA | REF-04, ML-09 | 5 | On the staged hover and touch clips, touches are found and hovering hands raise no contact | `h_touch` and `min_time` values that separated hover from touch |
| `REF-07` | Tray-zone screw count (the screw detector run on the tray region) and the cover check from the rise of the face plane (D15) (added 2026-11-16) | Agent | DATA | REF-03, ML-08, ML-15 | 4 | On laptop 1's clips the tray count matches the screws placed in the tray, and the cover check fires on the cover-lift clips and not on the hands-over clips | Miscounts and false cover readings, with their cause |

### SRV: Server

Paths: `server/` except the two folders below. Human owner: H-SYS. Lane total: 20 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `SRV-01` | FastAPI skeleton per C5: API-key check, configuration service, health, mocked tests | Agent | - | BOOT-03 | 5 | Contract tests pass against the OpenAPI file | - |
| `SRV-02` | Segmentation service (MobileSAM): crop and box in, mask and refined box out | Agent | GPU | SRV-01 | 4 | Returns a mask for fixture crops; 95th-percentile latency logged | Latency on the GPU PC |
| `SRV-03` | Resource store and versioned graph store | Agent | - | SRV-01 | 4 | A saved graph is never overwritten; versions list correctly | - |
| `SRV-04` | Deploy on the GPU PC behind Tailscale HTTPS; smoke test from the iPhone | Pair | GPU PHONE | SRV-02, HW-05 | 3 | Round trip from the phone on mobile data | Round-trip latency for one outline |
| `SRV-05` | Localisation service (only if ML-11 passes its gate) | Agent | GPU | SRV-01, ML-11 | 4 | Whole-face boxes returned for a test image | - |

### GR: Procedure graphs

Paths: `server/graph_builder/`, `graphs/`, `resources/`. Human owner: H-SYS. Lane total: 47 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `GR-01` | Seed the resource store: manual pages as text and images (a development model first, then the three laptops). An agent finds the manuals from the model numbers the team supplies (D1) | Pair | DATA | SRV-03 | 4 | Resources stored with type, source and model number | Source and terms of each resource |
| `GR-02` | Validator bridge: the server calls `anchor-validate`, or a Python twin runs against the same fixtures | Agent | - | CORE-02 | 5 | The server validates a graph; ADR records the choice | ADR |
| `GR-03` | First reference graph, written by hand: laptop 1, storage task | Pair | LAPTOPS | CORE-02, HW-01 | 4 | Passes `anchor-validate`; checked against the manual and the physical laptop | Fields that were hard to fill from the manual |
| `GR-04` | Extraction prompts, schema-constrained output, retry loop on validator errors, structured motion field, tool names from the asset manifest; every call goes through the `VLM-01` adapter | Agent | KEYS | GR-01, GR-02, VLM-01, HW-06 | 10 | A graph for the development model passes validation within three retries | Tokens and cost per build; common extraction errors |
| `GR-05` | The other eight reference graphs: built by GR-04, then reviewed by hand | Pair | LAPTOPS KEYS | GR-04, GR-03 | 13 | Each graph checked against the manual and the physical laptop | Corrections made by hand, by kind |
| `GR-06` | Builder evaluation against the nine references | Agent | KEYS | GR-05 | 5 | Step recall, exact screw counts, repeatability over three runs | The number report risk R-05 asks for. The study uses built graphs as they are (D9); say so plainly if this number argues against that |
| `GR-07` | Automated resource search (FR-21, a Must), and the FR-03 path: when nothing is found for the exact model, widen the search to related models; the builder judges whether what was found is enough, never adapts another device's procedure, and marks the graph lower confidence or refuses (report 5.3.5) | Agent | KEYS | GR-04 | 6 | Finds the service manual for each study laptop from the model number alone; for a model with no manual, returns a lower-confidence graph or a refusal with its reason | - |

### VLM: VLM adapter

Paths: `server/vlm/`. Human owner: H-SYS. Lane total: 17 h.

The app calls the hosted VLM directly; the server calls it only to build graphs (D10 rejected, register INC-06). This lane owns what both sides share: the prompt files and the allowed answer lists, one per request reason, which the app bundles at build time so that in-session calls never need the server (2.3). It also owns the server's adapter, used by the graph builder and for comparing providers offline. The app's client is `IOS-12`.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `VLM-01` | VLM prompts and the server's adapter: one prompt file and one allowed answer list per reason in report Table 5.9, plus task matching (FR-01) and graph building; request and answer fixtures for each reason; a Python adapter for graph building and offline comparison, with a mock and two providers chosen by configuration (C3 `vlm.*`, invariant 12). The server never relays in-session calls | Agent | KEYS | BOOT-03, HW-06 | 6 | The same test suite passes against the mock and both providers; the fixtures for each reason are committed for the app's client (`IOS-12`) | - |
| `VLM-02` | Compare candidates on 150 bench crops: accuracy, latency, cost per call (battery-connector and latch crops among them) | Pair | KEYS DATA | VLM-01, DATA-05 | 6 | A fast slot and a strong slot chosen | Cost per session at three calls a minute; latency measured from the server PC, not the phone (`IOS-12` measures the phone's) |
| `VLM-03` | Versioned prompt files for every in-session reason and for graph building, in the one place the app bundles them from (`IOS-12`), replay tests, confidence calibration | Agent | KEYS | VLM-02 | 5 | Recorded request and answer pairs replay in CI without network, through the server's adapter, and are committed as fixtures for the app's client | - |

### AS: Assets and mat

Paths: `assets/`, `tools/mat/`, `tools/blender/`. Human owner: H-APP. Lane total: 16 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `AS-01` | Mat generator: A2 PDF, a tiled A4 variant, marker map in millimetres, 100 mm scale bar, screw-tray zone (D15) | Agent | - | BOOT-01 | 2 | PDF and marker map generated from one command | Marker dictionary, sizes and layout |
| `AS-02` | Procedural tool models to USDZ and GLB, manifest (C8), automatic checks | Agent | - | BOOT-03 | 6 | Each model: origin at the tip, +Y along the axis, real size, under 5,000 triangles | Dimensions used (nominal until HW-02) |
| `AS-03` | Motion and marker assets: arrows, pry wedge, ring, tick, badge, hazard glyph | Agent | - | BOOT-03 | 3 | All listed in the manifest and built by the same command | - |
| `AS-04` | Synthetic tool renders with masks | Agent | - | AS-02 | 4 | 1,000 rendered images with masks in the dataset format | - |
| `AS-05` | Open each USDZ in AR Quick Look beside the real tool | Human | PHONE KIT | AS-02, HW-02 | 1 | Size and shape match by eye | Corrections fed back to AS-02 |

### DATA: Recordings and labels

Paths: `docs/recording/`, `data-manifests/` (raw data stays out of git). Human owner: H-ML. Lane total: 70 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `DATA-01` | Recording protocol: shot lists for sets A to E, consent form, clip naming | Pair | - | BOOT-03 | 3 | `docs/recording/protocol.md` approved by all three humans | - |
| `DATA-02` | Laptop 1 perception recordings: screws in, out and half out; each component state; drift clips with stickers; two clean runs of the storage task; screws placed in the tray; the cover lifted; hands and tools passing over slots (for the false-change rate) | Human | LAPTOPS MAT PHONE | DATA-01, HW-01, HW-03, HW-07, HW-08 | 6 | Clips load through REF-01; the manifest lists each clip with its scripted state | Lighting, camera height, anything that went wrong |
| `DATA-03` | Label and audit laptop 1 clips with the enrolment tool | Human | DATA | DATA-02, ML-06 | 6 | Every validation and test frame reviewed; 10% of training frames sampled | Error rate found in the sample |
| `DATA-04` | Tool recordings (25 to 30 clips), with each tool both held in a working grip and lying flat, the two cases the detector lab found hardest to keep together (2.5, L1); hover and touch clips at 1, 3 and 5 cm, labelling and audit, tips marked by hand on the test frames; if pose is chosen (D17), tip and handle marked on about 500 frames | Human | KIT MAT PHONE | DATA-01, HW-02, HW-03, HW-08, ML-06 | 10 | Whole clips from another day and operator held out as the test set | - |
| `DATA-05` | 150 labelled crops for the VLM comparison, including battery-connector and latch crops | Human | DATA | DATA-02 | 3 | Each crop has a value label and a second annotator's check on a sample | Annotator agreement |
| `DATA-06` | Laptops 2 and 3: perception recordings, labelling and audit | Human | LAPTOPS MAT PHONE | DATA-02, ML-06 | 14 | As DATA-02 and DATA-03, per laptop | - |
| `DATA-07` | Sets A to C: clean runs, staged mistakes, hazard moments, with event times labelled from the video after the take (or with the app recorder's event button, if `IOS-03` exists by then) | Human | LAPTOPS MAT PHONE | DATA-01, DATA-02, GR-05 | 28 | Event times labelled; a second annotator re-labels a sample | Annotator agreement; takes that were discarded and why |

### EV: Evaluation

Paths: `eval/`, `results/`. Human owner: H-SYS. Lane total: 28 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `EV-01` | Metrics from logs for NFR-01, 02, 03, 09 and 10; report generator stamped with the configuration hash | Agent | - | BOOT-03 | 6 | Metrics computed on fixture logs match hand-calculated values | - |
| `EV-02` | Tuning tools: split by take into tune and test, threshold sweeps on the tuning split, a freeze command that also lists the ablation settings | Agent | DATA | EV-01, REF-05 | 6 | The tools run end to end on laptop 1's clips and write a frozen configuration file with its hash. The real freeze is `INT-02` | Values tried on laptop 1, marked provisional, in `docs/measurements.md` |
| `EV-03` | Regression suite in CI on committed observation files: laptop 1's two clean runs first, six from set A once `DATA-07` lands | Agent | - | REF-05 | 3 | CI fails if step recognition or median latency gets worse | - |
| `EV-04` | Ablations and the hazard-threshold experiment with a paired test | Agent | DATA | EV-02, DATA-07, INT-02 | 5 | Results tables generated from one command, on sets B and C, with the settings listed in the freeze | - |
| `EV-05` | Bench evaluation on the test split, run once: replay metrics, plus latency from the app's own logs | Pair | DATA | EV-02, DATA-07, INT-02 | 8 | `results/bench_v1/` holds every NFR number with the configuration hash; NFR-04, 06 and 07 taken from the `INT-01` and `INT-02` notes | Every NFR result, pass or fail |

### IOS: iOS app

Paths: `ios/`. Human owner: H-APP. Lane total: 123 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `IOS-01` | Project generated from `project.yml`, AnchorCore linked, macOS CI build of an unsigned app, sideload install on the iPhone (D3) | Pair | MAC PHONE | HW-04, CORE-01 | 8 | The app launches on the iPhone 13 Pro Max from a CI build | Minutes per build and install |
| `IOS-02` | ARKit session service: world tracking, scene depth, latest-frame-wins frame pump, thermal monitor, configuration loader | Agent | MAC PHONE | IOS-01 | 6 | Frames, pose and depth reach a test consumer at a logged rate | Frame resolution and rate on the device |
| `IOS-03` | Recorder in the C4 format with an event button and a consent switch | Agent | MAC PHONE | IOS-02 | 8 | A recorded clip loads through REF-01 | - |
| `IOS-04` | Debug overlay: slot crops and their change scores, gate runs, registration inliers, state | Agent | MAC PHONE | IOS-02 | 5 | Overlay toggles on the device and exports a screenshot | - |
| `IOS-05` | Core ML runtime, crops batched through the embedder, benchmark screen, parity against the Python outputs. Time the nano and the YOLO26s tool stand-ins from `ML-12`, so that G0 can settle the tool model's size (register INC-29) | Pair | MAC PHONE | IOS-02, ML-12 | 10 | Gate G0 numbers recorded; Core ML and Python disagree on at most 1% of 200 inputs | Time per model and per processed frame |
| `IOS-06` | Port mat pose and registration from `pyref`, with parity tests; the maths (pose solve, RANSAC, projection) sits in a Swift package that builds on Linux | Agent | MAC PHONE | IOS-02, REF-03 | 12 | Slot positions within 2 px of `pyref` on a recorded clip | ADR: how ArUco markers are detected on iOS (an OpenCV framework or another route) |
| `IOS-07` | Hand mask test: ARKit person segmentation against Apple Vision hand pose at 30 to 50 cm | Pair | MAC PHONE | IOS-02 | 4 | ADR names the chosen source, or sends the work to a trained hand class | ADR with example frames. If both sources fail, a trained hand class is a new task with no hours in this plan: propose it |
| `IOS-08` | Widget renderer: device-face anchor, W1 rings, component outline, hands hiding widgets | Agent | MAC PHONE | IOS-06 | 10 | Rings sit on laptop 1's screws while the camera moves | Ring error against the 5 mm target |
| `IOS-09` | W2 and W3: curved arrow, cut-out, end outline, pry wedge, lift arrow, tool models | Agent | MAC PHONE | IOS-08, AS-02, AS-03 | 12 | Each motion kind renders from a widget command fixture | - |
| `IOS-10` | Screens S1 to S7, W4 and W6 cards, W5 banner, Mark done | Agent | MAC | IOS-01, CORE-06 | 12 | The three step-view states render from widget command fixtures | - |
| `IOS-11` | Tap-driven slice on laptop 1's storage task | Pair | MAC PHONE LAPTOPS | IOS-08, IOS-10, CORE-10, GR-03 | 6 | Gate G1 | What was awkward when a person followed it |
| `IOS-12` | Network clients. Server client (C5): graph fetch and polling, outlines, configuration override. VLM client: calls the hosted VLM directly (D10 rejected, register INC-06) with the prompt files and answer lists of `VLM-01`, bundled at build time; provider and model from configuration (C3 `vlm.in_session`, invariant 12); every call through `CORE-07`'s rate limiter and cooldown (invariant 11); an answer outside the question's allowed list is rejected and counts as no answer (invariant 11); the log fields of report Table 4.10 written to C6. The API key is entered on a settings screen and kept in the Keychain, never logged, never in the repository or the app build (`AGENTS.md` Section 10). With no key, no network or a failed call, a hazard warning still appears at once and stays up; only a VLM confirmation clears the battery hazard, never a tap (invariants 5 and 6). An ADR records how the prompt files are bundled | Agent | MAC PHONE | IOS-01, SRV-04, VLM-01, CORE-07 | 6 | The server client works against the deployed server and against its mock. The VLM client passes the `VLM-01` fixtures for every reason, and makes one real call from the iPhone with a key typed into the app. The CI build carries no key: no build setting, secret or bundled file | Round-trip latency of one VLM call from the phone on mobile data; what the app does when the key is missing or rejected |
| `IOS-13` | Camera slice: on-device observations into the gate | Pair | MAC PHONE LAPTOPS | IOS-05, IOS-11, IOS-12, ML-08, REF-05 | 10 | Gate G2 | Where device observations differ from `pyref` |
| `IOS-14` | Contacts on the device: tool tip, LiDAR height, hand mask, early warning | Pair | MAC PHONE KIT | IOS-13, REF-06, IOS-07 | 8 | W6 appears on staged wrong actions; at most one false warning per bench session | `h_touch` and `min_time` values that worked |
| `IOS-15` | Model label reading on S2 | Agent | MAC PHONE | IOS-10 | 3 | Reads the label of each study laptop; the user can correct it | - |
| `IOS-16` | Full-length heat and performance session | Human | MAC PHONE | IOS-13 | 3 | 25 minutes without tracking loss; tier B rate logged over time | Thermal state over time |

### INT: Integration

Paths: no code of its own; fixes go to the owning lane. Human owner: H-APP. Lane total: 22 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `INT-01` | Full system on three laptops by three tasks | Pair | MAC PHONE LAPTOPS KIT | IOS-14, IOS-09, CORE-10, GR-05, ML-10 | 12 | Gate G3 | A defect list, ranked; ring drift against NFR-04 |
| `INT-02` | Bench tuning and calibration session; freeze the configuration | Pair | MAC PHONE LAPTOPS | INT-01, EV-02, ML-13, VLM-03 | 10 | Gate GF: frozen configuration hash recorded | Final values for report Table 6.3; the NFR-06 swap (detector file and VLM provider, with the diff) and the NFR-07 check (no frames on disk without consent) |

### ST: User study

Paths: `docs/study/`. Human owner: all three. Lane total: 58 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `ST-01` | Study protocol, consent, recruitment | Human | - | DATA-01 | 8 | Protocol approved by the supervisor | - |
| `ST-02` | Pilot with three or four novices | Human | PEOPLE | INT-02, ST-01 | 8 | Gate G4 | Whether novices make mistakes with the manual alone (report risk R-04) |
| `ST-03` | Main user study | Human | PEOPLE | ST-02, EV-05 | 30 | All sessions logged; the app unchanged between participants | - |
| `ST-04` | Analysis | Pair | - | ST-03 | 12 | Tables and figures generated from logs by script | - |

### DOC: Reports

Paths: `docs/deliverables/`. Human owner: all three. Lane total: 45 h.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `DOC-01` | Deliverable III | Human | - | BOOT-03 | 15 | Submitted | - |
| `DOC-02` | Final report | Human | - | ST-04, EV-04 | 22 | Submitted | - |
| `DOC-03` | Demo video | Human | MAC PHONE LAPTOPS | INT-01 | 8 | Recorded from the real app | - |

## 9. What can run in parallel

A wave is the set of tasks whose dependencies all sit in earlier waves. Tasks from different lanes never touch the same folder, and tasks of one lane in the same wave work in separate modules, so a whole wave can be in progress at once. Hardware tags, not waves, are what make a task wait.

| Wave | Tasks that can run at the same time | Agent-led | Need hardware, data or keys |
| --- | --- | --- | --- |
| 1 | `BOOT-01`, `HW-01`, `HW-04`, `HW-05`, `HW-06`, `HW-07`, `HW-08` | 0 of 7 | `HW-04`, `HW-05`, `HW-07`, `HW-08` |
| 2 | `BOOT-02`, `BOOT-03`, `BOOT-04`, `HW-02`, `AS-01` | 3 of 5 | - |
| 3 | `HW-03`, `CORE-01`, `CORE-03`, `CORE-11`, `ML-01`, `REF-01`, `SRV-01`, `VLM-01`, `AS-02`, `AS-03`, `DATA-01`, `EV-01`, `DOC-01` | 10 of 13 | `HW-03`, `ML-01`, `REF-01`, `VLM-01` |
| 4 | `CORE-02`, `CORE-04`, `CORE-08`, `ML-02`, `ML-03`, `ML-04`, `ML-06`, `REF-02`, `SRV-02`, `SRV-03`, `AS-04`, `AS-05`, `DATA-02`, `IOS-01`, `ST-01` | 10 of 15 | `ML-02`, `ML-03`, `ML-04`, `ML-06`, `REF-02`, `SRV-02`, `AS-05`, `DATA-02`, `IOS-01` |
| 5 | `CORE-05`, `CORE-06`, `CORE-07`, `ML-05`, `ML-11`, `SRV-04`, `GR-01`, `GR-02`, `GR-03`, `DATA-03`, `DATA-04`, `DATA-05`, `DATA-06`, `IOS-02` | 7 of 14 | `ML-05`, `ML-11`, `SRV-04`, `GR-01`, `GR-03`, `DATA-03`, `DATA-04`, `DATA-05`, `DATA-06`, `IOS-02` |
| 6 | `CORE-09`, `ML-07`, `ML-12`, `REF-03`, `SRV-05`, `GR-04`, `VLM-02`, `IOS-03`, `IOS-04`, `IOS-07`, `IOS-10`, `IOS-12` | 9 of 12 | `ML-07`, `ML-12`, `REF-03`, `SRV-05`, `GR-04`, `VLM-02`, `IOS-03`, `IOS-04`, `IOS-07`, `IOS-10`, `IOS-12` |
| 7 | `CORE-10`, `ML-08`, `ML-09`, `ML-10`, `ML-14`, `ML-15`, `GR-05`, `GR-07`, `VLM-03`, `IOS-05`, `IOS-06`, `IOS-15` | 9 of 12 | `ML-08`, `ML-09`, `ML-10`, `ML-14`, `ML-15`, `GR-05`, `GR-07`, `VLM-03`, `IOS-05`, `IOS-06`, `IOS-15` |
| 8 | `ML-13`, `REF-04`, `REF-07`, `GR-06`, `DATA-07`, `IOS-08` | 5 of 6 | `ML-13`, `REF-04`, `REF-07`, `GR-06`, `DATA-07`, `IOS-08` |
| 9 | `REF-05`, `REF-06`, `IOS-09`, `IOS-11` | 3 of 4 | `REF-05`, `REF-06`, `IOS-09`, `IOS-11` |
| 10 | `EV-02`, `EV-03`, `IOS-13` | 2 of 3 | `EV-02`, `IOS-13` |
| 11 | `IOS-14`, `IOS-16` | 0 of 2 | `IOS-14`, `IOS-16` |
| 12 | `INT-01` | 0 of 1 | `INT-01` |
| 13 | `INT-02`, `DOC-03` | 0 of 2 | `INT-02`, `DOC-03` |
| 14 | `EV-04`, `EV-05`, `ST-02` | 1 of 3 | `EV-04`, `EV-05`, `ST-02` |
| 15 | `ST-03` | 0 of 1 | `ST-03` |
| 16 | `ST-04` | 0 of 1 | - |
| 17 | `DOC-02` | 0 of 1 | - |

Reading this table: waves 3 to 7 are where agents multiply the team's output. From wave 8 on, the work narrows to the phone and the bench, and people set the pace.

## 10. The longest chain

By hours, the longest dependency chain is 179 hours:

`BOOT-01` → `BOOT-03` → `ML-01` → `ML-02` → `ML-05` → `REF-03` → `IOS-06` → `IOS-08` → `IOS-11` → `IOS-13` → `IOS-14` → `INT-01` → `INT-02` → `ST-02` → `ST-03` → `ST-04` → `DOC-02`

Every task on it is worth starting the day it unlocks. Two things outside the chain can still stall it: the laptops (D1), which block the recordings that `REF-03` needs, and the macOS route (D3), which blocks everything from `IOS-01` on.

## 11. What to record

Every finished task leaves a note at `notes/<TASK-ID>.md` (template in `AGENTS.md`). Beyond that, five files collect what the project will need later:

| File | What goes in | Who reads it later |
| --- | --- | --- |
| `docs/decisions/ADR-<TASK-ID>-title.md` | One decision each: context, options, choice, consequences | Anyone asking why |
| `docs/measurements.md` | One row per setting in report Table 6.3: provisional value, measured value, the run that produced it | The final report |
| `docs/report-deltas.md` | Every place the build departs from Deliverable III, and the register of inconsistencies (`INC-nn`) | The final report |
| `docs/risks.md` | New risks and surprises, with the task that found them | The team, at each gate |
| `results/<run>/` | Metric files with the configuration hash and the data manifest hash | Evaluation chapters |

`docs/report-deltas.md` starts with these entries: the 6-DoF mat pose in place of two homographies; movement widgets in 3D; the structured motion field in the graph schema; a 5 mm internal target under NFR-04's 2 cm; rings instead of masks on screws; the optional localisation service; VLM calls routed through the server; the Python reference pipeline as test oracle; tool masks or keypoints, still open (D17; the report uses boxes); hand masks from ARKit or Apple Vision (report Table 6.2 names the detector); component state read as change from a stored reference; no Mac in the build route (report 2.7 and 4.7.1 say development needs one); screws read by change plus contact, not by a three-way classifier (report 5.4.2); the cover value `released` is not read by the camera (report Table 5.3); more facts are recorded as inferred; a screw-tray zone on the mat. Recording each study laptop is added as a delta if D12 keeps it: report 3.5 says ANCHOR needs no recording per laptop. On 2026-12-08 (D19) each entry was checked against Deliverable III, and the result is appended to that file.

The same file holds the register of inconsistencies, started on 2026-12-08: every known disagreement between Deliverable III and this plan, or inside Deliverable III, each with a stable ID (`INC-01`, `INC-02` and so on). An entry says where the report says what, where the plan says what, the answer (or "open" and what will decide it), and what the final report should say. An answer that changes later is a new dated entry that names the old ID; the old entry is never edited. A pull request that settles or changes a point in the register cites its ID.

`docs/measurements.md`, `docs/report-deltas.md` and `docs/risks.md` are append-only and use the union merge rule, so parallel pull requests do not conflict.

A number that is not produced by a committed script, with both hashes, does not go into any note, result or report.

## 12. Budget

- Planned: 673 human hours across 102 tasks. With a 15% contingency (101 hours): 774.
- By mode: 344 hours on agent-led tasks, 156 on pair tasks, 173 on human-only tasks.
- Before FYP-II (Phases 0 and A): 323 hours, almost all of it without Apple hardware. During FYP-II (Phases B to E): 350 hours, about 7.3 hours per person per week for three people over sixteen weeks, before contingency.
- GPU: about 30 to 40 hours of unattended training on the active GPU PC, one job at a time.
- Money to plan for: two tool kits, the mat print, spare bottom covers, the phone mount, VLM usage (about 30 US dollars a month is an estimate, not a measurement), and the Apple Developer Program only if sideloading fails (D3).

These are planning estimates. After the first wave, compare actual hours with the estimates in the notes and rescale the rest.

The implementation plan document estimated 685 hours by work package. This file re-cuts the same work into tasks and adds the Python reference pipeline, which the lack of a Mac makes necessary; the totals agree to within 2%.

Revised 2026-11-12: `ML-15` added (5 h) and `BOOT-02` raised from 3 h to 5 h. The other hours are unchanged, although several tasks gained scope; rescale them after the first wave.

Revised 2026-11-16 (D15): `ML-08` falls from 10 h to 6 h and `REF-07` adds 4 h, so the total does not change. Rescale after the first wave.

## 13. Changing this plan

- New task, changed dependency or changed acceptance: a pull request that edits only this file, approved by the lane's human owner. Then re-run `scripts/sync_issues.py`.
- Agents propose changes in their note under "Follow-ups proposed". They do not edit this file.
- At each gate, the three humans read `docs/risks.md` and the gate's results together and decide what changes.
- A change that answers, reopens or adds an inconsistency with Deliverable III also appends an entry to the register in `docs/report-deltas.md` (Section 11).
