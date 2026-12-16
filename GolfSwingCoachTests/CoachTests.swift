import ImageIO
import XCTest
@testable import GolfSwingCoach

final class CameraAngleTests: XCTestCase {
    private let aspect = SyntheticSwing.aspect

    func testClassifiesBothViews() {
        XCTAssertEqual(CameraAngleClassifier.classify(SyntheticSwing().pose(at: 1, frame: 0), aspect: aspect), .downTheLine)
        XCTAssertEqual(CameraAngleClassifier.classify(SyntheticSwing(view: .faceOn).pose(at: 1, frame: 0), aspect: aspect), .faceOn)
    }

    func testAmbiguousShouldersWithoutTieBreakersIsUnknown() {
        // Shoulders half as wide as the torso is long, no hips or ankles.
        let torso: CGFloat = 0.2
        let pose = BodyPose(time: 0, joints: [
            .neck: CGPoint(x: 0.5, y: 0.4), .root: CGPoint(x: 0.5, y: 0.4 + torso),
            .leftShoulder: CGPoint(x: 0.5 + 0.25 * torso / aspect, y: 0.4),
            .rightShoulder: CGPoint(x: 0.5 - 0.25 * torso / aspect, y: 0.4),
        ], confidence: [:])
        XCTAssertEqual(CameraAngleClassifier.classify(pose, aspect: aspect), .unknown)
    }
}

final class PhrasesTests: XCTestCase {
    private var everyPhrase: [Phrase] {
        var phrases: [Phrase] = [.coachOn, .coachOff, .autoOff, .handSpeed(9, change: 0.5), .handSpeed(9, change: nil), .ready, .goodSwing, .tempo(2.8)]
        phrases += FramingIssue.allCases.map(Phrase.framing)
        phrases += CameraAngle.allCases.map(Phrase.angle)
        let variants: [FindingVariant?] = [nil, .dipped, .rose, .swayedBack, .lunged, .outFromAnkle, .behindAnkle]
        for h in Handedness.allCases {
            for check in CheckID.allCases {
                phrases += [.checkPassed(check, h), .checkSkipped(check, h), .drill(check, h)]
                for v in variants {
                    phrases.append(.fault(Finding(check: check, severity: .minor, value: 1.9, position: .p4, variant: v), h))
                }
            }
        }
        return phrases
    }

    func testEveryPhraseHasBothLanguages() {
        for phrase in everyPhrase {
            let en = phrase.text(.en), zh = phrase.text(.zh)
            XCTAssertFalse(en.isEmpty, "\(phrase)")
            XCTAssertFalse(zh.isEmpty, "\(phrase)")
            XCTAssertNotEqual(en, zh, "\(phrase)")
            XCTAssertTrue(zh.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, "no Chinese: \(zh)")
            XCTAssertFalse(en.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, "Chinese in English: \(en)")
        }
    }

    func testSidesFollowHandedness() {
        let f = Finding(check: .handsAboveHead, severity: .major, value: 0.1, position: .p4)
        XCTAssertTrue(Phrase.fault(f, .right).text(.en).contains("right shoulder"))
        XCTAssertTrue(Phrase.fault(f, .left).text(.en).contains("left shoulder"))
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("右肩"))
    }

    func testValueFormatting() {
        XCTAssertEqual(Phrases.value(Finding(check: .postureAtImpact, severity: .minor, value: 12.4), .en), "12°")
        XCTAssertEqual(Phrases.value(Finding(check: .hipLine, severity: .minor, value: 0.057), .en), "6% of height")
        XCTAssertEqual(Phrases.value(Finding(check: .tempo, severity: .ok, value: 2.84), .en), "2.8 : 1")
    }

    func testBeepIsAValidWAV() {
        let wav = VoiceCoach.beepWAV()
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertGreaterThan(wav.count, 44 + 1000)
    }
}

final class FeedbackPlannerTests: XCTestCase {
    private func analysis(_ findings: [Finding]) -> SwingAnalysis {
        SwingAnalysis(date: Date(), handedness: .right, angle: .downTheLine, aspect: 9.0 / 16.0, bodyHeight: 0.5,
                      takeawayTime: 0, positions: [], findings: findings, tempo: 3.0, backswingSeconds: 0.84,
                      downswingSeconds: 0.28, ball: nil, towardBall: 1, towardTarget: 1)
    }

    private let headMinor = Finding(check: .headHeight, severity: .minor, value: 0.05, position: .p4, variant: .dipped)
    private let hipMajor = Finding(check: .hipLine, severity: .major, value: 0.08, position: .p7)
    private let postureMinor = Finding(check: .postureAtImpact, severity: .minor, value: 10, position: .p7)

    func testGoodSwing() {
        var planner = FeedbackPlanner()
        XCTAssertEqual(planner.plan(analysis([]), settings: FeedbackSettings()), [.goodSwing])
    }

