import CoreVideo
import XCTest
@testable import GolfSwingCoach

final class ShaftEstimatorTests: XCTestCase {
    private let width = 405, height = 720
    private let bodyHeight = 0.5   // of the image height: 360 px

    /// Grass-like noise, a long thin horizontal line (range markings) and a hard
    /// edge (the horizon), plus optionally a thin dark shaft from `hands`.
    private func frame(hands: CGPoint, shaftAngle: Double?, length: Double = 0.55) -> LumaFrame {
        var rng = SystemRandomNumberGenerator()
        var px = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                var v = y < 250 ? 190.0 : 120.0                    // sky / grass edge
                if abs(y - Int(hands.y * Double(height)) - 6) <= 1 { v = 230 }   // distractor line
                v += Double(Int.random(in: -10...10, using: &rng))
                px[y * width + x] = UInt8(max(0, min(255, v)))
            }
        }
        if let angle = shaftAngle {
            let hx = hands.x * Double(width), hy = hands.y * Double(height)
            let dx = cos(angle), dy = sin(angle)
            var r = 0.05 * bodyHeight * Double(height)
            while r < length * bodyHeight * Double(height) {
                for w in -1...1 {
                    let x = Int(hx + dx * r - dy * Double(w)), y = Int(hy + dy * r + dx * Double(w))
                    if x >= 0, y >= 0, x < width, y < height { px[y * width + x] = 40 }
                }
                r += 0.5
            }
        }
        return LumaFrame(time: 0, width: width, height: height, pixels: px)
    }

    private func degrees(_ p: CGPoint) -> Double { atan2(Double(p.y), Double(p.x)) * 180 / .pi }

    func testFindsTheShaftGoingBackAndIgnoresBackgroundLines() throws {
        let hands = CGPoint(x: 0.55, y: 0.42)
        let angle = -125.0 * .pi / 180  // up and away from the ball (ball to the right)
        let reading = try XCTUnwrap(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: angle), hands: hands,
                                                            bodyHeight: bodyHeight, position: .p3, towardBall: 1))
        XCTAssertEqual(degrees(reading.direction), -125, accuracy: 2)
        XCTAssertGreaterThan(reading.confidence, 0.3)
        XCTAssertEqual(reading.grip.x, hands.x, accuracy: 0.02)
    }

    func testFindsTheClubPointingUpAtTheTop() throws {
        let hands = CGPoint(x: 0.45, y: 0.42)
        let angle = -100.0 * .pi / 180  // up, leaning a little away from the ball
        let reading = try XCTUnwrap(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: angle, length: 0.4),
                                                            hands: hands, bodyHeight: bodyHeight, position: .p4,
                                                            towardBall: 1))
        XCTAssertEqual(degrees(reading.direction), -100, accuracy: 2)
        let head = try XCTUnwrap(reading.head)
        XCTAssertEqual(Double(hands.y - head.y) * Double(height), sin(100 * .pi / 180) * 0.4 * bodyHeight * Double(height),
                       accuracy: 12)
    }

    func testFindsADroppedClubAtTheTop() throws {
        // Club head below the hands, lying back; a background line runs just under the hands.
        let hands = CGPoint(x: 0.45, y: 0.42)
        for deg in [200.0, 160.0] {
            let angle = deg * .pi / 180
            let reading = try XCTUnwrap(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: angle, length: 0.3),
                                                                hands: hands, bodyHeight: bodyHeight, position: .p4,
                                                                towardBall: 1), "\(deg)")
            XCTAssertEqual(abs(degrees(reading.direction)), abs(deg > 180 ? deg - 360 : deg), accuracy: 3)
        }
        // Only the background line: not a club.
        XCTAssertNil(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: nil), hands: hands,
                                             bodyHeight: bodyHeight, position: .p4, towardBall: 1))
    }

    func testFindsTheShaftAndClubHeadAtAddress() throws {
        let hands = CGPoint(x: 0.5, y: 0.55)
        let angle = 50.0 * .pi / 180  // down toward the ball
        let reading = try XCTUnwrap(ShaftEstimator.estimate(
            in: frame(hands: hands, shaftAngle: angle, length: 0.6), hands: hands, bodyHeight: bodyHeight,
            position: .p1, towardBall: 1))
        XCTAssertEqual(degrees(reading.direction), 50, accuracy: 2)
        let head = try XCTUnwrap(reading.head)
        let r = 0.6 * bodyHeight * Double(height)
        XCTAssertEqual(head.x * CGFloat(width), hands.x * CGFloat(width) + CGFloat(cos(angle) * r), accuracy: 12)
        XCTAssertEqual(head.y * CGFloat(height), hands.y * CGFloat(height) + CGFloat(sin(angle) * r), accuracy: 12)
    }

    func testNoShaftMeansNoReading() {
        let hands = CGPoint(x: 0.55, y: 0.42)
        XCTAssertNil(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: nil), hands: hands,
                                             bodyHeight: bodyHeight, position: .p3, towardBall: 1))
    }

    func testOnlyPossibleDirectionsAreSearched() {
        // A shaft pointing down at P3 (club head below the hands) is not a P3 shaft.
        let hands = CGPoint(x: 0.55, y: 0.42)
        XCTAssertNil(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: 60 * .pi / 180), hands: hands,
                                             bodyHeight: bodyHeight, position: .p3, towardBall: 1))
        XCTAssertNil(ShaftEstimator.searchRange(.p7, towardBall: 1))
    }

    // MARK: P2

    func testP2FindsAShaftBehindTheHands() throws {
        let hands = CGPoint(x: 0.5, y: 0.55)
        // Toward the golfer's back (ball to the right), a little down or up; fresh noise each time.
        for degrees in [197.0, 205, 160, 197, 205, 160, 197, 205, 160] {
            let reading = try XCTUnwrap(ShaftEstimator.estimate(
                in: frame(hands: hands, shaftAngle: degrees * .pi / 180, length: 0.3), hands: hands,
                bodyHeight: bodyHeight, position: .p2, towardBall: 1), "\(degrees)°")
            XCTAssertEqual(atan2(reading.direction.y, reading.direction.x) * 180 / .pi,
                           degrees > 180 ? degrees - 360 : degrees, accuracy: 3, "\(degrees)°")
            let head = try XCTUnwrap(reading.head)
            XCTAssertLessThan(head.x, hands.x - 0.1)
        }
    }

    func testP2IgnoresLinesThatRunThroughTheHands() {
        // The distractor line runs level right past the hands, out both sides:
        // a background line, not a shaft. Fresh noise each time.
        let hands = CGPoint(x: 0.5, y: 0.55)
        for _ in 0..<8 {
            XCTAssertNil(ShaftEstimator.estimate(in: frame(hands: hands, shaftAngle: nil), hands: hands,
                                                 bodyHeight: bodyHeight, position: .p2, towardBall: 1))
        }
    }

    func testGroundPointFollowsTheShaftPastTheButtEnd() throws {
        // Shaft at 45° in square space, club head up-left: the butt end points down-right.
        let aspect: CGFloat = 0.5
        let reading = ShaftReading(position: .p3, grip: CGPoint(x: 0.5, y: 0.4),
                                   direction: CGPoint(x: -sqrt(0.5), y: -sqrt(0.5)), confidence: 1)
        let ground = try XCTUnwrap(reading.groundPoint(atY: 0.6, aspect: aspect))
        XCTAssertEqual(ground.x, 0.5 + 0.2 / aspect, accuracy: 1e-9)
        XCTAssertNil(reading.groundPoint(atY: 0.3, aspect: aspect))
    }
}

