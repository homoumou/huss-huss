import CoreGraphics
import XCTest
@testable import GolfSwingCoach

/// Fake face-on pose tracks of a right-handed golfer doing the L-to-L drill:
/// the hands swing on an arc around the shoulders from address up to the L
/// going back (hand at shoulder height), down through impact and up to the L
/// going through, while the shoulders turn (their line narrows on camera).
///
/// Points are designed in "square" space (x already multiplied by the 9:16
/// aspect), like `SyntheticSwing`. Body height (neck to ankles) is 0.5.
struct SyntheticLToL {
    var grip: GripHand?
    /// Degrees the shoulders turn at each L (about 0 when only the arms swing).
    var turn = 60.0
    /// How far the hands swing on the arc, degrees from address (90 = at shoulder height).
    var reach = 90.0
    /// Pelvis slide toward the trail side at the L going back (square units).
    var pelvisSlide: CGFloat = 0
    var fps = 60.0

    static let aspect: CGFloat = 9.0 / 16.0
    let settle = 0.3, still = 1.2, back = 0.9, down = 0.4, through = 0.45, hold = 1.2

    private var takeaway: Double { settle + still }
    private var top: Double { takeaway + back }
    var impact: Double { top + down }
    private var end: Double { impact + through + hold }

    private let center = CGPoint(x: 0.28, y: 0.375)  // middle of the shoulders
    private let radius: CGFloat = 0.225

    func poses() -> [BodyPose] {
        stride(from: 0.0, through: end, by: 1 / fps).enumerated().map { pose(at: $0.element, frame: $0.offset) }
    }

    private func smoothstep(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        return u * u * (3 - 2 * u)
    }

    /// Swing progress: -1 at the L going back, 0 at address and impact, +1 at the L going through.
    private func phase(_ t: Double) -> Double {
        if t < takeaway { return 0 }
        if t < top { return -smoothstep((t - takeaway) / back) }
        if t < impact {
            let u = (t - top) / down
            return -(1 - u * u)
        }
        let u = min(1, (t - impact) / through)
        return 1 - (1 - u) * (1 - u)
    }

    func pose(at t: Double, frame: Int) -> BodyPose {
        let s = phase(t)
        let phi = CGFloat(s * reach * .pi / 180)
        // Hands on the arc; image x toward the target is +x for this golfer.
        var hands = CGPoint(x: center.x + radius * sin(phi), y: center.y + radius * cos(phi))
        if t < settle { hands.x += 0.04 * CGFloat(sin(2 * .pi * 3 * t)) }
        let theta = CGFloat(abs(s) * turn * .pi / 180)
        let half = 0.075 * cos(theta)
        let slide = -pelvisSlide * CGFloat(max(0, -s))

        var p: [Joint: CGPoint] = [
            .nose: CGPoint(x: 0.28, y: 0.30), .leftEye: CGPoint(x: 0.29, y: 0.29),
            .rightEye: CGPoint(x: 0.27, y: 0.29), .leftEar: CGPoint(x: 0.30, y: 0.30),
            .rightEar: CGPoint(x: 0.26, y: 0.30), .neck: CGPoint(x: 0.28, y: 0.36),
            .leftShoulder: CGPoint(x: center.x + half, y: 0.37), .rightShoulder: CGPoint(x: center.x - half, y: 0.38),
            .root: CGPoint(x: 0.28 + slide, y: 0.55), .leftHip: CGPoint(x: 0.32 + slide, y: 0.55),
            .rightHip: CGPoint(x: 0.24 + slide, y: 0.55), .leftKnee: CGPoint(x: 0.33, y: 0.70),
            .rightKnee: CGPoint(x: 0.23, y: 0.70), .leftAnkle: CGPoint(x: 0.35, y: 0.86),
            .rightAnkle: CGPoint(x: 0.21, y: 0.86),
        ]
        switch grip {
        case nil:
            p[.leftWrist] = CGPoint(x: hands.x + 0.004, y: hands.y - 0.003)
            p[.rightWrist] = CGPoint(x: hands.x - 0.004, y: hands.y + 0.003)
        case .left:
            p[.leftWrist] = hands
            p[.rightWrist] = CGPoint(x: 0.17, y: 0.52)  // free hand resting on the trail hip
        case .right:
            p[.rightWrist] = hands
            p[.leftWrist] = CGPoint(x: 0.39, y: 0.52)
        }
        for (shoulder, elbow, wrist) in [(Joint.leftShoulder, Joint.leftElbow, Joint.leftWrist),
                                         (.rightShoulder, .rightElbow, .rightWrist)] {
            let a = p[shoulder]!, b = p[wrist]!
            p[elbow] = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }

        var joints: [Joint: CGPoint] = [:]
        var confidence: [Joint: Float] = [:]
        for (k, (joint, point)) in p.sorted(by: { $0.key.rawValue < $1.key.rawValue }).enumerated() {
            let n = sin(Double(frame * 7919 + k * 104_729) * 12.9898) * 43_758.5453
            let jitter = CGFloat((n - floor(n)) * 2 - 1) * 0.0015
            joints[joint] = CGPoint(x: (point.x + jitter) / Self.aspect, y: point.y - jitter)
            confidence[joint] = 0.9
        }
        var pose = BodyPose(time: t, joints: joints, confidence: confidence)
        pose.grip = grip
        return pose
    }

