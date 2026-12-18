import CoreGraphics
import XCTest
@testable import GolfSwingCoach

final class ProSwingFinderTests: XCTestCase {
    let aspect = SyntheticSwing.aspect

    private func retimed(_ poses: [BodyPose], by k: Double, offset: Double = 0) -> [BodyPose] {
        poses.map { $0.withTime($0.time * k + offset) }
    }

    private func moved(_ poses: [BodyPose], dx: CGFloat = 0, scale: CGFloat = 1, mirror: Bool = false) -> [BodyPose] {
        poses.map { pose in
            var copy = pose
            copy.joints = pose.joints.mapValues { p in
                let x = mirror ? 1 - p.x : p.x
                return CGPoint(x: 0.5 + (x - 0.5) * scale + dx, y: 0.9 + (p.y - 0.9) * scale)
            }
            return copy
        }
    }

    func testFindsARealSpeedSwing() throws {
        let s = SyntheticSwing()
        let found = ProSwingFinder.find(s.poses(), aspect: aspect)
        XCTAssertEqual(found.count, 1)
        let p = try XCTUnwrap(found.first?.positions)
        XCTAssertEqual(try XCTUnwrap(p.mark(.p4)).time, s.top, accuracy: 0.06)
        XCTAssertEqual(try XCTUnwrap(p.mark(.p7)).time, s.impact, accuracy: 0.06)
    }

    func testFindsASlowMotionSwing() throws {
        let s = SyntheticSwing()
        let found = ProSwingFinder.find(retimed(s.poses(), by: 4), aspect: aspect)
        XCTAssertEqual(found.count, 1)
        let p = try XCTUnwrap(found.first?.positions)
        XCTAssertEqual(try XCTUnwrap(p.mark(.p4)).time, s.top * 4, accuracy: 0.25)
        XCTAssertEqual(try XCTUnwrap(p.mark(.p7)).time, s.impact * 4, accuracy: 0.25)
        // Tempo is a ratio, so slow motion keeps it.
        XCTAssertEqual(try XCTUnwrap(p.tempo), s.backswing / s.downswing, accuracy: 0.6)
    }

    func testFindsASwingWithNoStillAddress() {
        let s = SyntheticSwing(addressStart: 0, addressSeconds: 0.1)
        XCTAssertEqual(ProSwingFinder.find(s.poses(), aspect: aspect).count, 1)
    }

    func testFindsTheReplayAfterACut() {
        let s = SyntheticSwing()
        let first = s.poses()
        let replay = moved(retimed(first, by: 3, offset: s.end + 0.02), dx: 0.08, scale: 1.4)
        XCTAssertEqual(ProSwingFinder.find(first + replay, aspect: aspect).count, 2)
    }

    func testIgnoresWagglesAndWalking() {
        for scenario in [SyntheticSwing.Scenario.waggle, .walkPast] {
            let s = SyntheticSwing(scenario: scenario)
            XCTAssertTrue(ProSwingFinder.find(s.poses(), aspect: aspect).isEmpty, "\(scenario)")
        }
    }

    func testManualMarksPlaceEveryPosition() throws {
        let s = SyntheticSwing()
        let a = try XCTUnwrap(ProSwingFinder.manual(s.poses(), aspect: aspect, handedness: .right,
                                                    times: [.p1: s.takeaway - 0.1, .p4: s.top, .p7: s.impact,
                                                            .p10: s.impact + 1.2]))
        XCTAssertEqual(a.positions.map(\.position), PPosition.allCases)
        XCTAssertEqual(try XCTUnwrap(a.mark(.p4)).time, s.top, accuracy: 1e-9)
        XCTAssertEqual(a.positions.map(\.time), a.positions.map(\.time).sorted())
        XCTAssertEqual(a.angle, .downTheLine)
        XCTAssertNil(ProSwingFinder.manual(s.poses(), aspect: aspect, handedness: .right,
                                           times: [.p1: 1, .p4: 0.5, .p7: 2, .p10: 3]))
    }
}

final class SwingCompareTests: XCTestCase {
    let aspect = SyntheticSwing.aspect

