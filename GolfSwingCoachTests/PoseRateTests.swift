import XCTest
@testable import GolfSwingCoach

final class PoseRateTests: XCTestCase {
    func testFullSpeedWheneverSomeoneIsThere() {
        for phase in [DetectorPhase.settingUp, .address, .swinging] {
            XCTAssertEqual(PoseRate.interval(coaching: true, phase: phase), 0, phase.rawValue)
        }
        XCTAssertGreaterThanOrEqual(PoseRate.interval(coaching: true, phase: .noGolfer), 1.0 / 10)
        XCTAssertGreaterThanOrEqual(PoseRate.interval(coaching: false, phase: nil), 1.0 / 20)
    }

    func testFramesKeptOnlyWithSomeoneInThePicture() {
        XCTAssertFalse(PoseRate.keepsFrames(coaching: true, phase: .noGolfer))
        XCTAssertFalse(PoseRate.keepsFrames(coaching: false, phase: nil))
        XCTAssertTrue(PoseRate.keepsFrames(coaching: true, phase: .settingUp))
        XCTAssertTrue(PoseRate.keepsFrames(coaching: true, phase: .address))
        XCTAssertTrue(PoseRate.keepsFrames(coaching: true, phase: .swinging))
    }

    /// The camera at 120 fps, with detection slowed between shots as the app does it.
    private func throttledEvents(_ swing: SyntheticSwing) -> (events: [SwingEvent], analysed: Int, total: Int) {
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        var events: [SwingEvent] = []
        var last = -Double.infinity, analysed = 0
        let poses = swing.poses()
        for pose in poses {
            guard pose.time - last >= PoseRate.interval(coaching: true, phase: detector.phase) - 0.002 else { continue }
            last = pose.time
            analysed += 1
            events += detector.process(pose, time: pose.time)
        }
        return (events, analysed, poses.count)
    }

    func testSwingsAreStillCaughtWhenSlowedBetweenShots() throws {
        for view in [SyntheticSwing.View.downTheLine, .faceOn] {
            let run = throttledEvents(SyntheticSwing(view: view, fps: 120))
            let names = run.events.map(\.name).filter { !$0.hasPrefix("framing") }
            XCTAssertEqual(names, ["settling", "addressReady", "swingStarted", "swingFinished"], "\(view)")
            let (_, positions) = try XCTUnwrap(run.events.compactMap(\.finished).first)
            XCTAssertEqual(positions.marks.count, 10, "\(view)")
        }
    }

    func testEmptyPictureStaysSlow() {
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        var last = -Double.infinity, analysed = 0
        for i in 0..<(120 * 5) {   // 5 s of camera frames with nobody in them
            let t = Double(i) / 120
            guard t - last >= PoseRate.interval(coaching: true, phase: detector.phase) - 0.002 else { continue }
            last = t
            analysed += 1
            _ = detector.process(nil, time: t)
        }
        XCTAssertEqual(detector.phase, .noGolfer)
        XCTAssertLessThanOrEqual(analysed, 6 * 5 + 2)
    }
}
