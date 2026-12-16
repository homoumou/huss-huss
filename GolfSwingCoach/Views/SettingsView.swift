import SwiftUI

/// All settings in one sheet. Values live in @AppStorage, so the camera
/// screen picks up changes straight away.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("handedness") private var handedness: Handedness = .right
    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @AppStorage("cameraAngle") private var angleSetting: CameraAngleSetting = .auto
    @AppStorage("maxFaults") private var maxFaults = 1
    @AppStorage("focusCheck") private var focusCheck = ""
    @AppStorage("speakTempo") private var speakTempo = false
    @AppStorage("trailElbowCheck") private var trailElbowCheck = false
    @AppStorage("saveSwings") private var saveSwings = true
    @AppStorage("frontCamera") private var frontCamera = false
    @AppStorage("showTracking") private var showTracking = false
    @AppStorage("autoDark") private var autoDark = true
    @AppStorage("headphoneControl") private var headphoneControl = true
    @AppStorage("watchHandSpeed") private var watchHandSpeed = true
    @AppStorage("speakHandSpeed") private var speakHandSpeed = true
    @AppStorage("ballX") private var ballX = -1.0
    @AppStorage("ballY") private var ballY = -1.0

    private var L: Loc { Loc(lang: language) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("Language", "语言"), selection: $language) {
                        ForEach(CoachLanguage.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                } header: {
                    Text(L("Language (screen and voice)", "语言（画面和语音）"))
                }

                Section(L("Golfer", "球手")) {
                    Picker(L("Golfer", "球手"), selection: $handedness) {
                        Text(L("Right-handed", "右手")).tag(Handedness.right)
                        Text(L("Left-handed", "左手")).tag(Handedness.left)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Picker(L("Camera angle", "拍摄角度"), selection: $angleSetting) {
                        ForEach(CameraAngleSetting.allCases) { Text($0.name(language)).tag($0) }
                    }
                    Toggle(L("Front camera", "前置摄像头"), isOn: $frontCamera)
                    if ballX >= 0 {
                        Button(L("Clear ball mark", "清除球的位置"), role: .destructive) {
                            ballX = -1
                            ballY = -1
                        }
                    }
                } header: {
                    Text(L("Camera", "摄像头"))
                } footer: {
                    Text(L("Tap the ball on the camera screen to draw the shaft-plane line.",
                           "在相机画面上点一下球，就会画出杆身平面线。"))
                }

                Section(L("Feedback", "反馈")) {
                    Picker(L("Faults per swing", "每杆说几个问题"), selection: $maxFaults) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                    }
                    .pickerStyle(.segmented)
                    Picker(L("Focus", "专项练习"), selection: $focusCheck) {
                        Text(L("All checks", "全部检查")).tag("")
                        ForEach(CheckID.allCases) { check in
                            Text(Phrases.checkName(check, handedness, language)).tag(check.rawValue)
                        }
                    }
                    Toggle(L("Speak tempo", "报节奏"), isOn: $speakTempo)
                    Toggle(Phrases.checkName(.trailElbow, handedness, language), isOn: $trailElbowCheck)
                }

                Section {
                    Toggle(L("AirPods press: start / stop", "AirPods 按一下：开始 / 停止检测"), isOn: $headphoneControl)
                } header: {
                    Text(L("Headphones", "耳机"))
                } footer: {
                    Text(L("Press the AirPods stem to start or stop swing detection; the coach says which. While this is on the app keeps the audio (music from other apps stops) and the phone does not lock on the camera screen, so a press can reach the app.",
                           "按一下 AirPods 柄就开始或停止检测，会语音告诉你。开着这个选项时 App 会占用音频（其他 App 的音乐会停止），相机画面也不会自动锁屏，这样按键才能传到 App。"))
                }

                Section {
                    Toggle(L("Hand speed from the watch", "用手表测手速"), isOn: $watchHandSpeed)
                    Toggle(L("Speak hand speed", "报手速"), isOn: $speakHandSpeed)
                        .disabled(!watchHandSpeed)
                } header: {
                    Text("Apple Watch")
                } footer: {
                    Text(L("Wear the watch on your lead wrist (the left for a right-handed golfer) with huss huss installed on it. When detection starts, the watch starts a golf workout and measures your lead hand's top speed in each downswing; it stops with detection. The trend is in Swings.",
                           "手表戴在引导手（右手球员是左手），并装上 huss huss。开始检测时手表会自动开始一个高尔夫体能训练，测每次下杆时引导手的最高速度；停止检测时一起停止。趋势在「记录」里看。"))
                }

                Section {
                    Toggle(L("Dark screen while coaching", "打球时自动黑屏"), isOn: $autoDark)
                } header: {
                    Text(L("Battery and heat", "省电和发热"))
                } footer: {
                    Text(L("After 15 s without a touch the screen goes dark; detection and voice go on. In standby the camera also turns off. Detection turns itself off after 5 minutes without a swing. Tap to wake the screen.",
                           "15 秒没碰屏幕就变黑，检测和语音照常工作；待机时连相机也关掉。5 分钟没有挥杆，检测会自动关闭。轻点一下就亮。"))
                }

                Section(L("Recording", "记录")) {
                    Toggle(L("Save every swing", "保存每一杆"), isOn: $saveSwings)
                    Toggle(L("Show tracking details", "显示追踪数据"), isOn: $showTracking)
                }

                Section(L("Filming", "拍摄方法")) {
                    Label(L("Behind: phone at hand height, on the line between your toes and the ball, aimed at the target.",
                            "身后：手机放在手的高度，在脚尖和球之间往后延长的线上，对着目标方向。"),
                          systemImage: "arrow.up.forward")
                    Label(L("Face-on: phone at hand height, square to your chest, ball in the middle.",
                            "正面：手机放在手的高度，正对胸口，球在画面中间。"),
                          systemImage: "person.fill")
                }
                .font(.footnote)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(L("Settings", "设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done", "完成")) { dismiss() }
                }
            }
        }
        .tint(Theme.bright)
        .preferredColorScheme(.dark)
    }
}