    func testTimelineHitsEachPosition() throws {
        let a = try XCTUnwrap(SyntheticSwing().analysis())
        let line = try XCTUnwrap(SwingTimeline(a))
        for mark in a.positions {
            XCTAssertEqual(line.time(at: Double(mark.position.rawValue - 1)), mark.time, accuracy: 1e-6)
        }
        for u in stride(from: -0.5, through: 9.5, by: 0.25) {
            XCTAssertEqual(line.progress(at: line.time(at: u)), u, accuracy: 1e-6)
        }
        XCTAssertLessThan(line.time(at: -0.5), line.time(at: 0))
    }

    func testTwoSpeedsMeetAtEveryPosition() throws {
        let mine = try XCTUnwrap(SyntheticSwing().analysis())
        let s = SyntheticSwing(backswing: 1.2, downswing: 0.36)
        let proPoses = s.poses().map { $0.withTime($0.time * 3) }
        let pro = try XCTUnwrap(ProSwingFinder.analyses(proPoses, aspect: aspect, handedness: .right).first)
        let a = try XCTUnwrap(SwingTimeline(mine)), b = try XCTUnwrap(SwingTimeline(pro))
        // Play my swing; the pro's time follows through shared progress.
        let proTop = b.time(at: a.progress(at: try XCTUnwrap(mine.mark(.p4)).time))
        XCTAssertEqual(proTop, try XCTUnwrap(pro.mark(.p4)).time, accuracy: 1e-6)
    }

    func testAlignerPutsTheProOnYourFeet() throws {
        let s = SyntheticSwing()
        let mine = try XCTUnwrap(s.analysis())
        // The pro: filmed from the other side, smaller and off to one side.
        let proPoses = s.poses().map { pose -> BodyPose in
            var copy = pose
            copy.joints = pose.joints.mapValues { CGPoint(x: 0.6 + (0.5 - $0.x) * 0.6, y: 0.85 + ($0.y - 0.9) * 0.6) }
            return copy
        }
        let pro = try XCTUnwrap(ProSwingFinder.analyses(proPoses, aspect: aspect, handedness: .right).first)
        XCTAssertEqual(pro.towardBall, -mine.towardBall)
        let aligner = try XCTUnwrap(PoseAligner(from: pro, to: mine))
        for p in [PPosition.p1, .p4, .p7] {
            let mapped = aligner.map(try XCTUnwrap(pro.mark(p)).pose)
            let target = try XCTUnwrap(mine.mark(p)).pose
            for joint in [Joint.neck, .root, .leftAnkle] {
                let a = try XCTUnwrap(mapped.point(joint)), b = try XCTUnwrap(target.point(joint))
                XCTAssertEqual(a.x, b.x, accuracy: 0.03, "\(p) \(joint)")
                XCTAssertEqual(a.y, b.y, accuracy: 0.03, "\(p) \(joint)")
            }
        }
    }

    func testSameSwingHasNoDifferences() throws {
        let a = try XCTUnwrap(SyntheticSwing().analysis())
        let pose = try XCTUnwrap(a.mark(.p4)).pose
        let metrics = SwingComparer.metrics(mine: .init(pose: pose, analysis: a), pro: .init(pose: pose, analysis: a))
        XCTAssertGreaterThanOrEqual(metrics.count, 6)
        XCTAssertFalse(metrics.contains { $0.kind == .leadElbow }, "lead elbow is face-on only")
        XCTAssertTrue(metrics.allSatisfy { abs($0.difference) < 1e-9 })
        XCTAssertTrue(SwingComparer.standouts(metrics).isEmpty)
    }

    func testStandingUpShowsInTheSpine() throws {
        let clean = try XCTUnwrap(SyntheticSwing().analysis())
        let fault = try XCTUnwrap(SyntheticSwing(faults: .standUp).analysis())
        let metrics = SwingComparer.metrics(mine: .init(pose: try XCTUnwrap(fault.mark(.p7)).pose, analysis: fault),
                                            pro: .init(pose: try XCTUnwrap(clean.mark(.p7)).pose, analysis: clean))
        let spine = try XCTUnwrap(metrics.first { $0.kind == .spine })
        XCTAssertTrue(spine.isNotable)
        XCTAssertLessThan(spine.difference, 0, "less forward bend than the pro")
        XCTAssertEqual(SwingComparer.standouts(metrics).first?.kind, .spine)
    }