    func testMajorFaultsComeFirstThenCheckOrder() {
        var planner = FeedbackPlanner()
        var settings = FeedbackSettings()
        settings.maxFaults = 2
        let phrases = planner.plan(analysis([headMinor, postureMinor, hipMajor]), settings: settings)
        XCTAssertEqual(phrases, [.fault(hipMajor, .right), .fault(postureMinor, .right)])
    }

    func testOnlyOneFaultByDefault() {
        var planner = FeedbackPlanner()
        XCTAssertEqual(planner.plan(analysis([headMinor, hipMajor]), settings: FeedbackSettings()).count, 1)
    }

    func testDisabledChecksAreNotSaid() {
        var planner = FeedbackPlanner()
        var settings = FeedbackSettings()
        settings.enabledChecks.remove(.hipLine)
        XCTAssertEqual(planner.plan(analysis([hipMajor]), settings: settings), [.goodSwing])
    }

    func testFocusModeSaysPassOrSkip() {
        var planner = FeedbackPlanner()
        var settings = FeedbackSettings()
        settings.focus = .hipLine
        let ok = Finding(check: .hipLine, severity: .ok, value: 0.01, position: .p7)
        XCTAssertEqual(planner.plan(analysis([ok, headMinor]), settings: settings), [.checkPassed(.hipLine, .right)])
        XCTAssertEqual(planner.plan(analysis([headMinor]), settings: settings), [.checkSkipped(.hipLine, .right)])
        XCTAssertEqual(planner.plan(analysis([hipMajor]), settings: settings), [.fault(hipMajor, .right)])
    }

    func testDrillTipAfterThreeInARow() {
        var planner = FeedbackPlanner()
        let a = analysis([hipMajor])
        XCTAssertEqual(planner.plan(a, settings: FeedbackSettings()).count, 1)
        XCTAssertEqual(planner.plan(a, settings: FeedbackSettings()).count, 1)
        XCTAssertEqual(planner.plan(a, settings: FeedbackSettings()).last, .drill(.hipLine, .right))
        XCTAssertEqual(planner.plan(analysis([]), settings: FeedbackSettings()), [.goodSwing])
        XCTAssertEqual(planner.streakCount, 0)
    }

    func testTempoIsSpokenWhenAsked() {
        var planner = FeedbackPlanner()
        var settings = FeedbackSettings()
        settings.speakTempo = true
        XCTAssertEqual(planner.plan(analysis([]), settings: settings), [.goodSwing, .tempo(3.0)])
    }
}

final class PipelineHelperTests: XCTestCase {
    func testGolferLockPrefersThePersonNearTheLastPosition() {
        let golfer = BodyPose(time: 0, joints: [.root: CGPoint(x: 0.3, y: 0.6), .neck: CGPoint(x: 0.3, y: 0.4),
                                                .leftAnkle: CGPoint(x: 0.3, y: 0.8)], confidence: [:])
        let bigger = BodyPose(time: 0, joints: [.root: CGPoint(x: 0.8, y: 0.5), .neck: CGPoint(x: 0.8, y: 0.2),
                                                .leftAnkle: CGPoint(x: 0.8, y: 0.95)], confidence: [:])
        XCTAssertEqual(PoseEstimator.pickGolfer([golfer, bigger], near: CGPoint(x: 0.31, y: 0.6)), golfer)
        XCTAssertEqual(PoseEstimator.pickGolfer([golfer, bigger], near: nil), bigger)
    }

    func testMapFromViewInvertsMapToView() {
        let image = CGSize(width: 1080, height: 1920), view = CGSize(width: 390, height: 844)
        for fit in [ContentFit.fill, .fit] {
            let p = CGPoint(x: 0.37, y: 0.81)
            let back = mapFromView(mapToView(p, imageSize: image, viewSize: view, fit: fit), imageSize: image,
                                   viewSize: view, fit: fit)
            XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
            XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
        }
    }

    func testVideoOrientationFromTransform() {
        XCTAssertEqual(VideoImporter.orientation(for: .identity), .up)
        XCTAssertEqual(VideoImporter.orientation(for: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)), .right)
        XCTAssertEqual(VideoImporter.orientation(for: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920)), .left)
        XCTAssertEqual(VideoImporter.orientation(for: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)), .down)
    }

    func testPoseInterpolation() throws {
        let a = BodyPose(time: 0, joints: [.neck: CGPoint(x: 0, y: 0), .nose: CGPoint(x: 1, y: 1)], confidence: [.neck: 0.9])
        let b = BodyPose(time: 1, joints: [.neck: CGPoint(x: 1, y: 0)], confidence: [.neck: 0.8])
        let mid = try XCTUnwrap(BodyPose.at(0.25, in: [a, b], maxGap: 2))
        XCTAssertEqual(try XCTUnwrap(mid.point(.neck)).x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(mid.point(.nose), CGPoint(x: 1, y: 1))
    }
}