final class LumaFrameTests: XCTestCase {
    private func buffer(width: Int, height: Int, bright: (Int, Int) -> Bool) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
        let buffer = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let v: UInt8 = bright(x, y) ? 250 : 10
                for c in 0..<4 { base[y * row + x * 4 + c] = v }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    func testRotatesUprightAndDownscales() throws {
        // Stored 80×40 frame, left half bright. Turned clockwise (.right) it is
        // 40×80 with the top half bright.
        let pb = try buffer(width: 80, height: 40) { x, _ in x < 40 }
        let up = try XCTUnwrap(LumaFrame(pixelBuffer: pb, orientation: .right, time: 1, maxSide: 40))
        XCTAssertEqual(up.width, 20)
        XCTAssertEqual(up.height, 40)
        XCTAssertGreaterThan(up.pixels[5 * up.width + 10], 200)
        XCTAssertLessThan(up.pixels[35 * up.width + 10], 50)
        let same = try XCTUnwrap(LumaFrame(pixelBuffer: pb, orientation: .up, time: 1, maxSide: 80))
        XCTAssertEqual(same.width, 80)
        XCTAssertGreaterThan(same.pixels[20 * 80 + 10], 200)
        XCTAssertLessThan(same.pixels[20 * 80 + 70], 50)
    }

