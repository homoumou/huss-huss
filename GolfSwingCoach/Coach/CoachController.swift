import Foundation

/// What the camera pipeline tells the coach, on the main thread.
enum CoachEvent {
    case addressReady(CameraAngle)
    case swingStarted
    case swingAnalysed(SwingAnalysis)
    case framing(FramingIssue)
}

/// Turns coaching events into speech and keeps the last feedback for the screen.
@MainActor
final class CoachController: ObservableObject {
    let voice = VoiceCoach()
    @Published private(set) var lastPhrases: [Phrase] = []
    @Published private(set) var lastAnalysis: SwingAnalysis?
    /// Hand speed of the last swing from the Apple Watch, m/s.
    @Published private(set) var lastHandSpeed: Double?
    /// Every hand speed so far, for the trend.
    @Published private(set) var handSpeeds = HandSpeedLog.load()
    var speakHandSpeed = true

    var settings = FeedbackSettings()
    var language: CoachLanguage = .en {
        didSet { voice.language = language }
    }

    /// Watch swings waiting (a few seconds) for the camera's analysis of the same swing.
    private var waiting: [(swing: WatchSwing, speak: DispatchWorkItem)] = []
    private var planner = FeedbackPlanner()
    private var announcedAngle: CameraAngle?
    /// Last time detection started, or the golfer set up or swung (for auto-off).
    private(set) var lastActivity = Date()

    /// `announce` only when the golfer turned the coach back on by hand; when it
    /// starts by itself with the camera it stays quiet until the first address.
    func coachingStarted(announce: Bool, mode: TrainingMode = .fullSwing) {
        planner = FeedbackPlanner()
        announcedAngle = nil
        lastActivity = Date()
        if announce { voice.say([mode.isDrill ? .drillOn(mode) : .coachOn]) }
    }

    /// Switched to another drill while detecting: start the fault streaks over.
    func trainingModeChanged(_ mode: TrainingMode, announce: Bool) {
        planner = FeedbackPlanner()
        if announce { voice.say([mode.isDrill ? .drillOn(mode) : .coachOn]) }
    }

    /// - Parameter idle: detection turned itself off after a while with no swing.
    func coachingStopped(announce: Bool, idle: Bool = false) {
        voice.interrupt()
        if idle {
            voice.say([.autoOff])
        } else if announce {
            voice.say([.coachOff])
        }
    }

    /// A swing measured by the Apple Watch.
    func handle(_ swing: WatchSwing) {
        let phrase = handSpeedPhrase(swing)
        handSpeeds.add(swing)
        handSpeeds.save()
        if let analysis = lastAnalysis, HandSpeedLog.matches(swing, impact: analysis.impactDate) {
            // The camera's feedback was already said: add the hand speed.
            link(swing, to: analysis)
            if speakHandSpeed { voice.say([phrase]) }
            lastPhrases.append(phrase)
            return
        }
        // Wait a moment for the camera's analysis; if it doesn't come (the
        // camera missed the swing, or no camera), say the hand speed alone.
        let speak = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.waiting.removeAll { $0.swing == swing }
            self.lastHandSpeed = swing.handSpeed
            if self.speakHandSpeed { self.voice.say([phrase]) }
        }
        waiting.append((swing, speak))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: speak)
    }

    private func link(_ swing: WatchSwing, to analysis: SwingAnalysis) {
        handSpeeds.link(swing, to: analysis.id)
        handSpeeds.save()
        lastHandSpeed = swing.handSpeed
    }

    /// The hand speed, and the change from the recent average.
    private func handSpeedPhrase(_ swing: WatchSwing) -> Phrase {
        let average = handSpeeds.recentAverage(before: swing.date)
        return .handSpeed(swing.handSpeed, change: average.map { swing.handSpeed - $0 })
    }

    func handle(_ event: CoachEvent) {
        switch event {
        case .addressReady, .swingStarted, .swingAnalysed: lastActivity = Date()
        case .framing: break
        }
        switch event {
        case .addressReady(let angle):
            // The first time (or when the view changes) say which view it is;
            // otherwise just the chime.
            if angle != announcedAngle {
                announcedAngle = angle
                voice.say([.angle(angle)])
            } else {
                voice.beep()
            }
        case .swingStarted:
            voice.interrupt()
        case .swingAnalysed(let analysis):
            lastAnalysis = analysis
            var phrases = planner.plan(analysis, settings: settings)
            lastHandSpeed = nil
            // The watch was quicker: say its hand speed with the feedback.
            if let i = waiting.firstIndex(where: { HandSpeedLog.matches($0.swing, impact: analysis.impactDate) }) {
                let (swing, speak) = waiting.remove(at: i)
                speak.cancel()
                link(swing, to: analysis)
                if speakHandSpeed { phrases.append(handSpeedPhrase(swing)) }
            }
            lastPhrases = phrases
            voice.say(phrases)
        case .framing(.noGolfer):
            // The coach is always listening, so an empty picture is normal:
            // don't keep telling an empty range to step into the frame.
            break
        case .framing(let issue):
            voice.say([.framing(issue)])
        }
    }
}
