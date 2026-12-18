# huss huss

(The code, targets and bundle ids are still named GolfSwingCoach; only the name people see is huss huss.)

Personal iPhone app that watches your golf swing through the camera, finds the
P1–P10 positions, checks your posture, and speaks the feedback into your
headphones after each swing, so you never have to look at the screen.

## How to use it

1. Put the phone on a tripod (see *Filming* below) and open the app. It opens
   in **standby**: the camera shows the picture so you can frame the shot, but
   swings are not detected. Tap **Start** (the middle button), or with AirPods
   in **press the stem once**, and the coach says "Detection on". Press again
   (or tap **Stop**) to turn it off: "Detection off". It also turns itself off
   after 5 minutes without a swing and says so. It stops while you are in
   Swings or Replay.
   The AirPods press is on by default (Settings › Headphones). While it is on
   the app holds the audio, so music from other apps stops (iOS only sends
   headphone presses to the app that is playing), and the phone does not lock
   on the camera screen (a press can only reach an open app).
2. Walk to the ball and set up. When you are still at address and fully in
   frame you hear a chime (the first time, it says which view it sees instead).
3. Swing. About 1–2 s after the finish it says the top fault ("You stood up
   through impact…"), or a rising three-note chime and "Good swing". After three swings in a row with the
   same fault it adds a drill tip.
4. If it can see you but not properly it tells you ("I can't see your feet…").
   An empty picture is not announced, since the coach is always on.

Every swing is saved (newest 50) with its analysis. In **Swings** you can
replay each one at 1/8× to 1×, jump to P1–P10, and see every check with its
measurement. **Analyse video** (top right in Swings) runs the same analysis on
a video from Photos, so you can check old range videos too. The swing is
found on its own: first by the live detector; if it finds none (the video is
slowed down, starts mid-setup or has cuts), by the pro-clip finder (see
Compare with a pro). A video where no one is seen says so.

Settings (sliders button, top right): **language English / 中文** (the whole
screen and the voice), right/left-handed, camera angle (auto, down the line,
face-on), front camera, 1, 2 or all faults per swing, **focus** on one check (said
every swing, pass or fail), speak tempo, trail-elbow check, AirPods press to
start / stop, save swings, and
"show tracking details" (fps and joint angles over the picture). The button top
left switches between the **back and front camera**.

In Replay, the strip of P1–P10 thumbnails jumps to each position; a red or
orange border means a check failed there.

## Checks

Down the line (from behind):

| Check | What it looks for |
|---|---|
| Posture at impact | Spine tilt at P7 lost more than 8° from address (standing up) |
| Posture after impact | Spine tilt lost more than 15° by P9 ("hold until 3 o'clock") |
| Club head at P2 | Shaft level going back: the club head is over the hands or a little outside them, not behind them (see below) |
| Hands above head | Hands clearly over the head at the top (P4): more than 30 % of body height above the nose (40 % major). A good top can show the hands a little over the head on camera (the reference is about 23 %) |
| Hip line | Pelvis moved toward the ball at P4 or P7 |
| Hands over the trail ankle | At the top the hands sit on the vertical line up from the right ankle |
| Lead arm on the shoulder line | At the top the left arm continues the line from the left shoulder through the right shoulder ("前手臂和肩膀一条线"). More than 20° above or below it is minor, 35° major. Pro tops measure within about 15°; Rahm's upright top about 25°. Skipped when the shoulders haven't turned enough to show a line |
| Room for the hands (grip–knee gap) | Down the line: the gap between the hands and the right knee coming into impact (the better of P6 and P7) vs. address. Losing more than 45 % is minor, 65 % major ("give your hands room: turn the right knee toward the left knee"). Pros lose 0–38 % |
| Right elbow pointing at the ground | At the top the corner of the bent right arm (away from the midpoint of shoulder and wrist) points down. On camera pros point it down and back 38–53°; more than 65° back is minor, 85° (level or up, flown) major. Said instead of "Trail elbow down" when both fire |
| Lead arm parallel to the shaft line | At the top the left arm (shoulder to wrist) is parallel to the shaft at address (the green line). More than 10° steeper means the hands are too high, more than 10° flatter means too low and flat; 20° is major |
| Club head no lower than the hands at the top | The shaft found at the top (P4): the club head must not drop below the hands. More than 3 % of body height below is minor, 10 % major. Up, level or dropping club lines are all searched; skipped when the shaft can't be seen (it is often hidden behind the head when it drops toward the target) |
| Trail forearm vertical at the top | **Main focus, spoken first.** Right elbow to right wrist within 20° of vertical (35° major), leaning out toward the ball or back behind you. The reference top is about 13° |
| Head height | Head dipped or rose at P4 or P7, or came up before the release (P8): "击球送杆后才能抬头" |
| Trail elbow down at the top | At P4 the right elbow is more than 4 % of body height above the left elbow (it flew up) |
| Arm triangle at the top | At P4 the elbows are less than 20 % of body height apart (the triangle folded) |
| Trail elbow (off by default) | Right elbow behind the right hip at P6 |
| Shaft going back | At P3 (lead arm parallel) the shaft is steep: its line points inside the ball |
| Shaft shallowing | At P5 (lead arm parallel coming down) it has shallowed: its line points outside the ball |
| Down on the plane line | At P6 the hands are on or under the green address plane line, not above it |
| Shaft in the follow-through | At P9 it exits steep again, pointing back inside the ball |

Face-on: hip sway at the top, head sway / lunge, hanging back at impact, lead
arm bent at the top, head height. Both views: tempo (backswing ÷ downswing),
and **same pattern each swing** (the hand path at P2–P9 compared with your
previous swing in the session).

### Steep – shallow – steep (Kyle Morris tutor video)

The four shaft checks above come from the tutor video: tour players go steep
going back, shallow coming down, and steep again in the follow-through, and
repeat that same pattern every swing whether they hit a draw or a fade. The
drill tip for them is the video's alignment-stick drill (over the stick going
back, under it coming down).