    func testRingKeepsAFewSecondsAndTheAddressFrame() {
        var ring = FrameRing()
        ring.window = 1
        for i in 0..<100 { ring.append(LumaFrame(time: Double(i) * 0.05, width: 1, height: 1, pixels: [0])) }
        XCTAssertLessThanOrEqual(ring.frames.count, 21)
        XCTAssertNil(ring.frame(at: 1.0))
        ring.addressFrame = LumaFrame(time: 1.0, width: 1, height: 1, pixels: [0])
        XCTAssertEqual(ring.frame(at: 1.0)?.time, 1.0)
        XCTAssertEqual(try XCTUnwrap(ring.frame(at: 4.9)).time, 4.9, accuracy: 1e-9)
    }
}

/// The tutor-video checkpoints: steep going back, shallow coming down, down on
/// the plane line, steep in the follow-through, same pattern every swing.
final class ShaftChecksTests: XCTestCase {
    private let ball = CGPoint(x: 0.78, y: 0.86)

    private func base() throws -> SwingAnalysis {
        var a = try XCTUnwrap(SyntheticSwing().analysis())
        a.ball = ball
        return a
    }

    /// A shaft through the hands at `p` whose line meets the ground `inside`
    /// body heights inside the ball (negative = outside).
    private func reading(_ p: PPosition, _ a: SwingAnalysis, inside: Double, confidence: Double = 0.8) throws -> ShaftReading {
        let aspect = CGFloat(a.aspect)
        let hands = try XCTUnwrap(a.mark(p)?.pose.hands)
        let ground = CGPoint(x: ball.x - CGFloat(inside * a.bodyHeight * a.towardBall) / aspect, y: ball.y)
        // From the ground point up through the grip, toward the club head (square space).
        let dx = (hands.x - ground.x) * aspect, dy = hands.y - ground.y
        let n = hypot(dx, dy)
        return ShaftReading(position: p, grip: hands, direction: CGPoint(x: dx / n, y: dy / n), confidence: confidence)
    }

    private func finding(_ a: SwingAnalysis, _ check: CheckID) -> Finding? {
        SwingAnalyzer.recheck(a).findings.first { $0.check == check }
    }

    // MARK: P2 club head

    /// A P2 shaft whose club head ends `outward` body heights toward the ball from the hands.
    private func p2(_ a: SwingAnalysis, outward: Double) throws -> ShaftReading {
        let hands = try XCTUnwrap(a.mark(.p2)?.pose.hands)
        let dx = CGFloat(outward * a.bodyHeight * a.towardBall) / CGFloat(a.aspect)
        let sign: CGFloat = outward * a.towardBall >= 0 ? 1 : -1
        return ShaftReading(position: .p2, grip: hands, direction: CGPoint(x: sign, y: 0), confidence: 0.8,
                            head: CGPoint(x: hands.x + dx, y: hands.y))
    }

