import XCTest
@testable import GolfSwingCoach

final class ClubfaceTests: XCTestCase {
    private let width = 1080, height = 1920
    private let bodyHeight = 0.4   // 768 px

    /// Sky with a little noise, a dark shaft going up from the hands, and a
    /// club head (a dark bar) at its end, turned to `edge` degrees.
    private func frame(hands: CGPoint, shaftDegrees: Double, edge: Double?) -> (LumaFrame, ShaftReading) {
        var rng = SystemRandomNumberGenerator()
        var px = (0..<(width * height)).map { _ in UInt8(185 + Int.random(in: -6...6, using: &rng)) }
        let h = bodyHeight * Double(height)
        let a = shaftDegrees * .pi / 180
        let dx = cos(a), dy = sin(a)
        let hx = hands.x * Double(width), hy = hands.y * Double(height)
        func paint(_ x: Double, _ y: Double) {
            let ix = Int(x.rounded()), iy = Int(y.rounded())
            if ix >= 0, iy >= 0, ix < width, iy < height { px[iy * width + ix] = 60 }
        }
        let length = 0.4 * h
        var r = 0.05 * h
        while r < length {
            for w in -1...1 { paint(hx + dx * r - dy * Double(w), hy + dy * r + dx * Double(w)) }
            r += 0.5
        }
        let end = CGPoint(x: hx + dx * length, y: hy + dy * length)
        if let edge {
            // Blade: 0.07 h long, 0.022 h wide, starting at the shaft end.
            let e = edge * .pi / 180
            let ex = cos(e), ey = -sin(e)          // image y points down
            let cx = Double(end.x) + dx * 0.012 * h, cy = Double(end.y) + dy * 0.012 * h
            var u = -0.035 * h
            while u <= 0.035 * h {
                var v = -0.011 * h
                while v <= 0.011 * h {
                    paint(cx + ex * u - ey * v, cy + ey * u + ex * v)
                    v += 0.5
                }
                u += 0.5
            }
        }
        let shaft = ShaftReading(position: .p4, grip: hands, direction: CGPoint(x: dx, y: dy), confidence: 1,
                                 head: CGPoint(x: end.x / CGFloat(width), y: end.y / CGFloat(height)))
        return (LumaFrame(time: 0, width: width, height: height, pixels: px), shaft)
    }

    /// A pose with only the lead (left) arm, the forearm at `degrees`.
    private func pose(hands: CGPoint, forearm degrees: Double) -> BodyPose {
        let a = degrees * .pi / 180
        let len = 0.12 * bodyHeight
        // Elbow below and before the wrist, in pixels made square.
        let elbow = CGPoint(x: hands.x - CGFloat(cos(a) * len * Double(height) / Double(width)),
                            y: hands.y + CGFloat(sin(a) * len))
        return BodyPose(time: 0, joints: [.leftWrist: hands, .rightWrist: hands, .leftElbow: elbow],
                        confidence: [.leftWrist: 1, .rightWrist: 1, .leftElbow: 1])
    }

    func testLineAngleConvention() {
        XCTAssertEqual(ClubfaceEstimator.lineAngle(1, 0), 0, accuracy: 0.01)
        XCTAssertEqual(ClubfaceEstimator.lineAngle(0, -1), 90, accuracy: 0.01)   // up the picture
        XCTAssertEqual(ClubfaceEstimator.lineAngle(0, 1), 90, accuracy: 0.01)    // a line has no direction
        XCTAssertEqual(ClubfaceEstimator.lineAngle(-1, -1), 135, accuracy: 0.01)
    }

    func testReadsTheLeadingEdgeAngle() throws {
        let hands = CGPoint(x: 0.45, y: 0.3)
        for edge in [20.0, 60.0, 100.0, 150.0] {
            let (f, shaft) = frame(hands: hands, shaftDegrees: -115, edge: edge)
            let r = try XCTUnwrap(ClubfaceEstimator.estimate(in: f, shaft: shaft, pose: pose(hands: hands, forearm: 120),
                                                             handedness: .right, bodyHeight: bodyHeight))
            let read = try XCTUnwrap(r.edgeAngle, "edge \(edge)")
            var diff = abs(read - edge).truncatingRemainder(dividingBy: 180)
            diff = min(diff, 180 - diff)
            XCTAssertLessThan(diff, 10, "edge \(edge) read as \(read)")
            XCTAssertGreaterThan(r.elongation, ClubfaceEstimator.minElongation)
            XCTAssertEqual(r.forearmAngle ?? 0, 120, accuracy: 1)
        }
    }

    func testOpenSquareClosedAgainstTheForearm() throws {
        let hands = CGPoint(x: 0.45, y: 0.3)
        let cases: [(Double, FaceAtTop)] = [(125, .square), (92, .open), (165, .closed)]
        for (edge, expected) in cases {
            let (f, shaft) = frame(hands: hands, shaftDegrees: -115, edge: edge)
            let r = try XCTUnwrap(ClubfaceEstimator.estimate(in: f, shaft: shaft, pose: pose(hands: hands, forearm: 125),
                                                             handedness: .right, bodyHeight: bodyHeight))
            XCTAssertEqual(r.verdict, expected, "edge \(edge)")
        }
    }

    func testNoVerdictWithoutTheForearmOrAClearOutline() {
        var r = ClubfaceReading(position: .p4, head: .zero, zoom: 0.06, edgeAngle: 100, forearmAngle: nil, elongation: 3)
        XCTAssertNil(r.verdict)
        r.forearmAngle = 120
        r.elongation = 1.2
        XCTAssertNil(r.verdict)
        r.elongation = 3
        XCTAssertEqual(r.verdict, .open)
    }

    func testHeadIsStillGivenWhenItCannotBeRead() throws {
        // No blade at the end of the shaft: the place is kept for the enlarged view.
        let hands = CGPoint(x: 0.45, y: 0.3)
        let (f, shaft) = frame(hands: hands, shaftDegrees: -115, edge: nil)
        let r = try XCTUnwrap(ClubfaceEstimator.estimate(in: f, shaft: shaft, pose: pose(hands: hands, forearm: 120),
                                                         handedness: .right, bodyHeight: bodyHeight))
        XCTAssertNil(r.verdict)
    }

    func testStillImageToLuma() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 10, width: 40, height: 10))   // top half black (y up in the context)
        let f = try XCTUnwrap(LumaFrame(cgImage: try XCTUnwrap(ctx.makeImage()), time: 0))
        XCTAssertEqual(f.width, 40)
        XCTAssertLessThan(f.pixels[2 * 40 + 5], 30)            // top row dark
        XCTAssertGreaterThan(f.pixels[17 * 40 + 5], 220)       // bottom row light
    }
}
