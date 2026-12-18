import CoreGraphics
import Foundation
@testable import GolfSwingCoach

/// Generates fake pose tracks of a right-handed golfer for tests: settling,
/// a still address, backswing, downswing, impact, follow-through and finish.
///
/// Points are designed in "square" space (x already multiplied by the 9:16
/// aspect, units of image height) and converted to normalized coordinates.
struct SyntheticSwing {
    enum View { case downTheLine, faceOn }
    enum Scenario { case fullSwing, waggle, halfSwing, walkPast, walkAway }

    struct Faults: OptionSet {
        let rawValue: Int
        static let standUp = Faults(rawValue: 1 << 0)        // DTL: spine rises through impact
        static let standUpAfter = Faults(rawValue: 1 << 1)   // DTL: spine rises right after impact
        static let hipsTowardBall = Faults(rawValue: 1 << 2) // DTL: early extension
        static let handsHigh = Faults(rawValue: 1 << 3)      // DTL: hands above the head at the top
        static let handsOut = Faults(rawValue: 1 << 4)       // DTL: hands out past the trail ankle at the top
        static let headDip = Faults(rawValue: 1 << 5)
        static let hipSway = Faults(rawValue: 1 << 6)        // face-on
        static let hangingBack = Faults(rawValue: 1 << 7)    // face-on
        static let lunge = Faults(rawValue: 1 << 8)          // face-on
        static let bentLeadArm = Faults(rawValue: 1 << 9)    // face-on
        static let flyingElbow = Faults(rawValue: 1 << 10)   // DTL: trail elbow above the lead elbow at the top
        static let narrowTriangle = Faults(rawValue: 1 << 11) // DTL: elbows fold together at the top
        static let earlyHeadUp = Faults(rawValue: 1 << 12)   // head comes up right after impact, before P8
    }

    static let aspect: CGFloat = 9.0 / 16.0

    var view: View = .downTheLine
    var scenario: Scenario = .fullSwing
    var faults: Faults = []
    var fps: Double = 60
    var jitter: CGFloat = 0.0015
    var addressStart = 0.3
    var addressSeconds = 1.2
    var backswing = 0.84
    var downswing = 0.28
    var dropJoints: Set<Joint> = []

    var takeaway: Double { addressStart + addressSeconds }
    var top: Double { takeaway + backswing }
    var impact: Double { top + downswing }
    var end: Double { scenario == .fullSwing ? impact + 2.0 : takeaway + 2.5 }

    func poses() -> [BodyPose] {
        var result: [BodyPose] = []
        var i = 0
        while Double(i) / fps <= end {
            result.append(pose(at: Double(i) / fps, frame: i))
            i += 1
        }
        return result
    }

    /// Runs the poses through a detector and returns every event.
    func events(_ detector: inout SwingDetector) -> [SwingEvent] {
        poses().flatMap { detector.process($0, time: $0.time) }
    }

    // MARK: Geometry

    private var base: [Joint: CGPoint] {
        switch view {
        case .downTheLine:
            return [
                .nose: CGPoint(x: 0.40, y: 0.33), .leftEye: CGPoint(x: 0.395, y: 0.32),
                .rightEye: CGPoint(x: 0.39, y: 0.322), .leftEar: CGPoint(x: 0.37, y: 0.31),
                .rightEar: CGPoint(x: 0.365, y: 0.315), .neck: CGPoint(x: 0.34, y: 0.38),
                .leftShoulder: CGPoint(x: 0.345, y: 0.385), .rightShoulder: CGPoint(x: 0.335, y: 0.39),
                .root: CGPoint(x: 0.215, y: 0.56), .leftHip: CGPoint(x: 0.22, y: 0.555),
                .rightHip: CGPoint(x: 0.21, y: 0.565), .leftKnee: CGPoint(x: 0.28, y: 0.71),
                .rightKnee: CGPoint(x: 0.27, y: 0.72), .leftAnkle: CGPoint(x: 0.26, y: 0.86),
                .rightAnkle: CGPoint(x: 0.245, y: 0.87),
            ]
        case .faceOn:
            return [
                .nose: CGPoint(x: 0.28, y: 0.30), .leftEye: CGPoint(x: 0.29, y: 0.29),
                .rightEye: CGPoint(x: 0.27, y: 0.29), .leftEar: CGPoint(x: 0.30, y: 0.30),
                .rightEar: CGPoint(x: 0.26, y: 0.30), .neck: CGPoint(x: 0.28, y: 0.36),
                .leftShoulder: CGPoint(x: 0.355, y: 0.37), .rightShoulder: CGPoint(x: 0.205, y: 0.38),
                .root: CGPoint(x: 0.28, y: 0.55), .leftHip: CGPoint(x: 0.32, y: 0.55),
                .rightHip: CGPoint(x: 0.24, y: 0.55), .leftKnee: CGPoint(x: 0.33, y: 0.70),
                .rightKnee: CGPoint(x: 0.23, y: 0.70), .leftAnkle: CGPoint(x: 0.35, y: 0.86),
                .rightAnkle: CGPoint(x: 0.21, y: 0.86),
            ]
        }
    }

