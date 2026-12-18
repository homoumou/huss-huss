import CoreGraphics
import Foundation

enum Severity: Int, Codable, Comparable {
    case ok = 0, minor, major

    static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

/// Which way a fault went, for checks that can fail in two directions.
enum FindingVariant: String, Codable {
    case dipped, rose            // head height
    case swayedBack, lunged      // face-on head movement
    case outFromAnkle, behindAnkle  // hands at the top vs. the trail-ankle vertical
    case aboveLine, belowLine    // hands at P6 vs. the address shaft-plane line
    case shortOfL, pastL         // L-to-L drill: the hand stopped short of the L, or swung past it
    case behindHands, overHands, outsideHands  // club head at P2, down the line
    case armSteep, armFlat       // lead arm at the top vs. the address shaft line
    case leanOut, leanBack       // trail forearm at the top: hands toward the ball, or behind the elbow
    case aboveShoulders, belowShoulders  // lead arm at the top vs. the shoulder line
}

enum ValueUnit {
    case degrees, bodyHeight, ratio
}

/// Every posture check. Order matters: earlier checks are spoken first when
/// two faults are equally serious.
enum CheckID: String, Codable, CaseIterable, Identifiable {
    // L-to-L drill (only in that training mode).
    case drillTurnBack
    case drillLBack
    case drillTurnThrough
    case drillLThrough
    case drillSteadyBase
    // Both.
    case clubheadP2
    // Full swing. The trail forearm at the top comes first: it is the main focus.
    case trailForearm
    case postureAtImpact
    case handsAboveHead
    case postureAfterImpact
    case hipLine
    case topOverAnkle
    case leadArmShoulders
    case trailElbowDown
    case gripKnee
    case leadArmPlane
    case clubAboveHead
    case flyingElbow
    case armTriangle
    case shaftBackswing
    case shaftDownswing
    case handsOnPlane
    case shaftFollowThrough
    case hipSway
    case hangingBack
    case headSway
    case headHeight
    case leadArmBent
    case trailElbow
    case pattern
    case tempo

    var id: String { rawValue }

    var priority: Int { CheckID.allCases.firstIndex(of: self) ?? 0 }

    var angles: Set<CameraAngle> {
        switch self {
        case .postureAtImpact, .postureAfterImpact, .hipLine, .handsAboveHead, .trailElbow, .topOverAnkle,
             .leadArmPlane, .clubAboveHead, .trailForearm, .flyingElbow, .leadArmShoulders, .trailElbowDown, .gripKnee, .armTriangle, .shaftBackswing, .shaftDownswing, .handsOnPlane, .shaftFollowThrough,
             .clubheadP2:
            return [.downTheLine]
        case .hipSway, .headSway, .hangingBack, .leadArmBent:
            return [.faceOn]
        case .headHeight, .tempo, .pattern, .drillTurnBack, .drillLBack, .drillTurnThrough, .drillLThrough,
             .drillSteadyBase:
            return [.downTheLine, .faceOn]
        }
    }

    var unit: ValueUnit {
        switch self {
        case .postureAtImpact, .postureAfterImpact, .leadArmBent, .drillTurnBack, .drillTurnThrough, .leadArmPlane,
             .trailForearm, .leadArmShoulders, .trailElbowDown:
            return .degrees
        case .tempo: return .ratio
        default: return .bodyHeight
        }
    }

    /// Needs the club shaft, found in the picture (not by the body model).
    var needsShaft: Bool { [.shaftBackswing, .shaftDownswing, .shaftFollowThrough].contains(self) }

    /// Needs the ball: tapped on the screen, or the club head at address.
    var needsBall: Bool { needsShaft || self == .handsOnPlane }

    /// The trail elbow is often hidden behind the body from down the line, so it is opt-in.
    var enabledByDefault: Bool { self != .trailElbow }

    /// Not worth saying when this other fault is already being said.
    var suppressedBy: CheckID? {
        switch self {
        case .postureAfterImpact: return .postureAtImpact
        // Same fault, measured two ways: say the elbow's direction.
        case .flyingElbow: return .trailElbowDown
        // Arms only: the turn is the fix, and the hand then reaches the L.
        case .drillLBack: return .drillTurnBack
        case .drillLThrough: return .drillTurnThrough
        default: return nil
        }
    }

    static var defaultEnabled: Set<CheckID> { Set(allCases.filter(\.enabledByDefault)) }

    /// Belongs to the L-to-L drill.
    var isDrill: Bool {
        [.drillTurnBack, .drillLBack, .drillTurnThrough, .drillLThrough, .drillSteadyBase].contains(self)
    }

    /// Run in this training mode (head height and the P2 club head run in both).
    func applies(to mode: TrainingMode) -> Bool {
        if self == .headHeight || self == .clubheadP2 { return true }
        return mode.isDrill == isDrill
    }
}

/// The result of one check on one swing.
struct Finding: Codable, Equatable, Identifiable {
    var check: CheckID
    var severity: Severity
    /// The measurement, in the check's unit (see `CheckID.unit`).
    var value: Double
    var position: PPosition?
    var variant: FindingVariant?

