import AVFoundation
import SwiftUI

/// Plays a recorded swing with its pose track, in slow motion and frame by frame.
@MainActor
final class ReplayModel: ObservableObject {
    nonisolated let player: AVPlayer
    let recording: Recording
    let poses: [BodyPose]
    @Published var analyses: [SwingAnalysis]
    @Published var selected = 0 { didSet { if selected != oldValue { stopGuide(); loadThumbnails() } } }
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var imageSize = CGSize(width: 1080, height: 1920)
    @Published var isPlaying = false
    @Published var rate: Float = 0.25
    /// A still frame for each P position of the selected swing.
    @Published var thumbnails: [PPosition: UIImage] = [:]
    /// The club head at the top (P4), enlarged, with what was read from it. Down the line only.
    @Published var topClub: TopClub?
    /// Grip–knee gap, torso lean and head height over the selected swing.
    @Published var curves: [MetricCurve] = []
    /// The club head's path through the selected swing (down the line only).
    @Published var clubTrail: [ClubheadSample] = []
    private var clubTrailTask: Task<Void, Never>?
    /// Guided replay: playing from stop to stop, and the stop being shown.
    @Published var guiding = false
    @Published var guideStop: GuideStop?
    /// The frame at the stop, zoomed in on the part that matters there.
    @Published var guideZoom: UIImage?
    private var guideTask: Task<Void, Never>?
    private let speech = AVSpeechSynthesizer()

    nonisolated(unsafe) private var observer: Any?
    private var frameDuration = 1.0 / 120
    private var thumbnailTask: Task<Void, Never>?
    private var topClubTask: Task<Void, Never>?

