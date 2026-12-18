import CoreGraphics
import Foundation

/// A box round the head at address, like a coach draws on a video: it stays
/// put through the swing, and the head should stay in it until the club is
/// released past impact (P8). Lifting the head after that is fine.
///
/// Normalized image coordinates, top-left origin. The box is square on screen.
struct HeadBox: Equatable {
    /// The face points used for the head, in order of preference.
    static let faceJoints: [Joint] = [.nose, .leftEye, .rightEye, .leftEar, .rightEar]
    /// Half the head, in body heights (neck to ankles), from the centre of the face.
    static let headHalf = 0.08
    /// How far the head may move before it leaves the box, in body heights:
    /// the same as the head-height check's first step.
    static let margin = CheckThresholds().headHeightMinor

    let address: BodyPose
    let aspect: CGFloat
    let bodyHeight: CGFloat

    init?(address: BodyPose, aspect: CGFloat, bodyHeight: CGFloat? = nil) {
        guard aspect > 0, Self.center(of: address, using: Self.faceJoints) != nil,
              let h = bodyHeight ?? SwingSignals.bodyHeight(address, aspect: aspect).map({ CGFloat($0) }),
              h > 0 else { return nil }
        self.address = address
        self.aspect = aspect
        self.bodyHeight = h
    }

    init?(_ analysis: SwingAnalysis) {
        guard let address = analysis.address else { return nil }
        self.init(address: address, aspect: CGFloat(analysis.aspect), bodyHeight: CGFloat(analysis.bodyHeight))
    }

    /// The box, in normalized image coordinates.
    var rect: CGRect {
        let c = Self.center(of: address, using: Self.faceJoints)!
        let half = CGFloat(Self.headHalf + Self.margin) * bodyHeight
        return CGRect(x: c.x - half / aspect, y: c.y - half, width: 2 * half / aspect, height: 2 * half)
    }

    /// How far the head has moved from address, in body heights (x and y, in
    /// square space). Measured on the face points seen in both poses, so a
    /// point that comes and goes (an ear turning away) does not move it.
    func offset(_ pose: BodyPose) -> CGVector? {
        let common = Self.faceJoints.filter { address.joints[$0] != nil && pose.joints[$0] != nil }
        guard let a = Self.center(of: address, using: common), let b = Self.center(of: pose, using: common) else {
            return nil
        }
        return CGVector(dx: (b.x - a.x) * aspect / bodyHeight, dy: (b.y - a.y) / bodyHeight)
    }

    /// Whether the head is still in the box; nil when the face is not seen.
    func contains(_ pose: BodyPose) -> Bool? {
        offset(pose).map { abs($0.dx) <= CGFloat(Self.margin) && abs($0.dy) <= CGFloat(Self.margin) }
    }

    /// When the head may come up: the release (P8), or a little after impact.
    static func freeAfter(_ analysis: SwingAnalysis) -> TimeInterval? {
        analysis.mark(.p8)?.time ?? analysis.mark(.p7).map { $0.time + 0.15 }
    }

    private static func center(of pose: BodyPose, using joints: [Joint]) -> CGPoint? {
        let points = joints.compactMap { pose.joints[$0] }
        guard !points.isEmpty else { return nil }
        return CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                       y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
    }
}
