import Foundation
import simd

// Shared by the iPhone app and the Apple Watch app.

/// One motion reading from the watch on the lead wrist, in the watch's own
/// axes: acceleration without gravity (m/s²) and rotation rate (rad/s).
struct MotionSample: Equatable {
    /// Wall-clock seconds (since 1970), so watch and phone times can be matched.
    var t: Double
    var accel: SIMD3<Double>
    var rotation: SIMD3<Double>
}

/// One swing measured by the watch, sent to the phone.
struct WatchSwing: Codable, Equatable {
    /// When the lead hand was fastest (just before impact), wall clock.
    var date: Date
    /// Peak lead-hand speed in the downswing, m/s.
    var handSpeed: Double
    /// Top of the backswing to the fastest moment, seconds.
    var downswingSeconds: Double

    static let messageKey = "swing"

    var message: [String: Any] {
        [Self.messageKey: (try? JSONEncoder().encode(self)) ?? Data()]
    }

    init(date: Date, handSpeed: Double, downswingSeconds: Double) {
        self.date = date
        self.handSpeed = handSpeed
        self.downswingSeconds = downswingSeconds
    }

    init?(message: [String: Any]) {
        guard let data = message[Self.messageKey] as? Data,
              let swing = try? JSONDecoder().decode(WatchSwing.self, from: data) else { return nil }
        self = swing
    }
}

/// Commands from the phone to the watch.
enum WatchCommand: String {
    case start, stop
    static let key = "command"
}

enum HandSpeed {
    /// Speed of the watch from rest, by adding up its acceleration.
    ///
    /// The watch turns quickly during the swing, so the acceleration is in
    /// axes that keep moving: each step, the velocity found so far is turned
    /// back by the watch's own rotation over that step (exactly, not
    /// approximately, or the speed would creep up), then the step's
    /// acceleration is added. At the top of the backswing the hands all but
    /// stop, so starting from rest there is a fair assumption, and the
    /// downswing is short (about 0.3 s), so errors have little time to grow.
    ///
    /// - Returns: the speed (m/s) at each sample from `start` to `end`.
    static func speeds(_ samples: [MotionSample], from start: Int, to end: Int) -> [Double] {
        guard start >= 0, end < samples.count, start < end else { return [] }
        var v = SIMD3<Double>(repeating: 0)
        var result = [0.0]
        for i in start..<end {
            let a = samples[i], b = samples[i + 1]
            let dt = b.t - a.t
            guard dt > 0 else { result.append(simd_length(v)); continue }
            // Half the step's acceleration in the old axes, turn to the new
            // axes, then the other half in the new axes.
            v += a.accel * dt / 2
            let w = (a.rotation + b.rotation) / 2
            let angle = simd_length(w) * dt
            if angle > 0 {
                // The axes turned by +w·dt, so a fixed vector's coordinates turn by −w·dt.
                let k = -simd_normalize(w)
                v = v * cos(angle) + simd_cross(k, v) * sin(angle) + k * simd_dot(k, v) * (1 - cos(angle))
            }
            v += b.accel * dt / 2
            result.append(simd_length(v))
        }
        return result
    }
}

extension MotionSample {
    /// How fast the arm swings (rad/s), leaving out forearm roll: the watch's
    /// x axis runs along the forearm (from 9 to 3 o'clock), so roll is rotation about x.
    var swingRate: Double { (rotation.y * rotation.y + rotation.z * rotation.z).squareRoot() }
}

/// Finds swings in the watch's motion stream and measures the hand speed.
///
/// A swing is a burst of fast arm rotation (the downswing). Its top is the
/// calmest moment in the 1.6 s before it (where the arm turns round); the
/// speed is added up from there and its peak is the hand speed.
struct SwingSpeedDetector {
    /// Arm swing rate (rad/s) that counts as a downswing: about 340°/s.
    var minPeakRotation = 6.0
    /// Plausible peak hand speeds, m/s (a slow chip to well past tour speed).
    var speedRange = 2.0...30.0
    /// Plausible top-to-fastest times, seconds.
    var downswingRange = 0.1...0.7

    private(set) var buffer: [MotionSample] = []
    private var lastPeak = -Double.infinity

    /// Seconds of motion kept.
    private let keep = 4.0
    /// Data needed after the fastest rotation before the swing is measured.
    private let after = 0.2

    mutating func add(_ samples: [MotionSample]) -> [WatchSwing] {
        buffer += samples
        if let last = buffer.last?.t, let cut = buffer.firstIndex(where: { $0.t >= last - keep }), cut > 0 {
            buffer.removeFirst(cut)
        }
        guard let end = buffer.last?.t else { return [] }

        // The fastest arm rotation not yet used, with enough data after it.
        var peak: Int?
        for (i, s) in buffer.enumerated() where s.t > lastPeak + 1.0 && s.t <= end - after {
            if peak == nil || s.swingRate > buffer[peak!].swingRate { peak = i }
        }
        guard let p = peak else { return [] }
        let peakRate = buffer[p].swingRate
        guard peakRate >= minPeakRotation else { return [] }
        let peakT = buffer[p].t
        // Still speeding up at the end of the data: wait for the next batch.
        if buffer[(p + 1)...].contains(where: { $0.t <= peakT + after && $0.swingRate > peakRate }) {
            return []
        }
        lastPeak = peakT
        guard let top = Self.top(buffer, before: p) else { return [] }
        let stop = buffer.lastIndex { $0.t <= peakT + 0.12 } ?? p
        let speeds = HandSpeed.speeds(buffer, from: top, to: stop)
        guard let best = speeds.indices.max(by: { speeds[$0] < speeds[$1] }) else { return [] }
        let fastest = buffer[top + best].t
        let swing = WatchSwing(date: Date(timeIntervalSince1970: fastest), handSpeed: speeds[best],
                               downswingSeconds: fastest - buffer[top].t)
        guard speedRange.contains(swing.handSpeed), downswingRange.contains(swing.downswingSeconds) else { return [] }
        return [swing]
    }

    /// The top of the backswing: going back from the fastest rotation, the
    /// first calm moment (the arm turns round there), then on to its calmest
    /// sample. Not simply the calmest moment of all, which is usually address.
    static func top(_ samples: [MotionSample], before p: Int) -> Int? {
        let peakT = samples[p].t, peakRate = samples[p].swingRate
        let calm = max(1.5, 0.2 * peakRate)
        var i = p - 1
        while i >= 0, samples[i].t >= peakT - 1.6, samples[i].swingRate >= calm { i -= 1 }
        guard i >= 0, samples[i].t >= peakT - 1.6 else { return nil }
        while i > 0, samples[i - 1].t >= peakT - 1.6,
              samples[i - 1].swingRate <= samples[i].swingRate { i -= 1 }
        return i
    }
}