The body model does not see the club, so the shaft is found in the picture
itself (`Shaft/ShaftEstimator.swift`): the thin straight line leaving the
hands, searched only in the directions a shaft can point at that position, so
range lines and the horizon are not mistaken for it. Grey copies of the last
3 s of frames are kept while coaching for this. Where the line is not clear
(blur, the club against a busy background) the check is skipped, never
guessed. The shaft checks also need the ball, which is **found by itself** at
address (see below).

Tested on the tutor video's swings of Tommy Fleetwood: the shaft was found
correctly at P3, P4 and P5; at P9 against bright sky it was skipped.

All checks compare each position with **your own address pose**, measured in
body heights, so camera distance matters less. A check whose joints are not
seen clearly is skipped, never guessed. The numbers are starting values in
`CheckThresholds` (`Analysis/SwingChecks.swift`) and will need tuning on real
swings.

### Checkpoint lines

Drawn live and in Replay. Down the line, from the reference images:

- **Green slanted line**: the address shaft plane, from the ball up through the
  hands (the tutor video's green line).
- **Red circle**: the ball. Down the line it is **found automatically** the
  moment you settle at address (`Shaft/BallFinder.swift`): a small white spot
  on the ground beyond your toes, darker all round, about the size a ball
  should be next to your body, and preferably next to the club head. White
  shoes and range lines don't count. If two spots look equally like a ball it
  takes the club head instead, or nothing. Tested on the tutor video: Tommy's
  ball found in every frame where it is in the picture, nothing where it isn't.
  White and **yellow / orange** balls both work: while you set up, the frames
  keep their colour, and strong yellow or orange is lifted so a yellow range
  ball stands out from grass even when it is no brighter than the grass in grey. You can still **tap the ball** (live or in
  Replay) to set it by hand; a tapped ball wins until you clear it in
  Settings.
- **Orange line** (Replay, at P3, P5, P9): the shaft that was found, extended
  past the hands to the ground, so you can see whether it points inside or
  outside the ball.
- **Eye button** (top right, live and in Replay; also Settings › Display): turns every guide line, the hand trail and the ball ring off or on. The skeleton stays.
- **Line opacity** (Settings › Display, default 40 %): how solid the guide lines and skeleton are. Lines are thin and see-through so the golfer shows under them.
- **Red vertical line** up from the right ankle: the hands belong on it at the top.
- **Yellow line** (Replay, around the top): the left arm, extended past the
  shoulder. It should run parallel to the green address shaft line.
  **Pink line**: the right forearm, which should stand close to vertical.
  **White line**: the shoulder line, from the left shoulder through the right
  one and on toward the hands; the left arm should lie along it.
  **Orange line at P4**: the club from the hands to the club head.
- **Orange dashed vertical**: the hip line (臀线), along the back of the butt at
  address. The body model has no point there, so it is the hip joints moved
  away from the ball by 0.11 body heights (about 15 cm); the butt should stay
  on it through the turn. **White dashed**: head height at address.
- **Head box** (both views; live, Replay and Compare): a square round the head
  at address that stays put. The head should stay in it until the release
  (P8): in Replay and Compare it turns red when the head has moved more than
  4 % of body height (the head-height check's first step) before P8, and goes
  back to yellow after it, since the head may come up once the club is
  released. Live it stays yellow. Measured on the face points seen at both
  times, so an ear turning away does not count as movement
  (`Analysis/HeadBox.swift`).
- **Cyan dashed line along the spine**: at P2 the clubface should be parallel
  to it. Compare by eye for now (see limits).
- **Clubface at the top (P4), Replay only**: a box in the top-right corner shows
  the club head enlarged from the full-size video frame, with the lead
  forearm's angle drawn through it as a yellow dashed line. The leading edge
  parallel to it is square, more upright (toe hanging down) is open, flatter
  (face turned to the sky) is closed (`Shaft/ClubfaceEstimator.swift`). When the
  head's outline is clear, a red line marks the leading edge as read from the
  picture, with an open / square / closed estimate; compare the red line with
  the picture before trusting it. Leave room above your head in the picture, or
  the club head at the top is cut off.
- **Light-blue arm triangle** (live while the hands are above the neck; in
  Replay from P3 through the top to P5): the
  hands at the apex, a side down each arm to its elbow, and the base from elbow
  to elbow, as in the reference video. At the top it should stay whole: elbows
  about level, the trail elbow pointing down, the gap between the elbows kept
  rather than the trail elbow flying out or the arms folding. It is drawn from
  the tracked joints. On the reference video the joints traced the coach's
  triangle to within a few pixels; there the right elbow sat 2–3 % of body
  height below the left and the elbows were 29 % of body height apart, which
  the two triangle checks use as the standard (thresholds still to be tuned on
  real swings).

Face-on:

- **White dashed vertical**: your head at address.
- **Blue bar at the lead hip (前胯)**: where your lead hip was at address, from
  the belt to the thigh. The **orange dot** is your lead hip now: by impact it
  should have moved up to or past the bar.

Both views:

- **Orange dot with a white rim**: your hands (the grip).
- **White curve**: the hands' path. In Replay it draws from the takeaway of the
  swing you are watching up to the frame shown, so at the finish you see the
  whole arc; live it shows the last 2.5 s.
- All lines and the skeleton are **see-through** (55 %), so you can still see
  yourself and the club under them.
- The club head's path is **not drawn yet**: following the club head frame by
  frame with plain image analysis was tried and was not reliable (in the
  blurred downswing it locks onto the arms and the background). It needs a
  trained club-head detector.

## L-to-L drill (both hands, left hand only, right hand only)

Pick the mode from the chip under the status pill on the camera screen (or in
Settings → Training): **Full swing**, **L to L, both hands**, **L to L, left
hand only** or **L to L, right hand only**. The coach says the mode when
detection starts or when you switch.

The drill, from a coach's lesson (霁麟 Eddie): a half swing from the L going
back (lead arm level with the ground, club pointing up) to the L going through
(trail arm level, club up). It builds the arm pattern:

- The **shoulders (chest) turn** back and through and carry the hands
  (肩带手). Swinging with only the arms and hands, or pulling and scooping
  across, makes it stiff and hard to square the face.
- The wrist sets up into each L; the forearm turns over **by itself** with the
  club head's weight and momentum, never rolled on purpose.
- The lower body stays quiet on a steady axis.
- Learn it **one-handed first**: left hand alone (the one most people lack),
  then right hand alone, then both.

What the app checks in drill mode (the full-swing checks are off):

| Check | How | Fault |
|---|---|---|
| L going back / through | The hand's height against the shoulder line at the top (P4) and at the highest point after impact (P9) | More than 0.06 H below the shoulders: short of the L (0.14 H: major). More than 0.12 H above: past the L, a full swing |
| Shoulder turn back / through | How much the shoulder line narrows on camera (face-on) or widens (down the line), as degrees | Under 35° (under 20°: major) |
| Quiet lower body | The pelvis's biggest move from address (sideways face-on) | Over 0.05 H (0.08 H: major) |
| Head height | Same as for full swings | |
| Club head at P2 | Same as for full swings (down the line only) | |

Every fault is said after each rep (whatever "faults per swing" is set to),
then "Everything else was good" when the other checks passed. When the turn
is missing, the short L on that side is not said on top of it: turning is the
fix. A clean rep gets the good-swing chime and "Good. L to L, with the
shoulders turning the hands."

In one-handed modes the app follows **only that wrist** (the other hand can be
anywhere) and does not ask for the hands together at address. The swing
detector accepts a half swing (hands within 0.15 H of shoulder height) and a
slower downswing (up to 1.0 s) in all drill modes. Imported videos are analysed
in the mode chosen in Settings.

Measured on the coach's video (handheld and cut, so the numbers are rough):
his reps put the hand at the shoulders (−0.01 to +0.07 H) with the pelvis
within ±0.03 H; his arms-only demo kept the shoulder line at full width (no
turn) and the hand stopped 0.10–0.13 H short. The limits start from that and
need tuning on your own reps (`CheckThresholds`, `lShort…`, `lPast`, `turn…`,
`base…`).

Not checked: whether the club is really vertical at each L, the wrist set and
the forearm rotation. The club isn't tracked, only the body.

### Club head at P2

At P2 (hands at hip height going back, shaft level with the ground) the club
head should be **over the hands, or a little outside them**; it must not get
behind them. From down the line a shaft parallel to the target line points
almost straight at the camera, so it shows as a short stub hidden by the
hands. So the check looks at the P2 frame for a shaft lying **sideways** from
the hands:

- Found going toward your back: the club head is behind the hands, a fault
  (6 % of body height behind: minor; 25 %: major). The value is shown as
  "behind the hands".
- Found going toward the ball: outside the hands, fine.
- Nothing sideways, while the shaft did show up at address or P3 in the same
  setting: it pointed along the camera's view, so it was over the hands
  (fine).
- Otherwise (no frame, busy background, never found the shaft) the check is
  skipped, not guessed.

A line that carries on through the hands to the other side (range nets,
markings, the horizon) is ignored, and so are lines within 8° of it. So a
shaft lying right along such a line is skipped. Down the line only; it runs
in full swings and in the L-to-L drill. Not yet tried on your own swings: the
6 % / 25 % limits are starting points (`p2BehindMinor`, `p2BehindMajor`).

## Replay: guided replay, curves, club head trail

- **Guided replay** (wand button, right of play): plays the swing at ¼ speed
  and stops at **setup, the top, just before impact (P6) and the finish**.
  At each stop a zoomed-in cut of the frame appears (the hands and the right
  knee at setup and before impact, the hands at the top and finish), the
  worst fault there is shown and spoken (or what was checked and passed),
  then it carries on. The speaker button mutes it; ✕, play, the frame
  buttons or the slider stop it.
- **Checks / Curves** under the video: Curves draws three small charts over
  the swing, each with the playhead and the top and impact marked: the
  **grip–knee gap** (down the line, change from setup; shown at setup and
  from P6 into the follow-through), **torso lean** (degrees, dashed line =
  setup) and **head height** (% of body height, + is up). Drag on a chart to
  scrub.
- **Orange bar at knee height** (setup and into impact, down the line): from
  the right knee to the hands, with a white tick where the hands were at
  setup. The bar getting much shorter than the tick is the hands being
  crowded.
- **Orange club head trail** (down the line): solid where the club head was
  found in the picture, dashed where it is estimated (the blurred downswing:
  the shaft angle is carried from the last reading at the top to the ball at
  impact, releasing late). It needs the ball (tapped, or found at address)
  for the downswing part. Busy backgrounds and text over the video can put
  stray points on it.
- Opening an older swing runs the current checks on it again, so new checks
  show up on old swings too.

## Compare with a pro

Swings › **people button** opens **Pro swings**, your library of pro swing
videos. Tap **+** and pick a video from Photos (a screen recording of a reel
from a social app works), give the golfer's name and whether they swing
right- or left-handed. Pros are kept in `Documents/Pros`, apart from your own
swings, and never leave the phone. There is no built-in pro library: tour
footage is copyrighted, so you bring your own.

**Finding the pro's swing.** Pro clips break the live detector's rules: they
are often slowed down, start with no still address, replay the swing after a
cut and carry captions. `Compare/ProSwingFinder.swift` works on the whole pose
track by shape instead of timing: a top is a high point of the hands above the
shoulders with the hands at least 0.35 body heights lower on each side; its
address is where the hands sat lowest just before, in the same shot (a jump in
the body between frames starts a new shot); P1–P10 then come from the usual
position finder with timing limits wide enough for any speed. A clip with
several swings lists them all (long-press › Which swing). When no swing is
found (body tracking drops out, or the clip starts at the top), the clip opens
in **marking**: scrub to address, top, impact and finish and tap each; the
positions between are placed from those four. Long-press › Check or mark
positions opens it for any pro.

**Comparing.** In Replay tap the **split-screen button**, pick a pro (those
filmed from your angle are listed first), and the two swings play in step:
both reach every P position together, whatever their speeds, so a slow-motion
pro clip lines up with your real-time swing. Progress is linear in time
between positions (`SwingTimeline`).

- **Frame by frame**: the frame buttons step one frame (hold to keep
  stepping), or drag sideways over the videos, a frame every few points. Each
  step goes to the next frame of whichever video changes first, so no frame
  of either is skipped: a slow-motion pro clip moves on most steps, your
  real-time swing on some. The frame number of each video is shown on top.
  The outer buttons jump to the previous or next P position.
- **Side by side**: both videos with their skeletons (you green, the pro cyan).
- **Overlay**: the pro's skeleton drawn on your video, scaled to your height
  and standing on your feet at address, mirrored if filmed from the other side
  (`PoseAligner`).
- **The numbers** at the playhead, for both: spine tilt, lead arm angle, lead
  elbow (face-on only: from behind the arm crosses the chest), trail forearm
  lean (only with the hand above the elbow), hands height and depth, hips
  toward the ball (or target, face-on) and head height. Each golfer is measured from their own
  address, in their own body heights, facing the same way, so size, camera
  distance and side don't matter. Differences of 8° or 5 % of body height and
  more are orange, the two biggest highlighted.
- Tempo (backswing ÷ downswing) is a ratio, so it is right even for a
  slow-motion clip, as long as the slow motion is even.

Checked on four reels (three down the line, one face-on): the finder found the
swing in the three down-the-line ones (in one, the real-speed swing and its
slow-motion replay); the face-on one lost the body in most of the downswing
and needs marking.

## Apple Watch hand speed

Wear an Apple Watch (Series 9 or any watchOS 10+ watch) on your **lead wrist**
(the left for a right-handed golfer) with huss huss installed on it (it is
installed with the phone app; check the Watch app > My Watch if it is not).

- When detection starts on the phone, the phone starts the watch app with a
  **golf workout** (the only way a watch app can read fast motion and keep
  running with your arm down); when detection stops, the workout ends.
  You can also start and stop it on the watch.
- The watch reads its motion sensors **200 times a second** (Series 9; 100 on
  older watches) and finds each downswing: a burst of arm rotation above
  about 340°/s. From the top of the backswing (where the hands are still) it
  adds up the wrist's acceleration, turning it with the watch's own rotation,
  and takes the **highest speed of the lead hand** before impact.
- The phone pairs the watch's swing with the camera's swing by time (within
  0.8 s), says the hand speed after the feedback — *"Hand speed 20 miles an
  hour, 1 faster than your recent average"*, or in Chinese *"手速32公里，比最近
  平均快2"* (km/h in Chinese, mph in English) — and shows it on the last-swing
  card, in Swings and in Replay. A swing the camera missed is still spoken and
  logged. The comparison is with the average of your last 10 swings, said
  only when it differs by 1 or more.
- **Swings** starts with the trend: the last 50 swings and the 10-swing
  average, with the last, average and fastest. Tap a point for that swing.
- Settings > Apple Watch: turn the watch off, or keep it but stop the spoken
  hand speed.
- **It is hand speed, not club-head speed.** Turning it into club-head speed
  needs how much the club releases, which differs by player and swing (about
  10–20 % error); comparing with a launch monitor later could calibrate it.
  Tested on simulated swings (with forearm roll and sensor noise: within 1–2 %);
  not yet on a real wrist. Two things to watch there: the strap lets the watch
  move a little on the wrist, and near the bottom the hands pull about 12–16 g,
  close to the top of the motion sensor's range, so very fast swings may read
  a little low.

## Battery and heat

The camera, body tracking and screen all run while you practise, so the phone
warms up. To keep that down:

- **Detection is off until you start it** (Start button or AirPods press), and
  turns itself off after 5 minutes without an address or a swing.
- **Dark screen**: after 15 s without a touch, the screen goes black (the
  backlight turns down too) with a small status dot. While detecting, the
  detection and the voice carry on; **in standby the camera turns off too**, so
  the phone does almost nothing until you press the AirPods. Tap anywhere to
  wake it (that tap does not move the ball). Turn it off in Settings > Battery
  and heat (then the camera stays on in standby).
- **Body tracking slows down when nobody is in the picture** (6 a second) and
  in standby with the screen awake (15 a second). As soon as you step in it runs at full speed:
  slowing it while you set up was tried and lost swings (on the tutor video,
  30 a second while setting up found one swing of two, 20 a second none).
- **Grey frame copies** (for the shaft and ball finders) are only made with
  someone in the picture.
- Already there: if iOS reports the phone as hot, the camera drops from 120 to
  60 fps.

Also: keep the phone out of direct sun, take the case off, and don't charge it
while you practise.

## Filming

- **Down the line**: phone at hand height (about waist), behind you on the line
  extending back between your toe line and the ball, aimed at the target.
- **Face-on**: phone at hand height, square to your chest, ball in the middle.
- Whole body in frame, good light (120 fps blurs in low light).

## Build

Needs Xcode 16+ and an iPhone on iOS 17+ (the camera and body tracking do not work in the Simulator).

```sh
brew install xcodegen
xcodegen generate        # creates GolfSwingCoach.xcodeproj from project.yml
open GolfSwingCoach.xcodeproj
```

In Xcode, select the GolfSwingCoach target > Signing & Capabilities, pick your
team (a free personal team works), then run on your phone. Do the same for the
**SwingCoachWatch** target (bundle id `com.personal.GolfSwingCoach.watchkitapp`);
both use the **HealthKit** capability (for the golf workout). Running the phone
app installs the watch app on the paired watch. Run the unit tests
with ⌘U (they use synthetic swings, so they run in the Simulator).

For better Chinese or English voices, download an "Enhanced" voice in
Settings > Accessibility > Spoken Content > Voices; the app picks the best one installed.

The app icon is drawn by `tools/make-icon.swift`:
`swift tools/make-icon.swift GolfSwingCoach/Assets.xcassets/AppIcon.appiconset/AppIcon.png`

## Code map

| Path | What |
|---|---|
| `Camera/CameraManager.swift` | Capture session, front/back camera, frame rate, coach mode, auto-saving each swing |
| `Pose/PoseEstimator.swift` | Vision body pose → `BodyPose`, locks onto the golfer |
| `Pose/PoseGeometry.swift` | Aspect-correct angle math |
| `Swing/TrainingMode.swift` | Full swing or the L-to-L drill (both hands, left, right): grip hand and detector limits |
| `Swing/SwingDetector.swift` | Live state machine: framing, address, swing start, finish |
| `Swing/PoseRate.swift` | How often body tracking runs (slower with nobody in the picture or in standby) |
| `Swing/SwingPositions.swift` | Finds P1–P10 and tempo in a captured swing |
| `Swing/CameraAngle.swift` | Down the line vs face-on from the address pose |
| `Shaft/` | Grey frame store, the club-shaft finder, the ball finder and the top-of-swing clubface reader |
| `Analysis/SwingChecks.swift` | Posture checks, thresholds, reference geometry |
| `Analysis/FeedbackPlanner.swift` | Picks what to say after each swing |
| `Analysis/SwingMetrics.swift` | Grip–knee gap, torso lean and head height at any frame, and their curves |
| `Analysis/SwingGuide.swift` | Guided replay stops and what is said at each |
| `Shaft/ClubheadTrail.swift` | Club head found frame by frame, the downswing estimated |
| `Coach/Phrases.swift` | Every spoken and on-screen phrase in English and Chinese |
| `Coach/Standby.swift` | When the camera, screen and detection run (standby, auto-off) |
| `Coach/VoiceCoach.swift` | Speech and chime through the headphones, AirPods press to start / stop |
| `Import/VideoImporter.swift` | Analyse a video from Photos, or import a pro's |
| `Compare/` | Pro clips: swing finder (any speed), library storage, progress sync, skeleton alignment, the numbers compared |
| `Recording/SwingRecorder.swift` | Clip recording, poses and analysis JSON |
| `Views/` | Live screen, overlay and lines, swings list (with the hand-speed trend), replay, pro library, marking, compare |
| `../Shared/HandSpeed.swift` | Watch and phone: motion samples, swing finder and hand-speed integration, the message sent to the phone |
| `Watch/` | Phone side of the watch: start/stop it, receive swings, the hand-speed log |
| `../SwingCoachWatch/` | The watch app: golf workout, 200 Hz motion, sends each swing |

## Known limits

- **The clubface is only read at the top, and only as an estimate**; the shaft
  only roughly: both are found by plain image analysis (shaft at P3, P4, P5
  and P9), which needs daylight (short shutter) and a background that is not
  too busy. The top-of-swing estimate is not spoken: the live camera keeps only
  small frames, where the club head is a dozen pixels, so it is read in Replay
  from the saved full-size video. It has been checked on drawn test pictures,
  not yet on your own swings (the tutor reel has its status bar over the club
  head at the top). The clubface at P2 still needs a custom Core ML club model
  trained on labelled swing frames.
- No 3D body: everything is measured on the 2D picture, so the angles
  depend on where the phone stands (down the line or face-on, at hand height).
- In the Simulator the replay video can stall (no audio output there); the
  guided replay then steps through the frames itself.
- Importing a video needs a real iPhone: the Simulator has no body-tracking
  model, so an import there stops with "body tracking isn't available"
  instead of finding nothing. The unit tests use synthetic swings and run in
  the Simulator.
- You need about half a second of stillness at address for the chime and the
  saved clip. Swings without a clear pause are still analysed and spoken, but
  not saved.
- Pose runs on the newest frame whenever the previous one finishes (often
  30–60 per second), and the 2D model can lose the wrists in the fastest part
  of the downswing.
- Left/right labels from Vision are less reliable from behind; checks that
  need one specific side (trail elbow, lead arm) are the least trustworthy.
