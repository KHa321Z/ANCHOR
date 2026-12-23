# Dataset card: `tools4d` (tool model), with the hand-held test

14,631 images. It joins three things, told apart by source:

- **the original tool data (`tools3`)**, which the original model used: every source but the last three in the table;
- **the lab's additions for `tools4d`** (training only): `x-tool-in-hand-videox` and `workinghands`. 1,012 of these images hold a screwdriver; the rest show other tools in hands and have no boxes;
- **the hand-held screwdriver test**: `interaction-detection` (test only).

The lab's `pry_plastic` and `pry_metal` are `plastic_pry_tool` and `metal_pry_tool` here (C9).

## Sources

Every URL is https://universe.roboflow.com/ and the project's name. Licences are the uploader's claim, from each export's `README.dataset.txt`.

| Source | Project and version | Licence | Unit of the split |
| --- | --- | --- | --- |
| `lenovo-g50-80` | `mhosseinhi-fh4i6/auto-exkxv` v7, `mhosseinhi/lenovo_g50-0gscz-gvpst` v6 | CC BY 4.0 | 100 frames of video |
| `del-lzmeu` | `mhosseinhi/del-lzmeu` v16 | CC BY 4.0 | 100 frames of video |
| `a-j01bv` | `s0meb0dy/a-j01bv` v15: one phone teardown video | CC BY 4.0 | 100 frames of video |
| `alimwhe` | `ahmad-ali-dwil-zaydi/alimwhe` v2: guitar picks | CC BY 4.0 stated, **doubtful** (below) | near-duplicates |
| `ball_scratch` | `microfludics/ball_scratch` v2 | CC BY 4.0 | 100 frames of video |
| `dataset-for-disassembly-tools` | `tchimnang-gmail-com/dataset-for-disassembly-tools` v22 | CC BY 4.0 | near-duplicates |
| `hands-and-tools-kxe4q` | `sap-mal-eyd7g/hands-and-tools-kxe4q` v2 | CC BY 4.0 | near-duplicates |
| `mechanical-tools-10000` | `mechanical-tools/mechanical-tools-10000` v3 | CC BY 4.0 | near-duplicates |
| `object-detect1` | `phap-nguyen-g661m/object-detect1` v1 | CC BY 4.0 | 100 frames of video |
| `realsense_yolo` | `practice-whiap/realsense_yolo` v1 | CC BY 4.0 | near-duplicates |
| `scissor-tweezer-detection-2` | `ppt3/scissor-tweezer-detection-2` v1 | CC BY 4.0 | 100 frames of video, or near-duplicates |
| `screwdriver-detection-yysmk` | `jurgens-workspace-9hghh/screwdriver-detection-yysmk` v2 | CC BY 4.0 | 100 frames of video, photo session, or near-duplicates |
| `surgical-tool-testing` | `vigilensai-research/surgical-tool-testing` v3 | Public Domain | near-duplicates |
| `tool-8ynuo` | `cv-svfak/tool-8ynuo` v3 | CC BY 4.0 | near-duplicates |
| `tools-mvr5d` | `alexis-casillas-r8nbd/tools-mvr5d` v2 | Public Domain | near-duplicates |
| `tweezers` | `phanutchanat-boomak/tweezers` v4 | CC BY 4.0 | near-duplicates |
| `tweezers---new` | `fams-testing/tweezers---new` v2 | CC BY 4.0 | near-duplicates |
| `tweezers-zbvzq` | `project-xnagp/tweezers-zbvzq` v1 | CC BY 4.0 | near-duplicates |
| `synthetic` | Made by the lab from training images of the sources above | follows its sources | train only |
| `x-tool-in-hand-videox` | `commontools/x-tool-in-hand-videox` v3 | CC BY 4.0 | video where the name shows it, else original photo; train only |
| `workinghands` | `mechanical-tools/workinghands` v4 | CC BY 4.0 | original photo; train only |
| `interaction-detection` | `interaction-detection/interaction-detection` v4 | CC BY 4.0 | 100 frames of video; test only |

