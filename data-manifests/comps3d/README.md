# Dataset card: `comps3d` (part detector)

What the original part model (run D) was trained, tuned and tested on. 3,593 images: 1,661 real and 1,476 copy-paste images for training, and 456 real ones for tuning and testing. Ten classes, all of report Table 7.2; there is no `battery_connector`.

## Sources

| Source | Project and version | URL | Licence | Unit of the split |
| --- | --- | --- | --- | --- |
| `lenovo-g50-80` | Roboflow `mhosseinhi-fh4i6/auto-exkxv` v7 and `mhosseinhi/lenovo_g50-0gscz-gvpst` v6 | https://universe.roboflow.com/mhosseinhi-fh4i6/auto-exkxv, https://universe.roboflow.com/mhosseinhi/lenovo_g50-0gscz-gvpst | CC BY 4.0 | 100 frames of video |
| `del-lzmeu` | Roboflow `mhosseinhi/del-lzmeu` v16 | https://universe.roboflow.com/mhosseinhi/del-lzmeu | CC BY 4.0 | 100 frames of video |
| `laptop-parts-ndmxf-3iyx6` | Roboflow `extract-3qmdt/laptop-parts-ndmxf-3iyx6` v6: many brands | https://universe.roboflow.com/extract-3qmdt/laptop-parts-ndmxf-3iyx6 | CC BY 4.0 stated, **doubtful** (below) | clip or photo session where the name shows it, else near-duplicates |
| `laptop-disassembly` | Roboflow `robothon1/laptop-disassembly` v2 | https://universe.roboflow.com/robothon1/laptop-disassembly | CC BY 4.0 stated, **doubtful** (below) | near-duplicates |
| `latitude-3520-set02` | Roboflow `latitude-3520-part-installation-2/latitude-3520-set02` v3; 46 images turned upright by the lab | https://universe.roboflow.com/latitude-3520-part-installation-2/latitude-3520-set02 | CC BY 4.0 | clip or photo session |
| `wlan-installation-test01` | Roboflow `wlan-installation/wlan-installation-test01` v10 | https://universe.roboflow.com/wlan-installation/wlan-installation-test01 | **unknown**: the export itself says "Unknown" | clip or photo session |
| `synthetic` | Made by the lab from training images of the sources above | none | follows its sources | train only |

Roboflow licences are the uploader's claim, from each export's files.

- **Pictures that the uploader cannot license.** `laptop-parts-ndmxf-3iyx6` holds a stock photo with an Alamy watermark (image 2F9C3B5), an amazon.in product picture, one with a Technibble logo and many frames of repair videos. `laptop-disassembly` looks like image-search results.
- **iFixit: possibly.** One training image of `laptop-parts-ndmxf-3iyx6`, `frame_000065_q47_b197`, is a video frame captioned "Surface Laptop 3 Teardown". It may be from iFixit's video; this is not confirmed. This was a look at small pictures, one per group, of `laptop-parts-ndmxf-3iyx6` (without most of its loose-drive photos) and all of `laptop-disassembly`. No other iFixit mark was seen. The other sources were checked by file name only.

## Splits

Printed by `python -m anchor_ml.datasets load comps3d`.

