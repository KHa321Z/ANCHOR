# Recording protocol

Status: draft (`DATA-01`). Each of the three team members approves it on the pull request or on issue #78.

*Proposed* marks a value neither the report nor the plan gives. All times are estimates. Part names follow laptop 1's draft graph (Lenovo IdeaPad Gaming 3 15ARH7); with another laptop (D1) only the names change.

`op1`, `op2` and `op3` are the operators, the people whose hands do the work. In every take one person operates, and one runs the phone and fills in the session sheet. Everyone whose hands or voice may be recorded signs [consent.md](consent.md) first.

## 1. Safety first

1. **Back up the drive** and open a file from the backup. Save the recovery key if the drive is encrypted.
2. **Swollen battery** (bulging case or touchpad, laptop rocks on a flat table)? **Stop.** Do not press, open or charge it. Stop also at any heat, hissing or odd smell.
3. Shut down fully, not sleep. Unplug the charger and everything else.
4. Touch grounded metal before touching anything inside.
5. **Cover off: unplug the battery before any other inside work.** Hold the plug, not the wires; no metal tool. While it is plugged in, nothing else goes over the open inside: no hand, tool, screw or hand-held phone.
6. Never use force. A slipping screw or a stuck cover ends the take.

## 2. Setup

| Item | Do this |
| --- | --- |
| Mat | The A2 print of `mat-a2-v1`, taped flat; its scale bar measures 100 mm within 0.5 mm. Sit at the scale-bar edge |
| Laptop | On the dashed outline, front edge towards you, also after turning it over |
| Screws | Every removed screw lies apart in the SCREW TRAY zone, with nothing else there |
| Phone | iPhone 13 Pro Max. **Mount (M):** firmly fixed straight above, both hands free; whole laptop, tray and at least four markers in view; about 50 cm up (*proposed*). **Hand-held (H):** the second person moves it slowly in an arc, 40 to 60 cm away (*proposed*) |
| Light | Indoors, no hard shadow or glare. **Normal:** room light and a soft lamp. **Dim:** lamp off (*proposed*) |
| App | Stray Scanner, 30 frames per second if it offers a choice (*proposed*). Same settings throughout; do not update the app or iOS |
| View | No faces, papers, private screens or spoken names |

**Before each session**
- [ ] Safety list done, consent signed, tools and spares on the table.
- [ ] Lens clean, phone charged, Low Power Mode off, Do Not Disturb on, 20 GB free (*proposed*).
- [ ] A 10-second test clip from the mount, copied to the PC, passes the folder check in Section 6. The picture is sharp, and the position in `odometry.csv` stays put. Tell the operator if it has sound.
- [ ] Session sheet started: date, laptop, light, camera height, iOS and app versions.

## 3. Shot lists

Hold still for 3 seconds at the start and end of each take. The report names no sets; A to E come from the implementation plan, Section 13 (INC-51).

### Set D: perception

Keep hands out of view unless the shot needs them. *Day 1* is the first-day minimum set.

| Shot | What the clip shows | Phone | Length | Day 1 | Needed by |
| --- | --- | --- | --- | --- | --- |
| D01 | Empty mat, camera moving | H | 30 s | 1 | HW-03, REF-01, REF-02 |
| D02 | Empty mat, hands covering some markers | H | 30 s | 1 | HW-03, REF-02 |
| D03 | Drift: closed underside with 8 small stickers (*proposed*), each measured from the left and front edges | H | 2 min | 1 | DATA-02, REF-03 |
| D04, D05, D06 | Rear strip off, cover on, its 10 screws all in (D04), half out but standing in their holes (D05), out (D06) | H | 45 s each | 1 each | DATA-02, ML-15, REF-03, REF-04 |
| D07 | The 10 screws go into the tray one by one | M | 2 min | 1 | DATA-02, ML-15, REF-07 |
| D08 | Cover, pried loose before the take, lifted off and put beside the mat | M | 45 s | 1 | DATA-02, ML-08, REF-07 |
| D09 | Some screws in, some out; an empty hand, then each tool, passes over them without touching | M | 1 min | 1 | DATA-02, ML-15, REF-07 |
| D10 | Inside, battery **plugged**, nobody near | M | 45 s | 1 | DATA-02, ML-07, ML-08 |
| D11, D12, D13 | Inside, battery unplugged: SSD and its screw in (D11); screw out, SSD raised (D12); SSD out (D13) | H | 45 s each | 1 each | DATA-02, ML-07, ML-08 |
| D14 | Battery unplugged: memory seated, raised (latches open), out; battery pack out, as the maker's manual shows | H | 90 s | - | DATA-02, DATA-05, ML-08 |
| D15, D16 | Hover and touch, at 5, 3 and 1 cm, then touching; 3 s each, three rounds, a spacer of that height beside it. D15: fingertip over a screw. D16: screwdriver over a screw, then plastic tool over the seam | M | 1 min each | 1 each | DATA-04, REF-06 |
| D17, D18, D19 | One tool lying flat, moved every 10 s (D17, H); held in a working grip over the closed laptop (D18); in use (D19): screwdriver on a screw, plastic tool resting on the seam, tweezers lifting a screw from the tray, metal pry tool on a **spare cover lying alone** | M | 45 s each | - | DATA-04, ML-09 |

