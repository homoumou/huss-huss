import CoreGraphics
import Foundation

/// Every number the posture checks use, in one place for tuning.
/// Distances are in body heights (H), angles in degrees.
struct CheckThresholds {
    var postureMinor = 8.0, postureMajor = 15.0
    var postureAfterMinor = 15.0, postureAfterMajor = 25.0
    var hipLineMinor = 0.04, hipLineMajor = 0.07
    var headHeightMinor = 0.04, headHeightMajor = 0.07
    /// Hands above the nose at the top, down the line. A good top can have the
    /// hands over the head on camera (reference: about 0.23 H above the nose),
    /// so only clearly higher than that counts.
    var handsAboveHeadMinor = 0.30, handsAboveHeadMajor = 0.40
    /// Hands at the top, sideways from the vertical line up from the trail ankle.
    var topAnkleMinor = 0.06, topAnkleMajor = 0.12
    var trailElbowMinor = 0.0, trailElbowMajor = 0.04
    /// Arm triangle at the top, down the line (reference swing: trail elbow
    /// 0.02–0.03 H below the lead elbow, elbows 0.29 H apart).
    /// Trail elbow higher than the lead elbow by more than this:
    var flyingElbowMinor = 0.04, flyingElbowMajor = 0.08
    /// Elbows closer together than this (the triangle folded):
    var triangleNarrowMinor = 0.20, triangleNarrowMajor = 0.15
    var hipSwayMinor = 0.06, hipSwayMajor = 0.10
    var headBackMinor = 0.08, headBackMajor = 0.12
    var lungeMinor = 0.05, lungeMajor = 0.08
    /// Face-on, the pelvis should be at least this far toward the target at impact.
    var hangingBackMin = 0.03
    var leadArmMinor = 145.0, leadArmMajor = 120.0
    var tempoMin = 2.2
    /// Shaft vs. the ball, in body heights: how far to the wrong side of the ball
    /// the shaft line may hit the ground before it counts.
    var shaftMinor = 0.02, shaftMajor = 0.08
    /// Hands at P6 above (outside) the address shaft-plane line, or far under it.
    var planeAboveMinor = 0.03, planeAboveMajor = 0.08
    /// Under the line is the shallowing the tutor wants; only flag it when far under.
    var planeBelowMinor = 0.2
    /// Hand path vs. the previous swing.
    var patternMinor = 0.06, patternMajor = 0.10
    /// Shaft readings below this clarity are ignored by the checks.
    var shaftConfidence = 0.3
    /// L-to-L drill. The hand at each L, above (+) or below (−) the shoulder
    /// line, in body heights: on the coach's reps it reaches the shoulders
    /// (−0.01 to +0.07); his arms-only demo stops 0.10–0.13 short.
    var lShortMinor = -0.06, lShortMajor = -0.14
    /// P2, down the line: how far the club head may sit behind the hands
    /// (toward the golfer's back), in body heights. Over the hands or a little
    /// outside them is right.
    var p2BehindMinor = 0.06, p2BehindMajor = 0.25
    /// Hand well above the shoulders (a full swing's top is about +0.15 or
    /// more): that's past the L.
    var lPast = 0.12
    /// Shoulder turn at each L, degrees (estimated from how the shoulder
    /// line's width changes on camera). Arms only: about 0.
    var turnMinor = 35.0, turnMajor = 20.0
    /// Pelvis movement from address during the drill.
    var baseMinor = 0.05, baseMajor = 0.08
    /// Lead arm at the top vs. the address shaft line, down the line: how many
    /// degrees steeper or flatter than parallel it may be.
    var armPlaneMinor = 10.0, armPlaneMajor = 20.0
    /// Club head at the top, down the line: how far it may drop below the
    /// hands, in body heights. Level with the hands or higher is right.
    var clubDropMinor = 0.03, clubDropMajor = 0.10
    /// Trail forearm at the top: degrees it may lean from vertical.
    var forearmMinor = 20.0, forearmMajor = 35.0
    /// Lead arm at the top vs. the shoulder line, down the line, degrees.
    /// Pros: within about 15°, the most upright about 25°.
    var armShouldersMinor = 20.0, armShouldersMajor = 35.0
    /// Where the trail elbow points at the top, down the line: degrees back
    /// from straight down (toward the golfer's back). On camera a good elbow
    /// points down and back about 40–55°; level (90°) or up has flown.
    var elbowBackMinor = 65.0, elbowBackMajor = 85.0
    /// Room between the hands and the trail knee coming into impact (the
    /// better of P6 and P7) vs. address. Pros lose 0–38 %.
    var gripKneeMinor = 0.45, gripKneeMajor = 0.65
}

extension Handedness {
    var trailShoulder: Joint { self == .right ? .rightShoulder : .leftShoulder }
    var trailElbow: Joint { self == .right ? .rightElbow : .leftElbow }
    var leadHip: Joint { self == .right ? .leftHip : .rightHip }
    var trailHip: Joint { self == .right ? .rightHip : .leftHip }
    var trailAnkle: Joint { self == .right ? .rightAnkle : .leftAnkle }
    var trailKnee: Joint { self == .right ? .rightKnee : .leftKnee }
}