| Split | Source | Images | battery | battery_connector | bottom_cover | fan | heatsink | ram | ram_slot | ssd | hdd | storage_slot | wifi_card |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| train | del-lzmeu | 265 | 0 | 0 | 256 | 0 | 0 | 326 | 1 | 0 | 0 | 0 | 191 |
| train | laptop-disassembly | 20 | 0 | 0 | 0 | 14 | 0 | 17 | 0 | 0 | 0 | 0 | 0 |
| train | laptop-parts-ndmxf-3iyx6 | 665 | 203 | 0 | 0 | 387 | 0 | 222 | 0 | 301 | 138 | 0 | 173 |
| train | latitude-3520-set02 | 73 | 29 | 0 | 0 | 0 | 31 | 0 | 0 | 48 | 30 | 40 | 0 |
| train | lenovo-g50-80 | 509 | 244 | 0 | 178 | 194 | 462 | 316 | 206 | 0 | 221 | 61 | 171 |
| train | synthetic | 1476 | 444 | 0 | 331 | 593 | 849 | 1319 | 964 | 886 | 360 | 701 | 967 |
| train | wlan-installation-test01 | 129 | 21 | 0 | 0 | 57 | 16 | 24 | 68 | 24 | 20 | 5 | 48 |
| **train** | all | 3137 | 941 | 0 | 765 | 1245 | 1358 | 2224 | 1239 | 1259 | 769 | 807 | 1550 |
| tune | del-lzmeu | 51 | 0 | 0 | 51 | 0 | 0 | 49 | 49 | 0 | 0 | 0 | 51 |
| tune | laptop-disassembly | 3 | 0 | 0 | 0 | 5 | 0 | 3 | 0 | 0 | 0 | 0 | 0 |
| tune | laptop-parts-ndmxf-3iyx6 | 79 | 28 | 0 | 0 | 55 | 0 | 21 | 0 | 35 | 12 | 0 | 26 |
| tune | lenovo-g50-80 | 113 | 84 | 0 | 30 | 91 | 226 | 109 | 63 | 0 | 90 | 5 | 80 |
| **tune** | all | 246 | 112 | 0 | 81 | 151 | 226 | 182 | 112 | 35 | 102 | 5 | 157 |
| test | del-lzmeu | 50 | 0 | 0 | 50 | 0 | 0 | 66 | 3 | 0 | 0 | 0 | 45 |
| test | laptop-disassembly | 1 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 0 |
| test | laptop-parts-ndmxf-3iyx6 | 49 | 18 | 0 | 0 | 37 | 0 | 12 | 0 | 21 | 3 | 0 | 10 |
| test | latitude-3520-set02 | 35 | 10 | 0 | 0 | 0 | 14 | 0 | 0 | 16 | 12 | 22 | 0 |
| test | lenovo-g50-80 | 60 | 54 | 0 | 51 | 7 | 20 | 11 | 7 | 0 | 7 | 3 | 7 |
| test | wlan-installation-test01 | 15 | 4 | 0 | 0 | 0 | 2 | 22 | 2 | 5 | 2 | 3 | 2 |
| **test** | all | 210 | 86 | 0 | 101 | 44 | 36 | 112 | 12 | 42 | 24 | 28 | 64 |

**The test leaks: at least 70 of its 210 images.** Frames of the same clips, and photos of the same sessions, are in training and in the test. The lab grouped these sources by difference hash, but photos seconds apart, and frames that Roboflow had rotated and cropped, look different to it.

| Clip or session (from the file names) | Train | Tune | Test |
| --- | ---: | ---: | ---: |
| `g14` | 48 | 4 | 10 |
| `g14-1` | 57 | 12 | 3 |
| `frame_*_q*_b*`: several clips, not told apart by name | 149 | 23 | 13 |
| `IMG_20241212_*`, `PXL_20241127_*`: photos of `laptop-parts-ndmxf-3iyx6` | 26 | 6 | 3 |
| `IMG_20241206_*`, `IMG_20241209_*`: Latitude 3520 photos | 45 | 0 | 29 |
| `unnamed-*`: Latitude 3520 photos, in two exports | 36 | 0 | 11 |
| `r13_PNG`, `f10_PNG`: one picture each, in `laptop-parts-ndmxf-3iyx6` and `laptop-disassembly` | 2 | 1 | 1 |

- **46 are certain** by file name: 13 clip frames, 29 Latitude photos taken at most 26 seconds from a training photo (12 of them at most 1 second), 3 photos taken 1 to 5 seconds from one, and `r13_PNG`, whose training copy is mirrored and cropped.
- **24 are probable:** the 13 `frame_*` images and the 11 `unnamed-*` photos. Their names give no clip or time, but by eye they show the same laptops on the same tables.
- Of the other 140 test images, 110 are Lenovo and Dell frames and 10 are a clip of the Latitude, all laptops that are also in training. Only 20 images are of anything else.
- `PXL_20241127_111228650` has 9 training images and 1 tuning image, in different stretches.
- The Lenovo and Dell videos are in train and test in different 100-frame stretches: 58 of the 60 Lenovo and 20 of the 50 Dell test frames lie fewer than 100 frames from a training frame.
- The loose-drive photos (`ssd-*`, `hard_disk-*`) look like one session split over all three parts. This is not counted above.

The manifest lists the leaked groups under `leaked_groups` and the two shared pictures under `leaked_originals`; `load` marks each such image as `leaked`. The splits are unchanged, so published numbers can still be reproduced.
