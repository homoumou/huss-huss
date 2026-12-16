import Foundation

struct FeedbackSettings: Equatable {
    /// How many faults to say after each swing (1 or 2).
    var maxFaults = 1
    /// Say only this check every swing, pass or fail (feedback training).
    var focus: CheckID?
    var speakTempo = false
    var enabledChecks: Set<CheckID> = CheckID.defaultEnabled
}

/// Decides what to say after a swing.
struct FeedbackPlanner {
    /// The fault that topped the last few swings, and how many in a row.
    private(set) var streakCheck: CheckID?
    private(set) var streakCount = 0
    /// Say a drill tip every this many swings in a row with the same top fault.
    var drillEvery = 3

    mutating func plan(_ analysis: SwingAnalysis, settings: FeedbackSettings) -> [Phrase] {
        let h = analysis.handedness
        var phrases: [Phrase] = []
        var topFault: CheckID?

        if let focus = settings.focus {
            if let finding = analysis.findings.first(where: { $0.check == focus }) {
                if finding.isFault {
                    phrases.append(.fault(finding, h))
                    topFault = focus
                } else {
                    phrases.append(.checkPassed(focus, h))
                }
            } else {
                phrases.append(.checkSkipped(focus, h))
            }
        } else {
            let faults = Self.rankedFaults(analysis, enabled: settings.enabledChecks)
            let said = faults.prefix(max(1, settings.maxFaults))
            if said.isEmpty {
                phrases.append(.goodSwing)
            } else {
                phrases += said.map { Phrase.fault($0, h) }
                topFault = said.first?.check
            }
        }

        if let topFault, topFault == streakCheck {
            streakCount += 1
        } else {
            streakCheck = topFault
            streakCount = topFault == nil ? 0 : 1
        }
        if let streakCheck, streakCount >= drillEvery, streakCount % drillEvery == 0 {
            phrases.append(.drill(streakCheck, h))
        }

        let tempoAlreadySaid = phrases.contains {
            if case .fault(let f, _) = $0 { return f.check == .tempo }
            return false
        }
        if settings.speakTempo, !tempoAlreadySaid, let tempo = analysis.tempo {
            phrases.append(.tempo(tempo))
        }
        return phrases
    }

    /// Enabled faults, most serious first, then in check order, leaving out
    /// ones covered by a bigger related fault.
    static func rankedFaults(_ analysis: SwingAnalysis, enabled: Set<CheckID>) -> [Finding] {
        let faults = analysis.faults.filter { enabled.contains($0.check) }
        let checks = Set(faults.map(\.check))
        return faults.filter { f in f.check.suppressedBy.map { !checks.contains($0) } ?? true }
    }
}
