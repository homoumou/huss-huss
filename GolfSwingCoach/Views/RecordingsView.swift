import SwiftUI

struct RecordingsView: View {
    @AppStorage("handedness") private var handedness: Handedness = .right
    @State private var recordings: [Recording] = []

    var body: some View {
        List {
            ForEach(recordings) { recording in
                NavigationLink(value: recording) {
                    VStack(alignment: .leading) {
                        Text(recording.date, format: .dateTime.day().month().hour().minute().second())
                        Text(recording.videoURL.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { recordings[$0] }.forEach { $0.delete() }
                recordings.remove(atOffsets: offsets)
            }
        }
        .overlay {
            if recordings.isEmpty {
                ContentUnavailableView("No swings yet", systemImage: "figure.golf",
                                       description: Text("Record a swing from the camera screen."))
            }
        }
        .navigationTitle("Swings")
        .navigationDestination(for: Recording.self) { recording in
            ReplayView(recording: recording, handedness: handedness)
        }
        .toolbar(.visible, for: .navigationBar)
        .onAppear { recordings = Recording.all() }
    }
}