    func testClubHeadBehindTheHandsAtP2() throws {
        var a = try base()
        a.shafts = [try p2(a, outward: -0.3)]
        var f = try XCTUnwrap(finding(a, .clubheadP2))
        XCTAssertEqual(f.severity, .major)
        XCTAssertEqual(f.variant, .behindHands)
        XCTAssertEqual(f.value, -0.3, accuracy: 0.01)
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("手后面"))
        XCTAssertEqual(Phrases.value(f, .zh), "手后 30%")
        a.shafts = [try p2(a, outward: -0.1)]
        f = try XCTUnwrap(finding(a, .clubheadP2))
        XCTAssertEqual(f.severity, .minor)
    }

    func testClubHeadOverOrJustOutsideTheHandsAtP2() throws {
        var a = try base()
        a.shafts = [try p2(a, outward: 0.12)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .clubheadP2)).severity, .ok)
        // Nothing sideways, but the shaft shows up in this picture: over the hands.
        a.shafts = []
        XCTAssertNil(finding(a, .clubheadP2), "no evidence either way: skipped")
        a.clubOverHandsAtP2 = true
        let f = try XCTUnwrap(finding(a, .clubheadP2))
        XCTAssertEqual(f.severity, .ok)
        XCTAssertEqual(f.variant, .overHands)
    }

    // MARK: Lead arm at the top vs. the address shaft line

    /// Puts the P4 lead wrist on a line from the lead shoulder that rises `rise` degrees.
    private func setLeadArm(_ a: inout SwingAnalysis, rise: Double) throws {
        let aspect = CGFloat(a.aspect)
        let i = try XCTUnwrap(a.positions.firstIndex { $0.position == .p4 })
        let s = try XCTUnwrap(a.positions[i].pose.point(.leftShoulder))
        let length = 0.3 * a.bodyHeight, r = rise * .pi / 180
        let away = CGFloat(cos(r) * length), up = CGFloat(sin(r) * length)
        a.positions[i].pose.joints[.leftWrist] = CGPoint(x: s.x - away * CGFloat(a.towardBall) / aspect, y: s.y - up)
    }

    func testLeadArmParallelToTheAddressShaftAtTheTop() throws {
        var a = try base()
        let shaft = try XCTUnwrap(SwingChecks.addressShaftRise(a))
        XCTAssertGreaterThan(shaft, 20)
        XCTAssertLessThan(shaft, 80)
        try setLeadArm(&a, rise: shaft + 3)
        var f = try XCTUnwrap(finding(a, .leadArmPlane))
        XCTAssertEqual(f.severity, .ok)
        XCTAssertEqual(f.value, 3, accuracy: 0.5)
        XCTAssertEqual(f.position, .p4)

        try setLeadArm(&a, rise: shaft + 25)
        f = try XCTUnwrap(finding(a, .leadArmPlane))
        XCTAssertEqual(f.severity, .major)
        XCTAssertEqual(f.variant, .armSteep)
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("手举太高"))
        XCTAssertEqual(Phrases.value(f, .zh), "陡 25°")

        try setLeadArm(&a, rise: shaft - 14)
        f = try XCTUnwrap(finding(a, .leadArmPlane))
        XCTAssertEqual(f.severity, .minor)
        XCTAssertEqual(f.variant, .armFlat)
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("太平"))
    }

    func testLeadArmCheckUsesTheAddressShaftWhenThereIsNoBall() throws {
        var a = try base()
        let lineRise = try XCTUnwrap(SwingChecks.addressShaftRise(a))
        a.ball = nil
        a.estimatedBall = nil
        XCTAssertNil(finding(a, .leadArmPlane), "no ball and no shaft: skipped")
        // The shaft at address, pointing down at the same angle as the ball line.
        let r = lineRise * .pi / 180
        let dir = CGPoint(x: CGFloat(cos(r) * a.towardBall), y: CGFloat(sin(r)))
        let grip = try XCTUnwrap(a.address?.hands)
        a.shafts = [ShaftReading(position: .p1, grip: grip, direction: dir, confidence: 0.8)]
        XCTAssertEqual(try XCTUnwrap(SwingChecks.addressShaftRise(a)), lineRise, accuracy: 0.01)
        try setLeadArm(&a, rise: lineRise - 25)
        XCTAssertEqual(try XCTUnwrap(finding(a, .leadArmPlane)).variant, .armFlat)
        a.mode = .lToL
        XCTAssertNil(finding(a, .leadArmPlane), "full swing only")
    }

    // MARK: The top: club head above the head, trail forearm vertical

    /// A P4 shaft from the hands pointing `rise` degrees above level (negative:
    /// below), away from the ball, `length` H long (nil: end not found).
    private func top(_ a: SwingAnalysis, rise: Double, length: Double?) throws -> ShaftReading {
        let aspect = CGFloat(a.aspect)
        let grip = try XCTUnwrap(a.mark(.p4)?.pose.hands)
        let r = rise * .pi / 180
        let dir = CGPoint(x: CGFloat(-cos(r) * a.towardBall), y: CGFloat(-sin(r)))
        let head = length.map { CGPoint(x: grip.x + dir.x * CGFloat($0 * a.bodyHeight) / aspect,
                                        y: grip.y + dir.y * CGFloat($0 * a.bodyHeight)) }
        return ShaftReading(position: .p4, grip: grip, direction: dir, confidence: 0.8, head: head)
    }

    func testClubHeadNeverLowerThanTheHandsAtTheTop() throws {
        var a = try base()
        a.shafts = [try top(a, rise: 80, length: 0.25)]
        var f = try XCTUnwrap(finding(a, .clubAboveHead))
        XCTAssertEqual(f.severity, .ok)
        XCTAssertEqual(f.value, 0.25 * sin(80 * .pi / 180), accuracy: 0.01)
        a.shafts = [try top(a, rise: 0, length: 0.25)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .clubAboveHead)).severity, .ok, "level with the hands")
        a.shafts = [try top(a, rise: -20, length: 0.2)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .clubAboveHead)).severity, .minor)
        a.shafts = [try top(a, rise: -30, length: 0.3)]
        f = try XCTUnwrap(finding(a, .clubAboveHead))
        XCTAssertEqual(f.severity, .major)
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("杆头掉到手下面"))
        XCTAssertEqual(Phrases.value(f, .zh), "手下方 15%")
    }

    func testClubHeadWithoutAClearEnd() throws {
        var a = try base()
        a.shafts = [try top(a, rise: 85, length: nil)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .clubAboveHead)).severity, .ok)
        a.shafts = [try top(a, rise: -28, length: nil)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .clubAboveHead)).severity, .minor, "pointing down from the hands")
        a.shafts = []
        XCTAssertNil(finding(a, .clubAboveHead), "no shaft at the top: skipped")
    }

    /// Puts the P4 trail (right) wrist above the trail elbow, leaning `lean` degrees toward the ball.
    private func setTrailForearm(_ a: inout SwingAnalysis, lean: Double) throws {
        let aspect = CGFloat(a.aspect)
        let i = try XCTUnwrap(a.positions.firstIndex { $0.position == .p4 })
        let e = try XCTUnwrap(a.positions[i].pose.point(.rightElbow))
        let length = 0.15 * a.bodyHeight, r = lean * .pi / 180
        a.positions[i].pose.joints[.rightWrist] = CGPoint(
            x: e.x + CGFloat(sin(r) * length * a.towardBall) / aspect, y: e.y - CGFloat(cos(r) * length))
    }

    func testTrailForearmCloseToVerticalAtTheTop() throws {
        var a = try base()
        try setTrailForearm(&a, lean: 8)
        var f = try XCTUnwrap(finding(a, .trailForearm))
        XCTAssertEqual(f.severity, .ok)
        XCTAssertEqual(f.value, 8, accuracy: 0.5)
        try setTrailForearm(&a, lean: -28)
        f = try XCTUnwrap(finding(a, .trailForearm))
        XCTAssertEqual(f.severity, .minor)
        XCTAssertEqual(f.variant, .leanBack)
        XCTAssertTrue(Phrase.fault(f, .right).text(.zh).contains("右前臂往身后倒了"))
        try setTrailForearm(&a, lean: 45)
        f = try XCTUnwrap(finding(a, .trailForearm))
        XCTAssertEqual(f.severity, .major)
        XCTAssertEqual(f.variant, .leanOut)
        XCTAssertEqual(Phrases.value(f, .zh), "往外倒 45°")
    }

    func testP2ClubHeadIsCheckedInTheDrillToo() throws {
        var a = try base()
        a.shafts = [try p2(a, outward: -0.3)]
        a.mode = .lToL
        let checks = SwingAnalyzer.recheck(a).findings.map(\.check)
        XCTAssertTrue(checks.contains(.clubheadP2))
        XCTAssertFalse(checks.contains(.postureAtImpact), "full-swing checks stay off in the drill")
    }

    func testOffsetMeasuresWhereTheLineLands() throws {
        let a = try base()
        let r = try reading(.p3, a, inside: 0.07)
        let offset = try XCTUnwrap(SwingChecks.shaftOffset(r, ball: ball, aspect: CGFloat(a.aspect),
                                                            towardBall: a.towardBall, bodyHeight: a.bodyHeight))
        XCTAssertEqual(offset, 0.07, accuracy: 1e-6)
    }

    func testBackswingShaftShouldPointInsideTheBall() throws {
        var a = try base()
        a.shafts = [try reading(.p3, a, inside: 0.05)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftBackswing)).severity, .ok)
        a.shafts = [try reading(.p3, a, inside: -0.04)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftBackswing)).severity, .minor)
        a.shafts = [try reading(.p3, a, inside: -0.12)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftBackswing)).severity, .major)
    }

    func testDownswingShaftShouldShallowOutsideTheBall() throws {
        var a = try base()
        a.shafts = [try reading(.p5, a, inside: -0.06)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftDownswing)).severity, .ok)
        a.shafts = [try reading(.p5, a, inside: 0.05)]
        let f = try XCTUnwrap(finding(a, .shaftDownswing))
        XCTAssertEqual(f.severity, .minor)
        XCTAssertEqual(f.position, .p5)
    }

    func testFollowThroughShaftExitsSteep() throws {
        var a = try base()
        a.shafts = [try reading(.p9, a, inside: 0.03)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftFollowThrough)).severity, .ok)
        a.shafts = [try reading(.p9, a, inside: -0.1)]
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftFollowThrough)).severity, .major)
    }

    func testUnclearShaftOrNoBallSkipsTheCheck() throws {
        var a = try base()
        a.shafts = [try reading(.p3, a, inside: -0.2, confidence: 0.1)]
        XCTAssertNil(finding(a, .shaftBackswing))
        a.shafts = [try reading(.p3, a, inside: -0.2)]
        a.ball = nil
        XCTAssertNil(finding(a, .shaftBackswing))
        XCTAssertNil(finding(a, .handsOnPlane))
        a.estimatedBall = ball
        XCTAssertEqual(try XCTUnwrap(finding(a, .shaftBackswing)).severity, .major)
    }

    func testHandsAboveThePlaneLineAtP6() throws {
        var a = try base()
        let clean = try XCTUnwrap(finding(a, .handsOnPlane))
        // Move the P6 hands across the plane line, to 0.06 H above it.
        let aspect = CGFloat(a.aspect)
        let start = try XCTUnwrap(a.address?.hands), pelvis = try XCTUnwrap(a.address?.point(.root))
        let ux = (start.x - ball.x) * aspect, uy = start.y - ball.y
        var nx = -uy / hypot(ux, uy), ny = ux / hypot(ux, uy)
        let towardPelvis = nx * (pelvis.x - ball.x) * aspect + ny * (pelvis.y - ball.y)
        if towardPelvis > 0 { nx = -nx; ny = -ny }
        let i = try XCTUnwrap(a.positions.firstIndex { $0.position == .p6 })
        let shift = CGFloat((0.06 - clean.value) * a.bodyHeight)
        for j in [Joint.leftWrist, .rightWrist] {
            if let p = a.positions[i].pose.joints[j] {
                a.positions[i].pose.joints[j] = CGPoint(x: p.x + nx * shift / aspect, y: p.y + ny * shift)
            }
        }
        let moved = try XCTUnwrap(finding(a, .handsOnPlane))
        XCTAssertEqual(moved.value, 0.06, accuracy: 0.005)
        XCTAssertEqual(moved.variant, .aboveLine)
        XCTAssertEqual(moved.severity, .minor)
        XCTAssertFalse(clean.isFault, "clean synthetic swing: \(clean.value)")
    }

    func testSamePatternAsTheLastSwing() throws {
        let a = try base()
        XCTAssertEqual(try XCTUnwrap(a.pathDeviation(from: a)), 0, accuracy: 1e-9)
        var off = a
        off.positions = a.positions.map { mark in
            var m = mark
            guard m.position != .p1 else { return m }
            for j in [Joint.leftWrist, .rightWrist] {
                if let p = m.pose.joints[j] { m.pose.joints[j] = CGPoint(x: p.x, y: p.y - CGFloat(0.12 * a.bodyHeight)) }
            }
            return m
        }
        let deviation = try XCTUnwrap(off.pathDeviation(from: a))
        XCTAssertGreaterThan(deviation, 0.1)
        off.patternDeviation = deviation
        XCTAssertEqual(try XCTUnwrap(finding(off, .pattern)).severity, .major)
        XCTAssertNil(finding(a, .pattern), "no previous swing, no pattern check")
    }

    func testAnalyzerComparesWithThePreviousSwing() throws {
        let swing = SyntheticSwing()
        var detector = SwingDetector(aspect: SyntheticSwing.aspect)
        let (capture, positions) = try XCTUnwrap(swing.events(&detector).compactMap(\.finished).first)
        let first = SwingAnalyzer.analyze(capture, positions: positions, handedness: .right, angleSetting: .auto)
        let second = SwingAnalyzer.analyze(capture, positions: positions, handedness: .right, angleSetting: .auto,
                                           previous: first)
        XCTAssertEqual(try XCTUnwrap(second.patternDeviation), 0, accuracy: 1e-9)
        XCTAssertEqual(second.findings.first { $0.check == .pattern }?.severity, .ok)
    }

    func testOldSavedAnalysesStillLoad() throws {
        // Written before the shaft fields existed.
        let a = try base()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Any])
        json.removeValue(forKey: "shafts")
        json.removeValue(forKey: "estimatedBall")
        let decoded = try JSONDecoder().decode(SwingAnalysis.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.shafts)
    }
}

