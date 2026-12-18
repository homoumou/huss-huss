import CoreGraphics
import Foundation

/// Maps swing progress to video time for one swing, so two swings of
/// different speeds (or a slow-motion clip) can be played in step.
///
/// Progress `u` is 0 at P1, 1 at P2 … 9 at P10, linear in time between the
/// positions the swing has. Past the first and last position it carries on at
/// the speed of the nearest stretch, so a little lead-in and finish show too.
struct SwingTimeline: Equatable {
    struct Knot: Equatable {
        var u: Double
        var t: TimeInterval
    }

    let knots: [Knot]

    init?(_ analysis: SwingAnalysis) {
        var knots: [Knot] = []
        for mark in analysis.positions.sorted(by: { $0.position < $1.position }) {
            let knot = Knot(u: Double(mark.position.rawValue - 1), t: mark.time)
            if let last = knots.last, knot.t <= last.t { continue }
            knots.append(knot)
        }
        guard knots.count >= 2 else { return nil }
        self.knots = knots
    }

    static let lead = 0.6

    /// The progress shown: a little before the first position and after the last.
    var range: ClosedRange<Double> { (knots.first!.u - Self.lead)...(knots.last!.u + Self.lead) }

    func time(at u: Double) -> TimeInterval {
        let i = segment { knots[$0].u <= u }
        let a = knots[i], b = knots[i + 1]
        return a.t + (u - a.u) * (b.t - a.t) / (b.u - a.u)
    }

    func progress(at t: TimeInterval) -> Double {
        let i = segment { knots[$0].t <= t }
        let a = knots[i], b = knots[i + 1]
        return a.u + (t - a.t) * (b.u - a.u) / (b.t - a.t)
    }

    /// The frame of a video with this frame length shown at progress `u`.
    func frame(at u: Double, frameLength: Double) -> Int {
        Int((time(at: u) / frameLength).rounded())
    }

    /// The progress of the next (`direction` > 0) or previous frame after `u`
    /// in either of two swings: stepping by it shows every frame of both
    /// videos, whichever is slower. Nil past the ends of `range`.
    static func nextFrame(from u: Double, direction: Int,
                          _ sides: [(timeline: SwingTimeline, frameLength: Double)],
                          in range: ClosedRange<Double>) -> Double? {
        let dir = direction > 0 ? 1.0 : -1.0
        let candidates = sides.compactMap { side -> Double? in
            guard side.frameLength > 0 else { return nil }
            let f = side.frameLength
            let here = (side.timeline.time(at: u) / f).rounded()
            // The next frame that really moves this side forward from u.
            for k in 1...3 {
                let next = side.timeline.progress(at: (here + dir * Double(k)) * f)
                if (next - u) * dir > 1e-6 { return next }
            }
            return nil
        }
        guard let step = candidates.min(by: { abs($0 - u) < abs($1 - u) }) else { return nil }
        if step > range.upperBound + 1e-9 || step < range.lowerBound - 1e-9 {
            let edge = dir > 0 ? range.upperBound : range.lowerBound
            return abs(edge - u) > 1e-6 ? edge : nil
        }
        return step
    }

    /// The stretch to use: the last one starting at or before the value, kept inside.
    private func segment(_ startsBefore: (Int) -> Bool) -> Int {
        var i = 0
        while i + 2 < knots.count, startsBefore(i + 1) { i += 1 }
        return i
    }
}

/// Moves a pro's pose onto your video: same size, feet on your feet at
/// address, facing the same way, so the two skeletons can be laid over each other.
struct PoseAligner {
    private let fromAspect: CGFloat
    private let toAspect: CGFloat
    private let fromAnchor: CGPoint
    private let toAnchor: CGPoint
    private let scale: CGFloat
    private let flip: CGFloat

    /// Needs both address poses with the neck and ankles.
    init?(from pro: SwingAnalysis, to mine: SwingAnalysis) {
        let a = CGFloat(pro.aspect), b = CGFloat(mine.aspect)
        guard let proAddress = pro.address, let myAddress = mine.address,
              let proFeet = SwingSignals.ankles(proAddress, aspect: a),
              let myFeet = SwingSignals.ankles(myAddress, aspect: b),
              let proHeight = SwingSignals.bodyHeight(proAddress, aspect: a),
              let myHeight = SwingSignals.bodyHeight(myAddress, aspect: b), proHeight > 0 else { return nil }
        fromAspect = a
        toAspect = b
        fromAnchor = proFeet
        toAnchor = myFeet
        scale = CGFloat(myHeight / proHeight)
        flip = CGFloat(SwingComparer.facing(pro) * SwingComparer.facing(mine))
    }

    func map(_ p: CGPoint) -> CGPoint {
        let q = PoseGeometry.scaled(p, aspect: fromAspect)
        let x = toAnchor.x + (q.x - fromAnchor.x) * scale * flip
        let y = toAnchor.y + (q.y - fromAnchor.y) * scale
        return CGPoint(x: x / toAspect, y: y)
    }

