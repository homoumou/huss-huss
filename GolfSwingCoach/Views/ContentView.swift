import AVFoundation
import SwiftUI

/// Screens pushed on the main navigation stack.
enum Route: Hashable {
    case swings
    case replay(Recording)
    case pros
}

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var coach = CoachController()
    @StateObject private var watch = WatchLink()

    @AppStorage("handedness") private var handedness: Handedness = .right
    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @AppStorage("cameraAngle") private var angleSetting: CameraAngleSetting = .auto
    @AppStorage("trainingMode") private var trainingMode: TrainingMode = .fullSwing
    @AppStorage("maxFaults") private var maxFaults = 1
    @AppStorage("focusCheck") private var focusCheck = ""
    @AppStorage("speakTempo") private var speakTempo = false
    @AppStorage("trailElbowCheck") private var trailElbowCheck = false
    @AppStorage("saveSwings") private var saveSwings = true
    @AppStorage("frontCamera") private var frontCamera = false
    @AppStorage("showTracking") private var showTracking = false
    /// Reference lines, hand trail and ball ring (the skeleton stays).
    @AppStorage("showGuides") private var showGuides = true
    @AppStorage("ballX") private var ballX = -1.0
    @AppStorage("ballY") private var ballY = -1.0
    @AppStorage("autoDark") private var autoDark = true
    @AppStorage("headphoneControl") private var headphoneControl = true
    @AppStorage("watchHandSpeed") private var watchHandSpeed = true
    @AppStorage("speakHandSpeed") private var speakHandSpeed = true
    @Environment(\.scenePhase) private var scenePhase

    @State private var handTrail: [CGPoint] = []
    @State private var trailTimes: [TimeInterval] = []
    @State private var path: [Route] = []
    @State private var showSettings = false
    /// Swing detection is off until you start it (the button, or a press on
    /// the AirPods), to save battery and heat. It turns itself off after
    /// `Standby.idleLimit` with no swing.
    @State private var detecting = false
    /// The latest still address pose, for drawing the checkpoint lines live.
    @State private var liveAddress: BodyPose?

    /// The screen is dark to save battery and heat (coaching goes on).
    @State private var dark = false
    @State private var lastTouch = Date()
    /// Seconds without a touch before the screen goes dark.
    private let darkAfter: TimeInterval = 15

    /// Seconds of hand path to keep on screen.
    private let trailSeconds: TimeInterval = 2

    private var L: Loc { Loc(lang: language) }
    /// The ball you tapped, if any.
    private var ball: CGPoint? { ballX >= 0 ? CGPoint(x: ballX, y: ballY) : nil }
    /// The tapped ball, else the one found in the picture.
    private var shownBall: CGPoint? { ball ?? camera.detectedBall ?? coach.lastAnalysis?.estimatedBall }
    private var mirrored: Bool { camera.position == .front }
    private var aspect: CGFloat {
        camera.imageSize.height > 0 ? camera.imageSize.width / camera.imageSize.height : 9.0 / 16.0
    }

    private var coachConfig: CoachConfig {
        CoachConfig(handedness: handedness, angleSetting: angleSetting, saveSwings: saveSwings, ball: ball,
                    mode: trainingMode)
    }

    private var feedbackSettings: FeedbackSettings {
        var enabled = CheckID.defaultEnabled
        if trailElbowCheck { enabled.insert(.trailElbow) }
        return FeedbackSettings(maxFaults: maxFaults, focus: CheckID(rawValue: focusCheck),
                                speakTempo: speakTempo, enabledChecks: enabled)
    }

    /// Watch for address while detection is on and this screen is in front.
    private var shouldCoach: Bool { camera.status == .running && detecting && path.isEmpty }

    /// Standby: the camera only runs while the screen is awake, for framing.
    private var cameraRuns: Bool {
        Standby.cameraRuns(detecting: detecting, screenAwake: !dark, onCameraScreen: path.isEmpty)
    }

    private var keepsPhoneAwake: Bool {
        Standby.keepsPhoneAwake(detecting: detecting, headphoneControl: headphoneControl, onCameraScreen: path.isEmpty)
    }

    private var referenceAddress: BodyPose? { liveAddress ?? coach.lastAnalysis?.address }

    private var liveAngle: CameraAngle {
        if let fixed = angleSetting.fixedAngle { return fixed }
        return referenceAddress.map { CameraAngleClassifier.classify($0, aspect: aspect) } ?? .unknown
    }

    private var liveLines: [OverlayLine] {
        guard showGuides, let address = referenceAddress else { return [] }
        var lines = OverlayLine.reference(address: address, angle: liveAngle, handedness: handedness,
                                          ball: shownBall, aspect: aspect)
        if let box = OverlayLine.headBox(HeadBox(address: address, aspect: aspect), pose: camera.pose) {
            lines.append(box)
        }
        if liveAngle == .downTheLine, let spine = OverlayLine.spine(camera.pose) { lines.append(spine) }
        if liveAngle == .downTheLine, let triangle = OverlayLine.liveArmTriangle(camera.pose) { lines.append(triangle) }
        return lines
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color.black.ignoresSafeArea()
                // Dark: nothing is drawn, so the phone does less work.
                if !dark {
                    CameraPreview(session: camera.session, isRunning: camera.status == .running, position: camera.position)
                        .ignoresSafeArea()
                    SkeletonOverlay(pose: camera.pose, imageSize: camera.imageSize, fit: .fill,
                                    handTrail: showGuides ? handTrail : [],
                                    lines: liveLines, ball: showGuides ? shownBall : nil,
                                    marked: liveAngle == .faceOn ? handedness.leadHip : nil)
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                        .ignoresSafeArea()
                    ballTapLayer.ignoresSafeArea()
                }

                VStack(spacing: 10) {
                    topBar
                    modeMenu
                    if showTracking {
                        HStack {
                            MetricsHUD(pose: camera.pose, imageSize: camera.imageSize, handedness: handedness,
                                       captureFPS: camera.captureFPS, poseFPS: camera.poseFPS, language: language)
                            Spacer()
                        }
                        .padding(.horizontal)
                    }
                    Spacer()
                    if !coach.lastPhrases.isEmpty {
                        LastSwingCard(phrases: coach.lastPhrases, analysis: coach.lastAnalysis, language: language,
                                      handSpeed: coach.lastHandSpeed, canReplay: camera.lastRecording != nil)
                            .onTapGesture { openLastSwing() }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    statusMessage
                    controls
                }
                .animation(.spring(duration: 0.35), value: coach.lastPhrases)

                if dark { darkScreen }
            }
            .simultaneousGesture(TapGesture().onEnded { lastTouch = Date() })
            .statusBarHidden(dark)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .swings: RecordingsView(path: $path)
                case .replay(let recording): ReplayView(recording: recording, handedness: handedness)
                case .pros: ProLibraryView()
                }
            }
            .navigationTitle(L("Camera", "相机"))
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .presentationDetents([.medium, .large])
            }
        }
        .tint(Theme.bright)
        .onAppear {
            coach.language = language
            coach.settings = feedbackSettings
            coach.speakHandSpeed = speakHandSpeed
            watch.activate()
            camera.start(position: frontCamera ? .front : .back)
            camera.setCapturing(cameraRuns)
            coach.voice.setRemoteControl(headphoneControl, paused: !detecting)
            UIApplication.shared.isIdleTimerDisabled = keepsPhoneAwake
        }
        .onDisappear {
            coach.voice.setRemoteControl(false, paused: !detecting)
            UIApplication.shared.isIdleTimerDisabled = false
            if camera.isCoaching {
                camera.stopCoaching()
                coach.coachingStopped(announce: false)
            }
            camera.stop()
            setDark(false)
        }
        .onChange(of: shouldCoach) { _, _ in
            syncCoaching(announce: false)
        }
        .onChange(of: cameraRuns) { _, on in camera.setCapturing(on) }
        .onChange(of: keepsPhoneAwake) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onChange(of: scenePhase) { _, phase in if phase != .active { setDark(false) } }
        .onChange(of: autoDark) { _, on in if !on { setDark(false) } }
        .onChange(of: showSettings) { _, _ in lastTouch = Date() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            // Dark both while detecting and in standby (where it also stops the camera).
            if autoDark, path.isEmpty, camera.status == .running, !dark, !showSettings,
               now.timeIntervalSince(lastTouch) >= darkAfter {
                setDark(true)
            }
            if Standby.shouldTurnOff(detecting: shouldCoach, lastActivity: coach.lastActivity, now: now) {
                setDetecting(false, idle: true)
            }
        }
        .onChange(of: camera.pose) { _, pose in
            updateTrail(pose)
            if camera.detectorPhase == .address, let pose { liveAddress = pose }
        }
        .onChange(of: coachConfig) { _, config in camera.updateCoachConfig(config) }
        .onChange(of: trainingMode) { _, mode in
            handTrail.removeAll()
            trailTimes.removeAll()
            if camera.isCoaching { coach.trainingModeChanged(mode, announce: true) }
        }
        .onChange(of: feedbackSettings) { _, settings in coach.settings = settings }
        .onChange(of: language) { _, lang in coach.language = lang }
        .onChange(of: headphoneControl) { _, on in coach.voice.setRemoteControl(on, paused: !detecting) }
        .onChange(of: detecting) { _, on in
            coach.voice.setRemotePaused(!on)
            // The watch measures hand speed only while detecting (its workout costs battery).
            if on, watchHandSpeed { watch.start() } else if !on { watch.stop() }
        }
        .onChange(of: watchHandSpeed) { _, on in
            if on, detecting { watch.start() } else if !on { watch.stop() }
        }
        .onChange(of: speakHandSpeed) { _, on in coach.speakHandSpeed = on }
        .onReceive(watch.swings) { swing in
            if watchHandSpeed { coach.handle(swing) }
        }
        .onReceive(coach.voice.remoteCommands) { action in
            // A press on the AirPods: start or stop detection, with a spoken
            // confirmation. The screen stays dark.
            guard camera.status == .running, path.isEmpty else { return }
            switch action {
            case .toggle: setDetecting(!detecting)
            case .play: setDetecting(true)
            case .pause: setDetecting(false)
            }
        }
        .onChange(of: path) { _, path in
            if path.isEmpty { camera.forgetLastRecordingIfDeleted() }
        }
        .onChange(of: frontCamera) { _, front in
            liveAddress = nil
            // The detector restarts on the new camera.
            let wasCoaching = camera.isCoaching
            if wasCoaching { camera.stopCoaching() }
            camera.switchCamera(to: front ? .front : .back)
            if wasCoaching { camera.startCoaching(coachConfig) }
        }
        .onReceive(camera.coachEvents) { coach.handle($0) }
        .preferredColorScheme(.dark)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            CircleIconButton(systemName: frontCamera ? "camera.rotate.fill" : "camera.rotate") { frontCamera.toggle() }
                .accessibilityLabel(L("Switch camera", "切换摄像头"))
            Spacer()
            statusPill
            Spacer()
            CircleIconButton(systemName: showGuides ? "eye" : "eye.slash") { showGuides.toggle() }
                .accessibilityLabel(showGuides ? L("Hide guide lines", "关掉指示线") : L("Show guide lines", "显示指示线"))
            CircleIconButton(systemName: "slider.horizontal.3") { showSettings = true }
                .accessibilityLabel(L("Settings", "设置"))
        }
        .padding(.horizontal)
        .padding(.top, 4)
    }

    /// Full swing or the L-to-L drill (both hands, left only, right only).
    private var modeMenu: some View {
        Menu {
            Picker(L("Training", "训练模式"), selection: $trainingMode) {
                ForEach(TrainingMode.allCases) { Text($0.name(language)).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: trainingMode.grip == nil ? "figure.golf" : "hand.raised.fill")
                Text(trainingMode.name(language))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(trainingMode.isDrill ? .yellow : .white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glass(in: Capsule(), interactive: true)
        }
        .accessibilityLabel(L("Training mode", "训练模式"))
    }

    private var statusPill: some View {
        let (text, color): (String, Color) = camera.isCoaching
            ? (camera.detectorPhase.label(language), camera.detectorPhase.color)
            : (!detecting ? L("Standby", "待机")
                : camera.status == .idle ? L("Starting…", "启动中…") : L("Camera off", "相机未开启"),
               .gray)
        return HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
                .shadow(color: color.opacity(camera.isCoaching ? 0.8 : 0), radius: 4)
            Text(text).font(.subheadline.weight(.semibold))
            if camera.isCoaching, liveAngle != .unknown {
                Text(liveAngle.name(language)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glass(in: Capsule())
        .animation(.easeInOut(duration: 0.2), value: camera.detectorPhase)
    }

    // MARK: Ball

    /// Tap anywhere on the picture to mark the ball (for the shaft-plane line).
    private var ballTapLayer: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { location in
                    var p = mapFromView(location, imageSize: camera.imageSize, viewSize: geo.size, fit: .fill)
                    if mirrored { p.x = 1 - p.x }
                    guard (0...1).contains(p.x), (0...1).contains(p.y) else { return }
                    ballX = Double(p.x)
                    ballY = Double(p.y)
                }
        }
    }

    // MARK: Bottom

    @ViewBuilder private var statusMessage: some View {
        switch camera.status {
        case .denied:
            banner(L("Camera access is off. Turn it on in Settings > huss huss.",
                     "相机权限已关闭，请到 设置 > huss huss 打开。"), icon: "camera.fill")
        case .failed(let message):
            banner(message, icon: "exclamationmark.triangle.fill")
        default:
            if camera.isThrottled {
                banner(L("The phone is hot, so the camera dropped to 60 fps.", "手机发热，相机已降到 60 fps。"),
                       icon: "thermometer.high")
            } else if !detecting {
                banner(headphoneControl
                       ? L("Standby. Tap Start, or press your AirPods, to detect swings. The camera turns off when the screen goes dark.",
                           "待机中。点「开始」或按一下 AirPods 开始检测。黑屏后相机会关闭以省电。")
                       : L("Standby. Tap Start to detect swings. The camera turns off when the screen goes dark.",
                           "待机中。点「开始」开始检测。黑屏后相机会关闭以省电。"),
                       icon: "power.circle.fill")
            } else if camera.pose == nil && camera.status == .running {
                banner(L("Film from behind at hand height, or face-on. Your whole body must be in the picture.",
                         "从身后（手的高度）或正面拍摄，全身都要在画面里。"), icon: "figure.golf")
            } else if shownBall == nil, liveAngle == .downTheLine, camera.detectorPhase == .settingUp {
                banner(L("Set up to the ball and it is found by itself, or tap it.", "站好准备姿势会自动找到球，也可以点一下球。"),
                       icon: "hand.tap.fill")
            }
        }
    }

    private func banner(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 12)
            .padding(.horizontal)
    }

    private var controls: some View {
        HStack(alignment: .center) {
            sideButton(icon: "film.stack", label: L("Swings", "记录")) { path.append(.swings) }

            Spacer()

            Button { setDetecting(!detecting) } label: {
                VStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                        RoundedRectangle(cornerRadius: detecting ? 8 : 33, style: .continuous)
                            .fill(detecting ? Color.red : Theme.bright)
                            .frame(width: detecting ? 32 : 66, height: detecting ? 32 : 66)
                        if !detecting {
                            Image(systemName: "play.fill").font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(.black.opacity(0.75))
                                .transition(.opacity)
                        }
                    }
                    .frame(width: 82, height: 82)
                    Text(!detecting ? L("Start", "开始") : L("Stop", "停止"))
                        .font(.caption.weight(.medium))
                }
                .animation(.spring(duration: 0.3), value: detecting)
            }
            .foregroundStyle(.white)
            .disabled(camera.status != .running)
            .opacity(camera.status == .running ? 1 : 0.4)
            .accessibilityLabel(!detecting ? L("Start detecting swings", "开始检测挥杆") : L("Stop detecting swings", "停止检测挥杆"))

            Spacer()

            sideButton(icon: "play.fill", label: L("Last swing", "上一杆")) { openLastSwing() }
                .disabled(camera.lastRecording == nil)
                .opacity(camera.lastRecording == nil ? 0.4 : 1)
        }
        .padding(.horizontal, 32)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private func sideButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 52, height: 52)
                    .glass(in: Circle(), interactive: true)
                Text(label).font(.caption2.weight(.medium))
            }
        }
        .foregroundStyle(.white)
    }

    // MARK: Dark screen

    /// Almost black: a small dot in the detector's colour shows it is still
    /// watching. Any tap wakes the screen (and is not taken as a ball tap).
    private var darkScreen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                Spacer()
                if detecting {
                    HStack(spacing: 8) {
                        Circle().fill(camera.detectorPhase.color).frame(width: 8, height: 8)
                        Text(camera.detectorPhase.label(language)).font(.footnote.weight(.semibold))
                    }
                    Text(L("Detecting goes on · tap to wake", "检测照常工作 · 轻点唤醒"))
                        .font(.caption2)
                } else {
                    Text(L("Standby · camera off", "待机 · 相机已关闭")).font(.footnote.weight(.semibold))
                    Text(headphoneControl ? L("Press your AirPods to start · tap to wake", "按一下 AirPods 开始 · 轻点唤醒")
                                          : L("Tap to wake", "轻点唤醒"))
                        .font(.caption2)
                }
            }
            .foregroundStyle(.white.opacity(0.3))
            .padding(.bottom, 40)
        }
        .contentShape(Rectangle())
        .onTapGesture { setDark(false) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(L("Wakes the screen", "唤醒屏幕"))
    }

    private func setDark(_ on: Bool) {
        if !on { lastTouch = Date() }
        guard on != dark else { return }
        dark = on
        handTrail.removeAll()
        trailTimes.removeAll()
        camera.setPoseVisible(!on)
        ScreenDimmer.set(dim: on)
    }

    private func openLastSwing() {
        if let recording = camera.lastRecording { path.append(.replay(recording)) }
    }

    /// Starts or stops detection (button or AirPods), with a spoken confirmation.
    /// - Parameter idle: it turned itself off after a while with no swing.
    private func setDetecting(_ on: Bool, idle: Bool = false) {
        guard on != detecting else { return }
        detecting = on
        syncCoaching(announce: true, idle: idle)
    }

    /// Starts or stops the swing detector to match `shouldCoach`.
    private func syncCoaching(announce: Bool, idle: Bool = false) {
        if shouldCoach, !camera.isCoaching {
            liveAddress = nil
            camera.startCoaching(coachConfig)
            coach.coachingStarted(announce: announce, mode: trainingMode)
        } else if !shouldCoach, camera.isCoaching {
            camera.stopCoaching()
            coach.coachingStopped(announce: announce, idle: idle)
        }
    }

    private func updateTrail(_ pose: BodyPose?) {
        guard let pose, let hands = pose.hands else { return }
        handTrail.append(hands)
        trailTimes.append(pose.time)
        while let first = trailTimes.first, pose.time - first > trailSeconds {
            trailTimes.removeFirst()
            handTrail.removeFirst()
        }
    }
}

