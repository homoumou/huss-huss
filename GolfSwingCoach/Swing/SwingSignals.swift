import CoreGraphics
import Foundation

/// Turns poses into measurements for swing detection and the posture checks.
///
/// Points come out in "square" space (x multiplied by the image aspect, see
/// `PoseGeometry.scaled`), so distances are in units of image height and
/// angles are true. Most thresholds are then expressed in body heights (H):
/// the distance from the neck to the middle of the ankles at address.
enum SwingSignals {
    /// Joints below this confidence are ignored by the posture checks.
    static let checkConfidence: Float = 0.5

    static func point(_ pose: BodyPose, _ joint: Joint, aspect: CGFloat, minConfidence: Float = 0) -> CGPoint? {
        guard let p = pose.joints[joint] else { return nil }
        if minConfidence > 0, (pose.confidence[joint] ?? 0) < minConfidence { return nil }
        return PoseGeometry.scaled(p, aspect: aspect)
    }

    static func midpoint(_ a: CGPoint?, _ b: CGPoint?) -> CGPoint? {
        switch (a, b) {
        case let (a?, b?): return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(a.x - b.x), Double(a.y - b.y))
    }

    /// Midpoint of the wrists: the body-only stand-in for the grip.
    static func hands(_ pose: BodyPose, aspect: CGFloat, minConfidence: Float = 0) -> CGPoint? {
        if let grip = pose.grip { return point(pose, grip.wrist, aspect: aspect, minConfidence: minConfidence) }
        return midpoint(point(pose, .leftWrist, aspect: aspect, minConfidence: minConfidence),
                 point(pose, .rightWrist, aspect: aspect, minConfidence: minConfidence))
    }

    /// Middle of the hips, falling back to Vision's root joint.
    static func pelvis(_ pose: BodyPose, aspect: CGFloat, minConfidence: Float = 0) -> CGPoint? {
        midpoint(point(pose, .leftHip, aspect: aspect, minConfidence: minConfidence),
                 point(pose, .rightHip, aspect: aspect, minConfidence: minConfidence))
            ?? point(pose, .root, aspect: aspect, minConfidence: minConfidence)
    }

    /// Middle of the shoulders, falling back to the neck.
    static func shoulders(_ pose: BodyPose, aspect: CGFloat, minConfidence: Float = 0) -> CGPoint? {
        midpoint(point(pose, .leftShoulder, aspect: aspect, minConfidence: minConfidence),
                 point(pose, .rightShoulder, aspect: aspect, minConfidence: minConfidence))
            ?? point(pose, .neck, aspect: aspect, minConfidence: minConfidence)
    }

    static func ankles(_ pose: BodyPose, aspect: CGFloat, minConfidence: Float = 0) -> CGPoint? {
        midpoint(point(pose, .leftAnkle, aspect: aspect, minConfidence: minConfidence),
                 point(pose, .rightAnkle, aspect: aspect, minConfidence: minConfidence))
    }

    static func hasHead(_ pose: BodyPose) -> Bool {
        [.nose, .leftEye, .rightEye, .leftEar, .rightEar].contains { pose.joints[$0] != nil }
    }

    /// Neck to the middle of the ankles, in image heights.
    static func bodyHeight(_ pose: BodyPose, aspect: CGFloat) -> Double? {
        guard let neck = point(pose, .neck, aspect: aspect),
              let feet = ankles(pose, aspect: aspect) else { return nil }
        let h = distance(neck, feet)
        return h > 0 ? h : nil
    }

    /// Spine (root to neck) angle from vertical in degrees, positive leaning toward +x.
    static func spineAngle(_ pose: BodyPose, aspect: CGFloat, minConfidence: Float = 0) -> Double? {
        guard let neck = pose.joints[.neck], let root = pose.joints[.root] else { return nil }
        if minConfidence > 0,
           (pose.confidence[.neck] ?? 0) < minConfidence || (pose.confidence[.root] ?? 0) < minConfidence {
            return nil
        }
        return PoseGeometry.angleFromVertical(root, neck, aspect: aspect)
    }

    /// Largest distance of any point from their mean.
    static func spread(_ points: [CGPoint]) -> Double {
        guard !points.isEmpty else { return 0 }
        let n = CGFloat(points.count)
        let mean = CGPoint(x: points.map(\.x).reduce(0, +) / n, y: points.map(\.y).reduce(0, +) / n)
        return points.map { distance($0, mean) }.max() ?? 0
    }
}

extension BodyPose {
    /// Average of several poses, joint by joint. A joint is kept if it was seen
    /// in at least half of them. The time is the last pose's.
    static func mean(_ poses: [BodyPose]) -> BodyPose? {
        guard let last = poses.last else { return nil }
        var sums: [Joint: (x: CGFloat, y: CGFloat, c: Float, n: Int)] = [:]
        for pose in poses {
            for (joint, p) in pose.joints {
                var s = sums[joint] ?? (0, 0, 0, 0)
                s.x += p.x
                s.y += p.y
                s.c += pose.confidence[joint] ?? 0
                s.n += 1
                sums[joint] = s
            }
        }
        var joints: [Joint: CGPoint] = [:]
        var confidence: [Joint: Float] = [:]
        for (joint, s) in sums where s.n * 2 >= poses.count {
            joints[joint] = CGPoint(x: s.x / CGFloat(s.n), y: s.y / CGFloat(s.n))
            confidence[joint] = s.c / Float(s.n)
        }
        return joints.isEmpty ? nil : BodyPose(time: last.time, joints: joints, confidence: confidence, grip: last.grip)
    }

    /// Linear blend between two poses at `time`. A joint seen in only one of
    /// them is taken from that one.
    static func interpolate(_ a: BodyPose, _ b: BodyPose, at time: TimeInterval) -> BodyPose {
        let span = b.time - a.time
        let f = CGFloat(span > 0 ? min(1, max(0, (time - a.time) / span)) : 0)
        var joints: [Joint: CGPoint] = [:]
        var confidence: [Joint: Float] = [:]
        for joint in Set(a.joints.keys).union(b.joints.keys) {
            switch (a.joints[joint], b.joints[joint]) {
            case let (pa?, pb?):
                joints[joint] = CGPoint(x: pa.x + (pb.x - pa.x) * f, y: pa.y + (pb.y - pa.y) * f)
                confidence[joint] = min(a.confidence[joint] ?? 0, b.confidence[joint] ?? 0)
            case let (pa?, nil):
                joints[joint] = pa
                confidence[joint] = a.confidence[joint]
            case let (nil, pb?):
                joints[joint] = pb
                confidence[joint] = b.confidence[joint]
            default:
                break
            }
        }
        return BodyPose(time: time, joints: joints, confidence: confidence, grip: a.grip ?? b.grip)
    }

    /// The pose at `time` from a time-sorted track: interpolated between the
    /// neighbours when they are close in time, otherwise the nearest one.
    static func at(_ time: TimeInterval, in poses: [BodyPose], maxGap: TimeInterval = 0.15) -> BodyPose? {
        guard let first = poses.first, let last = poses.last else { return nil }
        if time <= first.time { return first }
        if time >= last.time { return last }
        var lo = 0, hi = poses.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if poses[mid].time <= time { lo = mid } else { hi = mid }
        }
        let a = poses[lo], b = poses[hi]
        if b.time - a.time <= maxGap { return interpolate(a, b, at: time) }
        return (time - a.time) < (b.time - time) ? a : b
    }

    /// The same pose with its time moved by `offset` seconds.
    func shifted(by offset: TimeInterval) -> BodyPose {
        var copy = self
        copy.time += offset
        return copy
    }
}