    var id: CheckID { check }
    var isFault: Bool { severity > .ok }
}

/// Everything the app worked out about one swing. Saved next to the video as
/// `<name>.analysis.json` (an array: an imported video can hold several swings).
struct SwingAnalysis: Codable, Equatable, Identifiable {
    var id = UUID()
    var date: Date
    var handedness: Handedness
    var angle: CameraAngle
    var aspect: Double
    var bodyHeight: Double
    var takeawayTime: TimeInterval
    var positions: [SwingPositionMark]
    var findings: [Finding]
    var tempo: Double?
    var backswingSeconds: Double?
    var downswingSeconds: Double?
    /// The ball, tapped by the user (normalized, top-left origin), for the address shaft-plane line.
    var ball: CGPoint?
    /// The club head at address, found in the picture: stands in for the ball when none was tapped.
    var estimatedBall: CGPoint?
    /// The club shaft where it could be found (address, lead arm parallel back and down, follow-through).
    var shafts: [ShaftReading]?
    /// How far the hands' path strayed from the previous swing's, in body heights.
    var patternDeviation: Double?
    /// L-to-L drill, or nil for a full swing.
    var mode: TrainingMode?
    /// At P2 the frame was searched and no shaft lay sideways from the hands:
    /// it pointed along the camera's view, so the club head was over the hands.
    var clubOverHandsAtP2: Bool?
    /// Wall-clock time of impact (P7), live swings only: matches the swing with
    /// the hand speed the Apple Watch measured.
    var impactDate: Date?
    /// Image x direction the golfer faces (+1 or -1), from down the line.
    var towardBall: Double
    /// Image x direction of the target (+1 or -1), face-on.
    var towardTarget: Double

    func mark(_ position: PPosition) -> SwingPositionMark? {
        positions.first { $0.position == position }
    }

    var address: BodyPose? { mark(.p1)?.pose }

    /// The tapped ball, else the club head at address.
    var effectiveBall: CGPoint? { ball ?? estimatedBall }

    func shaft(_ position: PPosition) -> ShaftReading? { shafts?.first { $0.position == position } }

    /// When the arm triangle is drawn in Replay: around the top, from P3 (lead arm
    /// parallel going back) to P5 (lead arm parallel coming down). Down the line only.
    var armTriangleWindow: ClosedRange<TimeInterval>? {
        guard angle == .downTheLine, let top = mark(.p4)?.time else { return nil }
        let from = mark(.p3)?.time ?? top - 0.3
        let to = mark(.p5)?.time ?? top + 0.15
        return min(from, top) - 0.02...max(to, top) + 0.02
    }

    /// Faults only, most serious first, then by check order.
    var faults: [Finding] {
        findings.filter(\.isFault).sorted {
            $0.severity != $1.severity ? $0.severity > $1.severity : $0.check.priority < $1.check.priority
        }
    }

    var startTime: TimeInterval { min(takeawayTime, mark(.p1)?.time ?? takeawayTime) }
    var endTime: TimeInterval { positions.map(\.time).max() ?? takeawayTime }

    /// The same analysis with every time moved by `offset` seconds (to video time).
    func shiftingTimes(by offset: TimeInterval) -> SwingAnalysis {
        var copy = self
        copy.takeawayTime += offset
        copy.positions = positions.map {
            SwingPositionMark(position: $0.position, time: $0.time + offset, pose: $0.pose.shifted(by: offset))
        }
        return copy
    }

    /// Hands at P2–P9 relative to the hands at address, in body heights (square space).
    func handPath() -> [PPosition: CGPoint] {
        let aspect = CGFloat(self.aspect)
        guard let address, let start = SwingSignals.hands(address, aspect: aspect), bodyHeight > 0 else { return [:] }
        var path: [PPosition: CGPoint] = [:]
        for mark in positions where (PPosition.p2...PPosition.p9).contains(mark.position) {
            guard let hands = SwingSignals.hands(mark.pose, aspect: aspect) else { continue }
            path[mark.position] = CGPoint(x: (hands.x - start.x) / CGFloat(bodyHeight),
                                          y: (hands.y - start.y) / CGFloat(bodyHeight))
        }
        return path
    }

    /// Mean distance between this swing's hand path and another's, in body heights.
    /// Needs at least four shared positions and the same camera angle.
    func pathDeviation(from other: SwingAnalysis) -> Double? {
        guard other.angle == angle else { return nil }
        let mine = handPath(), theirs = other.handPath()
        let shared = mine.keys.filter { theirs[$0] != nil }
        guard shared.count >= 4 else { return nil }
        let total = shared.map { p -> Double in
            let a = mine[p]!, b = theirs[p]!
            // Mirror if one was filmed from the other side.
            let flip: CGFloat = towardBall == other.towardBall ? 1 : -1
            return Double(hypot(a.x - b.x * flip, a.y - b.y))
        }.reduce(0, +)
        return total / Double(shared.count)
    }
}