final class DetectorTimeoutTests: XCTestCase {
    /// Hands drift just past the takeaway distance and stay there: one attempt, not a restart every frame.
    func testATimedOutTakeawayDoesNotRestartEveryFrame() throws {
        let swing = SyntheticSwing()
        let aspect = SyntheticSwing.aspect
        let still = swing.pose(at: 1.0, frame: 0)
        let h = try XCTUnwrap(SwingSignals.bodyHeight(still, aspect: aspect))
        var detector = SwingDetector(aspect: aspect)
        var names: [String] = []
        for i in 0..<(8 * 60) {
            let t = Double(i) / 60
            var pose = swing.pose(at: 1.0, frame: i)
            pose.time = t
            if t > 2 {
                for j in [Joint.leftWrist, .rightWrist] {
                    if let p = pose.joints[j] { pose.joints[j] = CGPoint(x: p.x + CGFloat(0.065 * h) / aspect, y: p.y) }
                }
            }
            names += detector.process(pose, time: t).map(\.name)
        }
        XCTAssertLessThanOrEqual(names.filter { $0 == "swingStarted" }.count, 2, "\(names)")
    }

    /// A waggle back to address, then the hands drift off again and stay: the old
    /// waggle must not be replayed into every new attempt.
    func testWaggleThenDriftDoesNotLoop() throws {
        let swing = SyntheticSwing()
        let aspect = SyntheticSwing.aspect
        let h = try XCTUnwrap(SwingSignals.bodyHeight(swing.pose(at: 1.0, frame: 0), aspect: aspect))
        var detector = SwingDetector(aspect: aspect)
        var names: [String] = []
        for i in 0..<(8 * 60) {
            let t = Double(i) / 60
            var pose = swing.pose(at: 1.0, frame: i)
            pose.time = t
            // Out 0.1 H at 2.0–2.3 s (waggle), back until 3 s, then out 0.1 H for good.
            let out = (t > 2.0 && t < 2.3) || t > 3.0
            if out {
                for j in [Joint.leftWrist, .rightWrist] {
                    if let p = pose.joints[j] { pose.joints[j] = CGPoint(x: p.x + CGFloat(0.1 * h) / aspect, y: p.y) }
                }
            }
            names += detector.process(pose, time: t).map(\.name)
        }
        XCTAssertLessThanOrEqual(names.filter { $0 == "swingStarted" }.count, 3, "\(names)")
    }
}