- **iFixit:** no file name mentions it. The images were not checked by eye for this.
- **`alimwhe` holds pictures that the uploader cannot license:** many carry the watermark of Alamy, iStock, Getty Images, Shutterstock or Vecteezy (such as `pick_016`, `pick_011`, `pick_052`, `pick_050` and `pick_046`).
- `a-j01bv` is a video titled "What if your phone arrived like this? OnePlus 9 Pro Teardown", and the shop-style photos of `mechanical-tools-10000` look collected from the web, so the uploaders may not be able to license them.

## Splits

Printed by `python -m anchor_ml.datasets load tools4d`.

| Split | Source | Images | screwdriver | plastic_pry_tool | metal_pry_tool | tweezers |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| train | a-j01bv | 143 | 14 | 129 | 92 | 49 |
| train | alimwhe | 133 | 0 | 489 | 0 | 0 |
| train | ball_scratch | 96 | 0 | 0 | 0 | 96 |
| train | dataset-for-disassembly-tools | 610 | 934 | 0 | 0 | 0 |
| train | del-lzmeu | 270 | 249 | 0 | 267 | 0 |
| train | hands-and-tools-kxe4q | 418 | 433 | 0 | 0 | 0 |
| train | lenovo-g50-80 | 567 | 332 | 620 | 0 | 0 |
| train | mechanical-tools-10000 | 1198 | 1973 | 0 | 0 | 0 |
| train | object-detect1 | 87 | 0 | 0 | 0 | 87 |
| train | realsense_yolo | 54 | 0 | 0 | 0 | 54 |
| train | scissor-tweezer-detection-2 | 236 | 0 | 0 | 0 | 236 |
| train | screwdriver-detection-yysmk | 881 | 1876 | 0 | 0 | 0 |
| train | surgical-tool-testing | 54 | 0 | 0 | 0 | 54 |
| train | synthetic | 1712 | 1403 | 863 | 2064 | 918 |
| train | tool-8ynuo | 8 | 0 | 0 | 0 | 9 |
| train | tools-mvr5d | 108 | 359 | 0 | 0 | 0 |
| train | tweezers | 60 | 0 | 0 | 0 | 60 |
| train | tweezers---new | 149 | 0 | 0 | 0 | 149 |
| train | tweezers-zbvzq | 26 | 0 | 0 | 0 | 26 |
| train | workinghands | 296 | 225 | 0 | 0 | 0 |
| train | x-tool-in-hand-videox | 3540 | 1112 | 0 | 0 | 0 |
| **train** | all | 10646 | 8910 | 2101 | 2423 | 1738 |
| tune | a-j01bv | 18 | 1 | 6 | 6 | 7 |
| tune | alimwhe | 16 | 0 | 56 | 0 | 0 |
| tune | dataset-for-disassembly-tools | 40 | 164 | 0 | 0 | 0 |
| tune | del-lzmeu | 41 | 37 | 0 | 41 | 0 |
| tune | hands-and-tools-kxe4q | 60 | 60 | 0 | 0 | 0 |
| tune | lenovo-g50-80 | 55 | 34 | 39 | 0 | 0 |
| tune | mechanical-tools-10000 | 81 | 165 | 0 | 0 | 0 |
| tune | object-detect1 | 15 | 0 | 0 | 0 | 15 |
| tune | realsense_yolo | 3 | 0 | 0 | 0 | 3 |
| tune | scissor-tweezer-detection-2 | 140 | 0 | 0 | 0 | 140 |
| tune | screwdriver-detection-yysmk | 102 | 247 | 0 | 0 | 0 |
| tune | surgical-tool-testing | 2 | 0 | 0 | 0 | 2 |
| tune | tool-8ynuo | 1 | 0 | 0 | 0 | 1 |
| tune | tools-mvr5d | 14 | 74 | 0 | 0 | 0 |
| tune | tweezers | 9 | 0 | 0 | 0 | 9 |
| tune | tweezers---new | 11 | 0 | 0 | 0 | 11 |
| tune | tweezers-zbvzq | 8 | 0 | 0 | 0 | 8 |
| **tune** | all | 616 | 782 | 101 | 47 | 196 |
| test | a-j01bv | 50 | 4 | 35 | 28 | 20 |
| test | alimwhe | 50 | 0 | 208 | 0 | 0 |
| test | ball_scratch | 38 | 0 | 0 | 0 | 38 |
| test | dataset-for-disassembly-tools | 9 | 27 | 0 | 0 | 0 |
| test | del-lzmeu | 51 | 38 | 0 | 51 | 0 |
| test | hands-and-tools-kxe4q | 1 | 1 | 0 | 0 | 0 |
| test | interaction-detection | 3056 | 932 | 0 | 0 | 0 |
| test | lenovo-g50-80 | 60 | 15 | 37 | 0 | 0 |
| test | mechanical-tools-10000 | 21 | 66 | 0 | 0 | 0 |
| test | object-detect1 | 2 | 0 | 0 | 0 | 2 |
| test | scissor-tweezer-detection-2 | 9 | 0 | 0 | 0 | 9 |
| test | screwdriver-detection-yysmk | 17 | 28 | 0 | 0 | 0 |
| test | tools-mvr5d | 2 | 3 | 0 | 0 | 0 |
| test | tweezers | 2 | 0 | 0 | 0 | 2 |
| test | tweezers---new | 1 | 0 | 0 | 0 | 1 |
| **test** | all | 3369 | 1114 | 280 | 79 | 72 |