/// Reference lines for the down-the-line view, from your checkpoint image:
/// the address shaft plane (ball up through the hands at address, the first
/// checkpoint) and the vertical line up from the trail ankle (the hands sit on
/// it at the top). Normalized points, top-left origin.
struct ReferenceGeometry: Equatable {
    var ball: CGPoint?
    var addressHands: CGPoint?
    var trailAnkle: CGPoint?
    var hipX: CGFloat?
    /// The back of the butt at address (down the line): the hip line. The body
    /// model has no point there, so it is the hips moved away from the ball
    /// by `buttDepth`. Nil without the aspect, the body height or the hands.
    var buttX: CGFloat?
    var headY: CGFloat?

    /// From the hip joints back to the back of the butt, in body heights (neck
    /// to ankles): about 15 cm on a 1.75 m golfer bent over at address.
    static let buttDepth: CGFloat = 0.11

    init(address: BodyPose, handedness: Handedness, ball: CGPoint?, aspect: CGFloat? = nil) {
        self.ball = ball
        addressHands = address.hands
        trailAnkle = address.point(handedness.trailAnkle)
            ?? address.point(.leftAnkle).flatMap { l in address.point(.rightAnkle).map { r in
                CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2) } }
        let hips = [address.point(.leftHip), address.point(.rightHip)].compactMap { $0 }
        hipX = hips.isEmpty ? address.point(.root)?.x : hips.map(\.x).reduce(0, +) / CGFloat(hips.count)
        headY = (address.point(.nose) ?? address.point(.leftEar) ?? address.point(.rightEar))?.y
        if let aspect, aspect > 0, let hipX, let hands = address.hands,
           let h = SwingSignals.bodyHeight(address, aspect: aspect) {
            let towardBall: CGFloat = hands.x >= hipX ? 1 : -1
            buttX = hipX - towardBall * Self.buttDepth * CGFloat(h) / aspect
        }
    }
}

enum SwingAnalyzer {
    /// - Parameters:
    ///   - frames: recent video frames, to find the club shaft in (down the line only).
    ///   - previous: the last swing, to compare hand paths with.
    static func analyze(_ capture: SwingCapture, positions: SwingPositions, handedness: Handedness,
                        angleSetting: CameraAngleSetting, mode: TrainingMode = .fullSwing,
                        ball: CGPoint? = nil, frames: FrameRing? = nil,
                        previous: SwingAnalysis? = nil,
                        thresholds: CheckThresholds = CheckThresholds(), date: Date = Date()) -> SwingAnalysis {
        let aspect = capture.aspect
        let classified = CameraAngleClassifier.classify(capture.address, aspect: aspect)
        var analysis = SwingAnalysis(
            date: date, handedness: handedness, angle: angleSetting.fixedAngle ?? classified,
            aspect: Double(aspect), bodyHeight: positions.bodyHeight, takeawayTime: positions.takeawayTime,
            positions: positions.marks, findings: [], tempo: positions.tempo,
            backswingSeconds: positions.backswingSeconds, downswingSeconds: positions.downswingSeconds,
            ball: ball, towardBall: 1, towardTarget: 1)
        analysis.mode = mode.isDrill ? mode : nil
        analysis.towardBall = towardBall(analysis)
        analysis.towardTarget = towardTarget(analysis)
        if let frames, analysis.angle == .downTheLine {
            analysis.shafts = ShaftEstimator.readings(analysis, frames: frames)
            analysis.estimatedBall = BallFinder.ball(for: analysis, frames: frames)
            analysis.clubOverHandsAtP2 = ShaftEstimator.clubOverHandsAtP2(analysis, frames: frames)
        }
        if let previous, previous.mode == analysis.mode, analysis.date.timeIntervalSince(previous.date) < 15 * 60 {
            analysis.patternDeviation = analysis.pathDeviation(from: previous)
        }
        analysis.findings = SwingChecks.run(analysis, thresholds: thresholds)
        return analysis
    }

    /// Runs the checks again, after the ball was tapped or a setting changed.
    static func recheck(_ analysis: SwingAnalysis, handedness: Handedness? = nil, angle: CameraAngle? = nil,
                        ball: CGPoint?? = nil, thresholds: CheckThresholds = CheckThresholds()) -> SwingAnalysis {
        var copy = analysis
        if let handedness { copy.handedness = handedness }
        if let angle { copy.angle = angle }
        if let ball { copy.ball = ball }
        copy.towardTarget = towardTarget(copy)
        copy.findings = SwingChecks.run(copy, thresholds: thresholds)
        return copy
    }