    init(recording: Recording) {
        self.recording = recording
        player = AVPlayer(url: recording.videoURL)
        poses = recording.loadPoses().sorted { $0.time < $1.time }
        // Checks run again with the current rules, so older swings show newer checks too.
        analyses = recording.loadAnalyses().map { SwingAnalyzer.recheck($0) }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 120), queue: .main) {
            [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds
                self.isPlaying = self.player.rate != 0
            }
        }
        Task { await loadTrackInfo(recording.videoURL) }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
    }

    private func loadTrackInfo(_ url: URL) async {
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) { duration = d.seconds }
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            if let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) {
                // Poses are in the upright picture, so use the displayed size.
                let shown = CGRect(origin: .zero, size: size).applying(transform)
                imageSize = CGSize(width: abs(shown.width), height: abs(shown.height))
            }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 { frameDuration = 1 / Double(fps) }
        }
        if let first = analysis { seek(to: max(0, first.startTime - 0.2)) }
        loadThumbnails()
    }

    var analysis: SwingAnalysis? { analyses.indices.contains(selected) ? analyses[selected] : nil }

    /// Pose nearest to the current playback time.
    var currentPose: BodyPose? {
        guard !poses.isEmpty else { return nil }
        var lo = 0, hi = poses.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if poses[mid].time < currentTime { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(poses[lo - 1].time - currentTime) < abs(poses[lo].time - currentTime) { lo -= 1 }
        // Ignore poses too far away in time (tracking dropped out).
        return abs(poses[lo].time - currentTime) < 0.1 ? poses[lo] : nil
    }

    /// Hand positions from the takeaway of the swing being shown up to now
    /// (the last 2.5 s outside a swing), to draw the hands' swing arc so far.
    var handTrail: [CGPoint] {
        let now = currentTime
        var from = now - 2.5
        if let a = analysis, now >= a.takeawayTime - 0.1 {
            let end = a.positions.map(\.time).max() ?? now
            if now <= end + 1 { from = a.takeawayTime - 0.1 }
        }
        return poses.filter { $0.time <= now && $0.time >= from }.compactMap(\.hands)
    }

    /// The analysis being shown, or the first one, for the ball mark.
    var ball: CGPoint? { analysis?.effectiveBall ?? analyses.first?.effectiveBall }

    /// The P position at the playhead (within 40 ms), for highlighting.
    var currentPosition: PPosition? {
        guard let nearest = analysis?.positions.min(by: { abs($0.time - currentTime) < abs($1.time - currentTime) }),
              abs(nearest.time - currentTime) < 0.04 else { return nil }
        return nearest.position
    }

    /// The worst result of the checks measured at this position.
    func severity(at position: PPosition) -> Severity? {
        analysis?.findings.filter { $0.position == position }.map(\.severity).max()
    }

    /// Marks the ball and re-runs the checks for every swing in this video.
    func setBall(_ point: CGPoint) {
        analyses = analyses.map { SwingAnalyzer.recheck($0, ball: .some(point)) }
        recording.save(analyses: analyses)
    }

    /// Reads the club head from the full-size frame at P4 (the live camera keeps
    /// only small frames, too small for the head), off the main thread.
    func loadTopClub() {
        topClubTask?.cancel()
        topClub = nil
        guard let a = analysis, a.angle == .downTheLine, let p4 = a.mark(.p4) else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        topClubTask = Task { [weak self] in
            let time = CMTime(seconds: max(0, p4.time), preferredTimescale: 600)
            guard let (image, _) = try? await generator.image(at: time) else { return }
            let found = await Task.detached(priority: .userInitiated) { TopClub.make(image, analysis: a) }.value
            guard !Task.isCancelled else { return }
            self?.topClub = found
        }
    }

    /// Finds the club head in each frame of the swing, off the main thread.
    func loadClubTrail() {
        clubTrailTask?.cancel()
        clubTrail = []
        guard let a = analysis, a.angle == .downTheLine else { return }
        let url = recording.videoURL, poses = poses
        clubTrailTask = Task { [weak self] in
            let trail = await Task.detached(priority: .utility) {
                await ClubheadTrail.scan(url: url, analysis: a, poses: poses, orientation: VideoImporter.orientation(for:))
            }.value
            guard !Task.isCancelled else { return }
            self?.clubTrail = trail
        }
    }

    /// The club head's path from the start of the swing up to now: solid where
    /// it was found in the picture, dashed where it was estimated.
    var clubTrailLines: [OverlayLine] {
        guard let a = analysis, !clubTrail.isEmpty, currentTime >= a.startTime - 0.05,
              currentTime <= a.endTime + 1 else { return [] }
        let shown = clubTrail.filter { $0.time <= currentTime + 0.001 }
        guard shown.count > 1 else { return [] }
        return zip(shown, shown.dropFirst()).compactMap { p, q in
            guard q.time - p.time <= 0.06 else { return nil }
            return OverlayLine(shape: .segment(from: p.head, to: q.head), color: .orange,
                               dashed: !(p.found && q.found), width: 2)
        }
    }

    func loadThumbnails() {
        curves = analysis.map { MetricCurve.curves($0, poses: poses) } ?? []
        loadClubTrail()
        loadTopClub()
        thumbnailTask?.cancel()
        thumbnails = [:]
        guard let marks = analysis?.positions.sorted(by: { $0.position < $1.position }) else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 240)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 240)
        thumbnailTask = Task { [weak self] in
            for mark in marks {
                let time = CMTime(seconds: max(0, mark.time), preferredTimescale: 600)
                guard let (image, _) = try? await generator.image(at: time) else { continue }
                guard !Task.isCancelled else { return }
                self?.thumbnails[mark.position] = UIImage(cgImage: image)
            }
        }
    }

    func togglePlay() {
        stopGuide()
        if player.rate != 0 {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.05 { seek(to: 0) }
            player.rate = rate
        }
        isPlaying = player.rate != 0
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        if player.rate != 0 { player.rate = newRate }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(frames: Int) {
        stopGuide()
        player.pause()
        isPlaying = false
        seek(to: min(max(0, currentTime + Double(frames) * frameDuration), duration))
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// A scrub by the user (slider, curves): ends a guided replay.
    func scrub(to seconds: Double) {
        stopGuide()
        pause()
        seek(to: seconds)
    }

    // MARK: Guided replay

    /// Plays the swing slowly, stopping at setup, the top, just before impact
    /// and the finish. At each stop the frame is zoomed in on what matters
    /// there and the worst fault (or a pass) is shown and, with `voice`, said.
    func startGuide(language: CoachLanguage, voice: Bool) {
        stopGuide()
        guard let a = analysis else { return }
        let stops = SwingGuide.stops(a)
        guard !stops.isEmpty else { return }
        guiding = true
        if voice {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let url = recording.videoURL
        guideTask = Task { [weak self] in
            for (i, stop) in stops.enumerated() {
                guard let self, !Task.isCancelled else { return }
                self.guideStop = nil
                self.guideZoom = nil
                if i == 0 {
                    self.player.pause()
                    self.seek(to: stop.time)
                } else {
                    // Slow to the next stop; the follow-through a little faster.
                    let rate: Float = stop.stage == .finish ? 0.5 : 0.25
                    self.player.rate = rate
                    self.isPlaying = true
                    var last = self.currentTime, lastMoved = Date()
                    while self.currentTime < stop.time - 0.004 {
                        try? await Task.sleep(for: .milliseconds(15))
                        if Task.isCancelled { return }
                        if self.player.rate == 0 { break }
                        if self.currentTime > last + 0.0005 {
                            last = self.currentTime
                            lastMoved = Date()
                        } else if Date().timeIntervalSince(lastMoved) > 0.4 {
                            // Playback is not moving (it can stall with no audio
                            // output): step through the frames by seeking instead.
                            self.player.pause()
                            var t = self.currentTime
                            while t < stop.time - 0.004 {
                                t = min(stop.time, t + Double(rate) / 30)
                                self.seek(to: t)
                                try? await Task.sleep(for: .milliseconds(33))
                                if Task.isCancelled { return }
                            }
                            break
                        }
                    }
                    self.player.pause()
                    self.seek(to: stop.time)
                }
                self.isPlaying = false
                self.guideStop = stop
                let shown = Date()
                let said = SwingGuide.caption(stop, a.handedness, language).said
                if voice { self.say(said, language) }
                // Long enough to read it; longer while it is being said, but
                // never stuck if the speech never reports that it finished.
                let readTime = 3.0
                let sayTime = voice ? Double(said.count) * (language == .zh ? 0.32 : 0.09) + 1.5 : 0
                if let focus = stop.focus {
                    let zoom = await Self.zoom(url, time: stop.time, focus: focus, bodyHeight: a.bodyHeight)
                    if Task.isCancelled { return }
                    self.guideZoom = zoom
                }
                while !Task.isCancelled {
                    let elapsed = Date().timeIntervalSince(shown)
                    if elapsed >= readTime, !self.speech.isSpeaking || elapsed >= max(readTime, sayTime) { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            self?.guiding = false
        }
    }

    func stopGuide() {
        guard guiding || guideTask != nil else { return }
        guideTask?.cancel()
        guideTask = nil
        speech.stopSpeaking(at: .immediate)
        player.pause()
        isPlaying = false
        guiding = false
        guideStop = nil
        guideZoom = nil
    }

    private func say(_ text: String, _ language: CoachLanguage) {
        speech.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language.speechCode }
        utterance.voice = voices.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: language.speechCode)
        speech.speak(utterance)
    }

    /// A square cut of the frame at `time`, about half a body height across,
    /// centred on `focus` (normalized).
    nonisolated static func zoom(_ url: URL, time: TimeInterval, focus: CGPoint, bodyHeight: Double) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let (frame, _) = try? await generator.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600))
        else { return nil }
        let w = CGFloat(frame.width), h = CGFloat(frame.height)
        let side = min(max(CGFloat(bodyHeight) * 0.55 * h, 80), min(w, h))
        var rect = CGRect(x: focus.x * w - side / 2, y: focus.y * h - side / 2, width: side, height: side)
        rect.origin.x = min(max(0, rect.origin.x), w - side)
        rect.origin.y = min(max(0, rect.origin.y), h - side)
        return frame.cropping(to: rect.integral).map { UIImage(cgImage: $0) }
    }

    func jump(to position: PPosition) {
        stopGuide()
        guard let mark = analysis?.mark(position) else { return }
        pause()
        seek(to: mark.time)
    }
}

