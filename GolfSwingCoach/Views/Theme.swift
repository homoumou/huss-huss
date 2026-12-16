import SwiftUI

/// Colours and shared styles, taken from the app icon.
enum Theme {
    static let deep = Color(hex: 0x0B2E24)
    static let green = Color(hex: 0x16624A)
    static let fairway = Color(hex: 0x2E9A5E)
    static let bright = Color(hex: 0x3DDC84)
    static let accent = Color(hex: 0xFFD23F)
    static let major = Color(hex: 0xFF5A4E)
    static let minor = Color(hex: 0xFFA53D)

    static let background = LinearGradient(colors: [deep, Color(hex: 0x0F3D30)], startPoint: .top, endPoint: .bottom)

    static func color(_ severity: Severity) -> Color {
        switch severity {
        case .major: return major
        case .minor: return minor
        case .ok: return bright
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255)
    }
}

/// A rounded translucent card that reads well over the camera picture.
struct CardBackground: ViewModifier {
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.08)))
    }
}

/// Round icon button used over the camera.
struct CircleIconButton: View {
    let systemName: String
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .background(.black.opacity(0.55), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.1)))
        }
        .foregroundStyle(.white)
    }
}

/// Small label chip, e.g. "Down the line" or "Tempo 2.9 : 1".
struct Chip: View {
    let text: String
    var color: Color = .white.opacity(0.15)

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color, in: Capsule())
    }
}

extension View {
    func card(padding: CGFloat = 14) -> some View { modifier(CardBackground(padding: padding)) }
}

/// UI text in the chosen language: `L("Swings", "挥杆记录")`.
struct Loc {
    let lang: CoachLanguage
    func callAsFunction(_ en: String, _ zh: String) -> String { lang == .zh ? zh : en }
}

extension CameraAngle {
    func name(_ lang: CoachLanguage) -> String {
        let L = Loc(lang: lang)
        switch self {
        case .downTheLine: return L("Down the line", "身后视角")
        case .faceOn: return L("Face-on", "正面视角")
        case .unknown: return L("Angle unclear", "角度不明")
        }
    }
}

extension CameraAngleSetting {
    func name(_ lang: CoachLanguage) -> String {
        let L = Loc(lang: lang)
        switch self {
        case .auto: return L("Detect", "自动识别")
        case .downTheLine: return L("Behind", "身后")
        case .faceOn: return L("Face-on", "正面")
        }
    }
}

extension PPosition {
    func title(_ lang: CoachLanguage) -> String {
        guard lang == .zh else { return name }
        switch self {
        case .p1: return "准备"
        case .p2: return "起杆，杆身平行地面"
        case .p3: return "上杆手臂平行地面"
        case .p4: return "顶点"
        case .p5: return "下杆手臂平行地面"
        case .p6: return "下杆杆身平行地面"
        case .p7: return "击球"
        case .p8: return "送杆杆身平行地面"
        case .p9: return "送杆手臂平行地面"
        case .p10: return "收杆"
        }
    }

    /// One or two words for the thumbnail strip.
    func short(_ lang: CoachLanguage) -> String {
        let L = Loc(lang: lang)
        switch self {
        case .p1: return L("Address", "准备")
        case .p2: return L("Takeaway", "起杆")
        case .p3: return L("Arm level", "手臂平")
        case .p4: return L("Top", "顶点")
        case .p5: return L("Arm level", "手臂平")
        case .p6: return L("Shaft level", "杆身平")
        case .p7: return L("Impact", "击球")
        case .p8: return L("Release", "送杆")
        case .p9: return L("Arm level", "手臂平")
        case .p10: return L("Finish", "收杆")
        }
    }
}

extension DetectorPhase {
    func label(_ lang: CoachLanguage) -> String {
        let L = Loc(lang: lang)
        switch self {
        case .noGolfer: return L("Step into frame", "请站到画面里")
        case .settingUp: return L("Set up", "准备站位")
        case .address: return L("Ready", "准备好了")
        case .swinging: return L("Swinging", "挥杆中")
        }
    }

    var color: Color {
        switch self {
        case .noGolfer: return .gray
        case .settingUp: return Theme.minor
        case .address: return Theme.bright
        case .swinging: return Theme.accent
        }
    }
}
