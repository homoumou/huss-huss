import AVFoundation
import Combine
import CoreMedia
import UIKit

/// Settings the coach needs on the video queue.
struct CoachConfig: Equatable {
    var handedness: Handedness = .right
    var angleSetting: CameraAngleSetting = .auto
    var saveSwings = true
    /// Tapped ball position (normalized), for the address shaft-plane line.
    var ball: CGPoint?
    var mode: TrainingMode = .fullSwing
}

/// Owns the capture session, feeds frames to pose estimation, the swing
/// detector and the recorder, and publishes results on the main thread.
final class CameraManager: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle, running, denied, failed(String)
    }

    let session = AVCaptureSession()

    @Published private(set) var status: Status = .idle
    @Published private(set) var pose: BodyPose?
    /// Upright pixel size of the frames (portrait, e.g. 1080x1920).
    @Published private(set) var imageSize = CGSize(width: 1080, height: 1920)
    @Published private(set) var captureFPS: Double = 0
    @Published private(set) var poseFPS: Double = 0
    @Published private(set) var lastRecording: Recording?
    @Published private(set) var position: AVCaptureDevice.Position = .back
    @Published private(set) var isCoaching = false
    @Published private(set) var detectorPhase: DetectorPhase = .noGolfer
    /// The ball found in the picture at the last address (down the line), if any.
    @Published private(set) var detectedBall: CGPoint?
    /// True once the phone got hot and the frame rate was lowered.
    @Published private(set) var isThrottled = false
    /// The camera is delivering frames (it stops in standby to save power).
    @Published private(set) var isCapturing = false

    /// Coaching events, delivered on the main thread.
    let coachEvents = PassthroughSubject<CoachEvent, Never>()

    /// Highest frame rate we will ask the camera for. 120 gives Vision time to
    /// keep up on recent iPhones. Touched on the session queue.
    private var targetFrameRate: Double = 120

    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let videoQueue = DispatchQueue(label: "camera.video", qos: .userInitiated)
    private let poseQueue = DispatchQueue(label: "camera.pose", qos: .userInitiated)
    /// Finding the club shaft takes a moment; it must not hold up the camera frames.
    private let analysisQueue = DispatchQueue(label: "camera.analysis", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let estimator = PoseEstimator()
    private let recorder = SwingRecorder()
    private var device: AVCaptureDevice?
    private var thermalObserver: NSObjectProtocol?

    // Touched only on videoQueue.
    private var poseBusy = false
    private var lastPoseTime = -Double.infinity
    /// False while the screen is dark: poses are not sent to the UI.
    private var showsPose = true
    private var history = PoseBuffer(capacity: 600)
    private var firstFrameTime: CMTime?
    private var frameAspect: CGFloat = 9.0 / 16.0
    private var frameCounter = RateCounter()
    private var poseCounter = RateCounter()
    private var coaching = false
    private var coachConfig = CoachConfig()
    private var detector: SwingDetector?
    private var publishedPhase: DetectorPhase = .noGolfer
    private var pendingSave: DispatchWorkItem?
    /// Small grey copies of recent frames, to find the club shaft in after a swing.
    private var frames = FrameRing()
    private var previousAnalysis: SwingAnalysis?
    /// Session time of the pose being handled (videoQueue).
    private var coachTime: TimeInterval = 0

    override init() {
        super.init()
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.checkThermalState() }
    }

    deinit {
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
    }

    // MARK: Lifecycle

    func start(position: AVCaptureDevice.Position = .back) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { self.configureAndRun(position) }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.sessionQueue.async { self.configureAndRun(position) }
                } else {
                    self.publish { $0.status = .denied }
                }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.publish { $0.isCapturing = false }
        }
    }

    /// Switches between the back and front camera (not while coaching).
    func switchCamera(to position: AVCaptureDevice.Position) {
        guard !isCoaching else { return }
        sessionQueue.async {
            guard self.device?.position != position else { return }
            do {
                try self.configure(position)
            } catch {
                self.publish { $0.status = .failed(error.localizedDescription) }
            }
        }
    }

    private func configureAndRun(_ position: AVCaptureDevice.Position) {
        if session.inputs.isEmpty {
            do {
                try configure(position)
            } catch {
                publish { $0.status = .failed(error.localizedDescription) }
                return
            }
        }
        if !session.isRunning, wantsCapture { session.startRunning() }
        let capturing = session.isRunning
        publish {
            $0.status = .running
            $0.isCapturing = capturing
        }
    }

    /// Touched on the session queue: whether the camera should deliver frames.
    private var wantsCapture = true

    /// Starts or stops the camera without tearing the session down (standby).
    func setCapturing(_ on: Bool) {
        sessionQueue.async {
            self.wantsCapture = on
            guard !self.session.inputs.isEmpty else { return }
            if on, !self.session.isRunning {
                self.session.startRunning()
            } else if !on, self.session.isRunning {
                self.session.stopRunning()
            }
            let capturing = self.session.isRunning
            self.publish {
                $0.isCapturing = capturing
                if !capturing { $0.pose = nil }
            }
        }
    }

    private func configure(_ position: AVCaptureDevice.Position) throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
            throw CameraError.noCamera
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        for input in session.inputs { session.removeInput(input) }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        if session.outputs.isEmpty {
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            ]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            guard session.canAddOutput(videoOutput) else { throw CameraError.cannotAddOutput }
            session.addOutput(videoOutput)
        }

        // Rotate buffers to portrait so Vision and the recorder see an upright
        // image. Frames are never mirrored, so left and right stay true even
        // on the front camera; only the preview is shown as a mirror.
        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }

        try configureFrameRate(device)
        self.device = device

        videoQueue.async {
            // New camera: restart the clock and the tracking.
            self.firstFrameTime = nil
            self.frameCounter = RateCounter()
            self.poseCounter = RateCounter()
            self.history.removeAll()
            self.estimator.reset()
        }
        publish { $0.position = position }
    }

    /// Picks a 1080p (or 720p) format at the target frame rate, or 60 fps if
    /// the camera can't do it (most front cameras).
    private func configureFrameRate(_ device: AVCaptureDevice) throws {
        func format(height: Int32, fps: Double) -> AVCaptureDevice.Format? {
            device.formats.last { format in
                CMVideoFormatDescriptionGetDimensions(format.formatDescription).height == height
                    && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= fps }
            }
        }
        var choice: (AVCaptureDevice.Format, Double)?
        for fps in [targetFrameRate, 60] where choice == nil {
            if let f = format(height: 1080, fps: fps) ?? format(height: 720, fps: fps) { choice = (f, fps) }
        }

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if let (format, fps) = choice {
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        // Otherwise keep the default format (usually 30 fps).
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
    }

    /// When the phone gets hot, drop to 60 fps rather than let iOS stop the camera.
    private func checkThermalState() {
        let state = ProcessInfo.processInfo.thermalState
        guard state == .serious || state == .critical else { return }
        sessionQueue.async {
            guard self.targetFrameRate > 60, let device = self.device else { return }
            self.targetFrameRate = 60
            let supports60 = device.activeFormat.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= 60 && $0.maxFrameRate >= 60
            }
            guard supports60, (try? device.lockForConfiguration()) != nil else { return }
            let duration = CMTime(value: 1, timescale: 60)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
            self.publish { $0.isThrottled = true }
        }
    }

    // MARK: Coaching

    func startCoaching(_ config: CoachConfig) {
        guard !isCoaching else { return }
        isCoaching = true
        videoQueue.async {
            self.coachConfig = config
            self.detector = Self.detector(aspect: self.frameAspect, mode: config.mode)
            self.coaching = true
        }
    }

    func stopCoaching() {
        guard isCoaching else { return }
        isCoaching = false
        detectorPhase = .noGolfer
        detectedBall = nil
        videoQueue.async {
            self.coaching = false
            self.detector = nil
            self.frames.removeAll()
            self.previousAnalysis = nil
            self.publishedPhase = .noGolfer
            if let pending = self.pendingSave {
                pending.perform()
                pending.cancel()
            } else if self.recorder.isRecording {
                self.recorder.cancel()
            }
        }
    }

    func updateCoachConfig(_ config: CoachConfig) {
        videoQueue.async {
            let modeChanged = config.mode != self.coachConfig.mode
            self.coachConfig = config
            // Another drill: start over with its own swing limits.
            if modeChanged, self.coaching {
                self.detector = Self.detector(aspect: self.frameAspect, mode: config.mode)
                self.previousAnalysis = nil
                if self.pendingSave == nil, self.recorder.isRecording { self.recorder.cancel() }
            }
        }
    }

    private static func detector(aspect: CGFloat, mode: TrainingMode) -> SwingDetector {
        SwingDetector(aspect: aspect, thresholds: mode.detectorThresholds, timing: mode.timing)
    }

    /// Most recent poses, oldest first. Calls back on the main thread.
    func recentPoses(_ completion: @escaping ([BodyPose]) -> Void) {
        videoQueue.async {
            let poses = self.history.poses
            DispatchQueue.main.async { completion(poses) }
        }
    }

    // Runs on videoQueue for every analysed frame while coaching.
    private func runCoach(_ pose: BodyPose?, time: TimeInterval) {
        guard coaching, var detector else { return }
        coachTime = time
        let events = detector.process(pose, time: time)
        self.detector = detector
        for event in events { handle(event) }
        if detector.phase != publishedPhase {
            publishedPhase = detector.phase
            let phase = detector.phase
            publish { $0.detectorPhase = phase }
        }
    }

    private func handle(_ event: SwingEvent) {
        switch event {
        case .framing(let issue):
            send(.framing(issue))
        case .settling:
            // Recording starts here too, not only at a clear address: a swing
            // without a pause (often from behind, where the stricter address
            // check fails more) would otherwise be analysed but not saved.
            startRecordingIfNeeded()
        case .unsettled:
            if pendingSave == nil, recorder.isRecording { recorder.cancel() }
        case .addressReady(let classified):
            startRecordingIfNeeded()
            let angle = coachConfig.angleSetting.fixedAngle ?? classified
            send(.addressReady(angle))
            if angle == .downTheLine, let frame = frames.frames.last, let pose = history.poses.last {
                let aspect = frameAspect
                analysisQueue.async {
                    guard let ball = BallFinder.ball(in: frame, address: pose, aspect: aspect) else { return }
                    self.publish { $0.detectedBall = ball }
                }
            }
        case .swingStarted:
            send(.swingStarted)
        case .swingCancelled:
            break
        case .abandoned:
            if pendingSave == nil, recorder.isRecording { recorder.cancel() }
        case .swingFinished(let capture, let positions):
            // Close the clip now, not when the analysis is done: from behind the
            // analysis takes longer, and by then the next address may have
            // started recording into the same clip.
            let clip = finishClip()
            let config = coachConfig, ring = frames, previous = previousAnalysis
            // Impact in wall-clock time, for matching the watch's hand speed.
            let impactDate = positions.marks.first { $0.position == .p7 }
                .map { Date().addingTimeInterval($0.time - coachTime) }
            analysisQueue.async {
                var analysis = SwingAnalyzer.analyze(capture, positions: positions, handedness: config.handedness,
                                                     angleSetting: config.angleSetting, mode: config.mode,
                                                     ball: config.ball,
                                                     frames: ring, previous: previous)
                analysis.impactDate = impactDate
                self.videoQueue.async {
                    self.previousAnalysis = analysis
                    self.send(.swingAnalysed(analysis))
                    clip?.analysis = analysis
                    self.saveIfReady(clip)
                }
            }
        }
    }

    private func startRecordingIfNeeded() {
        guard coachConfig.saveSwings else { return }
        if let pending = pendingSave {
            pending.perform()
            pending.cancel()
        }
        if !recorder.isRecording { try? recorder.start() }
    }

    /// Keeps recording a moment longer so the clip shows the finish, then
    /// closes it. The analysis is saved with it once both are ready.
    private func finishClip() -> PendingClip? {
        guard recorder.isRecording else { return nil }
        guard let start = recorder.startPTS, let first = firstFrameTime else {
            recorder.cancel()
            return nil
        }
        let clip = PendingClip(offset: CMTimeGetSeconds(CMTimeSubtract(start, first)))
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSave = nil
            self.recorder.stop { recording in
                self.videoQueue.async {
                    clip.closed = true
                    clip.recording = recording
                    self.saveIfReady(clip)
                }
            }
        }
        pendingSave = work
        videoQueue.asyncAfter(deadline: .now() + 0.7, execute: work)
        return clip
    }

    /// On videoQueue: saves the analysis next to the video once both exist.
    private func saveIfReady(_ clip: PendingClip?) {
        guard let clip, clip.closed, let analysis = clip.analysis, !clip.saved else { return }
        clip.saved = true
        guard let recording = clip.recording else { return }
        recording.save(analyses: [analysis.shiftingTimes(by: -clip.offset)])
        Recording.prune(keeping: 50)
        publish { $0.lastRecording = recording }
    }

    // MARK: Helpers

    private func send(_ event: CoachEvent) {
        DispatchQueue.main.async { self.coachEvents.send(event) }
    }

    /// Stops sending poses to the screen while it is dark (detection goes on).
    func setPoseVisible(_ visible: Bool) {
        videoQueue.async { self.showsPose = visible }
    }

    /// The last swing was deleted in Swings or Replay: nothing to replay any more.
    func forgetLastRecordingIfDeleted() {
        if let r = lastRecording, !FileManager.default.fileExists(atPath: r.videoURL.path) { lastRecording = nil }
    }

    private func publish(_ change: @escaping (CameraManager) -> Void) {
        DispatchQueue.main.async { change(self) }
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if firstFrameTime == nil {
            firstFrameTime = pts
            if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
                frameAspect = size.height > 0 ? size.width / size.height : frameAspect
                publish { $0.imageSize = size }
            }
        }
        let time = CMTimeGetSeconds(CMTimeSubtract(pts, firstFrameTime ?? pts))

        recorder.append(sampleBuffer)

        if let fps = frameCounter.tick(time) { publish { $0.captureFPS = fps } }

        // Between shots, detect less often (see PoseRate) to keep the phone cool.
        let phase = coaching ? detector?.phase : nil
        // (The clock restarts when the camera is switched, so time can go backwards.)
        let sinceLast = time - lastPoseTime
        guard sinceLast < 0 || sinceLast >= PoseRate.interval(coaching: coaching, phase: phase) - 0.002 else { return }
        // Vision is slower than the camera at high frame rates: analyse the
        // newest frame whenever the previous one is done, skip the rest.
        guard !poseBusy else { return }
        poseBusy = true
        lastPoseTime = time
        let keepFrame = PoseRate.keepsFrames(coaching: coaching, phase: phase)
        // Colour only while setting up, for finding the ball.
        let ballChannel = coaching && detector.map { $0.phase != .swinging } == true
        poseQueue.async {
            var pose = self.estimator.estimate(sampleBuffer, time: time)
            let luma = keepFrame ? CMSampleBufferGetImageBuffer(sampleBuffer).flatMap { LumaFrame(pixelBuffer: $0, time: time, ballChannel: ballChannel) } : nil
            self.videoQueue.async {
                // One-handed drill: follow only the hand on the club.
                pose?.grip = self.coachConfig.mode.grip
                self.poseBusy = false
                if let luma, self.coaching {
                    self.frames.append(luma)
                    if self.detector?.phase == .address { self.frames.addressFrame = luma }
                }
                if let pose {
                    self.history.append(pose)
                    self.recorder.append(pose: pose, at: pts)
                }
                self.runCoach(pose, time: time)
                let rate = self.poseCounter.tick(time)
                guard self.showsPose else { return }
                self.publish {
                    $0.pose = pose
                    if let rate { $0.poseFPS = rate }
                }
            }
        }
    }
}

enum CameraError: LocalizedError {
    case noCamera, cannotAddInput, cannotAddOutput

    var errorDescription: String? {
        switch self {
        case .noCamera: return "No camera found."
        case .cannotAddInput: return "Could not use the camera."
        case .cannotAddOutput: return "Could not read camera frames."
        }
    }
}

/// Counts events and reports a rate about once a second.
struct RateCounter {
    private var windowStart: TimeInterval?
    private var count = 0

    mutating func tick(_ time: TimeInterval) -> Double? {
        guard let start = windowStart else {
            windowStart = time
            return nil
        }
        count += 1
        let elapsed = time - start
        guard elapsed >= 1 else { return nil }
        let rate = Double(count) / elapsed
        windowStart = time
        count = 0
        return rate
    }
}

/// A finished swing's clip and analysis, which arrive separately (videoQueue only).
private final class PendingClip {
    /// Video time of the clip's first frame, relative to the camera clock the analysis uses.
    let offset: TimeInterval
    var closed = false
    var recording: Recording?
    var analysis: SwingAnalysis?
    var saved = false

    init(offset: TimeInterval) { self.offset = offset }
}
