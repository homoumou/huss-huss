import CoreGraphics
import Foundation

/// The body joints we track. Raw values match Vision's joint keys so poses
/// can be saved to JSON and read back without Vision.
enum Joint: String, CaseIterable, Codable, CodingKeyRepresentable {
    case nose, leftEye, rightEye, leftEar, rightEar
    case neck
    case leftShoulder, rightShoulder
    case leftElbow, rightElbow
    case leftWrist, rightWrist
    case root
    case leftHip, rightHip
    case leftKnee, rightKnee
    case leftAnkle, rightAnkle
}

enum Handedness: String, Codable, CaseIterable {
    case right, left

    /// Lead side for a golfer: a right-handed golfer leads with the left arm.
    var leadShoulder: Joint { self == .right ? .leftShoulder : .rightShoulder }
    var leadElbow: Joint { self == .right ? .leftElbow : .rightElbow }
    var leadWrist: Joint { self == .right ? .leftWrist : .rightWrist }
    var trailWrist: Joint { self == .right ? .rightWrist : .leftWrist }
}

/// One detected pose. Points are normalized to the upright image,
/// origin at the top-left, x to the right, y downward (0...1).
struct BodyPose: Codable, Equatable {
    /// Seconds since the start of the session or recording.
    var time: TimeInterval
    var joints: [Joint: CGPoint]
    var confidence: [Joint: Float]
    /// One-handed drills: the hand on the club (the other is elsewhere, so the
    /// grip is that wrist alone, not the midpoint of both).
    var grip: GripHand? = nil

    func point(_ joint: Joint) -> CGPoint? { joints[joint] }

    /// Midpoint of both hands, the best body-only proxy for club grip position
    /// (or the one hand on the club in a one-handed drill).
    var hands: CGPoint? {
        if let grip { return joints[grip.wrist] }
        guard let l = joints[.leftWrist], let r = joints[.rightWrist] else {
            return joints[.leftWrist] ?? joints[.rightWrist]
        }
        return CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2)
    }
}

/// Bones drawn by the skeleton overlay.
enum Skeleton {
    static let bones: [(Joint, Joint)] = [
        (.leftShoulder, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root),
        (.leftHip, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
        (.neck, .nose),
    ]
}