    /// Down the line the hands hang in front of the body, toward the ball.
    static func towardBall(_ a: SwingAnalysis) -> Double {
        let aspect = CGFloat(a.aspect)
        guard let address = a.address, let hands = SwingSignals.hands(address, aspect: aspect),
              let pelvis = SwingSignals.pelvis(address, aspect: aspect) else { return 1 }
        return hands.x >= pelvis.x ? 1 : -1
    }

    /// Face-on the hands swing back away from the target. Falls back to the
    /// shoulder labels if the hands barely moved sideways.
    private static func towardTarget(_ a: SwingAnalysis) -> Double {
        let aspect = CGFloat(a.aspect)
        if let address = a.address, let start = SwingSignals.hands(address, aspect: aspect) {
            for p in [PPosition.p3, .p2, .p4] {
                guard let pose = a.mark(p)?.pose, let hands = SwingSignals.hands(pose, aspect: aspect) else { continue }
                let dx = Double(hands.x - start.x)
                if abs(dx) / a.bodyHeight > 0.05 { return dx < 0 ? 1 : -1 }
            }
            if let lead = SwingSignals.point(address, a.handedness.leadShoulder, aspect: aspect),
               let trail = SwingSignals.point(address, a.handedness.trailShoulder, aspect: aspect),
               lead.x != trail.x {
                return lead.x > trail.x ? 1 : -1
            }
        }
        return 1
    }
}

/// The posture checks. Each compares a position with the golfer's own
/// address. A check whose joints are missing or unsure is skipped, never guessed.
enum SwingChecks {
    static func run(_ a: SwingAnalysis, thresholds t: CheckThresholds = CheckThresholds()) -> [Finding] {
        let c = Context(a)
        let mode = a.mode ?? .fullSwing
        let all: [Finding?] = [
            drillTurn(.drillTurnBack, .p4, c, t), drillL(.drillLBack, .p4, c, t),
            drillTurn(.drillTurnThrough, .p9, c, t), drillL(.drillLThrough, .p9, c, t), drillSteadyBase(c, t),
            clubheadP2(c, t),
            postureAtImpact(c, t), handsAboveHead(c, t), postureAfterImpact(c, t), hipLine(c, t),
            topOverAnkle(c, t), leadArmShoulders(c, t), trailElbowDown(c, t), gripKnee(c, t), leadArmPlane(c, t), clubAboveHead(c, t), trailForearm(c, t), flyingElbow(c, t), armTriangle(c, t), shaft(.shaftBackswing, c, t), shaft(.shaftDownswing, c, t), handsOnPlane(c, t),
            shaft(.shaftFollowThrough, c, t), hipSway(c, t), hangingBack(c, t), headSway(c, t), headHeight(c, t),
            leadArmBent(c, t), trailElbow(c, t), pattern(c, t), tempo(c, t),
        ]
        return all.compactMap { $0 }.filter { $0.check.angles.contains(a.angle) && $0.check.applies(to: mode) }
    }

    private struct Context {
        let a: SwingAnalysis
        let aspect: CGFloat
        let height: Double

        init(_ a: SwingAnalysis) {
            self.a = a
            aspect = CGFloat(a.aspect)
            height = max(a.bodyHeight, 0.01)
        }

        var dtl: Bool { a.angle == .downTheLine }
        var faceOn: Bool { a.angle == .faceOn }

        func pose(_ p: PPosition) -> BodyPose? { a.mark(p)?.pose }

        func point(_ joint: Joint, _ p: PPosition) -> CGPoint? {
            pose(p).flatMap { SwingSignals.point($0, joint, aspect: aspect, minConfidence: SwingSignals.checkConfidence) }
        }

        func hands(_ p: PPosition) -> CGPoint? {
            pose(p).flatMap { SwingSignals.hands($0, aspect: aspect, minConfidence: SwingSignals.checkConfidence) }
        }

        func pelvis(_ p: PPosition) -> CGPoint? {
            pose(p).flatMap { SwingSignals.pelvis($0, aspect: aspect, minConfidence: SwingSignals.checkConfidence) }
        }

        /// Spine tilt toward the ball, in degrees.
        func spineTilt(_ p: PPosition) -> Double? {
            pose(p).flatMap { SwingSignals.spineAngle($0, aspect: aspect, minConfidence: SwingSignals.checkConfidence) }
                .map { $0 * a.towardBall }
        }

        /// The same head keypoint at two positions (nose, else ears, else eyes).
        func head(_ p: PPosition, _ q: PPosition) -> (CGPoint, CGPoint)? {
            let options: [[Joint]] = [[.nose], [.leftEar, .rightEar], [.leftEye, .rightEye]]
            for joints in options {
                let a = SwingSignals.midpoint(joints.count > 1 ? point(joints[1], p) : nil, point(joints[0], p))
                let b = SwingSignals.midpoint(joints.count > 1 ? point(joints[1], q) : nil, point(joints[0], q))
                if let a, let b { return (a, b) }
            }
            return nil
        }

        /// Trail ankle at address, else the middle of both ankles.
        var trailAnkle: CGPoint? {
            point(a.handedness.trailAnkle, .p1)
                ?? SwingSignals.midpoint(point(.leftAnkle, .p1), point(.rightAnkle, .p1))
        }

