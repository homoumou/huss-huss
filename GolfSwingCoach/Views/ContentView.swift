import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @AppStorage("handedness") private var handedness: Handedness = .right
    @State private var handTrail: [CGPoint] = []
    @State private var trailTimes: [TimeInterval] = []
    @State private var showRecordings = false
    @State private var replay: Recording?

    /// Seconds of hand path to keep on screen.
    private let trailSeconds: TimeInterval = 2

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreview(session: camera.session, isRunning: camera.status == .running).ignoresSafeArea()
                SkeletonOverlay(pose: camera.pose, imageSize: camera.imageSize, fit: .fill, handTrail: handTrail)
                    .ignoresSafeArea()

                VStack {
                    HStack(alignment: .top) {
                        MetricsHUD(pose: camera.pose, imageSize: camera.imageSize, handedness: handedness,
                                   captureFPS: camera.captureFPS, poseFPS: camera.poseFPS)
                        Spacer()
                        settingsMenu
                    }
                    .padding(.horizontal)

                    Spacer()
                    statusMessage
                    controls
                }
            }
            .navigationDestination(isPresented: $showRecordings) {
                RecordingsView()
            }
            .navigationDestination(item: $replay) { recording in
                ReplayView(recording: recording, handedness: handedness)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .onChange(of: camera.pose) { _, pose in updateTrail(pose) }
        .preferredColorScheme(.dark)
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Golfer", selection: $handedness) {
                Text("Right-handed").tag(Handedness.right)
                Text("Left-handed").tag(Handedness.left)
            }
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.title2)
                .padding(10)
                .background(.black.opacity(0.55), in: Circle())
        }
    }

    @ViewBuilder private var statusMessage: some View {
        switch camera.status {
        case .denied:
            banner("Camera access is off. Turn it on in Settings > Swing Coach.")
        case .failed(let message):
            banner(message)
        default:
            if camera.pose == nil && camera.status == .running {
                banner("Film from behind: phone at hand height, on the line between your toes and the ball, aimed at the target.")
            }
        }
    }

    private func banner(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(10)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal)
    }

    private var controls: some View {
        HStack {
            Button { showRecordings = true } label: {
                Image(systemName: "film.stack")
                    .font(.title2)
                    .frame(width: 56, height: 56)
                    .background(.black.opacity(0.55), in: Circle())
            }

            Spacer()

            Button { camera.toggleRecording() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                    RoundedRectangle(cornerRadius: camera.isRecording ? 6 : 31)
                        .fill(.red)
                        .frame(width: camera.isRecording ? 30 : 62, height: camera.isRecording ? 30 : 62)
                }
                .animation(.easeInOut(duration: 0.2), value: camera.isRecording)
            }
            .accessibilityLabel(camera.isRecording ? "Stop recording" : "Record swing")

            Spacer()

            Button { replay = camera.lastRecording } label: {
                Image(systemName: "play.circle")
                    .font(.title2)
                    .frame(width: 56, height: 56)
                    .background(.black.opacity(0.55), in: Circle())
            }
            .disabled(camera.lastRecording == nil)
            .opacity(camera.lastRecording == nil ? 0.4 : 1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 30)
        .padding(.bottom, 20)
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
