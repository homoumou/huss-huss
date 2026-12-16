import XCTest
@testable import GolfSwingCoach

final class HandSpeedLogTests: XCTestCase {
    private func swing(_ t: Double, _ speed: Double) -> WatchSwing {
        WatchSwing(date: Date(timeIntervalSince1970: t), handSpeed: speed, downswingSeconds: 0.28)
    }

    func testMatchingByImpactTime() {
        let s = swing(1000, 9)
        XCTAssertTrue(HandSpeedLog.matches(s, impact: Date(timeIntervalSince1970: 1000.5)))
        XCTAssertTrue(HandSpeedLog.matches(s, impact: Date(timeIntervalSince1970: 999.3)))
        XCTAssertFalse(HandSpeedLog.matches(s, impact: Date(timeIntervalSince1970: 1001.2)))
        XCTAssertFalse(HandSpeedLog.matches(s, impact: nil))
    }

    func testAddLinkAndAverage() {
        var log = HandSpeedLog()
        XCTAssertNil(log.recentAverage(before: Date(timeIntervalSince1970: 2000)))
        for i in 0..<12 { log.add(swing(Double(i) * 10, 8 + Double(i) * 0.1)) }
        log.add(swing(0, 99))   // the same swing again (sent twice) is ignored
        XCTAssertEqual(log.entries.count, 12)
        // Average of the 10 swings before the 12th: 8.1 ... 9.0.
        XCTAssertEqual(log.recentAverage(before: Date(timeIntervalSince1970: 110))!, 8.55, accuracy: 1e-9)
        let id = UUID()
        log.link(swing(50, 8.5), to: id)
        XCTAssertEqual(log.speed(for: id), 8.5)
        XCTAssertNil(log.speed(for: UUID()))
    }

    func testKeepsTheNewest() {
        var log = HandSpeedLog()
        for i in 0..<(HandSpeedLog.limit + 5) { log.add(swing(Double(i), 8)) }
        XCTAssertEqual(log.entries.count, HandSpeedLog.limit)
        XCTAssertEqual(log.entries.first?.date.timeIntervalSince1970, 5)
    }

    func testSaveAndLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        var log = HandSpeedLog()
        log.add(swing(1, 8.2), analysisID: UUID())
        log.save(to: url)
        XCTAssertEqual(HandSpeedLog.load(from: url), log)
    }

    func testMovingAverage() {
        XCTAssertEqual(HandSpeedLog.movingAverage([2, 4, 6, 8], window: 2), [2, 3, 5, 7])
        XCTAssertEqual(HandSpeedLog.movingAverage([], window: 10), [])
    }

    func testSpokenHandSpeed() {
        // 9 m/s = 32 km/h = 20 mph.
        XCTAssertEqual(Phrases.handSpeed(9, change: nil, .zh), "手速32公里。")
        XCTAssertEqual(Phrases.handSpeed(9, change: 0.5, .zh), "手速32公里，比最近平均快2。")
        XCTAssertEqual(Phrases.handSpeed(9, change: -0.5, .en), "Hand speed 20 miles an hour, 1 slower than your recent average.")
        // Less than 1 unit off the average is not worth saying.
        XCTAssertEqual(Phrases.handSpeed(9, change: 0.1, .zh), "手速32公里。")
    }
}
