# Datasets not used yet

Named in `PLAN.md` but with no manifest. Whoever uses one first writes its spec (`ml/datasets/`) and its full card, and checks its licence and whether it holds iFixit images. Roboflow URLs are https://universe.roboflow.com/ and the project's name; their licences come from the export's files, as the uploader's claim.

| Dataset | Known | Licence | iFixit images |
| --- | --- | --- | --- |
| `tools4` (lab) | `tools3` plus hand-held images from `x-tool-in-hand-videox`, `workinghands`, `interaction-detection`, `pml-op/pml-op` v8, `viking-o30dv/ford-bn9fi` v1 and `cristians-workspace-thlyt/recortador_puas` v2. Do not use: it trains on the hand-held test's source, and its surgical tweezers hurt that class (`PLAN.md` 2.5, L6) | CC BY 4.0, all six | not checked |
| `tools4c` (lab) | `tools3` plus 1,311 hand-held images. The same sources as `tools4d` with fewer negatives, so its card covers them | CC BY 4.0, both | not checked |
| `tools_handocc` (lab) | `tools3` plus 3,048 copies with pasted hands from `nguyn-trn-bo-long/hand-segment-pnvzg` v2. The training on it failed (`PLAN.md` 2.5, L2) | CC BY 4.0 for the hands | not checked |
| `presence_absence` (Roboflow) | Classes `empty_hole` and `screw_present`. Optional pre-training for screws. Not on disk; its project page could not be read, so its owner and version are unknown | CC BY 4.0 according to `docs/implementation-plan.md`; not confirmed | unknown |
| Fraunhofer connector set | "Image dataset for AI-based detection of electronic connectors", v1, 263 images with YOLO boxes, 762 MB: https://zenodo.org/records/18267392. Location only, no plugged or unplugged state. Not on disk | CC BY 4.0, on the record | the record does not mention any |
| BusyHands | Hands and tools in 13 assembly tasks, about 7,900 real and rendered images: https://arxiv.org/abs/1902.07262. No plastic pry tools. Not on disk | unknown: the paper's page states none for the data | unknown |