        func headPoint(_ p: PPosition) -> CGPoint? {
            point(.nose, p) ?? SwingSignals.midpoint(point(.leftEar, p), point(.rightEar, p))
                ?? SwingSignals.midpoint(point(.leftEye, p), point(.rightEye, p))
        }
    }

    private static func grade(_ value: Double, minor: Double, major: Double) -> Severity {
        value > major ? .major : value > minor ? .minor : .ok
    }

    // MARK: Down the line

    private static func postureAtImpact(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let start = c.spineTilt(.p1), let impact = c.spineTilt(.p7) else { return nil }
        let drop = start - impact
        return Finding(check: .postureAtImpact, severity: grade(drop, minor: t.postureMinor, major: t.postureMajor),
                       value: drop, position: .p7)
    }

    /// "Hold your posture until 3 o'clock": checked at P9, else P8.
    private static func postureAfterImpact(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let start = c.spineTilt(.p1) else { return nil }
        for p in [PPosition.p9, .p8] {
            guard let later = c.spineTilt(p) else { continue }
            let drop = start - later
            return Finding(check: .postureAfterImpact,
                           severity: grade(drop, minor: t.postureAfterMinor, major: t.postureAfterMajor),
                           value: drop, position: p)
        }
        return nil
    }

    /// The butt stays on the line it had at address (does not move toward the ball).
    private static func hipLine(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let start = c.pelvis(.p1) else { return nil }
        var worst: (Double, PPosition)?
        for p in [PPosition.p4, .p7] {
            guard let pelvis = c.pelvis(p) else { continue }
            let shift = Double(pelvis.x - start.x) * c.a.towardBall / c.height
            if worst == nil || shift > worst!.0 { worst = (shift, p) }
        }
        guard let (shift, p) = worst else { return nil }
        return Finding(check: .hipLine, severity: grade(shift, minor: t.hipLineMinor, major: t.hipLineMajor),
                       value: shift, position: p)
    }

    private static func handsAboveHead(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let hands = c.hands(.p4), let head = c.headPoint(.p4) else { return nil }
        let above = Double(head.y - hands.y) / c.height
        return Finding(check: .handsAboveHead,
                       severity: grade(above, minor: t.handsAboveHeadMinor, major: t.handsAboveHeadMajor),
                       value: above, position: .p4)
    }

    /// At the top the hands sit on a vertical line up from the trail ankle
    /// (address). Value: signed offset toward the ball, in H.
    private static func topOverAnkle(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let hands = c.hands(.p4), let ankle = c.trailAnkle else { return nil }
        let out = Double(hands.x - ankle.x) * c.a.towardBall / c.height
        let variant: FindingVariant = out >= 0 ? .outFromAnkle : .behindAnkle
        return Finding(check: .topOverAnkle,
                       severity: grade(abs(out), minor: t.topAnkleMinor, major: t.topAnkleMajor),
                       value: out, position: .p4, variant: variant)
    }

    /// How steep a line rises, seen down the line: 0° flat, 90° straight up,
    /// above 90° leaning over toward the ball. `from` is the lower end.
    static func rise(from: CGPoint, to: CGPoint, towardBall: Double) -> Double? {
        let up = Double(from.y - to.y), away = Double(from.x - to.x) * towardBall
        guard hypot(up, away) > 1e-6 else { return nil }
        return atan2(up, away) * 180 / .pi
    }

    /// The address shaft line's rise: the ball up through the hands at address
    /// (the green line in Replay), else the shaft found at address.
    static func addressShaftRise(_ a: SwingAnalysis, confidence: Double = 0.3) -> Double? {
        let aspect = CGFloat(a.aspect)
        if let ball = a.effectiveBall, let address = a.address,
           let hands = SwingSignals.hands(address, aspect: aspect, minConfidence: SwingSignals.checkConfidence) {
            return rise(from: PoseGeometry.scaled(ball, aspect: aspect), to: hands, towardBall: a.towardBall)
        }
        if let r = a.shaft(.p1), r.confidence >= confidence {
            // `direction` points from the grip down to the club head.
            return rise(from: r.direction, to: .zero, towardBall: a.towardBall)
        }
        return nil
    }

    /// At the top the lead arm (shoulder to wrist) runs parallel to the shaft
    /// line at address. Steeper: hands too high, swing too upright; flatter:
    /// hands too low, swing too flat. Value: degrees steeper than the shaft line.
    private static func leadArmPlane(_ c: Context, _ t: CheckThresholds) -> Finding? {
        let h = c.a.handedness
        guard c.dtl, let shaft = addressShaftRise(c.a, confidence: t.shaftConfidence),
              let shoulder = c.point(h.leadShoulder, .p4),
              let wrist = c.point(h.leadWrist, .p4) ?? c.hands(.p4),
              // A real top: the hand well above the shoulder, the arm long enough to measure.
              Double(hypot(wrist.x - shoulder.x, wrist.y - shoulder.y)) > 0.12 * c.height,
              let arm = rise(from: shoulder, to: wrist, towardBall: c.a.towardBall) else { return nil }
        let steeper = arm - shaft
        return Finding(check: .leadArmPlane,
                       severity: grade(abs(steeper), minor: t.armPlaneMinor, major: t.armPlaneMajor),
                       value: steeper, position: .p4, variant: steeper >= 0 ? .armSteep : .armFlat)
    }