/// The club head at the top, cut out of the video frame and enlarged.
struct TopClub {
    let image: UIImage
    let reading: ClubfaceReading

    static func make(_ frame: CGImage, analysis: SwingAnalysis) -> TopClub? {
        guard let luma = LumaFrame(cgImage: frame, time: 0),
              let reading = ClubfaceEstimator.reading(analysis, frame: luma) else { return nil }
        let W = CGFloat(frame.width), H = CGFloat(frame.height)
        let side = CGFloat(reading.zoom) * H
        let size = 360
        let s = CGFloat(size) / side
        guard side > 4, let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .high
        // Put the head in the middle (the context's y axis points up).
        let hx = reading.head.x * W, hy = reading.head.y * H
        let half = CGFloat(size) / 2
        context.draw(frame, in: CGRect(x: half - hx * s, y: half - (H - hy) * s, width: W * s, height: H * s))
        guard let cut = context.makeImage() else { return nil }
        return TopClub(image: UIImage(cgImage: cut), reading: reading)
    }
}

/// The enlarged club head at the top, with the lead forearm's angle drawn
/// through it (yellow) and the leading edge as read from the picture (red).
struct TopClubInset: View {
    let club: TopClub
    let handedness: Handedness
    let language: CoachLanguage
    private var L: Loc { Loc(lang: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Image(uiImage: club.image)
                    .resizable()
                    .interpolation(.high)
                Canvas { context, size in
                    func draw(_ degrees: Double, _ color: Color, dashed: Bool) {
                        let a = degrees * .pi / 180, r = size.width * 0.48
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        var path = Path()
                        path.move(to: CGPoint(x: c.x - r * cos(a), y: c.y + r * sin(a)))
                        path.addLine(to: CGPoint(x: c.x + r * cos(a), y: c.y - r * sin(a)))
                        context.stroke(path, with: .color(color.opacity(0.8)),
                                       style: StrokeStyle(lineWidth: 2, dash: dashed ? [6, 4] : []))
                    }
                    if let arm = club.reading.forearmAngle { draw(arm, .yellow, dashed: true) }
                    if let edge = club.reading.edgeAngle, club.reading.elongation >= ClubfaceEstimator.minElongation {
                        draw(edge, .red, dashed: false)
                    }
                }
            }
            .frame(width: 150, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(verdictText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
            Text(L("Yellow: \(handedness == .right ? "left" : "right") forearm. Leading edge parallel = square, more upright (toe down) = open, flatter (face to sky) = closed.",
                   "黄线：\(handedness == .right ? "左" : "右")前臂。杆面前缘与它平行 = 正；更竖直（趾朝下）= 开；更平（杆面朝天）= 关。"))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 150)
        .padding(10)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var verdictText: String {
        switch club.reading.verdict {
        case .open?: return L("Red (estimate): face open", "红线（估计）：杆面偏开")
        case .square?: return L("Red (estimate): face square", "红线（估计）：杆面正")
        case .closed?: return L("Red (estimate): face closed", "红线（估计）：杆面偏关")
        case nil: return L("Clubface at the top: judge by eye", "顶点杆面：请目测判断")
        }
    }
}

struct ReplayView: View {
    @StateObject private var model: ReplayModel
    let handedness: Handedness
    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @State private var handSpeeds = HandSpeedLog.load()
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showTracking") private var showTracking = false
    @AppStorage("showGuides") private var showGuides = true
    @State private var choosingPro = false
    @State private var compareWith: ProReference?
    @State private var panel: Panel = .findings
    @AppStorage("guideVoice") private var guideVoice = true

    private enum Panel: Hashable { case findings, curves }

    init(recording: Recording, handedness: Handedness) {
        _model = StateObject(wrappedValue: ReplayModel(recording: recording))
        self.handedness = handedness
    }

    private var L: Loc { Loc(lang: language) }

    private var lines: [OverlayLine] {
        guard showGuides, let a = model.analysis, let address = a.address else { return [] }
        var lines = OverlayLine.reference(address: address, angle: a.angle, handedness: a.handedness,
                                          ball: a.effectiveBall, aspect: CGFloat(a.aspect))
        if let box = OverlayLine.headBox(HeadBox(a), pose: model.currentPose, time: model.currentTime,
                                         freeAfter: HeadBox.freeAfter(a)) {
            lines.append(box)
        }
        if a.angle == .downTheLine, let spine = OverlayLine.spine(model.currentPose) { lines.append(spine) }
        lines += model.clubTrailLines
        if let p = model.currentPosition, let reading = a.shaft(p) {
            lines.append(p == .p4 ? .clubAtTop(reading, analysis: a) : .shaft(reading, analysis: a))
        }
        // The room for the hands: at setup and coming into impact.
        let t = model.currentTime
        let intoImpact = SwingMetric.gripKnee.shows(at: t, a) && t > a.takeawayTime && t <= (a.mark(.p7)?.time ?? t) + 0.05
        let atSetup = t >= a.startTime - 0.3 && t <= a.takeawayTime
        if intoImpact || atSetup || model.guideStop?.stage == .setup || model.guideStop?.stage == .preImpact {
            lines += OverlayLine.gripKnee(model.currentPose, analysis: a)
        }
        if let window = a.armTriangleWindow, window.contains(model.currentTime) {
            if let triangle = OverlayLine.armTriangle(model.currentPose) { lines.append(triangle) }
            if let arm = OverlayLine.leadArm(model.currentPose, handedness: a.handedness) { lines.append(arm) }
            if let line = OverlayLine.shoulderLine(model.currentPose, handedness: a.handedness) { lines.append(line) }
            if let forearm = OverlayLine.trailForearm(model.currentPose, handedness: a.handedness) { lines.append(forearm) }
        }
        return lines
    }

    var body: some View {
        VStack(spacing: 0) {
            video
                .frame(minHeight: 320, maxHeight: .infinity)

            VStack(spacing: 12) {
                if model.analyses.count > 1 {
                    Picker(L("Swing", "挥杆"), selection: $model.selected) {
                        ForEach(model.analyses.indices, id: \.self) { i in
                            Text(L("Swing \(i + 1)", "第 \(i + 1) 杆")).tag(i)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }
                if let analysis = model.analysis {
                    PositionStrip(model: model, analysis: analysis, language: language)
                }
                PositionSlider(model: model)
                    .padding(.horizontal)
                transport
                if let analysis = model.analysis, model.guiding {
                    GuidePanel(model: model, analysis: analysis, language: language, voice: $guideVoice)
                        .frame(height: 216)
                } else if let analysis = model.analysis {
                    VStack(spacing: 8) {
                        Picker(L("Show", "显示"), selection: $panel) {
                            Text(L("Checks", "问题")).tag(Panel.findings)
                            Text(L("Curves", "数据曲线")).tag(Panel.curves)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        switch panel {
                        case .findings:
                            FindingsList(analysis: analysis, language: language,
                                         handSpeed: handSpeeds.speed(for: analysis.id)) { model.scrub(to: $0) }
                        case .curves:
                            MetricStrip(model: model, analysis: analysis, language: language)
                        }
                    }
                    .frame(height: 216)
                } else {
                    Text(L("No swing analysis for this video.", "这个视频没有挥杆分析。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.bottom)
                }
            }
            .padding(.top, 12)
            .background(Color(uiColor: .systemBackground))
            .layoutPriority(1)
        }
        .background(Color.black)
        .navigationTitle(L("Replay", "回放"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        // The system bar background, so the title does not sit on the video.
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if model.analysis != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.pause()
                        choosingPro = true
                    } label: {
                        Label(L("Compare with a pro", "和职业对比"), systemImage: "rectangle.split.2x1")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showGuides.toggle() } label: {
                    Label(showGuides ? L("Hide guide lines", "关掉指示线") : L("Show guide lines", "显示指示线"),
                          systemImage: showGuides ? "eye" : "eye.slash")
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(L("Delete", "删除"), systemImage: "trash")
                }
            }
        }
        .confirmationDialog(L("Delete this swing?", "删除这一杆？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Delete", "删除"), role: .destructive) {
                model.player.pause()
                model.recording.delete()
                dismiss()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("The video and its analysis are removed from this phone. This can't be undone.",
                   "视频和分析会从手机上删除，无法恢复。"))
        }
        .sheet(isPresented: $choosingPro) {
            NavigationStack {
                ProLibraryView(myAngle: model.analysis?.angle) { pro in
                    choosingPro = false
                    compareWith = pro
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Cancel", "取消")) { choosingPro = false }
                    }
                }
            }
        }
        .navigationDestination(item: $compareWith) { pro in
            if let compare = CompareModel(mine: model.recording, swing: model.selected, pro: pro) {
                CompareView(model: compare, proName: pro.info.name)
            } else {
                ContentUnavailableView(L("Can't compare", "无法对比"), systemImage: "exclamationmark.triangle",
                                       description: Text(L("One of the swings has too few positions.",
                                                           "其中一杆找到的位置太少。")))
            }
        }
        .onDisappear { model.stopGuide(); model.player.pause() }
        .preferredColorScheme(.dark)
    }

    private var video: some View {
        ZStack(alignment: .topLeading) {
            PlayerLayerView(player: model.player)
            SkeletonOverlay(pose: model.currentPose, imageSize: model.imageSize, fit: .fit,
                            handTrail: showGuides ? model.handTrail : [], lines: lines,
                            ball: showGuides ? model.ball : nil,
                            marked: model.analysis?.angle == .faceOn ? model.analysis?.handedness.leadHip : nil)
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let p = mapFromView(location, imageSize: model.imageSize, viewSize: geo.size, fit: .fit)
                        guard (0...1).contains(p.x), (0...1).contains(p.y), !model.analyses.isEmpty else { return }
                        model.setBall(p)
                    }
            }
        }
        // Readouts sit at the bottom of the video: on newer iOS the title bar
        // floats over the top of it and would hide them.
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 8) {
                if showTracking {
                    MetricsHUD(pose: model.currentPose, imageSize: model.imageSize, handedness: handedness,
                               captureFPS: 0, poseFPS: 0, language: language)
                }
                if let p = model.currentPosition {
                    Text("\(p.label) · \(p.title(language))")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .glass(in: Capsule())
                }
            }
            .padding(10)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            if model.guiding {
                if let zoom = model.guideZoom, let stop = model.guideStop {
                    GuideZoomInset(image: zoom, title: stop.stage.title(language))
                        .padding(10)
                        .allowsHitTesting(false)
                        .transition(.scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity))
                }
            } else if model.currentPosition == .p4, let club = model.topClub {
                TopClubInset(club: club, handedness: model.analysis?.handedness ?? handedness, language: language)
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Menu {
                Picker(L("Speed", "速度"), selection: Binding(get: { model.rate }, set: { model.setRate($0) })) {
                    Text("1/8×").tag(Float(0.125))
                    Text("1/4×").tag(Float(0.25))
                    Text("1/2×").tag(Float(0.5))
                    Text("1×").tag(Float(1))
                }
            } label: {
                Text(speedLabel)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(width: 58, height: 34)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
            Spacer()
            Button { model.step(frames: -1) } label: { Image(systemName: "backward.frame.fill") }
                .accessibilityLabel(L("Back one frame", "后退一帧"))
            Spacer()
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 34))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 58, height: 58)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(model.isPlaying ? L("Pause", "暂停") : L("Play", "播放"))
            Spacer()
            Button { model.step(frames: 1) } label: { Image(systemName: "forward.frame.fill") }
                .accessibilityLabel(L("Forward one frame", "前进一帧"))
            Spacer()
            Button {
                if model.guiding {
                    model.stopGuide()
                } else {
                    model.startGuide(language: language, voice: guideVoice)
                }
            } label: {
                Image(systemName: model.guiding ? "stop.fill" : "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 58, height: 34)
                    .background(model.guiding ? Color.accentColor.opacity(0.3) : Color(uiColor: .tertiarySystemFill),
                                in: Capsule())
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(model.analysis == nil)
            .accessibilityLabel(model.guiding ? L("Stop guided replay", "停止引导回放") : L("Guided replay", "引导回放"))
        }
        .font(.title2)
        .foregroundStyle(.primary)
        .padding(.horizontal, 24)
    }