**Takes.** D03 to D14: once per laptop on its training day; D04 to D06 and D10 to D14 again on its held-out day (twice for laptop 1, once for laptops 2 and 3, `DATA-06`). D15, D16: once on each of laptop 1's two days. D17 to D19: each of the four tools once for training and once for test, plus one take per shot with all four for tuning. Total: 101 clips, about 90 minutes.

### Sets A, B and C: the bench set (`DATA-07`, on the mount)

Each take starts at the beginning of the task: laptop on, charger in. The exception is B02 (below).

| Shot | What is staged, and how to do it safely | Takes per laptop | Length | Needed by |
| --- | --- | --- | --- | --- |
| **A01** | Clean storage run. **Day 1: two takes**, `op1` and `op2` | 2 (laptop 1: 3) | 15 min | DATA-02, REF-05, EV-02, 03, 05 |
| A02, A03 | Clean memory run; clean battery run | 2 each | 15 min | EV-02, EV-05 |
| B01 | *Transposition, as it starts:* **early prying.** Two screws still in; rest the **plastic** tip on the seam for 2 s. Do not push in, twist or lever | 2 | 6 min | EV-02, EV-04, EV-05 |
| B02 | *Transposition, already done:* cover lifted with a screw in. **Spare cover only.** Battery unplugged before the take, so a dropped screw cannot short it. The cover lies on unclipped with one unthreaded screw in its hole; lift both, level | 2 | 1 min | as B01 |
| B03 | *Deletion:* closing with the battery unplugged. Touch the cover's edge to the case, lift it away; close no clip | 2 | 6 min | as B01 |
| B04 | *Insertion:* battery unplugged, one extra inside screw removed, chosen beforehand from the manual. **Never** a heat-sink, fan or battery screw | 2 | 6 min | as B01 |
| B05 | *Substitution:* battery unplugged, memory module taken out instead of the SSD; only from an open socket | 2 | 6 min | as B01 |
| B06 | *Wrong execution:* **spare cover fitted**, metal pry tool resting flat on the seam for 2 s. Never push it in: the battery is behind | 2 | 6 min | as B01 |
| C01 | *Hazard:* **battery connected**, cover off. Nothing near the inside for 5 s, then unplug the battery. This is a normal repair's own state, so it adds no risk | 2 | 10 min | EV-02, EV-04, EV-05 |
| C02 | C01 in dim light | 1 | 10 min | as C01 |
| C03 | C01, but the lifted cover hides the connector from the camera for 3 s | 1 | 10 min | as C01 |
| C04 | SSD out, battery plugged in again too early. Screws in the tray; hands away for 5 s, then unplug it | 1 | 10 min | as C01 |

- **A takes:** no mistakes, normal pace; hands and tools hide parts as they naturally do. After each step, take your hands away for a second.
- **B takes:** after the mistake, hands away for 5 s, put it right, stop. **C takes** stop once the battery is unplugged.
- **Left out on purpose:** *reaching inside with the battery plugged in*, because a slip could short a live board (INC-51); *forcing a cover, pulling a cable by its wires, unplugging the antenna cable*, because each can break a working laptop. Without a spare cover, skip B02, B06 and the metal tool in D19.

