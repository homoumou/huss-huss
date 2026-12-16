import XCTest
import simd
@testable import GolfSwingCoach

/// A watch on the lead wrist, swung round a circle of radius `r`, as the
/// watch's own sensors would report it (its axes turn with the arm, and the
/// forearm rolls as well).
private struct SyntheticWatchSwing {
    var r = 0.65
    /// Peak arm rotation in the downswing, rad/s (hand speed = r × this).
    var peakRate = 14.0
    var backswingRate = 4.0
    var roll = true
    var noise = 0.0
    var rate = 200.0
    var t0 = 1_700_000_000.0

    let addressEnd = 1.0, top = 1.9, impact = 2.18, end = 3.2

    /// Arm rotation rate (rad/s) at time t.
    func armRate(_ t: Double) -> Double {
        if t < addressEnd { return 0 }
        if t < top { return -backswingRate * sin(.pi * (t - addressEnd) / (top - addressEnd)) }
        // Smooth rise to the peak at impact, then a smooth slow-down.
        if t < impact { return peakRate * pow(sin(.pi / 2 * (t - top) / (impact - top)), 2) }
        return peakRate * exp(-pow((t - impact) / 0.15, 2))
    }

    /// Forearm roll angle and rate.
    func roll(_ t: Double) -> (Double, Double) {
        guard roll else { return (0, 0) }
        let a = 1.2, w = 2 * .pi / 1.4
        return (a * sin(w * (t - addressEnd)), a * w * cos(w * (t - addressEnd)))
    }

    var trueHandSpeed: Double { r * peakRate }

    func samples() -> [MotionSample] {
        var result: [MotionSample] = []
        var theta = 0.0
        let step = 1.0 / rate, fine = 40
        var t = 0.0
        var seed: UInt64 = 7
        func rand() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        while t <= end {
            let w = armRate(t)
            let dw = (armRate(t + 1e-5) - armRate(t - 1e-5)) / 2e-5
            // World acceleration of a point on the circle.
            let aw = SIMD3(r * (dw * -sin(theta) - w * w * cos(theta)), r * (dw * cos(theta) - w * w * sin(theta)), 0)
            // Watch axes: turned by theta about z, then rolled by phi about the arm.
            let (phi, dphi) = roll(t)
            let rz = simd_double3x3(rows: [SIMD3(cos(theta), -sin(theta), 0), SIMD3(sin(theta), cos(theta), 0), SIMD3(0, 0, 1)])
            let rx = simd_double3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, cos(phi), -sin(phi)), SIMD3(0, sin(phi), cos(phi))])
            let rot = rz * rx
            var accel = rot.transpose * aw
            var rotation = SIMD3(dphi, w * sin(phi), w * cos(phi))
            if noise > 0 {
                accel += SIMD3(rand(), rand(), rand()) * noise
                rotation += SIMD3(rand(), rand(), rand()) * noise * 0.15
            }
            result.append(MotionSample(t: t0 + t, accel: accel, rotation: rotation))
            for _ in 0..<fine { theta += armRate(t) * step / Double(fine); t += step / Double(fine) }
        }
        return result
    }
}

final class HandSpeedTests: XCTestCase {
    func testSpeedOnACircleFromRest() {
        let swing = SyntheticWatchSwing(roll: true)
        let samples = swing.samples()
        let top = samples.firstIndex { $0.t - swing.t0 >= swing.top }!
        let impact = samples.firstIndex { $0.t - swing.t0 >= swing.impact }!
        let speeds = HandSpeed.speeds(samples, from: top, to: impact)
        XCTAssertEqual(speeds.last!, swing.trueHandSpeed, accuracy: swing.trueHandSpeed * 0.02)
    }

    func testDetectorMeasuresOneSwing() throws {
        let swing = SyntheticWatchSwing()
        var detector = SwingSpeedDetector()
        var found: [WatchSwing] = []
        let samples = swing.samples()
        // The watch delivers about one batch a second.
        for start in stride(from: 0, to: samples.count, by: 200) {
            found += detector.add(Array(samples[start..<min(samples.count, start + 200)]))
        }
        XCTAssertEqual(found.count, 1)
        let s = try XCTUnwrap(found.first)
        XCTAssertEqual(s.handSpeed, swing.trueHandSpeed, accuracy: swing.trueHandSpeed * 0.05)
        XCTAssertEqual(s.downswingSeconds, swing.impact - swing.top, accuracy: 0.05)
        XCTAssertEqual(s.date.timeIntervalSince1970, swing.t0 + swing.impact, accuracy: 0.05)
    }

    func testBatchEndingMidDownswingWaitsForThePeak() throws {
        let swing = SyntheticWatchSwing()
        let samples = swing.samples()
        let cut = samples.firstIndex { $0.t - swing.t0 >= swing.top + 0.15 }!
        var detector = SwingSpeedDetector()
        XCTAssertEqual(detector.add(Array(samples[..<cut])), [])
        let found = detector.add(Array(samples[cut...]))
        XCTAssertEqual(try XCTUnwrap(found.first).handSpeed, swing.trueHandSpeed, accuracy: swing.trueHandSpeed * 0.05)
    }

    func testSensorNoise() throws {
        let swing = SyntheticWatchSwing(noise: 0.4)
        var detector = SwingSpeedDetector()
        let s = try XCTUnwrap(detector.add(swing.samples()).first)
        XCTAssertEqual(s.handSpeed, swing.trueHandSpeed, accuracy: swing.trueHandSpeed * 0.08)
    }

    func testSlowerSwingReadsSlower() throws {
        var detector = SwingSpeedDetector()
        let slow = try XCTUnwrap(detector.add(SyntheticWatchSwing(peakRate: 9).samples()).first)
        XCTAssertEqual(slow.handSpeed, 0.65 * 9, accuracy: 0.65 * 9 * 0.05)
    }

    func testWaggleIsNotASwing() {
        var detector = SwingSpeedDetector()
        XCTAssertEqual(detector.add(SyntheticWatchSwing(peakRate: 3, backswingRate: 1.5).samples()), [])
    }

    func testMessageRoundTrip() throws {
        let swing = WatchSwing(date: Date(timeIntervalSince1970: 1_700_000_123.25), handSpeed: 8.4, downswingSeconds: 0.29)
        XCTAssertEqual(WatchSwing(message: swing.message), swing)
        XCTAssertNil(WatchSwing(message: ["other": 1]))
    }
}
