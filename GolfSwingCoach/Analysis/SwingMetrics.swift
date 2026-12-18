import CoreGraphics
import Foundation

/// Measurements that can be read from any frame of a swing, compared with
/// address: drawn as curves under the replay and used by some checks.
enum SwingMetric: String, CaseIterable, Identifiable {
    /// Down the line: room between the hands and the trail knee, as a change
    /// from address (−0.46 = 46 % less room). The trail knee kicking toward
    /// the ball, or the hips pushing in, crowds the hands.
    case gripKnee
    /// Spine tilt (root to neck) in degrees: toward the ball down the line,
    /// away from the target face-on.
    case torsoLean
    /// Head height vs. address, in body heights; + is up.
    case headHeight

    var id: String { rawValue }

    func applies(to angle: CameraAngle) -> Bool {
        self == .gripKnee ? angle == .downTheLine : angle != .unknown
    }

    /// The value at `pose`, or nil when the joints it needs are missing.
    func value(_ pose: BodyPose, _ a: SwingAnalysis) -> Double? {
        guard applies(to: a.angle), let address = a.address else { return nil }
        let aspect = CGFloat(a.aspect), h = max(a.bodyHeight, 0.01)
        switch self {
        case .gripKnee:
            guard let start = SwingMetric.gripKneeGap(address, a), start > SwingMetric.minAddressGap,
                  let now = SwingMetric.gripKneeGap(pose, a) else { return nil }
            return now / start - 1
        case .torsoLean:
            guard let angle = SwingSignals.spineAngle(pose, aspect: aspect, minConfidence: SwingSignals.checkConfidence)
            else { return nil }
            return angle * (a.angle == .downTheLine ? a.towardBall : -a.towardTarget)
        case .headHeight:
            for joints in [[Joint.nose], [.leftEar, .rightEar], [.leftEye, .rightEye]] {
                func head(_ p: BodyPose) -> CGPoint? {
                    let points = joints.map {
                        SwingSignals.point(p, $0, aspect: aspect, minConfidence: SwingSignals.checkConfidence)
                    }
                    return points.count > 1 ? SwingSignals.midpoint(points[0], points[1]) : points[0]
                }
                if let s = head(address), let n = head(pose) { return Double(s.y - n.y) / h }
            }
            return nil
        }
    }

    /// The grip–knee gap only means something at setup and coming into impact
    /// (P6 to P8): in between the hands are up behind the body.
    func shows(at time: TimeInterval, _ a: SwingAnalysis) -> Bool {
        guard self == .gripKnee else { return true }
        let into = (a.mark(.p6) ?? a.mark(.p5) ?? a.mark(.p7))?.time ?? a.takeawayTime
        let out = (a.mark(.p8) ?? a.mark(.p9))?.time ?? a.endTime
        return time <= a.takeawayTime || (time >= into - 0.02 && time <= out)
    }

    /// The hands must be clearly in front of the knee at address to compare with.
    static let minAddressGap = 0.05

    /// Hands ahead of the trail knee, toward the ball, in body heights.
    static func gripKneeGap(_ pose: BodyPose, _ a: SwingAnalysis) -> Double? {
        let aspect = CGFloat(a.aspect), k = SwingSignals.checkConfidence
        guard let hands = SwingSignals.hands(pose, aspect: aspect, minConfidence: k),
              let knee = SwingSignals.point(pose, a.handedness.trailKnee, aspect: aspect, minConfidence: k) else { return nil }
        return Double(hands.x - knee.x) * a.towardBall / max(a.bodyHeight, 0.01)
    }
}

/// One metric over the swing, for drawing.
struct MetricCurve {
    let metric: SwingMetric
    let points: [(time: TimeInterval, value: Double)]

    /// Every pose from a little before the takeaway to the end of the swing.
    static func curves(_ a: SwingAnalysis, poses: [BodyPose]) -> [MetricCurve] {
        let from = a.startTime - 0.2, to = a.endTime + 0.3
        let window = poses.filter { $0.time >= from && $0.time <= to }
        return SwingMetric.allCases.filter { $0.applies(to: a.angle) }.compactMap { metric in
            let shown = window.filter { metric.shows(at: $0.time, a) }
            let points = shown.compactMap { p in metric.value(p, a).map { (p.time, $0) } }
            return points.count >= 3 ? MetricCurve(metric: metric, points: MetricCurve.smoothed(points)) : nil
        }
    }

    /// Three-sample moving average: the body model jitters a little frame to frame.
    static func smoothed(_ points: [(time: TimeInterval, value: Double)]) -> [(time: TimeInterval, value: Double)] {
        points.indices.map { i in
            let lo = max(0, i - 1), hi = min(points.count - 1, i + 1)
            let values = points[lo...hi].map(\.value)
            return (points[i].time, values.reduce(0, +) / Double(values.count))
        }
    }

    /// Points further apart than this are not joined (tracking dropped, or a hidden stretch).
    static let maxGap = 0.1

    /// The value nearest to `time` (within 0.1 s).
    func value(at time: TimeInterval) -> Double? {
        guard let nearest = points.min(by: { abs($0.time - time) < abs($1.time - time) }),
              abs(nearest.time - time) < 0.1 else { return nil }
        return nearest.value
    }
}