    /// At the top the club head stays up: never lower than the hands.
    /// Needs the shaft found at P4. Value: club head height above the hands, in H.
    private static func clubAboveHead(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let r = c.a.shaft(.p4), r.confidence >= t.shaftConfidence else { return nil }
        let rise: Double
        if let end = r.head {
            rise = Double(r.grip.y - end.y) / c.height
        } else {
            // No clear end: the shaft was seen for at least 0.1 H, so judge by that much.
            rise = -Double(r.direction.y) * 0.1
        }
        return Finding(check: .clubAboveHead, severity: grade(-rise, minor: t.clubDropMinor, major: t.clubDropMajor),
                       value: rise, position: .p4)
    }

    /// At the top the trail forearm (elbow to wrist) is close to vertical.
    /// Value: degrees from vertical, + with the hands toward the ball.
    private static func trailForearm(_ c: Context, _ t: CheckThresholds) -> Finding? {
        let h = c.a.handedness
        guard c.dtl, let elbow = c.point(h.trailElbow, .p4), let wrist = c.point(h.trailWrist, .p4),
              // Elbow under the hands; a flying elbow is its own check.
              elbow.y > wrist.y, Double(hypot(wrist.x - elbow.x, wrist.y - elbow.y)) > 0.06 * c.height else { return nil }
        let lean = atan2(Double(wrist.x - elbow.x) * c.a.towardBall, Double(elbow.y - wrist.y)) * 180 / .pi
        return Finding(check: .trailForearm, severity: grade(abs(lean), minor: t.forearmMinor, major: t.forearmMajor),
                       value: lean, position: .p4, variant: lean >= 0 ? .leanOut : .leanBack)
    }

    /// At the top the lead arm lies on the shoulder line: from the lead
    /// shoulder through the trail shoulder, on out to the hands. Value: degrees
    /// the arm is above (+, lifted) or below (−, under the shoulders) that line.
    private static func leadArmShoulders(_ c: Context, _ t: CheckThresholds) -> Finding? {
        let h = c.a.handedness
        guard c.dtl, let lead = c.point(h.leadShoulder, .p4), let trail = c.point(h.trailShoulder, .p4),
              let wrist = c.point(h.leadWrist, .p4) ?? c.hands(.p4) else { return nil }
        let sx = Double(trail.x - lead.x), sy = Double(trail.y - lead.y)
        let wx = Double(wrist.x - lead.x), wy = Double(wrist.y - lead.y)
        let shoulders = hypot(sx, sy)
        // The shoulders turned enough to show a line, and the arm long enough to measure.
        guard shoulders > 0.10 * c.height, hypot(wx, wy) > 0.12 * c.height else { return nil }
        let ux = sx / shoulders, uy = sy / shoulders
        // The side of the line that is up on screen.
        let (nx, ny) = -ux < 0 ? (uy, -ux) : (-uy, ux)
        let along = wx * ux + wy * uy, up = wx * nx + wy * ny
        guard along > 0 else { return nil }
        let degrees = atan2(up, along) * 180 / .pi
        return Finding(check: .leadArmShoulders,
                       severity: grade(abs(degrees), minor: t.armShouldersMinor, major: t.armShouldersMajor),
                       value: degrees, position: .p4, variant: degrees >= 0 ? .aboveShoulders : .belowShoulders)
    }

    /// At the top the trail elbow points at the ground: the bent arm's corner
    /// (away from the shoulder–wrist midpoint) faces down, not back or up.
    /// Value: degrees back from straight down; negative points toward the ball.
    private static func trailElbowDown(_ c: Context, _ t: CheckThresholds) -> Finding? {
        let h = c.a.handedness
        guard c.dtl, let s = c.point(h.trailShoulder, .p4), let e = c.point(h.trailElbow, .p4),
              let w = c.point(h.trailWrist, .p4) else { return nil }
        let mx = Double(s.x + w.x) / 2, my = Double(s.y + w.y) / 2
        let vx = Double(e.x) - mx, vy = Double(e.y) - my
        // The arm must be folded, or there is no corner to point.
        guard hypot(vx, vy) > 0.02 * c.height,
              Double(hypot(e.x - s.x, e.y - s.y)) > 0.06 * c.height,
              Double(hypot(w.x - e.x, w.y - e.y)) > 0.06 * c.height else { return nil }
        let back = atan2(-vx * c.a.towardBall, vy) * 180 / .pi
        return Finding(check: .trailElbowDown, severity: grade(back, minor: t.elbowBackMinor, major: t.elbowBackMajor),
                       value: back, position: .p4)
    }

