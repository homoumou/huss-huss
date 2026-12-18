import CoreGraphics
import Foundation

/// The stages a guided replay stops at, each covering a run of P positions.
enum GuideStage: Int, CaseIterable, Identifiable {
    case setup, top, preImpact, finish

    var id: Int { rawValue }

    /// Where to stop, first choice first.
    var stopAt: [PPosition] {
        switch self {
        case .setup: return [.p1]
        case .top: return [.p4]
        case .preImpact: return [.p6, .p5, .p7]
        case .finish: return [.p10, .p9, .p8]
        }
    }

    /// The positions whose check results are told at this stop.
    var covers: Set<PPosition> {
        switch self {
        case .setup: return [.p1, .p2, .p3]
        case .top: return [.p4]
        case .preImpact: return [.p5, .p6, .p7]
        case .finish: return [.p8, .p9, .p10]
        }
    }

    func title(_ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        switch self {
        case .setup: return zh ? "准备" : "Setup"
        case .top: return zh ? "顶点" : "Top"
        case .preImpact: return zh ? "击球前" : "Pre-impact"
        case .finish: return zh ? "收杆" : "Finish"
        }
    }
}

/// One stop of a guided replay: where, and what is said there.
struct GuideStop: Equatable {
    let stage: GuideStage
    let position: PPosition
    let time: TimeInterval
    /// Results of the checks this stage covers, faults first.
    let findings: [Finding]
    /// Where to zoom in, normalized (top-left origin).
    let focus: CGPoint?

    var faults: [Finding] { findings.filter(\.isFault) }
}

enum SwingGuide {
    /// The stops for one swing, in order. Stages with no position found are left out.
    static func stops(_ a: SwingAnalysis) -> [GuideStop] {
        GuideStage.allCases.compactMap { stage in
            guard let mark = stage.stopAt.lazy.compactMap({ a.mark($0) }).first else { return nil }
            let findings = a.findings
                .filter { $0.position.map(stage.covers.contains) ?? false }
                .sorted { $0.severity != $1.severity ? $0.severity > $1.severity : $0.check.priority < $1.check.priority }
            return GuideStop(stage: stage, position: mark.position, time: mark.time, findings: findings,
                             focus: focus(stage, mark.pose, a))
        }
    }

    /// Setup and pre-impact: between the hands and the trail knee (the room
    /// for the hands). Top and finish: the hands.
    static func focus(_ stage: GuideStage, _ pose: BodyPose, _ a: SwingAnalysis) -> CGPoint? {
        guard let hands = pose.hands else { return nil }
        switch stage {
        case .setup, .preImpact:
            guard let knee = pose.point(a.handedness.trailKnee) else { return hands }
            return CGPoint(x: (hands.x + knee.x) / 2, y: (hands.y + knee.y) / 2)
        case .top, .finish:
            return hands
        }
    }

    /// The line spoken at a stop and shown under it: the worst fault, or what
    /// was checked and passed.
    static func caption(_ stop: GuideStop, _ h: Handedness, _ lang: CoachLanguage) -> (said: String, more: String?) {
        let zh = lang == .zh
        let faults = stop.faults
        if let worst = faults.first {
            let said = Phrase.fault(worst, h).text(lang)
            let others = faults.dropFirst().map { Phrases.checkName($0.check, h, lang) }
            guard !others.isEmpty else { return (said, nil) }
            return (said, (zh ? "还有：" : "Also: ") + others.joined(separator: zh ? "、" : ", "))
        }
        let passed = stop.findings.map { Phrases.checkName($0.check, h, lang) }
        let said: String
        switch stop.stage {
        case .setup: said = zh ? "准备姿势，从这里开始。" : "Your setup. Everything is measured from here."
        case .top: said = zh ? "顶点，这里没有问题。" : "The top. Nothing to fix here."
        case .preImpact: said = zh ? "击球前，这里没有问题。" : "Coming into impact. Nothing to fix here."
        case .finish: said = zh ? "收杆，这里没有问题。" : "The finish. Nothing to fix here."
        }
        guard !passed.isEmpty else { return (said, nil) }
        return (said, (zh ? "检查过：" : "Checked: ") + passed.joined(separator: zh ? "、" : ", "))
    }
}