/// The feedback from the last swing, large enough to read from the ball.
struct LastSwingCard: View {
    let phrases: [Phrase]
    let analysis: SwingAnalysis?
    let language: CoachLanguage
    var handSpeed: Double?
    var canReplay = false

    private var L: Loc { Loc(lang: language) }

    private var severity: Severity { analysis?.faults.first?.severity ?? .ok }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: Theme.symbol(severity))
                .font(.title2)
                .foregroundStyle(Theme.color(severity))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(L("Last swing", "上一杆")).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let a = analysis {
                        Chip(text: a.angle.name(language))
                        if let tempo = a.tempo { Chip(text: String(format: L("Tempo %.1f:1", "节奏 %.1f:1"), tempo)) }
                    }
                    if let handSpeed { Chip(text: L("Hands ", "手速 ") + SpeedUnit.text(handSpeed, language)) }
                }
                ForEach(Array(phrases.enumerated()), id: \.offset) { _, phrase in
                    Text(phrase.text(language))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if canReplay {
                    Label(L("Tap to replay", "点击回放"), systemImage: "play.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.tint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.horizontal)
    }
}

/// Turns the screen backlight down while the screen is dark, and back to what
/// it was afterwards. (iOS also puts it back when the phone locks.)
@MainActor
enum ScreenDimmer {
    private static var saved: CGFloat?

    static func set(dim: Bool) {
        guard let screen = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.screen
        else { return }
        if dim {
            if saved == nil { saved = screen.brightness }
            screen.brightness = 0.05
        } else if let saved {
            screen.brightness = saved
            self.saved = nil
        }
    }
}