    func testFrameStepsShowEveryFrameOfBothVideos() throws {
        // Mine: real time at 60 fps, P1 at 1 s, P10 at 2.5 s.
        // Pro: 4× slow motion at 30 fps, P1 at 2 s, P10 at 8 s: four times longer.
        func timeline(_ start: Double, _ length: Double) throws -> SwingTimeline {
            var a = try XCTUnwrap(SyntheticSwing().analysis())
            a.positions = PPosition.allCases.map { p in
                var m = try! XCTUnwrap(a.positions.first)
                m.position = p
                m.time = start + length * Double(p.rawValue - 1) / 9
                return m
            }
            return try XCTUnwrap(SwingTimeline(a))
        }
        let mine = try timeline(1, 1.5), pro = try timeline(2, 6)
        let sides = [(timeline: mine, frameLength: 1.0 / 60), (timeline: pro, frameLength: 1.0 / 30)]
        let range = 0.0...9.0
        var u = 0.0, steps = 0
        var seenMine = Set<Int>(), seenPro = Set<Int>()
        while let next = SwingTimeline.nextFrame(from: u, direction: 1, sides, in: range) {
            XCTAssertGreaterThan(next, u)
            u = next
            steps += 1
            seenMine.insert(mine.frame(at: u, frameLength: 1.0 / 60))
            seenPro.insert(pro.frame(at: u, frameLength: 1.0 / 30))
        }
        XCTAssertEqual(u, 9, accuracy: 1e-9, "ends on the last position")
        // 1.5 s at 60 fps is 90 frames; 6 s at 30 fps is 180: the pro sets the pace.
        XCTAssertEqual(seenPro.count, 181, accuracy: 2)
        XCTAssertEqual(seenMine.count, 91, accuracy: 2)
        XCTAssertLessThan(steps, 200)
        // And back again to the start.
        var back = 0
        while let prev = SwingTimeline.nextFrame(from: u, direction: -1, sides, in: range) {
            XCTAssertLessThan(prev, u)
            u = prev
            back += 1
        }
        XCTAssertEqual(u, 0, accuracy: 1e-9)
        XCTAssertEqual(back, steps, accuracy: 2)
    }

    func testAngleDifferenceWraps() {
        XCTAssertEqual(CompareMetric(kind: .leadArm, mine: 175, pro: -175).difference, -10, accuracy: 1e-9)
        XCTAssertEqual(CompareMetric(kind: .leadArm, mine: -175, pro: 175).difference, 10, accuracy: 1e-9)
        XCTAssertEqual(CompareMetric(kind: .handsHeight, mine: 0.5, pro: 0.2).difference, 0.3, accuracy: 1e-9)
    }

    func testTrailForearmOnlyWithTheHandUp() throws {
        let a = try XCTUnwrap(SyntheticSwing().analysis())
        func has(_ p: PPosition) throws -> Bool {
            let pose = try XCTUnwrap(a.mark(p)).pose
            return SwingComparer.value(.trailForearm, .init(pose: pose, analysis: a)) != nil
        }
        XCTAssertFalse(try has(.p1))
        XCTAssertTrue(try has(.p4))
    }

    func testMirroredSwingMeasuresTheSame() throws {
        let s = SyntheticSwing()
        let mine = try XCTUnwrap(s.analysis())
        let mirrored = s.poses().map { pose -> BodyPose in
            var copy = pose
            copy.joints = pose.joints.mapValues { CGPoint(x: 1 - $0.x, y: $0.y) }
            return copy
        }
        let other = try XCTUnwrap(ProSwingFinder.analyses(mirrored, aspect: aspect, handedness: .right).first)
        let metrics = SwingComparer.metrics(mine: .init(pose: try XCTUnwrap(mine.mark(.p4)).pose, analysis: mine),
                                            pro: .init(pose: try XCTUnwrap(other.mark(.p4)).pose, analysis: other))
        for m in metrics where m.kind != .leadElbow {
            XCTAssertEqual(m.difference, 0, accuracy: m.kind.unit == .degrees ? 3 : 0.03, "\(m.kind)")
        }
    }
}

final class HeadBoxTests: XCTestCase {
    private func analysis(_ faults: SyntheticSwing.Faults = []) throws -> SwingAnalysis {
        var swing = SyntheticSwing()
        swing.faults = faults
        return try XCTUnwrap(swing.analysis())
    }

