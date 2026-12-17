import XCTest
@testable import GolfSwingCoach

final class SwingChecksTests: XCTestCase {
    private func analysis(_ swing: SyntheticSwing, file: StaticString = #filePath, line: UInt = #line) throws -> SwingAnalysis {
        try XCTUnwrap(swing.analysis(), "swing not detected", file: file, line: line)
    }

    private func finding(_ a: SwingAnalysis, _ check: CheckID) -> Finding? {
        a.findings.first { $0.check == check }
    }

    func testCleanDownTheLineSwingHasNoFaults() throws {
        let a = try analysis(SyntheticSwing())
        XCTAssertEqual(a.angle, .downTheLine)
        XCTAssertEqual(a.faults, [], "\(a.faults)")
        for check in [CheckID.postureAtImpact, .postureAfterImpact, .hipLine, .handsAboveHead, .topOverAnkle,
                      .flyingElbow, .armTriangle, .headHeight, .tempo] {
            XCTAssertNotNil(finding(a, check), "\(check) did not run")
        }
    }

    func testCleanFaceOnSwingHasNoFaults() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn))
        XCTAssertEqual(a.angle, .faceOn)
        XCTAssertEqual(a.faults, [], "\(a.faults)")
        for check in [CheckID.hipSway, .hangingBack, .headSway, .leadArmBent, .headHeight, .tempo] {
            XCTAssertNotNil(finding(a, check), "\(check) did not run")
        }
    }

    func testChecksForTheOtherAngleDoNotRun() throws {
        let dtl = try analysis(SyntheticSwing())
        XCTAssertNil(finding(dtl, .hipSway))
        XCTAssertNil(finding(dtl, .leadArmBent))
        let faceOn = try analysis(SyntheticSwing(view: .faceOn))
        XCTAssertNil(finding(faceOn, .postureAtImpact))
        XCTAssertNil(finding(faceOn, .hipLine))
    }

    func testStandingUpThroughImpact() throws {
        let a = try analysis(SyntheticSwing(faults: .standUp))
        let f = try XCTUnwrap(finding(a, .postureAtImpact))
        XCTAssertEqual(f.severity, .minor)
        XCTAssertEqual(f.value, 12, accuracy: 3)
        // The follow-through fault is covered by the impact one.
        XCTAssertTrue(try XCTUnwrap(finding(a, .postureAfterImpact)).isFault)
        let said = FeedbackPlanner.rankedFaults(a, enabled: CheckID.defaultEnabled).map(\.check)
        XCTAssertTrue(said.contains(.postureAtImpact))
        XCTAssertFalse(said.contains(.postureAfterImpact))
    }

    func testStandingUpRightAfterImpact() throws {
        let a = try analysis(SyntheticSwing(faults: .standUpAfter))
        XCTAssertFalse(try XCTUnwrap(finding(a, .postureAtImpact)).isFault)
        let f = try XCTUnwrap(finding(a, .postureAfterImpact))
        XCTAssertTrue(f.isFault, "drop \(f.value) at \(f.position?.label ?? "-")")
    }

    func testHipsMovingTowardTheBall() throws {
        let a = try analysis(SyntheticSwing(faults: .hipsTowardBall))
        let f = try XCTUnwrap(finding(a, .hipLine))
        XCTAssertEqual(f.severity, .minor, "\(f.value)")
        XCTAssertEqual(f.position, .p7)
    }

    func testHandsAboveTheHeadAtTheTop() throws {
        let a = try analysis(SyntheticSwing(faults: .handsHigh))
        let f = try XCTUnwrap(finding(a, .handsAboveHead)); XCTAssertEqual(f.severity, .major, "\(f.value)")
    }

    func testHandsJustOverTheHeadLikeTheReferenceAreFine() throws {
        var a = try analysis(SyntheticSwing())
        let i = try XCTUnwrap(a.positions.firstIndex { $0.position == .p4 })
        let nose = try XCTUnwrap(a.positions[i].pose.point(.nose))
        for j in [Joint.leftWrist, .rightWrist] {
            a.positions[i].pose.joints[j]?.y = nose.y - CGFloat(0.23 * a.bodyHeight)
        }
        let f = try XCTUnwrap(SwingAnalyzer.recheck(a).findings.first { $0.check == .handsAboveHead })
        XCTAssertEqual(f.value, 0.23, accuracy: 0.01)
        XCTAssertEqual(f.severity, .ok)
    }

    func testTrailForearmIsSpokenFirst() {
        let full = CheckID.allCases.filter { !$0.isDrill && $0 != .clubheadP2 }
        XCTAssertEqual(full.first, .trailForearm)
    }

    func testHandsOutPastTheTrailAnkleAtTheTop() throws {
        let a = try analysis(SyntheticSwing(faults: .handsOut))
        let f = try XCTUnwrap(finding(a, .topOverAnkle))
        XCTAssertTrue(f.isFault)
        XCTAssertEqual(f.variant, .outFromAnkle)
        XCTAssertFalse(try XCTUnwrap(finding(analysis(SyntheticSwing()), .topOverAnkle)).isFault)
    }

    func testFlyingTrailElbowAtTheTop() throws {
        let a = try analysis(SyntheticSwing(faults: .flyingElbow))
        let f = try XCTUnwrap(finding(a, .flyingElbow))
        XCTAssertTrue(f.isFault, "\(f.value)")
        XCTAssertEqual(f.position, .p4)
        XCTAssertFalse(try XCTUnwrap(finding(a, .armTriangle)).isFault)
        let clean = try XCTUnwrap(finding(analysis(SyntheticSwing()), .flyingElbow))
        XCTAssertLessThan(clean.value, 0, "trail elbow should sit below the lead elbow")
    }

    func testArmTriangleFoldingAtTheTop() throws {
        let a = try analysis(SyntheticSwing(faults: .narrowTriangle))
        let f = try XCTUnwrap(finding(a, .armTriangle))
        XCTAssertEqual(f.severity, .major, "\(f.value)")
        let clean = try XCTUnwrap(finding(analysis(SyntheticSwing()), .armTriangle))
        XCTAssertEqual(clean.value, 0.29, accuracy: 0.04)
    }

    func testArmTriangleIsNotCheckedFaceOn() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn))
        XCTAssertNil(finding(a, .flyingElbow))
        XCTAssertNil(finding(a, .armTriangle))
    }

    func testHeadDip() throws {
        let a = try analysis(SyntheticSwing(faults: .headDip))
        let f = try XCTUnwrap(finding(a, .headHeight))
        XCTAssertTrue(f.isFault)
        XCTAssertEqual(f.variant, .dipped)
    }

    func testFaceOnHipSway() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn, faults: .hipSway))
        XCTAssertEqual(try XCTUnwrap(finding(a, .hipSway)).severity, .minor)
        XCTAssertFalse(try XCTUnwrap(finding(a, .hangingBack)).isFault)
    }

    func testFaceOnHangingBack() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn, faults: .hangingBack))
        XCTAssertEqual(try XCTUnwrap(finding(a, .hangingBack)).severity, .major)
    }

    func testFaceOnLunge() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn, faults: .lunge))
        let f = try XCTUnwrap(finding(a, .headSway))
        XCTAssertTrue(f.isFault)
        XCTAssertEqual(f.variant, .lunged)
    }

    func testFaceOnBentLeadArm() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn, faults: .bentLeadArm))
        let f = try XCTUnwrap(finding(a, .leadArmBent))
        XCTAssertEqual(f.severity, .minor, "elbow \(f.value)°")
    }

    func testMissingJointsSkipTheCheck() throws {
        var a = try analysis(SyntheticSwing())
        let head: [Joint] = [.nose, .leftEye, .rightEye, .leftEar, .rightEar]
        a.positions = a.positions.map { mark in
            var m = mark
            for j in head { m.pose.joints[j] = nil }
            return m
        }
        let rechecked = SwingAnalyzer.recheck(a)
        XCTAssertNil(rechecked.findings.first { $0.check == .headHeight })
        XCTAssertNil(rechecked.findings.first { $0.check == .handsAboveHead })
        XCTAssertNotNil(rechecked.findings.first { $0.check == .postureAtImpact })
    }

    func testLowConfidenceJointsAreIgnored() throws {
        var a = try analysis(SyntheticSwing(faults: .hipsTowardBall))
        a.positions = a.positions.map { mark in
            var m = mark
            for j in [Joint.root, .leftHip, .rightHip] { m.pose.confidence[j] = 0.3 }
            return m
        }
        XCTAssertNil(SwingAnalyzer.recheck(a).findings.first { $0.check == .hipLine })
    }

    func testForcingTheAngleChangesWhichChecksRun() throws {
        let a = try XCTUnwrap(SyntheticSwing().analysis(angle: .faceOn))
        XCTAssertEqual(a.angle, .faceOn)
        XCTAssertNil(a.findings.first { $0.check == .postureAtImpact })
    }

    func testAnalysisRoundTripsThroughJSONAndShifts() throws {
        var a = try analysis(SyntheticSwing())
        a.ball = CGPoint(x: 0.8, y: 0.9)
        let decoded = try JSONDecoder().decode([SwingAnalysis].self, from: JSONEncoder().encode([a]))
        XCTAssertEqual(decoded, [a])
        let shifted = a.shiftingTimes(by: -1)
        XCTAssertEqual(shifted.takeawayTime, a.takeawayTime - 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(shifted.mark(.p4)).pose.time, try XCTUnwrap(a.mark(.p4)).pose.time - 1, accuracy: 1e-9)
    }

    func testReferenceLinesDownTheLine() throws {
        let a = try analysis(SyntheticSwing())
        let address = try XCTUnwrap(a.address)
        XCTAssertEqual(OverlayLine.reference(address: address, angle: .downTheLine, handedness: .right, ball: nil).count, 3)
        let withBall = OverlayLine.reference(address: address, angle: .downTheLine, handedness: .right,
                                             ball: CGPoint(x: 0.8, y: 0.9))
        XCTAssertEqual(withBall.count, 4)
        guard case let .ray(from, _) = withBall[0].shape else { return XCTFail("first line is the shaft plane") }
        XCTAssertEqual(from, CGPoint(x: 0.8, y: 0.9))
    }
}
