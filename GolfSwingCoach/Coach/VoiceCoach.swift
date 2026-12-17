import AVFoundation
import Combine
import MediaPlayer

/// A press on the AirPods (or another headphone remote).
enum RemoteAction: Equatable {
    case toggle, play, pause
}

/// Speaks feedback and plays the address beep through the current audio
/// route (AirPods when connected).
///
/// The audio session is only active while something is playing, so music from
/// other apps is ducked during speech and comes back up in between.
///
/// With headphone control on, the app keeps the audio to itself instead: a
/// silent loop plays the whole time, in standby too. iOS sends an AirPods
/// press to the app that last played sound, so without it the press would go
/// to the music app (and start the music). Music from other apps stops meanwhile.
@MainActor
final class VoiceCoach: NSObject, ObservableObject {
    var language: CoachLanguage = .en

    /// AirPods presses, while headphone control is on.
    let remoteCommands = PassthroughSubject<RemoteAction, Never>()
    private(set) var remoteControl = false
    private var remotePaused = false
    private var silence: (engine: AVAudioEngine, player: AVAudioPlayerNode, buffer: AVAudioPCMBuffer)?
    private var observers: [NSObjectProtocol] = []

    private let synthesizer = AVSpeechSynthesizer()
    private var beepPlayer: AVAudioPlayer?
    private var chimePlayer: AVAudioPlayer?
    private var sessionActive = false
    private var deactivateWork: DispatchWorkItem?
    private var voices: [CoachLanguage: AVSpeechSynthesisVoice] = [:]

    override init() {
        super.init()
        synthesizer.delegate = self
        beepPlayer = try? AVAudioPlayer(data: Self.beepWAV())
        beepPlayer?.delegate = self
        beepPlayer?.prepareToPlay()
        chimePlayer = try? AVAudioPlayer(data: Self.chimeWAV())
        chimePlayer?.delegate = self
        chimePlayer?.prepareToPlay()
    }

    func say(_ phrases: [Phrase]) {
        // A good swing gets a bright chime first, then the words.
        var delay = 0.0
        if let first = phrases.first, first.isPraise, let chime = chimePlayer {
            beginOutput()
            chime.currentTime = 0
            if chime.play() { delay = chime.duration + 0.05 }
        }
        for (i, phrase) in phrases.enumerated() { speak(phrase.text(language), after: i == 0 ? delay : 0) }
    }

    func speak(_ text: String, after delay: TimeInterval = 0) {
        beginOutput()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice(for: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.preUtteranceDelay = delay
        utterance.postUtteranceDelay = 0.15
        synthesizer.speak(utterance)
    }

    /// Short tone: "you're set, swing when ready".
    func beep() {
        guard let player = beepPlayer else { return speak(Phrase.ready.text(language)) }
        beginOutput()
        player.currentTime = 0
        if !player.play() { scheduleDeactivate() }
    }

    /// Goes quiet at once (the swing has started).
    func interrupt() {
        synthesizer.stopSpeaking(at: .word)
        beepPlayer?.stop()
        chimePlayer?.stop()
        scheduleDeactivate()
    }

    // MARK: Audio session

    private func beginOutput() {
        deactivateWork?.cancel()
        deactivateWork = nil
        guard !sessionActive, !remoteControl else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            sessionActive = true
        } catch {
            print("Audio session error: \(error)")
        }
    }

    private func scheduleDeactivate() {
        deactivateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.sessionActive, !self.remoteControl, !self.synthesizer.isSpeaking,
                  !(self.beepPlayer?.isPlaying ?? false), !(self.chimePlayer?.isPlaying ?? false) else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            self.sessionActive = false
        }
        deactivateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: Headphone control

