import SwiftUI

@main
struct GolfSwingCoachApp: App {
    /// Unit tests run inside the app: skip the camera screen there, so tests
    /// don't depend on the camera or the audio hardware.
    private let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if isTesting { Color.black } else { ContentView() }
        }
    }
}