    /// "Give your hands room on the downswing": coming into impact the gap
    /// between the hands and the trail knee stays close to what it was at
    /// address. Value: the change, −0.46 = 46 % less room. The better of P6
    /// and P7 counts, so one blurred frame does not decide it.
    private static func gripKnee(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl else { return nil }
        var best: (Double, PPosition)?
        for p in [PPosition.p6, .p7] {
            guard let pose = c.pose(p), let change = SwingMetric.gripKnee.value(pose, c.a) else { continue }
            if best == nil || change > best!.0 { best = (change, p) }
        }
        guard let (change, p) = best else { return nil }
        return Finding(check: .gripKnee, severity: grade(-change, minor: t.gripKneeMinor, major: t.gripKneeMajor),
                       value: change, position: p)
    }

    /// The arm triangle at the top (hands, lead elbow, trail elbow): the trail
    /// elbow points down, no higher than the lead elbow. Value: how far the
    /// trail elbow is above the lead elbow, in H.
    private static func flyingElbow(_ c: Context, _ t: CheckThresholds) -> Finding? {
        let h = c.a.handedness
        guard c.dtl, let lead = c.point(h.leadElbow, .p4), let trail = c.point(h.trailElbow, .p4) else { return nil }
        let higher = Double(lead.y - trail.y) / c.height
        return Finding(check: .flyingElbow, severity: grade(higher, minor: t.flyingElbowMinor, major: t.flyingElbowMajor),
                       value: higher, position: .p4)
    }

    /// The arm triangle keeps its width at the top: the elbows stay apart rather
    /// than folding together. Value: the gap between the elbows, in H.
    private static func armTriangle(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, c.hands(.p4) != nil, let left = c.point(.leftElbow, .p4), let right = c.point(.rightElbow, .p4)
        else { return nil }
        let gap = Double(hypot(left.x - right.x, left.y - right.y)) / c.height
        let severity: Severity = gap < t.triangleNarrowMajor ? .major : gap < t.triangleNarrowMinor ? .minor : .ok
        return Finding(check: .armTriangle, severity: severity, value: gap, position: .p4)
    }

    /// Trail elbow in front of the trail hip in the downswing.
    private static func trailElbow(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl else { return nil }
        let h = c.a.handedness
        for p in [PPosition.p6, .p5] {
            guard let elbow = c.point(h.trailElbow, p), let hip = c.point(h.trailHip, p) else { continue }
            let behind = -Double(elbow.x - hip.x) * c.a.towardBall / c.height
            return Finding(check: .trailElbow, severity: grade(behind, minor: t.trailElbowMinor, major: t.trailElbowMajor),
                           value: behind, position: p)
        }
        return nil
    }

    // MARK: Club shaft (steep, shallow, steep)

    /// Where the shaft line, extended past the butt end, meets the ground at the
    /// ball's depth: positive = inside the ball (between ball and feet), in H.
    static func shaftOffset(_ reading: ShaftReading, ball: CGPoint, aspect: CGFloat, towardBall: Double,
                            bodyHeight: Double) -> Double? {
        guard let hit = reading.groundPoint(atY: ball.y, aspect: aspect) else { return nil }
        return Double(ball.x - hit.x) * Double(aspect) * towardBall / max(bodyHeight, 0.01)
    }

    /// Going back (P3) and in the follow-through (P9) the shaft is steep, pointing
    /// inside the ball; coming down (P5) it shallows and points outside it.
    private static func shaft(_ check: CheckID, _ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let ball = c.a.effectiveBall else { return nil }
        let candidates: [PPosition]
        switch check {
        case .shaftBackswing: candidates = [.p3]
        case .shaftDownswing: candidates = [.p5]
        default: candidates = [.p9, .p10]
        }
        for p in candidates {
            guard let reading = c.a.shaft(p), reading.confidence >= t.shaftConfidence,
                  let inside = shaftOffset(reading, ball: ball, aspect: c.aspect, towardBall: c.a.towardBall,
                                           bodyHeight: c.height) else { continue }
            // Steep checks fail when the line lands outside; the shallow one when it lands inside.
            let wrongSide = check == .shaftDownswing ? inside : -inside
            return Finding(check: check, severity: grade(wrongSide, minor: t.shaftMinor, major: t.shaftMajor),
                           value: inside, position: p)
        }
        return nil
    }

    /// P2 (shaft parallel to the ground going back), down the line: the club
    /// head should be over the hands or a little outside them, never behind
    /// them. Value: club head toward the ball from the hands, body heights.
    private static func clubheadP2(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, c.pose(.p2) != nil else { return nil }
        if let r = c.a.shaft(.p2), r.confidence >= t.shaftConfidence {
            let reach = r.head.map { Double(($0.x - r.grip.x) * c.aspect) }
                ?? Double(r.direction.x) * 0.3 * c.height
            let outward = reach * c.a.towardBall / c.height
            let behind = -outward
            return Finding(check: .clubheadP2, severity: grade(behind, minor: t.p2BehindMinor, major: t.p2BehindMajor),
                           value: outward, position: .p2,
                           variant: behind > t.p2BehindMinor ? .behindHands : .outsideHands)
        }
        if c.a.clubOverHandsAtP2 == true {
            return Finding(check: .clubheadP2, severity: .ok, value: 0, position: .p2, variant: .overHands)
        }
        return nil
    }

