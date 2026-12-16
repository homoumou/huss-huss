import XCTest
@testable import GolfSwingCoach

final class StandbyTests: XCTestCase {
    func testCameraRunsWhileDetectingOrForFraming() {
        XCTAssertTrue(Standby.cameraRuns(detecting: true, screenAwake: false, onCameraScreen: true))
        XCTAssertTrue(Standby.cameraRuns(detecting: false, screenAwake: true, onCameraScreen: true))
        // Standby with the screen dark: camera off.
        XCTAssertFalse(Standby.cameraRuns(detecting: false, screenAwake: false, onCameraScreen: true))
        XCTAssertFalse(Standby.cameraRuns(detecting: true, screenAwake: true, onCameraScreen: false))
    }

    func testPhoneStaysAwakeOnlyWhenItMustListen() {
        XCTAssertTrue(Standby.keepsPhoneAwake(detecting: true, headphoneControl: false, onCameraScreen: true))
        XCTAssertTrue(Standby.keepsPhoneAwake(detecting: false, headphoneControl: true, onCameraScreen: true))
        XCTAssertFalse(Standby.keepsPhoneAwake(detecting: false, headphoneControl: false, onCameraScreen: true))
        XCTAssertFalse(Standby.keepsPhoneAwake(detecting: true, headphoneControl: true, onCameraScreen: false))
    }

    func testTurnsOffAfterFiveIdleMinutes() {
        let start = Date()
        XCTAssertFalse(Standby.shouldTurnOff(detecting: true, lastActivity: start, now: start.addingTimeInterval(299)))
        XCTAssertTrue(Standby.shouldTurnOff(detecting: true, lastActivity: start, now: start.addingTimeInterval(300)))
        XCTAssertFalse(Standby.shouldTurnOff(detecting: false, lastActivity: start, now: start.addingTimeInterval(900)))
    }

    @MainActor
    func testSwingActivityResetsTheIdleClock() {
        let coach = CoachController()
        coach.coachingStarted(announce: false)
        let started = coach.lastActivity
        Thread.sleep(forTimeInterval: 0.01)
        coach.handle(.framing(.feetMissing))
        XCTAssertEqual(coach.lastActivity, started)
        coach.handle(.swingStarted)
        XCTAssertGreaterThan(coach.lastActivity, started)
    }
}