- `interaction-detection` is labelled for manual screwdrivers only. Score it on `screwdriver` alone; 2,126 of its 3,056 images have none.
- **No leak was found in the hand-held test**: no near-duplicate in train or tune, and no other image of its project is used.

**The original tool test leaks: at least 114 of its 313 images.** Frames of the same clips, and photos of the same sessions, are in training and in the test. The lab grouped them by difference hash, which separates frames of one clip.

| Clip or session (from the file names) | Train | Tune | Test |
| --- | ---: | ---: | ---: |
| `a-j01bv`: the phone teardown | 143 | 18 | 50 |
| `ball_scratch`: two clips | 91 | 0 | 38 |
| `scissor-tweezer-detection-2`: `frame_*` | 156 | 134 | 9 |
| `screwdriver-detection-yysmk`: `frame_*` | 343 | 49 | 7 |
| `screwdriver-detection-yysmk`: photos named by date | 371 | 40 | 8 |
| `object-detect1`: `frame*` | 83 | 15 | 2 |
| `scissor-tweezer-detection-2`: `Tweezer_frame_*` | 63 | 6 | 0 |

- **91 are certain** by file name: the first two rows, and 3 photos taken 11 to 20 seconds from a training photo.
- **23 are probable:** 18 frames, since a name like `frame_0328` does not say which clip it is from, and 5 photos whose names give the day but no time; by eye they show the same hand, tool and places as training photos.
- The count is a lower bound. Sources grouped only by near-duplicates may hold more sessions whose names do not show it.
- **Every `metal_pry_tool` box in the test (79) comes from a video that is also in training:** 28 from the phone teardown and 51 from the Dell video, which is split by 100-frame stretches.
- The Lenovo and Dell videos: 41 of the 60 Lenovo and 14 of the 51 Dell test frames lie fewer than 100 frames from a training frame.
- 16 training images look nearly the same as a tuning image (the Dell video, 7 of them copy-paste images made from it). The lab's check compared only against the test. This can flatter the score used to pick the best checkpoint, not the test.

The manifest lists the leaked groups under `leaked_groups`; `load` marks each image in them as `leaked`. The splits are unchanged, so published numbers can still be reproduced.