    /// "The club comes back down on the line": at P6 the hands are on, or just
    /// under, the address shaft-plane line (ball up through the hands). Value: H above it.
    private static func handsOnPlane(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.dtl, let ballN = c.a.effectiveBall, let start = c.hands(.p1), let pelvis = c.pelvis(.p1) else { return nil }
        let ball = PoseGeometry.scaled(ballN, aspect: c.aspect)
        let ux = start.x - ball.x, uy = start.y - ball.y
        let length = hypot(ux, uy)
        guard length > 0 else { return nil }
        func side(_ p: CGPoint) -> Double { Double((ux * (p.y - ball.y) - uy * (p.x - ball.x)) / length) }
        let body = side(pelvis)
        guard abs(body) > 0.01 else { return nil }
        for p in [PPosition.p6, .p5] {
            guard let hands = c.hands(p) else { continue }
            let above = -side(hands) * (body > 0 ? 1 : -1) / c.height
            let severity: Severity = above > t.planeAboveMajor ? .major
                : above > t.planeAboveMinor ? .minor : -above > t.planeBelowMinor ? .minor : .ok
            return Finding(check: .handsOnPlane, severity: severity, value: above, position: p,
                           variant: above >= 0 ? .aboveLine : .belowLine)
        }
        return nil
    }

    // MARK: Face-on

    private static func hipSway(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.faceOn, let start = c.pelvis(.p1), let top = c.pelvis(.p4) else { return nil }
        let shift = Double(top.x - start.x) * -c.a.towardTarget / c.height
        return Finding(check: .hipSway, severity: grade(shift, minor: t.hipSwayMinor, major: t.hipSwayMajor),
                       value: shift, position: .p4)
    }

    private static func hangingBack(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.faceOn, let start = c.pelvis(.p1), let impact = c.pelvis(.p7) else { return nil }
        let shift = Double(impact.x - start.x) * c.a.towardTarget / c.height
        let severity: Severity = shift < 0 ? .major : shift < t.hangingBackMin ? .minor : .ok
        return Finding(check: .hangingBack, severity: severity, value: shift, position: .p7)
    }

    private static func headSway(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.faceOn else { return nil }
        var results: [Finding] = []
        if let (start, top) = c.head(.p1, .p4) {
            let back = Double(top.x - start.x) * -c.a.towardTarget / c.height
            results.append(Finding(check: .headSway, severity: grade(back, minor: t.headBackMinor, major: t.headBackMajor),
                                   value: back, position: .p4, variant: .swayedBack))
        }
        if let (start, impact) = c.head(.p1, .p7) {
            let forward = Double(impact.x - start.x) * c.a.towardTarget / c.height
            results.append(Finding(check: .headSway, severity: grade(forward, minor: t.lungeMinor, major: t.lungeMajor),
                                   value: forward, position: .p7, variant: .lunged))
        }
        guard let worst = results.max(by: { $0.severity < $1.severity }) else { return nil }
        return worst.isFault ? worst : Finding(check: .headSway, severity: .ok, value: worst.value, position: worst.position)
    }

    private static func leadArmBent(_ c: Context, _ t: CheckThresholds) -> Finding? {
        let h = c.a.handedness
        guard c.faceOn, let pose = c.pose(.p4),
              c.point(h.leadShoulder, .p4) != nil, c.point(h.leadElbow, .p4) != nil, c.point(h.leadWrist, .p4) != nil,
              let s = pose.point(h.leadShoulder), let e = pose.point(h.leadElbow), let w = pose.point(h.leadWrist)
        else { return nil }
        let angle = PoseGeometry.jointAngle(s, vertex: e, w, aspect: c.aspect)
        let severity: Severity = angle < t.leadArmMajor ? .major : angle < t.leadArmMinor ? .minor : .ok
        return Finding(check: .leadArmBent, severity: severity, value: angle, position: .p4)
    }

    // MARK: Both angles

    /// The head should keep its address height at the top and impact, and not
    /// come up before the release (P8): "击球送杆后才能抬头", lift the head only
    /// once the club has been sent through. At P8 only lifting counts.
    private static func headHeight(_ c: Context, _ t: CheckThresholds) -> Finding? {
        var worst: Finding?
        for p in [PPosition.p4, .p7, .p8] {
            guard let (start, later) = c.head(.p1, p) else { continue }
            let drop = Double(later.y - start.y) / c.height
            if p == .p8, drop >= 0 { continue }
            let finding = Finding(check: .headHeight,
                                  severity: grade(abs(drop), minor: t.headHeightMinor, major: t.headHeightMajor),
                                  value: drop, position: p, variant: drop > 0 ? .dipped : .rose)
            if worst == nil || abs(drop) > abs(worst!.value) { worst = finding }
        }
        return worst
    }