    private var speedLabel: String {
        switch model.rate {
        case 0.125: return "1/8×"
        case 0.25: return "1/4×"
        case 0.5: return "1/2×"
        default: return "1×"
        }
    }
}

/// P1–P10 as thumbnails. The border shows the worst check result at that position.
struct PositionStrip: View {
    @ObservedObject var model: ReplayModel
    let analysis: SwingAnalysis
    let language: CoachLanguage

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(analysis.positions.sorted { $0.position < $1.position }, id: \.position) { mark in
                        Button { model.jump(to: mark.position) } label: { tile(mark.position) }
                            .buttonStyle(.plain)
                            .id(mark.position)
                            .accessibilityLabel("\(mark.position.label), \(mark.position.title(language))")
                    }
                }
                .padding(.horizontal)
            }
            .onChange(of: model.currentPosition) { _, p in
                guard let p else { return }
                withAnimation { proxy.scrollTo(p, anchor: .center) }
            }
        }
        .frame(height: 104)
    }

    private func tile(_ p: PPosition) -> some View {
        let isCurrent = model.currentPosition == p
        let severity = model.severity(at: p)
        let border: Color = severity.map { $0 == .ok ? Color.green.opacity(0.6) : Theme.color($0) }
            ?? .clear
        return VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let image = model.thumbnails[p] {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(Color(uiColor: .tertiarySystemFill))
                            .overlay(ProgressView().controlSize(.small))
                    }
                }
                .frame(width: 54, height: 72)
                .clipped()
                Text(p.label)
                    .font(.system(size: 10, weight: .heavy))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isCurrent ? Color.white : border, lineWidth: isCurrent ? 2.5 : 1.5))
            Text(p.short(language))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isCurrent ? .white : .secondary)
                .lineLimit(1)
                .frame(width: 60)
        }
    }
}

