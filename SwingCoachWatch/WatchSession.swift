import CoreMotion
import Foundation
import HealthKit
import WatchConnectivity

/// The watch side: while the phone is detecting swings, runs a golf workout
/// (the only way to get fast motion data and keep running with the screen
/// down), reads the wrist's motion, measures each swing's hand speed and
/// sends it to the phone.
@MainActor
final class WatchSession: NSObject, ObservableObject {
    static let shared = WatchSession()

    @Published private(set) var isRunning = false
    @Published private(set) var lastSpeed: Double?
    @Published private(set) var swingCount = 0
    @Published private(set) var problem: String?
    /// Samples a second the watch delivers (200 with fast motion, else 100).
    @Published private(set) var sampleRate = 0

    private let healthStore = HKHealthStore()
    private var workout: HKWorkoutSession?
    private var batched: CMBatchedSensorManager?
    private let motion = CMMotionManager()
    private let queue = OperationQueue()
    /// Touched only on `queue`.
    private nonisolated(unsafe) var detector = SwingSpeedDetector()

    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.name = "watch.motion"
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    // MARK: Start and stop

    func start() {
        guard !isRunning else { return }
        problem = nil
        Task {
            do {
                try await healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
                let config = HKWorkoutConfiguration()
                config.activityType = .golf
                config.locationType = .outdoor
                let session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
                session.delegate = self
                session.startActivity(with: Date())
                workout = session
                isRunning = true
                startMotion()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        stopMotion()
        workout?.end()
        workout = nil
        isRunning = false
    }

    // MARK: Motion

    private func startMotion() {
        queue.addOperation { self.detector = SwingSpeedDetector() }
        if CMBatchedSensorManager.isDeviceMotionSupported {
            let manager = CMBatchedSensorManager()
            batched = manager
            sampleRate = manager.deviceMotionDataFrequency
            manager.startDeviceMotionUpdates { [weak self] data, error in
                guard let self, let data else { return }
                self.queue.addOperation { self.process(data) }
            }
        } else if motion.isDeviceMotionAvailable {
            // Older watches: 100 a second, still enough (see HandSpeedTests).
            motion.deviceMotionUpdateInterval = 1.0 / 100
            sampleRate = 100
            motion.startDeviceMotionUpdates(to: queue) { [weak self] data, _ in
                guard let self, let data else { return }
                self.process([data])
            }
        } else {
            problem = "No motion sensor"
        }
    }

    private func stopMotion() {
        batched?.stopDeviceMotionUpdates()
        batched = nil
        motion.stopDeviceMotionUpdates()
    }

    /// Runs on `queue`.
    private nonisolated func process(_ data: [CMDeviceMotion]) {
        // Motion timestamps count from boot; turn them into wall-clock time.
        let offset = Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime
        let samples = data.map { m in
            MotionSample(t: offset + m.timestamp,
                         accel: SIMD3(m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z) * 9.81,
                         rotation: SIMD3(m.rotationRate.x, m.rotationRate.y, m.rotationRate.z))
        }
        let swings = detector.add(samples)
        guard !swings.isEmpty else { return }
        Task { @MainActor in
            for swing in swings { self.report(swing) }
        }
    }

    private func report(_ swing: WatchSwing) {
        lastSpeed = swing.handSpeed
        swingCount += 1
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        if session.isReachable {
            session.sendMessage(swing.message, replyHandler: nil) { _ in
                session.transferUserInfo(swing.message)
            }
        } else {
            session.transferUserInfo(swing.message)
        }
    }

    private func handle(_ message: [String: Any]) {
        switch (message[WatchCommand.key] as? String).flatMap(WatchCommand.init(rawValue:)) {
        case .start: start()
        case .stop: stop()
        case nil: break
        }
    }
}

extension WatchSession: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended || toState == .stopped else { return }
        Task { @MainActor in
            if self.workout === workoutSession { self.stop() }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.problem = error.localizedDescription
            self.stop()
        }
    }
}

extension WatchSession: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {}

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.handle(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in self.handle(userInfo) }
    }
}
