# Golf Swing Coach

Personal iPhone app that watches a golf swing through the camera, finds the
P1–P9 positions and (later) speaks feedback to headphones after each swing.

## Status: step 1 of 4 (proof of concept)

- Back camera at up to 120 fps (1080p, falls back to 720p, then the default format).
- Apple Vision 2D body pose on device, drawn live as a skeleton, with a 2 s
  trail of the hands (the club grip proxy).
- Live readouts: camera fps, pose fps, spine tilt, lead arm angle, lead elbow bend.
- Record button saves each swing to `Documents/Swings/` as a `.mov` (full frame
  rate, so slow playback is real slow motion) plus a `.poses.json` pose track.
- Replay screen: 1/8× to 1× speed, frame-by-frame stepping, skeleton and hand
  path drawn over the video.
- Files are visible in the Files app (On My iPhone > Swing Coach) for copying off.

## Plan

1. **Camera and pose tracking** (this commit).
2. **Swing detection and P1–P9 tagging**: detect address stillness, swing
   start/finish, and tag P1–P9 frames from the pose track.
3. **Checks against the form checklist** in [`docs/swing-checklist.md`](docs/swing-checklist.md).
4. **Spoken feedback** to AirPods after each swing (AVSpeechSynthesizer).

## Build

Needs Xcode 16+ and an iPhone on iOS 17+ (the camera does not work in the Simulator).

```sh
brew install xcodegen
xcodegen generate        # creates GolfSwingCoach.xcodeproj from project.yml
open GolfSwingCoach.xcodeproj
```

In Xcode, select the GolfSwingCoach target > Signing & Capabilities, pick your
team (a free personal team works), then run on your phone. Run the unit tests
with ⌘U.

## Filming setup

From behind (down the line), phone at hand height (about waist), on the line
extending back between your toe line and the ball, aimed at the target. See
the checklist doc for why.

## Code map

| Path | What |
|---|---|
| `Camera/CameraManager.swift` | Capture session, frame rate, frame routing to Vision and recorder |
| `Pose/PoseEstimator.swift` | Vision body pose → `BodyPose` (normalized, top-left origin) |
| `Pose/BodyPose.swift` | Pose model, joints, handedness, skeleton bones |
| `Pose/PoseGeometry.swift` | Aspect-correct angle math and `SwingMetrics` |
| `Pose/PoseBuffer.swift` | Ring buffer of recent poses (input for step 2) |
| `Recording/SwingRecorder.swift` | AVAssetWriter recording plus pose track JSON |
| `Views/` | Live camera screen, overlay, HUD, recordings list, replay |

## Known limits

- Vision tracks the body only, not the club. Shaft-plane checks (steep–shallow–steep)
  will need club tracking later; until then the hands stand in for the grip.
- Pose runs on the newest frame whenever the previous one finishes, so pose fps
  can be lower than camera fps. The recording itself keeps every frame.
- The 2D model can lose the wrists at the fastest part of the downswing; motion
  blur at 120 fps in low light makes this worse. Film in good light.