    private var addressHands: CGPoint {
        view == .downTheLine ? CGPoint(x: 0.3925, y: 0.6125) : CGPoint(x: 0.29, y: 0.60)
    }

    private var backKeys: [(Double, CGPoint)] {
        switch view {
        case .downTheLine:
            var topPoint = CGPoint(x: 0.25, y: 0.345)
            if faults.contains(.handsHigh) { topPoint.y = 0.10 }   // well over the head
            if faults.contains(.handsOut) { topPoint.x = 0.33 }
            return [(0, addressHands), (0.3, CGPoint(x: 0.33, y: 0.55)), (0.6, CGPoint(x: 0.26, y: 0.44)), (1, topPoint)]
        case .faceOn:
            return [(0, addressHands), (0.3, CGPoint(x: 0.17, y: 0.56)), (0.6, CGPoint(x: 0.12, y: 0.42)),
                    (1, CGPoint(x: 0.15, y: 0.29))]
        }
    }

    private var downKeys: [(Double, CGPoint)] {
        let topPoint = backKeys.last!.1
        switch view {
        case .downTheLine:
            return [(0, topPoint), (0.4, CGPoint(x: 0.27, y: 0.45)), (0.75, CGPoint(x: 0.33, y: 0.57)),
                    (1, CGPoint(x: 0.39, y: 0.61))]
        case .faceOn:
            return [(0, topPoint), (0.4, CGPoint(x: 0.13, y: 0.42)), (0.75, CGPoint(x: 0.19, y: 0.57)),
                    (1, CGPoint(x: 0.30, y: 0.605))]
        }
    }

    private var followKeys: [(Double, CGPoint)] {
        let impactPoint = downKeys.last!.1
        switch view {
        case .downTheLine:
            return [(0, impactPoint), (1.0 / 6, CGPoint(x: 0.47, y: 0.52)), (2.0 / 6, CGPoint(x: 0.50, y: 0.40)),
                    (3.5 / 6, CGPoint(x: 0.45, y: 0.28)), (1, CGPoint(x: 0.40, y: 0.25))]
        case .faceOn:
            return [(0, impactPoint), (1.0 / 6, CGPoint(x: 0.40, y: 0.55)), (2.0 / 6, CGPoint(x: 0.45, y: 0.40)),
                    (3.5 / 6, CGPoint(x: 0.42, y: 0.28)), (1, CGPoint(x: 0.36, y: 0.24))]
        }
    }

    private func path(_ keys: [(Double, CGPoint)], _ e: Double) -> CGPoint {
        let e = min(1, max(0, e))
        for k in 1..<keys.count where e <= keys[k].0 {
            let (e0, p0) = keys[k - 1], (e1, p1) = keys[k]
            let f = CGFloat((e - e0) / (e1 - e0))
            return CGPoint(x: p0.x + (p1.x - p0.x) * f, y: p0.y + (p1.y - p0.y) * f)
        }
        return keys.last!.1
    }

    private func ramp(_ t: Double, _ from: Double, _ to: Double) -> CGFloat {
        CGFloat(min(1, max(0, (t - from) / (to - from))))
    }

