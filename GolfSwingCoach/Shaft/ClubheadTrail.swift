import AVFoundation
import CoreGraphics
import ImageIO

/// Where the club head was at one moment of a swing.
struct ClubheadSample: Equatable {
    var time: TimeInterval
    /// Normalized, top-left origin.
    var head: CGPoint
    /// Found in the picture; false where it was estimated (blurred or hidden).
    var found: Bool
}

/// The club head's path through a swing, down the line. Where the shaft can
/// be seen (the backswing, the top, the follow-through) the club head is found
/// in each frame; through the blurred downswing it is estimated: the shaft's
/// angle is carried smoothly between the readings on either side (impact is
/// pinned to the address angle) and the club laid along it from the hands.
enum ClubheadTrail {
    /// Readings less clear than this are not used.
    static let minConfidence = 0.3
    /// Gaps longer than this are left empty rather than guessed.
    static let maxGap = 0.6

    /// Reads the frames of the swing from the video and builds the trail.
    nonisolated static func scan(url: URL, analysis a: SwingAnalysis, poses: [BodyPose],
                                 orientation: (CGAffineTransform) -> CGImagePropertyOrientation) async -> [ClubheadSample] {
        guard a.angle == .downTheLine else { return [] }
        let from = a.startTime - 0.05, to = a.endTime + 0.05
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let transform = try? await track.load(.preferredTransform),
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let fps = Double((try? await track.load(.nominalFrameRate)) ?? 30)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600),
                                       end: CMTime(seconds: to, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        let turn = orientation(transform)
        // At most about 60 readings a second: plenty for a smooth line.
        let every = max(1, Int((fps / 60).rounded()))
        var found: [(time: TimeInterval, reading: ShaftReading)] = []
        var index = 0
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); return [] }
            defer { index += 1 }
            guard index % every == 0, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard let position = searchPosition(at: time, a), let pose = nearest(poses, time),
                  let hands = pose.hands else { continue }
            let reading: ShaftReading? = autoreleasepool {
                guard let luma = LumaFrame(pixelBuffer: pixels, orientation: turn, time: time) else { return nil }
                return ShaftEstimator.estimate(in: luma, hands: hands, bodyHeight: a.bodyHeight, position: position,
                                               towardBall: a.towardBall)
            }
            if let reading, reading.confidence >= minConfidence, reading.head != nil {
                found.append((time, reading))
            }
        }
        return build(steady(found, analysis: a), analysis: a, poses: poses)
    }

    /// Drops readings that do not fit the swing: a club longer on camera than
    /// at address, or a head that jumps away from the readings either side of
    /// it (a background line taken for the shaft).
    static func steady(_ found: [(time: TimeInterval, reading: ShaftReading)],
                       analysis a: SwingAnalysis) -> [(time: TimeInterval, reading: ShaftReading)] {
        let aspect = CGFloat(a.aspect), h = max(a.bodyHeight, 0.01)
        func square(_ p: CGPoint) -> CGPoint { PoseGeometry.scaled(p, aspect: aspect) }
        var full: Double?
        if let ball = a.effectiveBall, let hands = a.address?.hands {
            full = SwingSignals.distance(square(ball), square(hands))
        }
        let fits = found.filter { f in
            guard let head = f.reading.head else { return false }
            guard let full else { return true }
            return SwingSignals.distance(square(head), square(f.reading.grip)) <= full * 1.25
        }
        // How far a head may move per second on camera (the downswing is not read).
        let maxSpeed = 6 * h
        return fits.indices.filter { i in
            let head = square(fits[i].reading.head!)
            let near = [i - 1, i + 1].filter { fits.indices.contains($0) }
            guard !near.isEmpty else { return true }
            return near.contains { j in
                let dt = max(abs(fits[j].time - fits[i].time), 1.0 / 60)
                return SwingSignals.distance(head, square(fits[j].reading.head!)) <= maxSpeed * dt + 0.03 * h
            }
        }.map { fits[$0] }
    }

    /// The search to use at `time`: the nearest P position whose shaft
    /// directions are known (none through the downswing and impact).
    static func searchPosition(at time: TimeInterval, _ a: SwingAnalysis) -> PPosition? {
        guard let nearest = a.positions.min(by: { abs($0.time - time) < abs($1.time - time) }),
              ShaftEstimator.searchRange(nearest.position, towardBall: a.towardBall) != nil else { return nil }
        return nearest.position
    }

    /// How far the shaft turns between two angles (radians, image axes). The
    /// club swings one way going back and the other way coming down and
    /// through, so a big turn (the top to impact is about half a circle) goes
    /// that way round, not just the shorter way.
    static func rotation(from a0: Double, to a1: Double, backswing: Bool, towardBall: Double) -> Double {
        var turn = (a1 - a0).truncatingRemainder(dividingBy: 2 * .pi)
        if turn > .pi { turn -= 2 * .pi }
        if turn < -.pi { turn += 2 * .pi }
        // With the ball to the right (+x) the angle grows going back and shrinks coming down.
        let way = (backswing ? 1.0 : -1.0) * (towardBall >= 0 ? 1 : -1)
        if abs(turn) > 100 * .pi / 180, turn * way < 0 { turn += way * 2 * .pi }
        return turn
    }

    static func nearest(_ poses: [BodyPose], _ time: TimeInterval) -> BodyPose? {
        guard let p = poses.min(by: { abs($0.time - time) < abs($1.time - time) }), abs(p.time - time) < 0.05
        else { return nil }
        return p
    }

    /// Found heads, plus estimates for every pose in the gaps between them.
    static func build(_ found: [(time: TimeInterval, reading: ShaftReading)], analysis a: SwingAnalysis,
                      poses: [BodyPose]) -> [ClubheadSample] {
        let aspect = CGFloat(a.aspect)
        func square(_ p: CGPoint) -> CGPoint { PoseGeometry.scaled(p, aspect: aspect) }
        func normal(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / aspect, y: p.y) }

        // The club's length on camera at address (hands to ball): it is
        // longest there; going back and through it points away and looks shorter.
        var full: Double?
        if let ball = a.effectiveBall, let hands = a.address?.hands {
            full = SwingSignals.distance(square(ball), square(hands))
        }

        // Shaft angle (grip toward head, square space) and length on camera, known at these times.
        var anchors: [(time: TimeInterval, angle: Double, length: Double)] = found.compactMap { f in
            guard let head = f.reading.head else { return nil }
            return (f.time, atan2(Double(f.reading.direction.y), Double(f.reading.direction.x)),
                    SwingSignals.distance(square(head), square(f.reading.grip)))
        }
        var atBall: ClubheadSample?
        if let impact = a.mark(.p7)?.time, let full, let ball = a.effectiveBall, let hands = a.address?.hands {
            let d = CGPoint(x: square(ball).x - square(hands).x, y: square(ball).y - square(hands).y)
            anchors.append((impact, atan2(Double(d.y), Double(d.x)), full))
            // At impact the club head is back at the ball.
            atBall = ClubheadSample(time: impact, head: ball, found: false)
        }
        anchors.sort { $0.time < $1.time }

        let top = a.mark(.p4)?.time ?? a.takeawayTime
        let impact = a.mark(.p7)?.time ?? .infinity
        var samples = found.compactMap { f in f.reading.head.map { ClubheadSample(time: f.time, head: $0, found: true) } }
        if let atBall, anchors.count >= 2 { samples.append(atBall) }
        let window = poses.filter { $0.time >= a.startTime && $0.time <= a.endTime }
        for pose in window where anchors.count >= 2 {
            let t = pose.time
            guard !found.contains(where: { abs($0.time - t) < 0.02 }),
                  let i = anchors.lastIndex(where: { $0.time <= t }), i + 1 < anchors.count else { continue }
            let (t0, a0, l0) = anchors[i], (t1, a1, l1) = anchors[i + 1]
            guard t1 - t0 <= maxGap, t1 > t0, let hands = pose.hands else { continue }
            let turn = rotation(from: a0, to: a1, backswing: t0 < top, towardBall: a.towardBall)
            var f = (t - t0) / (t1 - t0)
            // Coming down the wrists hold their angle and release late (lag).
            if t0 >= top, t1 <= impact + 0.01 { f *= f }
            let angle = a0 + turn * f
            let length = l0 + (l1 - l0) * f
            let h = square(hands)
            let head = CGPoint(x: h.x + CGFloat(cos(angle) * length), y: h.y + CGFloat(sin(angle) * length))
            samples.append(ClubheadSample(time: t, head: normal(head), found: false))
        }
        return smoothed(samples.sorted { $0.time < $1.time })
            .filter { (-0.02...1.02).contains($0.head.x) && (-0.02...1.02).contains($0.head.y) }
    }

    /// Five-point moving average along the found stretches (the head is found
    /// to a few pixels, which reads as a jagged line), never across a gap.
    /// Estimates are smooth already.
    static func smoothed(_ samples: [ClubheadSample]) -> [ClubheadSample] {
        samples.indices.map { i in
            guard samples[i].found else { return samples[i] }
            var xs: [CGFloat] = [], ys: [CGFloat] = []
            for j in max(0, i - 2)...min(samples.count - 1, i + 2)
            where samples[j].found && abs(samples[j].time - samples[i].time) <= 0.06 {
                xs.append(samples[j].head.x)
                ys.append(samples[j].head.y)
            }
            var s = samples[i]
            s.head = CGPoint(x: xs.reduce(0, +) / CGFloat(xs.count), y: ys.reduce(0, +) / CGFloat(xs.count))
            return s
        }
    }
}
