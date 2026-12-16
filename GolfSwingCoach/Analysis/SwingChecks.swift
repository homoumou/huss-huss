import CoreGraphics
import Foundation

/// Every number the posture checks use, in one place for tuning.
/// Distances are in body heights (H), angles in degrees.
struct CheckThresholds {
    var postureMinor = 8.0, postureMajor = 15.0
    var postureAfterMinor = 15.0, postureAfterMajor = 25.0
    var hipLineMinor = 0.04, hipLineMajor = 0.07
    var headHeightMinor = 0.04, headHeightMajor = 0.07
    var handsAboveHeadMinor = 0.02, handsAboveHeadMajor = 0.08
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
}

extension Handedness {
    var trailShoulder: Joint { self == .right ? .rightShoulder : .leftShoulder }
    var trailElbow: Joint { self == .right ? .rightElbow : .leftElbow }
    var leadHip: Joint { self == .right ? .leftHip : .rightHip }
    var trailHip: Joint { self == .right ? .rightHip : .leftHip }
    var trailAnkle: Joint { self == .right ? .rightAnkle : .leftAnkle }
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
    var headY: CGFloat?

    init(address: BodyPose, handedness: Handedness, ball: CGPoint?) {
        self.ball = ball
        addressHands = address.hands
        trailAnkle = address.point(handedness.trailAnkle)
            ?? address.point(.leftAnkle).flatMap { l in address.point(.rightAnkle).map { r in
                CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2) } }
        let hips = [address.point(.leftHip), address.point(.rightHip)].compactMap { $0 }
        hipX = hips.isEmpty ? address.point(.root)?.x : hips.map(\.x).reduce(0, +) / CGFloat(hips.count)
        headY = (address.point(.nose) ?? address.point(.leftEar) ?? address.point(.rightEar))?.y
    }
}

enum SwingAnalyzer {
    /// - Parameters:
    ///   - frames: recent video frames, to find the club shaft in (down the line only).
    ///   - previous: the last swing, to compare hand paths with.
    static func analyze(_ capture: SwingCapture, positions: SwingPositions, handedness: Handedness,
                        angleSetting: CameraAngleSetting, ball: CGPoint? = nil, frames: FrameRing? = nil,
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
        analysis.towardBall = towardBall(analysis)
        analysis.towardTarget = towardTarget(analysis)
        if let frames, analysis.angle == .downTheLine {
            analysis.shafts = ShaftEstimator.readings(analysis, frames: frames)
            analysis.estimatedBall = BallFinder.ball(for: analysis, frames: frames)
        }
        if let previous, analysis.date.timeIntervalSince(previous.date) < 15 * 60 {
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
        let all: [Finding?] = [
            postureAtImpact(c, t), handsAboveHead(c, t), postureAfterImpact(c, t), hipLine(c, t),
            topOverAnkle(c, t), flyingElbow(c, t), armTriangle(c, t), shaft(.shaftBackswing, c, t), shaft(.shaftDownswing, c, t), handsOnPlane(c, t),
            shaft(.shaftFollowThrough, c, t), hipSway(c, t), hangingBack(c, t), headSway(c, t), headHeight(c, t),
            leadArmBent(c, t), trailElbow(c, t), pattern(c, t), tempo(c, t),
        ]
        return all.compactMap { $0 }.filter { $0.check.angles.contains(a.angle) }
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

    /// Hands at the top between the ball-to-hands and ball-to-neck lines. Needs the ball.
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

    private static func headHeight(_ c: Context, _ t: CheckThresholds) -> Finding? {
        var worst: Finding?
        for p in [PPosition.p4, .p7] {
            guard let (start, later) = c.head(.p1, p) else { continue }
            let drop = Double(later.y - start.y) / c.height
            let finding = Finding(check: .headHeight,
                                  severity: grade(abs(drop), minor: t.headHeightMinor, major: t.headHeightMajor),
                                  value: drop, position: p, variant: drop > 0 ? .dipped : .rose)
            if worst == nil || abs(drop) > abs(worst!.value) { worst = finding }
        }
        return worst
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