    func testBoxSitsRoundTheHeadAtAddress() throws {
        let a = try analysis()
        let box = try XCTUnwrap(HeadBox(a))
        let nose = try XCTUnwrap(a.address?.point(.nose))
        XCTAssertTrue(box.rect.contains(nose))
        // Square on screen: width × aspect equals height.
        XCTAssertEqual(box.rect.width * CGFloat(a.aspect), box.rect.height, accuracy: 1e-9)
        XCTAssertEqual(box.contains(try XCTUnwrap(a.address)), true)
    }

    func testCleanSwingKeepsTheHeadInUntilTheRelease() throws {
        let a = try analysis()
        let box = try XCTUnwrap(HeadBox(a))
        for p in [PPosition.p2, .p4, .p6, .p7] {
            XCTAssertEqual(box.contains(try XCTUnwrap(a.mark(p)).pose), true, "\(p)")
        }
    }

    func testHeadDipLeavesTheBox() throws {
        let a = try analysis([.headDip])
        let box = try XCTUnwrap(HeadBox(a))
        let impact = try XCTUnwrap(a.mark(.p7))
        XCTAssertEqual(box.contains(impact.pose), false)
        let line = try XCTUnwrap(OverlayLine.headBox(box, pose: impact.pose, time: impact.time,
                                                     freeAfter: HeadBox.freeAfter(a)))
        XCTAssertEqual(line.color, .red)
        // After the release the head may move: yellow again.
        let late = try XCTUnwrap(OverlayLine.headBox(box, pose: impact.pose, time: impact.time + 5,
                                                     freeAfter: HeadBox.freeAfter(a)))
        XCTAssertEqual(late.color, .yellow)
    }

    func testOnlyFacePointsSeenInBothCount() throws {
        let a = try analysis()
        let address = try XCTUnwrap(a.address)
        var turned = address
        turned.joints[.leftEar] = nil   // an ear turns away: the head has not moved
        turned.joints[.leftEye] = nil
        let box = try XCTUnwrap(HeadBox(a))
        let offset = try XCTUnwrap(box.offset(turned))
        XCTAssertEqual(offset.dx, 0, accuracy: 1e-9)
        XCTAssertEqual(offset.dy, 0, accuracy: 1e-9)
    }
}

final class ImportSwingsTests: XCTestCase {
    private let aspect = SyntheticSwing.aspect

    func testRealTimeVideoUsesTheLiveDetectorsSwing() throws {
        let s = SyntheticSwing()
        let live = try XCTUnwrap(s.analysis())
        let result = VideoImporter.Result(poses: s.poses(), analyses: [live], aspect: aspect)
        XCTAssertEqual(VideoImporter.swings(in: result, handedness: .right, angleSetting: .auto), [live])
    }

    func testSlowMotionVideoOfYoursIsFoundToo() throws {
        // 4× slow motion: too slow for the live detector, found by the pro finder.
        let s = SyntheticSwing()
        let slow = s.poses().map { $0.withTime($0.time * 4) }
        let result = VideoImporter.Result(poses: slow, analyses: [], aspect: aspect)
        let swings = VideoImporter.swings(in: result, handedness: .right, angleSetting: .auto)
        XCTAssertEqual(swings.count, 1)
        let swing = try XCTUnwrap(swings.first)
        XCTAssertEqual(try XCTUnwrap(swing.mark(.p4)).time, s.top * 4, accuracy: 0.25)
        XCTAssertEqual(swing.angle, .downTheLine)
        XCTAssertFalse(swing.findings.isEmpty, "the checks ran")
    }

    func testDrillModeIsKept() throws {
        let s = SyntheticSwing()
        let slow = s.poses().map { $0.withTime($0.time * 4) }
        let result = VideoImporter.Result(poses: slow, analyses: [], aspect: aspect)
        let swing = try XCTUnwrap(VideoImporter.swings(in: result, handedness: .right, angleSetting: .auto,
                                                       mode: .lToL).first)
        XCTAssertEqual(swing.mode, .lToL)
    }

    func testSaysWhyAVideoGaveNothing() {
        XCTAssertEqual(VideoImporter.problem(frames: 120, failed: 120, poses: 0), .noBodyTracking)
        XCTAssertEqual(VideoImporter.problem(frames: 120, failed: 0, poses: 0), .nobodySeen)
        XCTAssertNil(VideoImporter.problem(frames: 120, failed: 0, poses: 80))
        XCTAssertNil(VideoImporter.problem(frames: 0, failed: 0, poses: 0))
    }
}
