import Foundation

/// The hand on the club in a one-handed drill.
enum GripHand: String, Codable {
    case left, right

    var wrist: Joint { self == .left ? .leftWrist : .rightWrist }
}

/// What the golfer is practising: full swings, or the L-to-L drill (a half
/// swing from "L" to "L": lead arm parallel to the ground with the club up
/// going back, trail arm parallel with the club up going through), with both
/// hands or one hand only.
///
/// From the coach's L-to-L lesson: let the forearms rotate naturally with the
/// club head's weight (don't roll them on purpose), set the wrists up into the
/// L, and turn the shoulders (the chest) back and through so they carry the
/// hands; the lower body stays quiet on a steady axis. One-handed (left, then
/// right) comes first; with both hands once each hand has the feel.
enum TrainingMode: String, CaseIterable, Codable, Identifiable {
    case fullSwing, lToL, lToLLeft, lToLRight

    var id: String { rawValue }

    var isDrill: Bool { self != .fullSwing }

    /// One-handed: the only hand the app follows (the other one is off the club).
    var grip: GripHand? {
        switch self {
        case .lToLLeft: return .left
        case .lToLRight: return .right
        default: return nil
        }
    }

    func name(_ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        switch self {
        case .fullSwing: return zh ? "全挥杆" : "Full swing"
        case .lToL: return zh ? "L到L 双手" : "L to L, both hands"
        case .lToLLeft: return zh ? "L到L 左手单手" : "L to L, left hand only"
        case .lToLRight: return zh ? "L到L 右手单手" : "L to L, right hand only"
        }
    }

    /// Short label for chips.
    func short(_ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        switch self {
        case .fullSwing: return zh ? "全挥杆" : "Full"
        case .lToL: return zh ? "L到L" : "L-L"
        case .lToLLeft: return zh ? "L到L 左手" : "L-L left"
        case .lToLRight: return zh ? "L到L 右手" : "L-L right"
        }
    }

    var detectorThresholds: DetectorThresholds {
        var t = DetectorThresholds()
        // One hand on the club, the other resting elsewhere: don't ask for
        // the hands together at address.
        if grip != nil { t.requireHandsTogether = false }
        return t
    }

    var timing: SwingTiming {
        guard isDrill else { return SwingTiming() }
        var t = SwingTiming()
        // A half swing: the hands only rise to about shoulder height (the L),
        // and an unhurried drill swing comes down slower than a full one.
        t.topBelowShoulder = 0.15
        t.backswing = 0.35...2.5
        t.downswing = 0.12...1.0
        t.throughIsTop = true
        return t
    }
}