    private func smoothstep(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        return u * u * (3 - 2 * u)
    }

    private func hands(at t: Double) -> CGPoint {
        let address = addressHands
        if t < addressStart {
            return CGPoint(x: address.x + 0.05 * CGFloat(sin(2 * .pi * 3 * t)),
                           y: address.y + 0.02 * CGFloat(cos(2 * .pi * 3 * t)))
        }
        if t < takeaway { return address }
        switch scenario {
        case .walkPast, .walkAway:
            return address
        case .waggle:
            let u = (t - takeaway) / 0.4
            guard u < 1 else { return address }
            let bump = CGFloat(sin(.pi * u))
            return CGPoint(x: address.x - 0.04 * bump, y: address.y - 0.015 * bump)
        case .halfSwing:
            let u = (t - takeaway) / 0.5
            if u < 1 { return path(backKeys, 0.3 * smoothstep(u)) }
            if u < 2 { return path(backKeys, 0.3 * (1 - smoothstep(u - 1))) }
            return address
        case .fullSwing:
            if t < top { return path(backKeys, smoothstep((t - takeaway) / backswing)) }
            if t < impact {
                let u = (t - top) / downswing
                return path(downKeys, u * u)
            }
            let u = min(1, (t - impact) / 0.6)
            return path(followKeys, 1 - (1 - u) * (1 - u))
        }
    }

    // MARK: Pose

