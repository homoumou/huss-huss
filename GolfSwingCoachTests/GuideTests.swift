import CoreGraphics
import XCTest
@testable import GolfSwingCoach

/// Grip–knee gap, the metric curves, the guided replay stops and the club head trail.
final class GuideTests: XCTestCase {
    private func analysis(_ swing: SyntheticSwing = SyntheticSwing()) throws -> SwingAnalysis {
        try XCTUnwrap(swing.analysis())
    }

    /// Moves joints (square-space points) at some positions and runs the checks again.
    private func moved(_ a: SwingAnalysis, at positions: [PPosition], _ joints: (BodyPose) -> [Joint: CGPoint]) throws -> SwingAnalysis {
        var a = a
        for p in positions {
            let i = try XCTUnwrap(a.positions.firstIndex { $0.position == p })
            for (joint, q) in joints(a.positions[i].pose) {
                a.positions[i].pose.joints[joint] = CGPoint(x: q.x / CGFloat(a.aspect), y: q.y)
                a.positions[i].pose.confidence[joint] = 0.9
            }
        }
        a.findings = SwingChecks.run(a)
        return a
    }

    // MARK: Grip–knee gap

    func testGripKneeGapIsZeroAtAddress() throws {
        let a = try analysis()
        let address = try XCTUnwrap(a.address)
        XCTAssertEqual(try XCTUnwrap(SwingMetric.gripKnee.value(address, a)), 0, accuracy: 1e-9)
        let f = try XCTUnwrap(a.findings.first { $0.check == .gripKnee })
        XCTAssertFalse(f.isFault, "\(f.value)")
    }

