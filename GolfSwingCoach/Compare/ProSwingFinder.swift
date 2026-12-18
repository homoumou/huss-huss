import CoreGraphics
import Foundation

/// Finds swings in a pro clip saved from social media or a screen recording.
///
/// Those clips break the live detector's rules: they are often slowed down,
/// cut straight into the swing with no still address, replay the swing more
/// than once and carry captions. So this works on the whole pose track at
/// once, by shape rather than by timing:
/// - a top is a high point of the hands, above the shoulders, with the hands
///   at least `rise` body heights lower on both sides;
/// - its address is where the hands sat lowest just before it, in the same
///   shot (a cut, where the body jumps between frames, starts a new shot);
/// - P1–P10 then come from `SwingPositions` with timing limits wide enough for
///   any playback speed.
enum ProSwingFinder {
    struct Found {
        var capture: SwingCapture
        var positions: SwingPositions
    }

    /// How far the hands must drop on each side of a top, in body heights.
    static let rise = 0.35

    /// Timing limits for any playback speed (slow motion up to about 10×).
    static let timing = SwingTiming(backswing: 0.1...30, downswing: 0.02...15, impactRadius: 0.2)

    private struct Sample {
        var index: Int
        var time: TimeInterval
        var hands: CGPoint
        var shoulderY: CGFloat
        var pelvisY: CGFloat
        var height: Double
    }

    /// Every swing found, in time order.
    static func find(_ track: [BodyPose], aspect: CGFloat) -> [Found] {
        let poses = track.sorted { $0.time < $1.time }
        let samples: [Sample] = poses.indices.compactMap { i in
            let pose = poses[i]
            guard let hands = SwingSignals.hands(pose, aspect: aspect),
                  let shoulders = SwingSignals.shoulders(pose, aspect: aspect),
                  let pelvis = SwingSignals.pelvis(pose, aspect: aspect),
                  let height = SwingSignals.bodyHeight(pose, aspect: aspect), height > 0.05 else { return nil }
            return Sample(index: i, time: pose.time, hands: hands, shoulderY: shoulders.y, pelvisY: pelvis.y,
                          height: height)
        }
        guard samples.count >= 10 else { return [] }
        let shot = shots(samples)
        // Body height per shot: a replay can be zoomed in.
        var shotHeight: [Int: Double] = [:]
        for n in Set(shot) {
            let h = samples.indices.filter { shot[$0] == n }.map { samples[$0].height }.sorted()
            shotHeight[n] = h[h.count / 2]
        }
        let y = smoothedY(samples, shot: shot)

        var found: [Found] = []
        var lastEnd = -1
        for top in tops(samples, y: y, shot: shot, heights: shotHeight) where top > lastEnd {
            guard let (start, addressEnd) = address(before: top, samples, y: y, shot: shot,
                                                    H: shotHeight[shot[top]]!) else { continue }
            // The swing runs to the end of its shot or the start of the next top's rise.
            var end = top
            while end + 1 < samples.count, shot[end + 1] == shot[top] { end += 1 }
            let first = samples[start].index, last = samples[end].index
            let window = Array(poses[first...last])
            let still = Array(poses[samples[start].index...samples[addressEnd].index])
            guard let addressPose = BodyPose.mean(Array(still.suffix(30))) else { continue }
            let capture = SwingCapture(poses: window, address: addressPose, addressEnd: samples[addressEnd].time,
                                       aspect: aspect, hadAddress: true)
            guard let positions = SwingPositions.find(capture, timing: timing),
                  positions.mark(.p4) != nil, positions.mark(.p7) != nil else { continue }
            found.append(Found(capture: capture, positions: positions))
            // Later tops before this swing's finish are the same swing.
            let finish = positions.mark(.p10)?.time ?? positions.mark(.p7)!.time
            lastEnd = samples.lastIndex { $0.time <= finish } ?? top
        }
        return found
    }

    /// Analyses every swing in a pro clip.
    static func analyses(_ track: [BodyPose], aspect: CGFloat, handedness: Handedness,
                         angleSetting: CameraAngleSetting = .auto,
                         mode: TrainingMode = .fullSwing) -> [SwingAnalysis] {
        var result: [SwingAnalysis] = []
        for found in find(track, aspect: aspect) {
            // The poses already carry the grip (set when imported).
            result.append(SwingAnalyzer.analyze(found.capture, positions: found.positions, handedness: handedness,
                                                angleSetting: angleSetting, mode: mode, previous: result.last))
        }
        return result
    }

