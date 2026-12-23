# Dataset card: `screws3` (screw detector)

What the original screw model was trained, tuned and tested on. 3,711 images, classes `screw` and `screw_hole`. `manifest.json` and one CSV per source list every file with its hash, split and group.

## Sources

| Source | Project and version | URL | Licence | Unit of the split |
| --- | --- | --- | --- | --- |
| `weee` | WEEE Disassembly Screw Dataset, 945 photos of PC towers, microwaves and flat panels | https://github.com/george-kalitsios/WEEE-Disassembly-Screw-Dataset | **unknown**: the GitHub page states none, and the project site did not respond | recording |
| `crs-training`, `crs-test-a`, `-b`, `-c` | Cross-recessed screws (Brogan et al. 2021), 1,170 photos, resized by the lab to 1,600 px | https://github.com/Dan-Brogan/Cross-Recessed-Screw_Deep-Learning-Datasets | **unknown**: the repository has no licence | original photo; Test Set B (laptops) is test only |
| `lenovo-g50-80` | Roboflow `mhosseinhi-fh4i6/auto-exkxv` v7 and `mhosseinhi/lenovo_g50-0gscz-gvpst` v6: two videos of one laptop | https://universe.roboflow.com/mhosseinhi-fh4i6/auto-exkxv, https://universe.roboflow.com/mhosseinhi/lenovo_g50-0gscz-gvpst | CC BY 4.0 | 500 frames of video |
| `del-lzmeu` | Roboflow `mhosseinhi/del-lzmeu` v16: one video of one Dell | https://universe.roboflow.com/mhosseinhi/del-lzmeu | CC BY 4.0 | 500 frames of video |
| `robosapiens` | Roboflow `malaika-din-hashmi/robosapiens` v15, 500 of 1,618 images | https://universe.roboflow.com/malaika-din-hashmi/robosapiens | CC BY 4.0 | original photo; train only |
| `dell-system-screws-find` | Roboflow `screws-find/dell-system-screws-find` v1: loose screws on paper | https://universe.roboflow.com/screws-find/dell-system-screws-find | CC BY 4.0 | video or photo; test only |

Roboflow licences are the ones in each export's `README.dataset.txt`. They are the uploader's claim. The Lenovo and Dell frames come from repair videos (the lab's notes say YouTube), whose makers may not have agreed to it.

**iFixit:** no file name mentions it. The images were not checked by eye for this.

## Splits

Printed by `python -m anchor_ml.datasets load screws3`.

| Split | Source | Images | screw | screw_hole |
| --- | --- | ---: | ---: | ---: |
| train | crs-test-a | 90 | 164 | 0 |
| train | crs-test-c | 90 | 200 | 0 |
| train | crs-training | 900 | 1694 | 0 |
| train | del-lzmeu | 196 | 1234 | 259 |
| train | lenovo-g50-80 | 412 | 2162 | 588 |
| train | robosapiens | 500 | 729 | 842 |
| train | weee | 653 | 3225 | 0 |
| **train** | all | 2841 | 9408 | 1689 |
| tune | del-lzmeu | 51 | 486 | 140 |
| tune | lenovo-g50-80 | 113 | 858 | 263 |
| tune | weee | 61 | 188 | 0 |
| **tune** | all | 225 | 1532 | 403 |
| test | crs-test-b | 90 | 131 | 0 |
| test | del-lzmeu | 120 | 689 | 253 |
| test | dell-system-screws-find | 78 | 404 | 0 |
| test | lenovo-g50-80 | 157 | 715 | 143 |
| test | weee | 200 | 858 | 0 |
| **test** | all | 645 | 2797 | 396 |

- Holes (`screw_hole`) are labelled only in `lenovo-g50-80`, `del-lzmeu` and `robosapiens`. Leave holes out when scoring the other sources: a hole found there would count as wrong only because nobody labelled it.
- No group and no near-duplicate crosses splits.
- **Same laptops in train and test.** Both Lenovo videos and the Dell video are in train and test, in different 500-frame stretches, as report 7.1.2 allows. 24 of the 120 Dell and 21 of the 157 Lenovo test frames lie fewer than 100 frames from a training frame. The Dell cover score (`PLAN.md` Section 1) is therefore for a laptop seen in training.
- **WEEE is split by recording, not by device.** The same model of PC, in the same configuration, is in the test (`pc_7`, `pc_12`, `pc_14`, `eco13`: 95 of the 200 images) and in training (`pc_8`, `pc_9`, `pc_11`, `pc_15`). It may be one physical PC; that is not confirmed. Two monitors in the test (`diaplay1`, `diaplay11`) also look like two in training (`diaplay34`, `diaplay17`). So the WEEE score is not for unseen devices.
- `crs-test-b` is from the same project and camera as its training photos (report Table 9.3 calls it optimistic).
- Some visible screws in the Lenovo frames have no box (report 9.4).