    func testTrailKneeCrowdingTheHands() throws {
        let a = try analysis()
        let aspect = CGFloat(a.aspect)
        // The trail knee pushes toward the ball until it is just behind the hands.
        let crowded = try moved(a, at: [.p6, .p7]) { pose in
            let hands = PoseGeometry.scaled(pose.hands!, aspect: aspect)
            let knee = PoseGeometry.scaled(pose.point(.rightKnee)!, aspect: aspect)
            return [.rightKnee: CGPoint(x: hands.x - 0.03, y: knee.y)]
        }
        let f = try XCTUnwrap(crowded.findings.first { $0.check == .gripKnee })
        XCTAssertEqual(f.severity, .major, "\(f.value)")
        XCTAssertLessThan(f.value, -0.65)
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("给手留出空间"))
        XCTAssertTrue(Phrases.value(f, .zh).hasPrefix("-"))
    }

    func testGripKneeIsNotMeasuredFaceOn() throws {
        let a = try analysis(SyntheticSwing(view: .faceOn))
        XCTAssertNil(a.findings.first { $0.check == .gripKnee })
        XCTAssertFalse(SwingMetric.gripKnee.applies(to: .faceOn))
    }

    // MARK: Curves

    func testCurvesForEachView() throws {
        let swing = SyntheticSwing()
        let a = try analysis(swing)
        let curves = MetricCurve.curves(a, poses: swing.poses())
        XCTAssertEqual(curves.map(\.metric), [.gripKnee, .torsoLean, .headHeight])
        // The grip–knee curve skips the backswing, when the hands are up behind the body.
        let grip = try XCTUnwrap(curves.first { $0.metric == .gripKnee })
        let top = try XCTUnwrap(a.mark(.p4)?.time)
        XCTAssertFalse(grip.points.contains { abs($0.time - top) < 0.05 })
        XCTAssertNotNil(grip.value(at: try XCTUnwrap(a.mark(.p7)?.time)))
        // Head height starts at zero (address).
        let head = try XCTUnwrap(curves.first { $0.metric == .headHeight })
        XCTAssertEqual(try XCTUnwrap(head.value(at: try XCTUnwrap(a.mark(.p1)?.time))), 0, accuracy: 0.01)

        let faceOnSwing = SyntheticSwing(view: .faceOn)
        let faceOn = MetricCurve.curves(try analysis(faceOnSwing), poses: faceOnSwing.poses())
        XCTAssertEqual(faceOn.map(\.metric), [.torsoLean, .headHeight])
    }

    // MARK: Guided replay

    func testGuideStopsAtSetupTopPreImpactAndFinish() throws {
        let a = try analysis()
        let stops = SwingGuide.stops(a)
        XCTAssertEqual(stops.map(\.stage), [.setup, .top, .preImpact, .finish])
        XCTAssertEqual(stops.map(\.position), [.p1, .p4, .p6, a.mark(.p10) != nil ? .p10 : .p9])
        XCTAssertEqual(stops.map(\.time), stops.map(\.time).sorted())
        for stop in stops {
            XCTAssertNotNil(stop.focus)
            XCTAssertTrue(stop.findings.allSatisfy { $0.position.map(stop.stage.covers.contains) == true })
        }
        let clean = SwingGuide.caption(try XCTUnwrap(stops.first { $0.stage == .top }), .right, .zh)
        XCTAssertEqual(clean.said, "顶点，这里没有问题。")
    }

    func testGuideSaysTheWorstFaultAtItsStop() throws {
        let a = try analysis(SyntheticSwing(faults: .handsHigh))
        let top = try XCTUnwrap(SwingGuide.stops(a).first { $0.stage == .top })
        let worst = try XCTUnwrap(top.faults.first)
        XCTAssertEqual(SwingGuide.caption(top, .right, .zh).said, Phrase.fault(worst, .right).text(.zh))
        XCTAssertEqual(top.faults.map(\.severity), top.faults.map(\.severity).sorted(by: >))
    }

    // MARK: Club head trail

    func testShaftTurnsTheRightWayRound() {
        let d = Double.pi / 180
        // Small turns take the short way.
        XCTAssertEqual(ClubheadTrail.rotation(from: 10 * d, to: 40 * d, backswing: false, towardBall: 1), 30 * d, accuracy: 1e-9)
        // Top (up and back) to impact (down to the ball): half a circle, going the downswing way.
        XCTAssertEqual(ClubheadTrail.rotation(from: -135 * d, to: 45 * d, backswing: false, towardBall: 1), -180 * d, accuracy: 1e-9)
        XCTAssertEqual(ClubheadTrail.rotation(from: -135 * d, to: 45 * d, backswing: true, towardBall: 1), 180 * d, accuracy: 1e-9)
        // Mirrored when the ball is on the left.
        XCTAssertEqual(ClubheadTrail.rotation(from: -45 * d, to: 135 * d, backswing: false, towardBall: -1), 180 * d, accuracy: 1e-9)
    }

    func testTrailFillsTheDownswingFromTheTopToTheBall() throws {
        let swing = SyntheticSwing()
        var a = try analysis(swing)
        a.ball = CGPoint(x: 0.47 / SyntheticSwing.aspect, y: 0.86)
        let top = try XCTUnwrap(a.mark(.p4)), impact = try XCTUnwrap(a.mark(.p7))
        let hands = try XCTUnwrap(top.pose.hands)
        // The club found at the top, pointing back (away from the ball) and a little up.
        let head = CGPoint(x: hands.x - 0.2 / SyntheticSwing.aspect, y: hands.y - 0.05)
        let reading = ShaftReading(position: .p4, grip: hands, direction: CGPoint(x: -0.97, y: -0.24),
                                   confidence: 0.8, head: head)
        let trail = ClubheadTrail.build([(top.time, reading)], analysis: a, poses: swing.poses())
        XCTAssertEqual(trail.filter(\.found).count, 1)
        let estimated = trail.filter { !$0.found }
        XCTAssertFalse(estimated.isEmpty)
        XCTAssertTrue(estimated.allSatisfy { $0.time > top.time && $0.time <= impact.time + 0.01 })
        // Ends at the ball.
        let last = try XCTUnwrap(estimated.last)
        let ball = try XCTUnwrap(a.effectiveBall)
        XCTAssertEqual(last.time, impact.time, accuracy: 1e-9)
        XCTAssertLessThan(hypot((last.head.x - ball.x) * SyntheticSwing.aspect, last.head.y - ball.y), 0.001)
        // The frame before impact is close to the ball already.
        let before = estimated[estimated.count - 2]
        XCTAssertLessThan(hypot((before.head.x - ball.x) * SyntheticSwing.aspect, before.head.y - ball.y), 0.15)
        // Halfway down the club head is still behind the hands (lag), not out toward the ball.
        let mid = try XCTUnwrap(estimated.min { abs($0.time - (top.time + impact.time) / 2) < abs($1.time - (top.time + impact.time) / 2) })
        let midHands = try XCTUnwrap(ClubheadTrail.nearest(swing.poses(), mid.time)?.hands)
        XCTAssertLessThan(mid.head.x, midHands.x)
    }

    func testStrayReadingsAreDropped() throws {
        var a = try analysis()
        a.ball = CGPoint(x: 0.47 / SyntheticSwing.aspect, y: 0.86)
        func reading(_ head: CGPoint) -> ShaftReading {
            ShaftReading(position: .p3, grip: CGPoint(x: 0.5, y: 0.5), direction: CGPoint(x: 0, y: -1), confidence: 0.8, head: head)
        }
        let found: [(time: TimeInterval, reading: ShaftReading)] = [
            (1.00, reading(CGPoint(x: 0.50, y: 0.30))),
            (1.02, reading(CGPoint(x: 0.51, y: 0.30))),
            (1.04, reading(CGPoint(x: 0.95, y: 0.95))),  // a line in the background
            (1.06, reading(CGPoint(x: 0.52, y: 0.29))),
        ]
        let kept = ClubheadTrail.steady(found, analysis: a)
        XCTAssertEqual(kept.map(\.time), [1.00, 1.02, 1.06])
    }
}
