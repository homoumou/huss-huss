import Foundation

/// A pro swing you imported to compare against: a recording kept in its own
/// folder (`Documents/Pros`), so it never shows in your swings or gets pruned,
/// plus a name and which swing in the clip to use.
struct ProReference: Identifiable, Hashable {
    struct Info: Codable, Hashable {
        var name: String
        /// Which analysed swing in the clip to compare with.
        var swing = 0
        /// The pro's, given at import (yours is in Settings).
        var handedness: Handedness?
    }

    let recording: Recording
    var info: Info

    var id: URL { recording.id }
    var infoURL: URL { recording.videoURL.deletingPathExtension().appendingPathExtension("pro.json") }

    static var directory: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pros", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init(recording: Recording, info: Info) {
        self.recording = recording
        self.info = info
    }

    init(recording: Recording) {
        self.recording = recording
        let url = recording.videoURL.deletingPathExtension().appendingPathExtension("pro.json")
        info = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
            ?? Info(name: "Pro")
    }

    /// Newest first.
    static func all() -> [ProReference] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.filter { Recording.videoExtensions.contains($0.pathExtension.lowercased()) }
            .map { ProReference(recording: Recording(videoURL: $0)) }
            .sorted { $0.recording.date > $1.recording.date }
    }

    /// The swing to compare with, if one was found or marked.
    var analysis: SwingAnalysis? {
        let all = recording.loadAnalyses()
        return all.indices.contains(info.swing) ? all[info.swing] : all.first
    }

    func save() {
        if let data = try? JSONEncoder().encode(info) { try? data.write(to: infoURL) }
    }

    func delete() {
        recording.delete()
        try? FileManager.default.removeItem(at: infoURL)
    }
}
