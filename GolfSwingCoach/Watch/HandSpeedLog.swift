import Foundation

/// One hand speed measured by the Apple Watch.
struct HandSpeedEntry: Codable, Equatable, Identifiable {
    var date: Date
    /// Peak lead-hand speed, m/s.
    var speed: Double
    /// The camera's analysis of the same swing, if the camera caught it.
    var analysisID: UUID?

    var id: Date { date }
}

/// Every hand speed the watch measured (newest 2000), kept for the trend.
/// Saved in Application Support, apart from the swing videos.
struct HandSpeedLog: Equatable {
    private(set) var entries: [HandSpeedEntry] = []

    static let limit = 2000
    /// How far apart (s) the watch's fastest moment and the camera's impact may be.
    static let matchTolerance = 0.8

    init(entries: [HandSpeedEntry] = []) {
        self.entries = entries
    }

    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("handspeeds.json")
    }

    static func load(from url: URL = url) -> HandSpeedLog {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([HandSpeedEntry].self, from: data) else { return HandSpeedLog() }
        return HandSpeedLog(entries: entries)
    }

    func save(to url: URL = url) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: url, options: .atomic) }
    }

    mutating func add(_ swing: WatchSwing, analysisID: UUID? = nil) {
        guard !entries.contains(where: { $0.date == swing.date }) else { return }
        entries.append(HandSpeedEntry(date: swing.date, speed: swing.handSpeed, analysisID: analysisID))
        entries.sort { $0.date < $1.date }
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    mutating func link(_ swing: WatchSwing, to analysisID: UUID) {
        guard let i = entries.firstIndex(where: { $0.date == swing.date }) else { return }
        entries[i].analysisID = analysisID
    }

    func speed(for analysisID: UUID) -> Double? {
        entries.last { $0.analysisID == analysisID }?.speed
    }

    /// Average of the (up to) `count` swings before `date`, once there are at least 3.
    func recentAverage(before date: Date, count: Int = 10) -> Double? {
        let earlier = entries.filter { $0.date < date }.suffix(count)
        guard earlier.count >= 3 else { return nil }
        return earlier.map(\.speed).reduce(0, +) / Double(earlier.count)
    }

    /// Average of each value with the (up to) `window − 1` before it.
    static func movingAverage(_ values: [Double], window: Int) -> [Double] {
        var sum = 0.0
        return values.indices.map { i in
            sum += values[i]
            if i >= window { sum -= values[i - window] }
            return sum / Double(min(i + 1, window))
        }
    }

    /// A watch swing and a camera swing are the same swing.
    static func matches(_ swing: WatchSwing, impact: Date?) -> Bool {
        guard let impact else { return false }
        return abs(swing.date.timeIntervalSince(impact)) <= matchTolerance
    }
}

/// Hand speed in the units people use: km/h in Chinese, mph in English.
enum SpeedUnit {
    static func value(_ metresPerSecond: Double, _ lang: CoachLanguage) -> Double {
        lang == .zh ? metresPerSecond * 3.6 : metresPerSecond * 2.23694
    }

    static func name(_ lang: CoachLanguage) -> String { lang == .zh ? "公里/小时" : "mph" }

    /// "26 km/h"-style text for the screen.
    static func text(_ metresPerSecond: Double, _ lang: CoachLanguage) -> String {
        String(format: "%.0f %@", value(metresPerSecond, lang), lang == .zh ? "km/h" : "mph")
    }
}