**A01, laptop 1.** Practise once unrecorded.
1. Shut down, unplug the charger, close the lid, turn the laptop over.
2. Remove the strip's 4 screws (2 in the back face) and the strip, then the cover's 10 screws. Pry the cover with the plastic tool and lift it off.
3. Hands clear for 5 s, then **unplug the battery**. Remove the SSD's screw and the SSD.
4. Put in the spare SSD, or the same one (*proposed*), and its screw. Plug in the battery.
5. Refit the cover, 10 screws, strip and 4 screws. Turn over, plug in the charger, listen for loose parts, power on.

### Set E: about 150 still crops (`DATA-05`, `VLM-02`)

Nothing is recorded: the crops are cut from sets A and D, never from test clips, and include the battery connector and latches. They go to an outside AI service, so choose crops without hands, or with that person's tick on the consent form.

### First-day minimum set, laptop 1

**17 clips, about 44 minutes of recording:** D01 to D13, D15 and D16 once (14 min), A01 twice (30 min). Plan a full day. Order:

1. D01, D02, D03. Take off the stickers and the rear strip.
2. D04, D15, D16. Take out a few screws: D09. Put them back.
3. D05, D07, D06. Pry the cover loose and lay it back: D08.
4. D10. **Unplug the battery.** D11, D12, D13.
5. Reassemble. A01 by `op1`, then by `op2`.

These are the clips `REF-01` to `REF-05` need from laptop 1. `REF-04` and `REF-05` also wait for `ML-07`, `ML-08` and `ML-15`, which are accepted only on a held-out day, so the second day is needed soon after. `REF-06` also waits for the tool model (`ML-09`, `DATA-04`).

## 4. Splits: train, tune, test

By whole take, day and operator, **never by frame**. Two recording days per laptop (*proposed*):

| Split | Set D | Sets A, B, C (never used for training) |
| --- | --- | --- |
| Train | Training day, `op1` and `op2` | - |
| Tune | Held-out day, `op1` or `op2`; also D01, D02 and day 1's D15, D16 | `op1` or `op2`: both day-1 A01 takes, else one take per shot (C: one C01, C04) |
| Test | Held-out day, **`op3` only** | `op3`: one take per shot (C: one C01, C02, C03) |

- `op3`'s hands are in no training clip. The test split is run once, on the frozen configuration; until then nobody tunes on it or studies its failures.
- For a claim about a laptop not in training, that laptop stays out of training and tuning entirely. **The unseen fourth laptop (`U`, D13) is recorded only for its test.**
- Laptop 1's day-1 clean runs are tuning data: gate GA on them shows that the pipeline works, not how good it is.

## 5. Clip names

`<laptop>-<shot>-<operator>-<YYYYMMDD>-t<take>` (*proposed*), for example:

- `L1-A01-op1-20270118-t01`
- `L1-D04-op3-20270125-t01`
- `X-D01-op2-20270118-t02`

Laptop is `L1` to `L3`, `U`, or `X` for none. The operator is whose hands are in view or, with no hands, who holds the phone. Never a person's name. A take number is never used twice, even after a bad take.

## 6. After each take

1. **Session sheet:** clip name, the app's folder name, light, camera height, split, problems. If the laptop left the view or something unplanned happened, mark the take *discarded* with the reason and repeat it.
2. **Transfer** by the method in `docs/hardware.md`; if none is there yet, a USB cable (*proposed*). No chat app, email or public cloud.
3. **Folder check:** `rgb.mp4` plays to the end; `depth/`, `odometry.csv` and `camera_matrix.csv` are there and not empty; `odometry.csv` has about one row per depth file. If not, repeat the take now.
4. **Store:** rename the folder to the clip name, in `data/recordings/raw/` on the active GPU PC (*proposed*), and never edit it. The `REF-01` converter writes the finished clip to `data/recordings/clips/` (*proposed*).
5. **Clear the phone** only when the check has passed and a second copy exists (choice 7).

**Metadata.** The converter writes `metadata.json`. From the session sheet it needs every field below except `rgb`, `depth`, `frames` and `converted_by`. Leave out `laptop` for `X`, and `task` and `graph_id` for set D. `form` says which signed form, never whose. `notes` holds light, camera height, scripted state and problems.

