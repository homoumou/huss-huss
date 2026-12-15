import CoreGraphics
import Foundation

/// Pure angle math on normalized, y-down points. Kept free of Vision/UIKit
/// so it can be unit tested and reused by P1–P9 detection.
///
/// Normalized coordinates are not square (the image is taller than wide), so
/// every function takes the image aspect (width / height) to measure true angles.
enum PoseGeometry {
    /// Converts a normalized point to a square space where angles are real.
    static func scaled(_ p: CGPoint, aspect: CGFloat) -> CGPoint {
        CGPoint(x: p.x * aspect, y: p.y)
    }

    /// Angle of the segment a→b from vertical, in degrees (0 = b straight
    /// above a, positive = leaning toward +x).
    static func angleFromVertical(_ a: CGPoint, _ b: CGPoint, aspect: CGFloat) -> Double {
        let a = scaled(a, aspect: aspect), b = scaled(b, aspect: aspect)
        let dx = Double(b.x - a.x)
        let dyUp = Double(a.y - b.y)
        return atan2(dx, dyUp) * 180 / .pi
    }

    /// Angle of the segment a→b above horizontal, in degrees (-180...180,
    /// 0 = b to the right of a, 90 = b straight above a).
    static func angleFromHorizontal(_ a: CGPoint, _ b: CGPoint, aspect: CGFloat) -> Double {
        let a = scaled(a, aspect: aspect), b = scaled(b, aspect: aspect)
        return atan2(Double(a.y - b.y), Double(b.x - a.x)) * 180 / .pi
    }

    /// Interior angle at `vertex` between the segments to `a` and `c`, in
    /// degrees (180 = straight line).
    static func jointAngle(_ a: CGPoint, vertex: CGPoint, _ c: CGPoint, aspect: CGFloat) -> Double {
        let a = scaled(a, aspect: aspect), v = scaled(vertex, aspect: aspect), c = scaled(c, aspect: aspect)
        let v1 = (Double(a.x - v.x), Double(a.y - v.y))
        let v2 = (Double(c.x - v.x), Double(c.y - v.y))
        let dot = v1.0 * v2.0 + v1.1 * v2.1
        let mag = hypot(v1.0, v1.1) * hypot(v2.0, v2.1)
        guard mag > 0 else { return 0 }
        return acos(max(-1, min(1, dot / mag))) * 180 / .pi
    }
}

/// A few live readouts that help check tracking quality before P1–P9 work.
struct SwingMetrics {
    var spineTilt: Double?      // neck→root from vertical
    var leadArmAngle: Double?   // lead shoulder→wrist above horizontal
    var leadElbowBend: Double?  // interior angle at lead elbow
    var handsHeight: Double?    // 0 = bottom of frame, 1 = top

    init(pose: BodyPose, handedness: Handedness, aspect: CGFloat) {
        if let neck = pose.point(.neck), let root = pose.point(.root) {
            spineTilt = PoseGeometry.angleFromVertical(root, neck, aspect: aspect)
        }
        if let s = pose.point(handedness.leadShoulder), let w = pose.point(handedness.leadWrist) {
            leadArmAngle = PoseGeometry.angleFromHorizontal(s, w, aspect: aspect)
        }
        if let s = pose.point(handedness.leadShoulder), let e = pose.point(handedness.leadElbow),
           let w = pose.point(handedness.leadWrist) {
            leadElbowBend = PoseGeometry.jointAngle(s, vertex: e, w, aspect: aspect)
        }
        if let h = pose.hands { handsHeight = Double(1 - h.y) }
    }
}