    /// Turns AirPods presses on or off. On: the app holds the audio (music from
    /// other apps stops) and a press pauses or resumes detection.
    func setRemoteControl(_ on: Bool, paused: Bool) {
        remotePaused = paused
        guard on != remoteControl else { return updateNowPlaying() }
        remoteControl = on
        let center = MPRemoteCommandCenter.shared()
        if on {
            deactivateWork?.cancel()
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .spokenAudio, options: [])
                try session.setActive(true)
                sessionActive = true
            } catch {
                print("Audio session error: \(error)")
            }
            startSilence()
            for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand] {
                command.isEnabled = true
                command.removeTarget(nil)
            }
            // Every press switches detection on or off. iOS may send play,
            // pause or toggle for the same press (the silent loop is always
            // playing, so it can't tell standby from detecting), so they all toggle.
            for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand] {
                command.addTarget { [weak self] _ in self?.send(.toggle); return .success }
            }
            for command in [center.nextTrackCommand, center.previousTrackCommand,
                            center.skipForwardCommand, center.skipBackwardCommand] {
                command.isEnabled = false
            }
            let nc = NotificationCenter.default
            observers = [
                nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                    let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                        .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                    guard type == .ended else { return }
                    Task { @MainActor in self?.resumeAfterInterruption() }
                },
                nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
                    // AirPods connected or removed: the engine stops by itself.
                    Task { @MainActor in self?.resumeAfterInterruption() }
                },
            ]
            updateNowPlaying()
        } else {
            for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand] {
                command.removeTarget(nil)
            }
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            stopSilence()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            sessionActive = true
            scheduleDeactivate()
        }
    }

    /// Detection paused or running: shown on the lock screen and decides
    /// whether the next press means play or pause.
    func setRemotePaused(_ paused: Bool) {
        remotePaused = paused
        guard remoteControl else { return }
        playSilence()
        updateNowPlaying()
    }

    private nonisolated func send(_ action: RemoteAction) {
        Task { @MainActor in self.remoteCommands.send(action) }
    }

    private func resumeAfterInterruption() {
        guard remoteControl else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        playSilence()
    }

    private func startSilence() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = buffer.frameCapacity // zero-filled: silence
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        silence = (engine, player, buffer)
        playSilence()
    }

    private func playSilence() {
        guard let silence else { return }
        do {
            if !silence.engine.isRunning { try silence.engine.start() }
            if !silence.player.isPlaying {
                silence.player.scheduleBuffer(silence.buffer, at: nil, options: .loops)
                silence.player.play()
            }
        } catch {
            print("Silent loop error: \(error)")
        }
    }

    private func stopSilence() {
        silence?.player.stop()
        silence?.engine.stop()
        silence = nil
    }

    private func updateNowPlaying() {
        guard remoteControl else { return }
        let zh = language == .zh
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: remotePaused ? (zh ? "挥杆检测已暂停" : "Swing detection paused")
                                                   : (zh ? "挥杆检测中" : "Detecting swings"),
            MPMediaItemPropertyArtist: "huss huss",
            MPNowPlayingInfoPropertyPlaybackRate: remotePaused ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyIsLiveStream: true,
        ]
    }

    /// The best installed voice for the language (premium, then enhanced, then default).
    private func voice(for language: CoachLanguage) -> AVSpeechSynthesisVoice? {
        if let cached = voices[language] { return cached }
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language == language.speechCode && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        let best = candidates.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: language.speechCode)
        voices[language] = best
        return best
    }

    /// A 0.15 s two-note chime as an in-memory WAV file.
    nonisolated static func beepWAV(sampleRate: Int = 44_100) -> Data {
        wav([(880, 0.07), (1318.5, 0.09)], sampleRate: sampleRate)
    }

    /// "Good swing": a rising three-note arpeggio (C, E, G), longer and
    /// brighter than the address beep, so it can't be mistaken for it.
    nonisolated static func chimeWAV(sampleRate: Int = 44_100) -> Data {
        wav([(1046.5, 0.09), (1318.5, 0.09), (1568, 0.22)], sampleRate: sampleRate)
    }

    nonisolated static func wav(_ notes: [(frequency: Double, seconds: Double)], sampleRate: Int) -> Data {
        var pcm = Data()
        for note in notes {
            let n = Int(note.seconds * Double(sampleRate))
            for i in 0..<n {
                let t = Double(i) / Double(sampleRate)
                let envelope = min(1, t / 0.005, (note.seconds - t) / 0.02)
                let value = sin(2 * .pi * note.frequency * t) * max(0, envelope) * 0.5
                var sample = Int16(value * Double(Int16.max)).littleEndian
                withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
            }
        }
        var wav = Data()
        func append(_ string: String) { wav.append(contentsOf: Array(string.utf8)) }
        func append32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
        func append16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
        append("RIFF"); append32(UInt32(36 + pcm.count)); append("WAVE")
        append("fmt "); append32(16); append16(1); append16(1)
        append32(UInt32(sampleRate)); append32(UInt32(sampleRate * 2)); append16(2); append16(16)
        append("data"); append32(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}

extension VoiceCoach: AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.scheduleDeactivate() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.scheduleDeactivate() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.scheduleDeactivate() }
    }
}