    /// A swing marked by hand (address, top, impact and finish), for clips
    /// where none was found. The other positions are placed between them.
    static func manual(_ track: [BodyPose], aspect: CGFloat, handedness: Handedness,
                       times: [PPosition: TimeInterval], angleSetting: CameraAngleSetting = .auto) -> SwingAnalysis? {
        guard let p1 = times[.p1], let p4 = times[.p4], let p7 = times[.p7], let p10 = times[.p10],
              p1 < p4, p4 < p7, p7 < p10 else { return nil }
        let poses = track.sorted { $0.time < $1.time }
        var all = times
        all[.p2] = p1 + (p4 - p1) * 0.35
        all[.p3] = p1 + (p4 - p1) * 0.65
        all[.p5] = p4 + (p7 - p4) * 0.5
        all[.p6] = p4 + (p7 - p4) * 0.8
        all[.p8] = p7 + (p10 - p7) * 0.12
        all[.p9] = p7 + (p10 - p7) * 0.3
        func pose(_ t: TimeInterval) -> BodyPose {
            BodyPose.at(t, in: poses, maxGap: 0.2) ?? BodyPose(time: t, joints: [:], confidence: [:])
        }
        let marks = PPosition.allCases.map { p in
            SwingPositionMark(position: p, time: all[p]!, pose: pose(all[p]!).withTime(all[p]!))
        }
        let address = pose(p1)
        let height = SwingSignals.bodyHeight(address, aspect: aspect) ?? 0
        let positions = SwingPositions(marks: marks, takeawayTime: p1, bodyHeight: height)
        let window = poses.filter { $0.time >= p1 - 0.2 && $0.time <= p10 + 0.2 }
        let capture = SwingCapture(poses: window, address: address, addressEnd: p1, aspect: aspect, hadAddress: true)
        return SwingAnalyzer.analyze(capture, positions: positions, handedness: handedness, angleSetting: angleSetting)
    }

    // MARK: Steps

    /// Splits the track into shots: a new shot starts where the body jumps
    /// (a cut in the edit) or after a long gap with no golfer.
    private static func shots(_ s: [Sample]) -> [Int] {
        var shot = [0], n = 0
        for i in 1..<s.count {
            let dt = s[i].time - s[i - 1].time
            let jump = SwingSignals.distance(s[i].hands, s[i - 1].hands) / s[i - 1].height
            let resized = abs(s[i].height - s[i - 1].height) / s[i - 1].height
            if (jump > 0.3 && dt < 0.06) || resized > 0.25 || dt > 1.0 { n += 1 }
            shot.append(n)
        }
        return shot
    }

    /// Hand height, averaged over five samples within one shot.
    private static func smoothedY(_ s: [Sample], shot: [Int]) -> [CGFloat] {
        s.indices.map { i in
            let window = (max(0, i - 2)...min(s.count - 1, i + 2)).filter { shot[$0] == shot[i] }.map { s[$0].hands.y }
            return window.reduce(0, +) / CGFloat(window.count)
        }
    }

    /// Indices of the tops, earliest first.
    private static func tops(_ s: [Sample], y: [CGFloat], shot: [Int], heights: [Int: Double]) -> [Int] {
        var result: [Int] = []
        for i in s.indices where y[i] < s[i].shoulderY {
            let drop = CGFloat(rise * heights[shot[i]]!)
            // The highest point between a clear drop on each side, in one shot.
            var left = i - 1, leftOK = false
            while left >= 0, shot[left] == shot[i], y[left] >= y[i] {
                if y[left] - y[i] >= drop { leftOK = true; break }
                left -= 1
            }
            guard leftOK else { continue }
            var right = i + 1, rightOK = false
            while right < s.count, shot[right] == shot[i], y[right] >= y[i] {
                if y[right] - y[i] >= drop { rightOK = true; break }
                right += 1
            }
            guard rightOK else { continue }
            // Flat tops: keep the first of equal samples.
            if let last = result.last, shot[last] == shot[i], y[last] == y[i], i - last < 10 { continue }
            result.append(i)
        }
        return result
    }

    /// The address before a top: where the hands sat lowest, in the same shot,
    /// after the previous swing's finish. Returns the start of the still
    /// window and its end (the last sample before the hands leave).
    private static func address(before top: Int, _ s: [Sample], y: [CGFloat], shot: [Int],
                                H: Double) -> (Int, Int)? {
        // Walk back to where the hands go below the hips.
        var k = top
        while k > 0, shot[k - 1] == shot[top], !(y[k] > s[k].pelvisY) { k -= 1 }
        guard y[k] > s[k].pelvisY else { return nil }
        // The low stretch before that: hands stay below the hips.
        var lo = k
        while lo > 0, shot[lo - 1] == shot[top], y[lo - 1] > s[lo - 1].pelvisY - CGFloat(0.05 * H) { lo -= 1 }
        // The lowest hands in the stretch, then the last moment still near them.
        guard let lowest = (lo...k).max(by: { y[$0] < y[$1] }) else { return nil }
        let base = s[lowest].hands
        guard let end = (lo...k).last(where: { SwingSignals.distance(s[$0].hands, base) / H < 0.04 }) else {
            return nil
        }
        var start = end
        while start > lo, SwingSignals.distance(s[start - 1].hands, base) / H < 0.04 { start -= 1 }
        return (start, end)
    }
}

extension BodyPose {
    func withTime(_ t: TimeInterval) -> BodyPose {
        var copy = self
        copy.time = t
        return copy
    }
}