    func pose(at t: Double, frame: Int) -> BodyPose {
        var p = base
        let h = hands(at: t)
        let upper: [Joint] = [.nose, .leftEye, .rightEye, .leftEar, .rightEar, .neck, .leftShoulder, .rightShoulder]
        let headJoints: [Joint] = [.nose, .leftEye, .rightEye, .leftEar, .rightEar]
        let pelvisJoints: [Joint] = [.root, .leftHip, .rightHip]

        // Whole-body moves.
        var bodyShift: CGFloat = 0
        if scenario == .walkPast {
            // Pacing back and forth at walking speed (about half a body height per second).
            let phase = (t / 2.4).truncatingRemainder(dividingBy: 1)
            bodyShift = CGFloat(phase < 0.5 ? -0.15 + 0.6 * phase : 0.45 - 0.6 * phase)
        }
        if scenario == .walkAway { bodyShift = 0.15 * ramp(t, takeaway, takeaway + 1.0) }
        if t < addressStart, scenario != .walkPast { bodyShift += 0.01 * CGFloat(sin(2 * .pi * 2 * t)) }

        if scenario == .fullSwing {
            // Pelvis movement.
            var pelvisDX: CGFloat = 0
            switch view {
            case .downTheLine:
                if faults.contains(.hipsTowardBall) { pelvisDX = 0.028 * ramp(t, top, impact) }
            case .faceOn:
                var back: CGFloat = 0.01, atImpact: CGFloat = 0.025
                if faults.contains(.hipSway) { back = 0.04 }
                if faults.contains(.hangingBack) { atImpact = -0.005 }
                pelvisDX = -back * ramp(t, takeaway, top) + (back + atImpact) * ramp(t, top, impact)
            }
            for j in pelvisJoints { p[j]!.x += pelvisDX }

            // Standing up: rotate the upper body toward vertical about the root.
            var degrees: CGFloat = 0
            if faults.contains(.standUp) { degrees = 12 * ramp(t, top, impact) + 10 * ramp(t, impact, impact + 0.12) }
            if faults.contains(.standUpAfter) { degrees = 22 * ramp(t, impact, impact + 0.12) }
            if degrees > 0 {
                let root = p[.root]!
                let a = degrees * .pi / 180
                for j in upper {
                    let v = CGPoint(x: p[j]!.x - root.x, y: p[j]!.y - root.y)
                    p[j] = CGPoint(x: root.x + v.x * cos(a) + v.y * sin(a), y: root.y - v.x * sin(a) + v.y * cos(a))
                }
            }

            if faults.contains(.headDip) {
                for j in headJoints { p[j]!.y += 0.025 * ramp(t, takeaway, top) }
            }
            if faults.contains(.earlyHeadUp) {
                for j in headJoints { p[j]!.y -= 0.04 * ramp(t, impact, impact + 0.04) }
            }
            if faults.contains(.lunge) {
                for j in headJoints { p[j]!.x += 0.035 * ramp(t, top, impact) }
            }
        }

        // Arms: wrists around the hands, elbows between shoulder and hands.
        p[.leftWrist] = CGPoint(x: h.x + 0.004, y: h.y - 0.003)
        p[.rightWrist] = CGPoint(x: h.x - 0.004, y: h.y + 0.003)
        for (shoulder, elbow, wrist) in [(Joint.leftShoulder, Joint.leftElbow, Joint.leftWrist),
                                         (.rightShoulder, .rightElbow, .rightWrist)] {
            let s = p[shoulder]!, w = p[wrist]!
            var e = CGPoint(x: (s.x + w.x) / 2, y: (s.y + w.y) / 2)
            if elbow == .leftElbow, view == .faceOn, faults.contains(.bentLeadArm), scenario == .fullSwing {
                let dx = w.x - s.x, dy = w.y - s.y
                let len = max(hypot(dx, dy), 0.001)
                let k = 0.05 * ramp(t, takeaway, top)
                e = CGPoint(x: e.x - dy / len * k, y: e.y + dx / len * k)
            } else if elbow == .rightElbow {
                e.x += 0.01
            }
            // Down the line the arms make a triangle at the top (like the
            // reference swing): elbows about 0.29 H apart, trail elbow lower, pointing
            // down and back like the pros (about 45° on camera).
            if view == .downTheLine, scenario == .fullSwing {
                let w = ramp(t, takeaway, top) - ramp(t, top, impact)
                let spread: CGFloat = faults.contains(.narrowTriangle) ? 0.02 : 0.07
                // Trail forearm close to vertical at the top (elbow under the hands).
                e.x += 0.016 * w
                if elbow == .leftElbow {
                    e.x += spread * w
                } else {
                    e.x -= spread * w
                    e.y += (faults.contains(.flyingElbow) ? -0.05 : 0.04) * w
                }
            }
            p[elbow] = e
        }

        var joints: [Joint: CGPoint] = [:]
        var confidence: [Joint: Float] = [:]
        for (k, (joint, point)) in p.sorted(by: { $0.key.rawValue < $1.key.rawValue }).enumerated()
        where !dropJoints.contains(joint) {
            let nx = point.x + bodyShift + jitter * noise(frame, k * 2)
            let ny = point.y + jitter * noise(frame, k * 2 + 1)
            joints[joint] = CGPoint(x: nx / Self.aspect, y: ny)
            confidence[joint] = 0.9
        }
        return BodyPose(time: t, joints: joints, confidence: confidence)
    }

    /// Deterministic noise in -1...1.
    private func noise(_ frame: Int, _ k: Int) -> CGFloat {
        let x = sin(Double(frame * 7919 + k * 104_729) * 12.9898) * 43_758.5453
        return CGFloat((x - floor(x)) * 2 - 1)
    }
}

extension SwingEvent {
    var finished: (SwingCapture, SwingPositions)? {
        if case let .swingFinished(c, p) = self { return (c, p) }
        return nil
    }

    var name: String {
        switch self {
        case .framing(let issue): return "framing(\(issue.rawValue))"
        case .settling: return "settling"
        case .unsettled: return "unsettled"
        case .addressReady: return "addressReady"
        case .swingStarted: return "swingStarted"
        case .swingCancelled: return "swingCancelled"
        case .swingFinished: return "swingFinished"
        case .abandoned: return "abandoned"
        }
    }
}

extension SyntheticSwing {
    /// Detects the swing and analyses it, or nil if no swing was found.
    func analysis(handedness: Handedness = .right, angle: CameraAngleSetting = .auto) -> SwingAnalysis? {
        var detector = SwingDetector(aspect: Self.aspect)
        guard let (capture, positions) = events(&detector).compactMap(\.finished).first else { return nil }
        return SwingAnalyzer.analyze(capture, positions: positions, handedness: handedness, angleSetting: angle)
    }
}