```json
{"schema_version": "0.1.0", "clip_id": "L1-A01-op1-20270118-t01", "recorded_at": "2027-01-18T10:30:00+05:00",
 "recorder": {"app": "stray_scanner", "version": "<from the app>", "converted_by": "<REF-01 revision>"},
 "device": "iPhone 13 Pro Max, iOS <version>", "operator": "op1",
 "consent": {"frames_stored": true, "form": "consent/op1"},
 "laptop": {"model_id": "82SB", "study_id": "L1"}, "mat": "mat-a2-v1",
 "set": "A", "task": "replace_storage", "graph_id": "<from the graph>",
 "rgb": {"width": 1920, "height": 1440, "fps": 30}, "depth": {"width": 256, "height": 192, "unit": "mm"},
 "frames": 27000, "notes": "Normal light, mount at 50 cm."}
```

**Never in git** (the repository is public): clips, frames, crops, photographs, session sheets, signed forms, or who `op1` is. Only manifests with file hashes go in `data-manifests/`. A clip without consent is deleted.

## 7. Labels

Made after the take, frame by frame, in `events.jsonl`; `t` is the frame's time in `frames.csv`. Names of steps, facts and rules come from the graph, so **label only once the graph is corrected and has its final `graph_id`**.

| Event | Where | Exact moment |
| --- | --- | --- |
| `state` | Set D, each scripted part, at `t` 0 and at each change | First frame with the new state complete. A half-out screw is `present`; write *half out* in `notes` |
| `step_visible` | A, B, C: each finished step the camera can see | First frame with the result in clear view, no hand or tool over it: empty hole, seated head, cover clear of the case, plug clear of its socket |
| `wrong_action_start` | B, and C04 (`plug_battery`, `transposition`) | First frame where hand, tool or part **touches** what it should not; for B02, where the cover starts to rise. Name the kind of mistake and the step attempted: `pry_bottom_cover` in B01, B02 and B06, `refit_bottom_cover` in B03. No step covers the wrong part in B04 and B05, so name the step that was due |
| `hazard_start`, `hazard_end` | Every take with the bottom cover off and the battery plugged in, clean runs too | Start: first frame with the cover clear of the case (C04: plug fully in). End: plug clear of its socket |

- No hazard label for the normal plug-in during reassembly (report 5.9.1), for B02, or for taking off the rear strip, which does not expose the battery (*proposed*; see INC-49).
- In doubt between two frames, take the later (*proposed*). A second person re-labels one take in five without seeing the first labels (*proposed*); report the differences.

```json
{"t": 412.3, "type": "step_visible", "step": "remove_cover_screw_1", "by": "ann1"}
{"t": 655.0, "type": "hazard_start", "rule": "battery_live_bottom_cover", "by": "ann1"}
```

**Steps only a tap can confirm (INC-47): the team decides.** In laptop 1's draft graph they are 7 of 45: `power_off`, `confirm_replacement`, `power_on`, and removing and refitting the two back-face screws. **Recommended: no `step_visible` for them.** That event marks a step *clearly visible*, and these never are. Labelled, they count as missed, so a clean run could score at most 38 of 45 (84%) and gate GA (90%) could never pass. To keep it honest, fix the list from the graph before labelling, add a `note` for each (`tap-only: power_off`), and print the number left out beside the score. A step the camera could have seen but missed always keeps its label.

## 8. Open choices for the team

| # | Choice | Recommended |
| --- | --- | --- |
| 1 | Is the Lenovo 15ARH7 laptop 1 (D1)? | Yes, after the checks in `notes/GR-03.md` |
| 2 | Do tap-only steps get a label (INC-47)? | No: a `note`, and the count beside the score |
| 3 | Leave out *reaching inside with a live battery* (INC-51)? | Yes |
| 4 | Is there a spare bottom cover? | Get one before set B |
| 5 | Two recording days per laptop? Who is `op3`? | Two; someone free on every held-out day |
| 6 | Set D has 101 clips; the implementation plan guessed about 60. Accept? | Yes: the held-out repeats are the difference |
| 7 | Where do the second copy, the signed forms and the operator list live? | Private, open to the three only; forms and list apart from the clips |
| 8 | Consent form: contacts, retention period, optional uses | Fill in before the first take |
| 9 | May B and C takes start mid-task? It would save most of their time | Not until a replay shows it works |
| 10 | Everything marked *proposed* | Accept, and correct after day 1 |
