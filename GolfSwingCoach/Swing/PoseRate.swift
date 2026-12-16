import Foundation

/// How hard the camera pipeline works, by what the golfer is doing: body-pose
/// detection slows right down when nobody is in the picture or coaching is
/// in standby, which keeps the phone cooler while you fetch balls or take a break.
enum PoseRate {
    /// Shortest time between two pose detections, in seconds (0 = every frame Vision can take).
    static func interval(coaching: Bool, phase: DetectorPhase?) -> TimeInterval {
        guard coaching, let phase else { return 1.0 / 15 }   // standby: the picture only
        switch phase {
        case .noGolfer: return 1.0 / 6                        // nobody there: just notice someone
        // Setting up runs at full speed too: a swing can start from it, and the
        // detector needs dense poses there. Tested on the tutor video: at 60 a
        // second both swings were found, at 30–45 one, at 20 none.
        case .settingUp, .address, .swinging: return 0
        }
    }

    /// Grey frame copies (for the shaft and ball finders) are only worth making
    /// once someone is in the picture.
    static func keepsFrames(coaching: Bool, phase: DetectorPhase?) -> Bool {
        guard coaching, let phase else { return false }
        return phase != .noGolfer
    }
}