    /// Runs the track through a detector set up for `mode`, and analyses the first swing.
    func analysis(mode: TrainingMode) -> SwingAnalysis? {
        Self.analysis(poses(), mode: mode)
    }

    static func analysis(_ poses: [BodyPose], mode: TrainingMode) -> SwingAnalysis? {
        var detector = SwingDetector(aspect: aspect, thresholds: mode.detectorThresholds, timing: mode.timing)
        let finished = poses.flatMap { detector.process($0, time: $0.time) }.compactMap(\.finished)
        guard let (capture, positions) = finished.first else { return nil }
        return SwingAnalyzer.analyze(capture, positions: positions, handedness: .right, angleSetting: .faceOn,
                                     mode: mode)
    }
}

final class LToLTests: XCTestCase {
    private func finding(_ a: SwingAnalysis, _ check: CheckID) -> Finding? {
        a.findings.first { $0.check == check }
    }

    func testCleanRepBothHands() throws {
        let a = try XCTUnwrap(SyntheticLToL().analysis(mode: .lToL))
        XCTAssertEqual(a.mode, .lToL)
        XCTAssertNotNil(a.mark(.p4))
        XCTAssertNotNil(a.mark(.p9), "the L going through")
        for check in [CheckID.drillLBack, .drillLThrough, .drillTurnBack, .drillTurnThrough, .drillSteadyBase] {
            let f = try XCTUnwrap(finding(a, check), "\(check)")
            XCTAssertEqual(f.severity, .ok, "\(check) \(f.value)")
        }
        XCTAssertEqual(try XCTUnwrap(finding(a, .drillTurnBack)).value, 60, accuracy: 6)
        XCTAssertEqual(try XCTUnwrap(finding(a, .drillLBack)).value, 0, accuracy: 0.03)
        XCTAssertEqual(try XCTUnwrap(finding(a, .drillLThrough)).value, 0, accuracy: 0.03)
        // Only drill checks (and the head) in drill mode.
        XCTAssertTrue(a.findings.allSatisfy { $0.check.applies(to: .lToL) })
        var planner = FeedbackPlanner()
        XCTAssertEqual(planner.plan(a, settings: FeedbackSettings()), [.drillGood])
    }

    func testHalfSwingIsNotAFullSwing() {
        // Arms only, hands short of the shoulders: a half swing, ignored in full-swing mode.
        XCTAssertNil(SyntheticLToL(turn: 3, reach: 74).analysis(mode: .fullSwing))
    }

    func testArmsOnlyIsCalledOut() throws {
        // The coach's fault demo: no shoulder turn, the hand stops ~0.12 H below the shoulders.
        let a = try XCTUnwrap(SyntheticLToL(turn: 3, reach: 74).analysis(mode: .lToL))
        XCTAssertEqual(finding(a, .drillTurnBack)?.severity, .major)
        XCTAssertEqual(finding(a, .drillTurnThrough)?.severity, .major)
        let short = try XCTUnwrap(finding(a, .drillLBack))
        XCTAssertEqual(short.variant, .shortOfL)
        XCTAssertNotEqual(short.severity, .ok)
        // The turn is the fix: the short L is not said on top of it.
        let ranked = FeedbackPlanner.rankedFaults(a, enabled: CheckID.defaultEnabled).map(\.check)
        XCTAssertEqual(ranked.first, .drillTurnBack)
        XCTAssertFalse(ranked.contains(.drillLBack))
        let text = Phrase.fault(ranked.first.flatMap { c in a.findings.first { $0.check == c } }!, .right).text(.zh)
        XCTAssertTrue(text.contains("肩膀没转"), text)
    }

    func testLeftHandOnly() throws {
        let rep = SyntheticLToL(grip: .left)
        let a = try XCTUnwrap(rep.analysis(mode: .lToLLeft))
        XCTAssertEqual(a.mode, .lToLLeft)
        XCTAssertEqual(finding(a, .drillLBack)?.severity, .ok)
        XCTAssertEqual(finding(a, .drillLThrough)?.severity, .ok)
        // Both-hands mode wants the hands together at address, so it finds no swing.
        let unGripped = rep.poses().map { pose -> BodyPose in
            var p = pose
            p.grip = nil
            return p
        }
        XCTAssertNil(SyntheticLToL.analysis(unGripped, mode: .lToL))
    }

    func testRightHandOnly() throws {
        let a = try XCTUnwrap(SyntheticLToL(grip: .right).analysis(mode: .lToLRight))
        XCTAssertEqual(finding(a, .drillLBack)?.severity, .ok)
        XCTAssertEqual(finding(a, .drillTurnThrough)?.severity, .ok)
    }

