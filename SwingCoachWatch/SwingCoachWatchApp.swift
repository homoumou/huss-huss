import HealthKit
import SwiftUI
import WatchKit

@main
struct SwingCoachWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate

    var body: some Scene {
        WindowGroup {
            WatchView(session: WatchSession.shared)
        }
    }
}

/// The phone starts the watch app with a golf workout when detection starts.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in WatchSession.shared.start() }
    }
}

struct WatchView: View {
    @ObservedObject var session: WatchSession

    /// Chinese when the watch is set to Chinese.
    private var zh: Bool { Locale.current.language.languageCode?.identifier == "zh" }

    var body: some View {
        VStack(spacing: 6) {
            Text(zh ? "手速" : "Hand speed")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let speed = session.lastSpeed {
                Text(String(format: "%.0f", zh ? speed * 3.6 : speed * 2.237))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(zh ? "公里/小时" : "mph").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("—").font(.system(size: 44, weight: .bold, design: .rounded))
            }
            Text(session.isRunning ? (zh ? "检测中 · \(session.swingCount) 杆" : "Detecting · \(session.swingCount) swings")
                                   : (zh ? "未开始" : "Not started"))
                .font(.caption2)
                .foregroundStyle(session.isRunning ? .green : .secondary)
            if let problem = session.problem {
                Text(problem).font(.caption2).foregroundStyle(.orange).lineLimit(2)
            }
            Button(session.isRunning ? (zh ? "停止" : "Stop") : (zh ? "开始" : "Start")) {
                session.isRunning ? session.stop() : session.start()
            }
            .tint(session.isRunning ? .red : .green)
        }
    }
}
