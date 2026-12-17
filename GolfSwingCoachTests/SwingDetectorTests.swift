import XCTest
@testable import GolfSwingCoach

final class SwingDetectorTests: XCTestCase {
    private func run(_ swing: SyntheticSwing) -> [SwingEvent] {
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        return swing.events(&detector)
    }

    func testCleanDownTheLineSwingIsDetectedOnce() throws {
        let events = run(SyntheticSwing())
        let names = events.map(\.name).filter { !$0.hasPrefix("framing") }
        // Recording starts at the first still moment (settling), before the full address.
        XCTAssertEqual(names, ["settling", "addressReady", "swingStarted", "swingFinished"])
        if case .addressReady(let angle) = events.first(where: { $0.name == "addressReady" }) {
            XCTAssertEqual(angle, .downTheLine)
        }
        let (capture, _) = try XCTUnwrap(events.compactMap(\.finished).first)
        XCTAssertTrue(capture.hadAddress)
    }

    func testCleanFaceOnSwingIsDetected() {
        let events = run(SyntheticSwing(view: .faceOn))
        XCTAssertEqual(events.compactMap(\.finished).count, 1)
        if case .addressReady(let angle) = events.first(where: { $0.name == "addressReady" }) {
            XCTAssertEqual(angle, .faceOn)
        } else {
            XCTFail("No address")
        }
    }

    func testThirtyFramesPerSecondWorks() {
        XCTAssertEqual(run(SyntheticSwing(fps: 30)).compactMap(\.finished).count, 1)
        XCTAssertEqual(run(SyntheticSwing(view: .faceOn, fps: 30)).compactMap(\.finished).count, 1)
    }

    func testWaggleIsNotASwing() {
        let events = run(SyntheticSwing(scenario: .waggle))
        XCTAssertTrue(events.compactMap(\.finished).isEmpty)
        XCTAssertTrue(events.contains { $0.name == "swingCancelled" }, "\(events.map(\.name))")
    }

    func testHalfSwingIsNotASwing() {
        let events = run(SyntheticSwing(scenario: .halfSwing))
        XCTAssertTrue(events.compactMap(\.finished).isEmpty, "\(events.map(\.name))")
    }

    func testWalkingPastGivesNoAddress() {
        let events = run(SyntheticSwing(scenario: .walkPast))
        XCTAssertFalse(events.contains { $0.name == "addressReady" }, "\(events.map(\.name))")
        XCTAssertTrue(events.compactMap(\.finished).isEmpty)
    }

    func testWalkingAwayFromAddressAbandons() {
        let names = run(SyntheticSwing(scenario: .walkAway)).map(\.name)
        XCTAssertTrue(names.contains("addressReady"))
        XCTAssertTrue(names.contains("abandoned"), "\(names)")
        XCTAssertFalse(names.contains("swingFinished"))
    }

    func testSwingWithoutAClearPauseIsStillCaught() throws {
        let events = run(SyntheticSwing(addressSeconds: 0.15))
        XCTAssertFalse(events.contains { $0.name == "addressReady" }, "\(events.map(\.name))")
        let (capture, _) = try XCTUnwrap(events.compactMap(\.finished).first, "\(events.map(\.name))")
        XCTAssertFalse(capture.hadAddress)
        // No address beep, but recording still started before the takeaway.
        let names = events.map(\.name)
        let settling = try XCTUnwrap(names.firstIndex(of: "settling"), "\(names)")
        let started = try XCTUnwrap(names.firstIndex(of: "swingStarted"))
        XCTAssertLessThan(settling, started)
        XCTAssertFalse(names.contains("unsettled"), "\(names)")
    }

    /// Recording that started at a loose still moment stops when the golfer
    /// moves off without swinging.
    func testStillMomentWithoutASwingIsUnsettled() {
        let swing = SyntheticSwing()
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        var names: [String] = []
        for i in 0..<(4 * 60) {
            let t = Double(i) / 60
            var pose = swing.pose(at: 1.0, frame: i).withTime(t)
            // Still for 0.26 s (long enough for the loose check, not for address),
            // then the hands keep moving side to side.
            if t > 0.26 {
                let dx = CGFloat(0.08 * sin((t - 0.26) * 12)) / SyntheticSwing.aspect
                for j in [Joint.leftWrist, .rightWrist] { pose.joints[j]?.x += dx }
            }
            names += detector.process(pose, time: t).map(\.name).filter { !$0.hasPrefix("framing") }
        }
        XCTAssertEqual(names, ["settling", "unsettled"])
    }

    func testMissingFeetAreReportedAndRepeated() {
        let swing = SyntheticSwing(dropJoints: [.leftAnkle, .rightAnkle])
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        var events: [SwingEvent] = []
        for i in 0..<(15 * 30) {
            let t = Double(i) / 30
            events += detector.process(swing.pose(at: 1.0, frame: i).withTime(t), time: t)
        }
        XCTAssertEqual(events.map(\.name), ["framing(feetMissing)", "framing(feetMissing)"])
    }

    func testNobodyInFrameIsReported() {
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        var events: [SwingEvent] = []
        for i in 0..<(6 * 30) { events += detector.process(nil, time: Double(i) / 30) }
        XCTAssertEqual(events.map(\.name), ["framing(noGolfer)"])
        XCTAssertEqual(detector.phase, .noGolfer)
    }

    func testPositionsInOrderAndOnTime() throws {
        let swing = SyntheticSwing()
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        let (_, positions) = try XCTUnwrap(swing.events(&detector).compactMap(\.finished).first)
        let found = positions.marks.map(\.position)
        for p in PPosition.allCases where p != .p10 {
            XCTAssertTrue(found.contains(p), "missing \(p.label)")
        }
        let times = positions.marks.sorted { $0.position < $1.position }.map(\.time)
        XCTAssertEqual(times, times.sorted(), "positions out of order")
        XCTAssertEqual(try XCTUnwrap(positions.mark(.p4)).time, swing.top, accuracy: 0.06)
        XCTAssertEqual(try XCTUnwrap(positions.mark(.p7)).time, swing.impact, accuracy: 0.03)
        let tempo = try XCTUnwrap(positions.tempo)
        XCTAssertTrue((2.3...3.3).contains(tempo), "tempo \(tempo)")
    }

    func testQuickTempoIsMeasured() throws {
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        let swing = SyntheticSwing(backswing: 0.55, downswing: 0.3)
        let (_, positions) = try XCTUnwrap(swing.events(&detector).compactMap(\.finished).first)
        XCTAssertLessThan(try XCTUnwrap(positions.tempo), 2.2)
    }
}

private extension BodyPose {
    func withTime(_ t: TimeInterval) -> BodyPose {
        var copy = self
        copy.time = t
        return copy
    }
}
