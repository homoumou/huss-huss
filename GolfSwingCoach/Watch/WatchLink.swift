import Combine
import Foundation
import HealthKit
import WatchConnectivity

/// The phone side of the Apple Watch: starts the watch app (with a golf
/// workout) when detection starts, stops it when detection stops, and
/// passes on the swings it measures.
@MainActor
final class WatchLink: NSObject, ObservableObject {
    /// Swings measured by the watch, on the main thread.
    let swings = PassthroughSubject<WatchSwing, Never>()
    /// A paired watch with the app installed.
    @Published private(set) var isAvailable = false

    private let healthStore = HKHealthStore()
    private var activated = false

    func activate() {
        guard WCSession.isSupported(), !activated else { return }
        activated = true
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Starts the watch app's workout (it can be launched from the phone only
    /// through HealthKit), and tells an already-running watch app to start.
    func start() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        Task {
            _ = try? await healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
            let config = HKWorkoutConfiguration()
            config.activityType = .golf
            config.locationType = .outdoor
            healthStore.startWatchApp(with: config) { _, error in
                if let error { print("Could not start the watch app: \(error)") }
            }
            send(.start)
        }
    }

    func stop() {
        send(.stop)
    }

    private func send(_ command: WatchCommand) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let message = [WatchCommand.key: command.rawValue]
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in session.transferUserInfo(message) }
        } else if command == .stop {
            // Delivered when the watch app next runs, so its workout ends then.
            session.transferUserInfo(message)
        }
    }

    private func refresh() {
        let session = WCSession.default
        isAvailable = session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    private func receive(_ message: [String: Any]) {
        if let swing = WatchSwing(message: message) { swings.send(swing) }
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switched to another watch: talk to the new one.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.receive(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in self.receive(userInfo) }
    }
}