/// The scrubber, with a tick for each P position of the selected swing.
struct PositionSlider: View {
    @ObservedObject var model: ReplayModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let inset: CGFloat = 14
                let width = max(geo.size.width - inset * 2, 1)
                ForEach(model.analysis?.positions ?? [], id: \.position) { mark in
                    let x = inset + width * CGFloat(mark.time / max(model.duration, 0.01))
                    Capsule()
                        .fill(mark.position == .p4 || mark.position == .p7 ? Color.yellow : .secondary)
                        .frame(width: 2, height: 8)
                        .position(x: x, y: geo.size.height / 2)
                }
            }
            .frame(height: 8)
            Slider(value: Binding(get: { model.currentTime }, set: { model.scrub(to: $0) }),
                   in: 0...max(model.duration, 0.01))
        }
    }
}

/// Every check that ran on the swing, faults first. Tap one to jump to it.
struct FindingsList: View {
    let analysis: SwingAnalysis
    let language: CoachLanguage
    /// Hand speed from the Apple Watch (m/s).
    var handSpeed: Double?
    let seek: (Double) -> Void

    private var L: Loc { Loc(lang: language) }

    private var sorted: [Finding] {
        analysis.findings.sorted {
            $0.severity != $1.severity ? $0.severity > $1.severity : $0.check.priority < $1.check.priority
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                summary
                ForEach(sorted) { finding in
                    Button {
                        if let p = finding.position, let mark = analysis.mark(p) { seek(mark.time) }
                    } label: {
                        row(finding)
                    }
                    .buttonStyle(.plain)
                }
                if analysis.angle == .downTheLine, analysis.effectiveBall == nil {
                    Label(L("Tap the ball in the video to draw the shaft-plane line.", "在视频里点一下球，画出杆身平面线。"),
                          systemImage: "hand.tap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    private var summary: some View {
        let faults = analysis.faults.count
        return HStack(spacing: 8) {
            Text(faults == 0 ? L("No faults", "没有问题") : L("\(faults) to work on", "\(faults) 个问题"))
                .font(.headline)
                .foregroundStyle(faults == 0 ? Color.green : .primary)
            Spacer()
            Chip(text: analysis.angle.name(language))
            if let mode = analysis.mode {
                Chip(text: mode.short(language), color: .yellow.opacity(0.3))
            } else if let tempo = analysis.tempo {
                Chip(text: String(format: L("Tempo %.1f:1", "节奏 %.1f:1"), tempo))
            }
            if let handSpeed {
                Chip(text: L("Hands ", "手速 ") + SpeedUnit.text(handSpeed, language))
            }
            if let back = analysis.backswingSeconds, let down = analysis.downswingSeconds {
                Chip(text: String(format: "%.2fs / %.2fs", back, down))
            }
        }
    }

    private func row(_ f: Finding) -> some View {
        let h = analysis.handedness
        let color = Theme.color(f.severity)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: Theme.symbol(f.severity))
                .foregroundStyle(color)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(Phrases.checkName(f.check, h, language)).font(.subheadline.bold())
                if f.isFault {
                    Text(Phrases.fault(f, h, language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Phrases.value(f, language))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(f.isFault ? color : .secondary)
                if let p = f.position { Text(p.label).font(.caption2.weight(.bold)).foregroundStyle(.secondary) }
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// AVPlayerLayer with aspect-fit, so the overlay can map joints exactly.
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {}

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