    func map(_ pose: BodyPose) -> BodyPose {
        var copy = pose
        copy.joints = pose.joints.mapValues(map)
        // Mirrored, the golfer's left side is drawn where the right was: the
        // labels stay with the body, so nothing else changes.
        return copy
    }
}

/// One measurement at a position, yours and the pro's.
struct CompareMetric: Identifiable, Equatable {
    enum Kind: CaseIterable {
        case spine, leadArm, leadElbow, trailForearm, handsHeight, handsDepth, hipShift, headHeight

        var unit: ValueUnit {
            switch self {
            case .spine, .leadArm, .leadElbow, .trailForearm: return .degrees
            default: return .bodyHeight
            }
        }

        /// A difference worth pointing out.
        var notable: Double { unit == .degrees ? 8 : 0.05 }
    }

    var kind: Kind
    var mine: Double
    var pro: Double

    var id: Kind { kind }
    /// Yours minus the pro's (angles wrapped to -180…180).
    var difference: Double {
        let d = mine - pro
        guard kind.unit == .degrees else { return d }
        return (d + 540).truncatingRemainder(dividingBy: 360) - 180
    }
    var isNotable: Bool { abs(difference) >= kind.notable }
}

/// Body measurements of two swings at the same position. Each is taken in
/// the golfer's own frame (facing +x, sizes in their own body heights, moves
/// measured from their own address), so camera distance and side don't matter.
enum SwingComparer {
    /// Image x direction the golfer faces: toward the ball down the line,
    /// toward the target face-on.
    static func facing(_ a: SwingAnalysis) -> Double {
        a.angle == .faceOn ? a.towardTarget : a.towardBall
    }

    struct Frame {
        var pose: BodyPose
        var analysis: SwingAnalysis
    }

    static func metrics(mine: Frame, pro: Frame) -> [CompareMetric] {
        CompareMetric.Kind.allCases.compactMap { kind in
            guard let m = value(kind, mine), let p = value(kind, pro) else { return nil }
            return CompareMetric(kind: kind, mine: m, pro: p)
        }
    }

    /// The biggest notable differences, largest first (scaled by each kind's limit).
    static func standouts(_ metrics: [CompareMetric], count: Int = 2) -> [CompareMetric] {
        Array(metrics.filter(\.isNotable)
            .sorted { abs($0.difference) / $0.kind.notable > abs($1.difference) / $1.kind.notable }
            .prefix(count))
    }

    static func value(_ kind: CompareMetric.Kind, _ f: Frame) -> Double? {
        let a = f.analysis, pose = f.pose, aspect = CGFloat(a.aspect)
        let d = CGFloat(facing(a)), h = a.handedness, H = a.bodyHeight
        func pt(_ j: Joint) -> CGPoint? { SwingSignals.point(pose, j, aspect: aspect) }
        /// Degrees from vertical, positive leaning the way the golfer faces.
        func lean(_ from: CGPoint, _ to: CGPoint) -> Double {
            atan2(Double((to.x - from.x) * d), Double(from.y - to.y)) * 180 / .pi
        }
        guard H > 0 else { return nil }
        let address = a.address
        switch kind {
        case .spine:
            guard let root = pt(.root) ?? SwingSignals.pelvis(pose, aspect: aspect), let neck = pt(.neck) else { return nil }
            return lean(root, neck)
        case .leadArm:
            guard let s = pt(h.leadShoulder), let w = pt(h.leadWrist) else { return nil }
            return atan2(Double(s.y - w.y), Double((w.x - s.x) * d)) * 180 / .pi
        case .leadElbow:
            // Face-on only: from behind, the lead arm crosses the chest and
            // its bend in the picture is not its real bend.
            guard a.angle == .faceOn, let s = pose.point(h.leadShoulder), let e = pose.point(h.leadElbow), let w = pose.point(h.leadWrist)
            else { return nil }
            return PoseGeometry.jointAngle(s, vertex: e, w, aspect: aspect)
        case .trailForearm:
            // Only with the hand above the elbow (the backswing and the top):
            // hanging down, its lean from vertical means nothing.
            guard let e = pt(h.trailElbow), let w = pt(h.trailWrist), w.y < e.y else { return nil }
            return lean(e, w)
        case .handsHeight, .handsDepth:
            guard let address, let start = SwingSignals.hands(address, aspect: aspect),
                  let now = SwingSignals.hands(pose, aspect: aspect) else { return nil }
            return kind == .handsHeight ? Double(start.y - now.y) / H : Double((now.x - start.x) * d) / H
        case .hipShift:
            guard let address, let start = SwingSignals.pelvis(address, aspect: aspect),
                  let now = SwingSignals.pelvis(pose, aspect: aspect) else { return nil }
            return Double((now.x - start.x) * d) / H
        case .headHeight:
            func head(_ p: BodyPose) -> CGPoint? {
                SwingSignals.point(p, .nose, aspect: aspect) ?? SwingSignals.point(p, .neck, aspect: aspect)
            }
            guard let address, let start = head(address), let now = head(pose) else { return nil }
            return Double(start.y - now.y) / H
        }
    }
}
