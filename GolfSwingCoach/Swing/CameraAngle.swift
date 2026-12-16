import CoreGraphics
import Foundation

/// Where the phone is filming from.
enum CameraAngle: String, Codable, CaseIterable {
    /// From behind, looking down the target line.
    case downTheLine
    /// From in front, looking at the golfer's chest.
    case faceOn
    case unknown

    var label: String {
        switch self {
        case .downTheLine: return "Down the line"
        case .faceOn: return "Face-on"
        case .unknown: return "Unknown angle"
        }
    }
}

/// The user's camera angle setting: detect it, or force one.
enum CameraAngleSetting: String, CaseIterable, Identifiable {
    case auto, downTheLine, faceOn

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Detect automatically"
        case .downTheLine: return "Down the line"
        case .faceOn: return "Face-on"
        }
    }

    /// The forced angle, or nil to detect it.
    var fixedAngle: CameraAngle? {
        switch self {
        case .auto: return nil
        case .downTheLine: return .downTheLine
        case .faceOn: return .faceOn
        }
    }
}

/// Tells down-the-line from face-on using the address pose.
///
/// From behind, the shoulders (and hips, and ankles) line up one behind the
/// other, so they look narrow next to the torso. Face-on they are spread out.
enum CameraAngleClassifier {
    /// Shoulder width ÷ torso length below this means down the line.
    static let downTheLineBelow = 0.4
    /// Above this means face-on. In between is unknown.
    static let faceOnAbove = 0.6

    static func classify(_ pose: BodyPose, aspect: CGFloat) -> CameraAngle {
        func p(_ joint: Joint) -> CGPoint? { SwingSignals.point(pose, joint, aspect: aspect) }
        guard let neck = p(.neck),
              let root = p(.root) ?? SwingSignals.pelvis(pose, aspect: aspect) else { return .unknown }
        let torso = SwingSignals.distance(neck, root)
        guard torso > 0.02 else { return .unknown }

        func ratio(_ a: Joint, _ b: Joint) -> Double? {
            guard let pa = p(a), let pb = p(b) else { return nil }
            return Double(abs(pa.x - pb.x)) / torso
        }

        if let r = ratio(.leftShoulder, .rightShoulder) {
            if r < downTheLineBelow { return .downTheLine }
            if r > faceOnAbove { return .faceOn }
        }
        // Tie-breakers: hips and feet are spread face-on and stacked from behind.
        if let r = ratio(.leftHip, .rightHip) {
            if r < 0.15 { return .downTheLine }
            if r > 0.3 { return .faceOn }
        }
        if let r = ratio(.leftAnkle, .rightAnkle) {
            if r < 0.25 { return .downTheLine }
            if r > 0.6 { return .faceOn }
        }
        return .unknown
    }
}
