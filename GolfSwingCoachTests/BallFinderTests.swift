import CoreVideo
import XCTest
@testable import GolfSwingCoach

final class BallFinderTests: XCTestCase {
    private let width = 405, height = 720
    private let bodyHeight = 0.5  // 360 px

    private let pose = BodyPose(time: 0, joints: [
        .neck: CGPoint(x: 0.42, y: 0.36), .root: CGPoint(x: 0.45, y: 0.55),
        .leftWrist: CGPoint(x: 0.6, y: 0.6), .rightWrist: CGPoint(x: 0.6, y: 0.61),
        .leftAnkle: CGPoint(x: 0.40, y: 0.85), .rightAnkle: CGPoint(x: 0.45, y: 0.86),
    ], confidence: [:])

    /// Grass, a white shoe pointing at the ball, a white range line, and balls at the given pixels.
    private func frame(balls: [(Double, Double)]) -> LumaFrame {
        var px = [UInt8](repeating: 0, count: width * height)
        var rng = SystemRandomNumberGenerator()
        let r = 0.015 * bodyHeight * Double(height)
        for y in 0..<height {
            for x in 0..<width {
                var v = 95.0 + Double(Int.random(in: -10...10, using: &rng))
                let sx = (Double(x) - 218) / 36, sy = (Double(y) - 620) / 11
                if sx * sx + sy * sy < 1 { v = 225 }                 // shoe
                if abs(y - 590) <= 1 { v = 220 }                     // range line
                for (bx, by) in balls where hypot(Double(x) - bx, Double(y) - by) < r { v = 235 }
                px[y * width + x] = UInt8(max(0, min(255, v)))
            }
        }
        return LumaFrame(time: 0, width: width, height: height, pixels: px)
    }

    func testFindsTheBallBeyondTheToes() throws {
        let found = try XCTUnwrap(BallFinder.find(in: frame(balls: [(362, 610)]), address: pose,
                                                  bodyHeight: bodyHeight, towardBall: 1))
        XCTAssertEqual(found.point.x * CGFloat(width), 362, accuracy: 2)
        XCTAssertEqual(found.point.y * CGFloat(height), 610, accuracy: 2)
        XCTAssertGreaterThan(found.confidence, 0.25)
    }

    func testShoesAndLinesAreNotABall() {
        XCTAssertNil(BallFinder.find(in: frame(balls: []), address: pose, bodyHeight: bodyHeight, towardBall: 1))
    }

    func testPrefersTheBallByTheClubHead() throws {
        let f = frame(balls: [(300, 615), (390, 640)])
        let hint = CGPoint(x: 392.0 / Double(width), y: 636.0 / Double(height))
        let found = try XCTUnwrap(BallFinder.find(in: f, address: pose, bodyHeight: bodyHeight, towardBall: 1, hint: hint))
        XCTAssertEqual(found.point.x * CGFloat(width), 390, accuracy: 2)
        // Without the club head, two equal balls are ambiguous.
        let unsure = try XCTUnwrap(BallFinder.find(in: f, address: pose, bodyHeight: bodyHeight, towardBall: 1))
        XCTAssertLessThan(unsure.confidence, 0.25)
        XCTAssertNil(BallFinder.ball(in: f, address: pose, bodyHeight: bodyHeight, towardBall: 1, clubHead: nil))
    }

    func testLeftHandedLooksTheOtherWay() throws {
        var mirrored = pose
        mirrored.joints = pose.joints.mapValues { CGPoint(x: 1 - $0.x, y: $0.y) }
        var f = frame(balls: [(362, 610)])
        for y in 0..<height { f.pixels[(y * width)..<(y * width + width)].reverse() }
        let found = try XCTUnwrap(BallFinder.find(in: f, address: mirrored, bodyHeight: bodyHeight, towardBall: -1))
        XCTAssertEqual(found.point.x * CGFloat(width), CGFloat(width) - 362, accuracy: 2)
    }
}

/// Yellow range balls: about as bright as sunlit grass in grey, but clearly yellow.
final class YellowBallTests: XCTestCase {
    private let width = 405, height = 720
    private let pose = BodyPose(time: 0, joints: [
        .neck: CGPoint(x: 0.42, y: 0.36), .root: CGPoint(x: 0.45, y: 0.55),
        .leftWrist: CGPoint(x: 0.6, y: 0.6), .rightWrist: CGPoint(x: 0.6, y: 0.61),
        .leftAnkle: CGPoint(x: 0.40, y: 0.85), .rightAnkle: CGPoint(x: 0.45, y: 0.86),
    ], confidence: [:])
    private let ball = (x: 362.0, y: 610.0)

    /// Sunlit grass (120,170,60) and a darker yellow ball (200,170,0), RGB.
    private func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        hypot(Double(x) - ball.x, Double(y) - ball.y) < 5.4 ? (200, 170, 0) : (120, 170, 60)
    }

    private func bgraBuffer() throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
        let buffer = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = rgb(x, y)
                let p = base + y * row + x * 4
                p[0] = UInt8(b); p[1] = UInt8(g); p[2] = UInt8(r); p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func yuvBuffer() throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attrs, &pb)
        let buffer = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(buffer, [])
        let yp = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let cp = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), cRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = rgb(x, y)
                yp[y * yRow + x] = UInt8((77 * r + 150 * g + 29 * b) >> 8)
                if x % 2 == 0, y % 2 == 0 {
                    cp[(y / 2) * cRow + x] = UInt8(max(0, min(255, 128 + ((-43 * r - 85 * g + 128 * b) >> 8))))
                    cp[(y / 2) * cRow + x + 1] = UInt8(max(0, min(255, 128 + ((128 * r - 107 * g - 21 * b) >> 8))))
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    func testGreyAloneMissesIt() throws {
        let grey = try XCTUnwrap(LumaFrame(pixelBuffer: try bgraBuffer(), time: 0))
        XCTAssertNil(grey.ballPixels)
        XCTAssertNil(BallFinder.find(in: grey, address: pose, bodyHeight: 0.5, towardBall: 1))
    }

    func testColourFindsTheYellowBall() throws {
        for buffer in [try bgraBuffer(), try yuvBuffer()] {
            let frame = try XCTUnwrap(LumaFrame(pixelBuffer: buffer, time: 0, ballChannel: true))
            let found = try XCTUnwrap(BallFinder.find(in: frame, address: pose, bodyHeight: 0.5, towardBall: 1))
            XCTAssertEqual(found.point.x * CGFloat(width), ball.x, accuracy: 2)
            XCTAssertEqual(found.point.y * CGFloat(height), ball.y, accuracy: 2)
        }
    }

    func testGrassIsNotLifted() {
        // Sunlit and shaded grass, dry grass and a white ball keep their brightness.
        XCTAssertEqual(LumaFrame.ballness(luma: 142, cb: 81), 156)
        XCTAssertEqual(LumaFrame.ballness(luma: 100, cb: 100), 100)
        XCTAssertEqual(LumaFrame.ballness(luma: 230, cb: 128), 230)
        XCTAssertEqual(LumaFrame.ballness(luma: 160, cb: 38), 255)
    }

    func testRingKeepsColourOnlyOnTheNewestFrame() {
        var ring = FrameRing()
        for i in 0..<5 {
            ring.append(LumaFrame(time: Double(i) * 0.1, width: 1, height: 1, pixels: [0], ballPixels: [0]))
        }
        XCTAssertEqual(ring.frames.filter { $0.ballPixels != nil }.count, 1)
        XCTAssertNotNil(ring.frames.last?.ballPixels)
    }
}