    func testLowerBodySlide() throws {
        let a = try XCTUnwrap(SyntheticLToL(pelvisSlide: 0.05).analysis(mode: .lToL))
        let f = try XCTUnwrap(finding(a, .drillSteadyBase))
        XCTAssertEqual(f.severity, .major, "\(f.value)")
    }

    func testFullSwingInDrillModeIsPastTheL() throws {
        var detector = SwingDetector(aspect: SyntheticSwing.aspect, thresholds: TrainingMode.lToL.detectorThresholds,
                                     timing: TrainingMode.lToL.timing)
        let swing = SyntheticSwing(view: .faceOn)
        let (capture, positions) = try XCTUnwrap(swing.events(&detector).compactMap(\.finished).first)
        let a = SwingAnalyzer.analyze(capture, positions: positions, handedness: .right, angleSetting: .faceOn,
                                      mode: .lToL)
        let f = try XCTUnwrap(finding(a, .drillLBack))
        XCTAssertEqual(f.variant, .pastL)
        XCTAssertEqual(f.severity, .minor)
    }

    func testFullSwingHasNoDrillChecks() throws {
        let a = try XCTUnwrap(SyntheticSwing(view: .faceOn).analysis())
        XCTAssertNil(a.mode)
        XCTAssertFalse(a.findings.contains { $0.check.isDrill })
    }

    func testOneHandFollowsTheGrippingWrist() {
        var pose = BodyPose(time: 0, joints: [.leftWrist: CGPoint(x: 0.4, y: 0.5), .rightWrist: CGPoint(x: 0.2, y: 0.7)],
                            confidence: [.leftWrist: 0.9, .rightWrist: 0.9])
        XCTAssertEqual(pose.hands!.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(pose.hands!.y, 0.6, accuracy: 1e-9)
        pose.grip = .right
        XCTAssertEqual(pose.hands, CGPoint(x: 0.2, y: 0.7))
        XCTAssertEqual(SwingSignals.hands(pose, aspect: 1), CGPoint(x: 0.2, y: 0.7))
        // Averaging and interpolating keep the grip.
        XCTAssertEqual(BodyPose.mean([pose, pose.shifted(by: 0.1)])?.grip, .right)
        XCTAssertEqual(BodyPose.interpolate(pose, pose.shifted(by: 0.1), at: 0.05).grip, .right)
    }

    func testDrillSaysEveryFaultThenThatTheRestWasGood() throws {
        var a = try XCTUnwrap(SyntheticLToL().analysis(mode: .lToL))
        func set(_ check: CheckID, _ severity: Severity, _ variant: FindingVariant? = nil) {
            let i = try! XCTUnwrap(a.findings.firstIndex { $0.check == check })
            a.findings[i].severity = severity
            a.findings[i].variant = variant
        }
        set(.drillLBack, .minor, .pastL)
        set(.drillSteadyBase, .minor)
        var planner = FeedbackPlanner()
        let phrases = planner.plan(a, settings: FeedbackSettings(maxFaults: 1))
        let checks = phrases.compactMap { p -> CheckID? in
            if case .fault(let f, _) = p { return f.check }
            return nil
        }
        XCTAssertEqual(checks, [.drillLBack, .drillSteadyBase])
        XCTAssertEqual(phrases.last, .restGood)
        // A full swing still says just the set number.
        a.mode = nil
        var full = FeedbackPlanner()
        XCTAssertEqual(full.plan(a, settings: FeedbackSettings(maxFaults: 1)).count, 1)
    }

    func testGoodSwingGetsTheChime() {
        XCTAssertTrue(Phrase.drillGood.isPraise)
        XCTAssertTrue(Phrase.goodSwing.isPraise)
        XCTAssertFalse(Phrase.restGood.isPraise)
        XCTAssertFalse(Phrase.ready.isPraise)
        // About 0.4 s of 16-bit mono at 44.1 kHz, plus the header.
        XCTAssertEqual(VoiceCoach.chimeWAV().count, 44 + Int(0.09 * 44_100) * 4 + Int(0.22 * 44_100) * 2, accuracy: 4)
    }

    func testDrillPhrasesInBothLanguages() {
        for check in CheckID.allCases where check.isDrill {
            for lang in CoachLanguage.allCases {
                XCTAssertFalse(Phrases.checkName(check, .right, lang).isEmpty)
                XCTAssertFalse(Phrases.drill(check, .right, lang).isEmpty)
                for variant in [nil, FindingVariant.shortOfL, .pastL] {
                    let f = Finding(check: check, severity: .minor, value: -0.1, position: .p4, variant: variant)
                    XCTAssertFalse(Phrases.fault(f, .right, lang).isEmpty)
                }
            }
            for mode in TrainingMode.allCases {
                XCTAssertFalse(Phrase.drillOn(mode).text(.zh).isEmpty)
            }
        }
    }
}
