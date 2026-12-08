# C4 Recording: the clip folder

Contract version 0.1.0. Used by DATA, REF, IOS and ML (`PLAN.md` Section 5).

A recording is one folder per clip. It holds what report 6.7.6 says a bench clip needs, in sync: RGB frames, LiDAR depth, the camera pose from ARKit, the intrinsics and the timestamps. It adds metadata and labelled events. A clip from the Stray Scanner app already has the first four files in this layout. Converting it (`REF-01`) adds `metadata.json` and `frames.csv`, and `events.jsonl` once the clip is labelled. The app's own recorder (`IOS-03`) writes the same layout.

Recordings of participants are private and never enter git. Only the clip's manifest entry under `data-manifests/` does, with file hashes (`AGENTS.md` Section 10). Frames are stored only with consent (NFR-07).

## Layout

```
<clip_id>/
  metadata.json        required  the clip's description; contracts/recording-metadata.schema.json
  rgb.mp4              required  the RGB video, as Stray Scanner writes it
  frames.csv           required  one row per RGB frame: frame,t
  depth/               required  000000.png, 000001.png, ...: one depth map per frame
  confidence/          optional  000000.png, ...: ARKit depth confidence per pixel, 0 low, 1 medium, 2 high
  odometry.csv         required  the camera pose per frame
  camera_matrix.csv    required  the 3x3 intrinsics at full RGB resolution
  intrinsics.csv       optional  per-frame intrinsics, when they vary: frame,fx,fy,cx,cy
  imu.csv              optional  as Stray Scanner writes it; not used yet
  events.jsonl         optional  labelled events; contracts/recording-events.schema.json
  occluder/            optional  000000.png, ...: occluder mask per frame, 255 where a hand or tool covers the scene
```

`<clip_id>` follows the naming of `docs/recording/protocol.md` (`DATA-01`). It contains no person's name.

## Files

**`frames.csv`.** Header `frame,t`. `frame` counts from 0 and indexes every per-frame file (`depth/000123.png` is frame 123). `t` is seconds on the device's monotonic clock since the first frame. Every other time in the clip (odometry, events, C2 observations of the clip) uses this clock.

**`depth/`.** 16-bit single-channel PNG, depth in millimetres, 0 where there is no depth. On the iPhone 13 Pro Max it is 256 × 192, much coarser than RGB. Fit planes and take medians over regions; never read depth at a single screw (implementation plan Section 8).

**`odometry.csv`.** Header `timestamp,frame,x,y,z,qx,qy,qz,qw`. One row per frame: the camera's position in metres and its orientation as a unit quaternion, giving `T_world_from_camera` in ARKit's world frame. The camera axes follow ARKit: x right, y up, z backward out of the screen. `timestamp` is the device's timestamp as Stray Scanner writes it; `frame` joins it to `frames.csv`.

**`camera_matrix.csv`.** Three rows of three comma-separated numbers: `fx,0,cx` / `0,fy,cy` / `0,0,1`, in pixels at full RGB resolution (`metadata.json` `rgb.width` and `rgb.height`). Scale it for the depth resolution.

**`occluder/`.** 8-bit PNG at depth or RGB resolution (`metadata.json` says which). It stands in for the hand mask when computing the hidden share offline. Its source (height above the face plane from depth, an open hand model, or hand labels) is the ADR of `REF-04`.

**`events.jsonl`.** One JSON object per line, in time order: ground truth labelled from the video after the take, or the app recorder's event button (`DATA-07`). The evaluation (`EV-01`) reads it for NFR-01, 02, 03 and 10.

## Rules

- Every per-frame file and every `frames.csv` row exist for the same frame numbers. A dropped frame is missing from all of them, never present in one and absent from another.
- Times are seconds, distances metres, depth millimetres, pixels at the stated resolution (`AGENTS.md` Section 7).
- A clip with `consent.frames_stored` false is never kept. The recorder refuses to start without consent (NFR-07).
- `REF-01` checks sync: RGB, depth and pose line up within one frame.

## Open

- The pose convention and the timestamp clock of Stray Scanner files are as described above from its export format. `REF-01` confirms them on the `HW-07` test clip and corrects this file if they differ.