    // MARK: L-to-L drill

    /// Did the hand get to the L (about shoulder height)? Back at P4, through at P9.
    private static func drillL(_ check: CheckID, _ p: PPosition, _ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.a.mode?.isDrill == true else { return nil }
        // No L going through (the hand hardly rose after impact): judge the
        // highest of the other positions after impact instead.
        let options = check == .drillLThrough && c.pose(p) == nil ? [PPosition.p8, .p10] : [p]
        let candidates = options.compactMap { q in c.hands(q).map { (q, $0) } }
        guard let (q, _) = candidates.min(by: { $0.1.y < $1.1.y }), let pose = c.pose(q),
              let hands = SwingSignals.hands(pose, aspect: c.aspect, minConfidence: SwingSignals.checkConfidence),
              let shoulders = SwingSignals.shoulders(pose, aspect: c.aspect, minConfidence: SwingSignals.checkConfidence)
        else { return nil }
        let above = Double(shoulders.y - hands.y) / c.height
        let severity: Severity = above < t.lShortMajor ? .major
            : above < t.lShortMinor || above > t.lPast ? .minor : .ok
        return Finding(check: check, severity: severity, value: above, position: q,
                       variant: above > t.lPast ? .pastL : above < t.lShortMinor ? .shortOfL : nil)
    }

    /// How far the shoulders turned at the L, in degrees, from the width of the
    /// shoulder line on camera. Face-on it narrows as the shoulders turn;
    /// down the line it widens (from nearly end-on at address).
    static func shoulderTurn(_ pose: BodyPose, address: BodyPose, angle: CameraAngle, aspect: CGFloat) -> Double? {
        let k = SwingSignals.checkConfidence
        func width(_ p: BodyPose) -> Double? {
            guard let l = SwingSignals.point(p, .leftShoulder, aspect: aspect, minConfidence: k),
                  let r = SwingSignals.point(p, .rightShoulder, aspect: aspect, minConfidence: k) else { return nil }
            return SwingSignals.distance(l, r)
        }
        guard let w0 = width(address), let w = width(pose), w0 > 0,
              let neck = SwingSignals.point(address, .neck, aspect: aspect, minConfidence: k),
              let root = SwingSignals.point(address, .root, aspect: aspect, minConfidence: k) else { return nil }
        let degrees = 180 / Double.pi
        switch angle {
        case .faceOn:
            return acos(min(1, w / w0)) * degrees
        case .downTheLine:
            // Shoulders seen square on are about 0.75 of the torso length.
            let full = 0.75 * SwingSignals.distance(neck, root)
            guard full > 0 else { return nil }
            return max(0, (asin(min(1, w / full)) - asin(min(1, w0 / full))) * degrees)
        case .unknown:
            return nil
        }
    }

    private static func drillTurn(_ check: CheckID, _ p: PPosition, _ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.a.mode?.isDrill == true, let pose = c.pose(p), let address = c.pose(.p1),
              let turn = shoulderTurn(pose, address: address, angle: c.a.angle, aspect: c.aspect) else { return nil }
        let severity: Severity = turn < t.turnMajor ? .major : turn < t.turnMinor ? .minor : .ok
        return Finding(check: check, severity: severity, value: turn, position: p)
    }

    /// The lower body stays quiet: the pelvis's biggest move from address
    /// (sideways face-on, any direction down the line).
    private static func drillSteadyBase(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard c.a.mode?.isDrill == true, let start = c.pelvis(.p1) else { return nil }
        var worst: (Double, PPosition)?
        for p in PPosition.allCases where p != .p1 && p != .p10 {
            guard let pelvis = c.pelvis(p) else { continue }
            let move = c.faceOn ? Double(abs(pelvis.x - start.x)) / c.height
                : SwingSignals.distance(pelvis, start) / c.height
            if worst == nil || move > worst!.0 { worst = (move, p) }
        }
        guard let (move, p) = worst else { return nil }
        return Finding(check: .drillSteadyBase, severity: grade(move, minor: t.baseMinor, major: t.baseMajor),
                       value: move, position: p)
    }

    /// Tour players repeat the same pattern every swing: hand path vs. the last swing.
    private static func pattern(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard let deviation = c.a.patternDeviation else { return nil }
        return Finding(check: .pattern, severity: grade(deviation, minor: t.patternMinor, major: t.patternMajor),
                       value: deviation, position: nil)
    }

    private static func tempo(_ c: Context, _ t: CheckThresholds) -> Finding? {
        guard let tempo = c.a.tempo else { return nil }
        return Finding(check: .tempo, severity: tempo < t.tempoMin ? .minor : .ok, value: tempo, position: nil)
    }
}
