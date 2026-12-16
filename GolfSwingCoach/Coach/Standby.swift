import Foundation

/// When the camera, the screen and detection run, to save battery and heat.
///
/// Detection is off until you start it (the button, or a press on the
/// AirPods). While it is off the camera only runs while the screen is awake,
/// so you can frame the shot; once the screen goes dark the camera stops.
/// Detection also turns itself off after a few minutes without a swing.
enum Standby {
    /// Minutes of detection with no address and no swing before it turns itself off.
    static let idleLimit: TimeInterval = 5 * 60

    /// The camera runs while detecting, or while the screen is awake (for framing).
    static func cameraRuns(detecting: Bool, screenAwake: Bool, onCameraScreen: Bool) -> Bool {
        onCameraScreen && (detecting || screenAwake)
    }

    /// The phone must not lock while detecting (the camera stops when it
    /// locks), nor while waiting for an AirPods press (presses only reach an
    /// app that is open).
    static func keepsPhoneAwake(detecting: Bool, headphoneControl: Bool, onCameraScreen: Bool) -> Bool {
        onCameraScreen && (detecting || headphoneControl)
    }

    /// Detection has run this long without anything happening.
    static func shouldTurnOff(detecting: Bool, lastActivity: Date, now: Date) -> Bool {
        detecting && now.timeIntervalSince(lastActivity) >= idleLimit
    }
}
