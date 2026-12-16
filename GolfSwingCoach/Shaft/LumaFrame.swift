import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// A small grey-scale copy of one video frame, upright, kept so the club shaft
/// can be looked for after the swing is over.
struct LumaFrame {
    let time: TimeInterval
    let width: Int
    let height: Int
    var pixels: [UInt8]
    /// Optional, same size: brightness with yellow and orange lifted (low blue
    /// difference), so a coloured ball stands out from grass like a white one.
    /// Only made for frames at address, where the ball is looked for.
    var ballPixels: [UInt8]?

    init(time: TimeInterval, width: Int, height: Int, pixels: [UInt8], ballPixels: [UInt8]? = nil) {
        self.time = time
        self.width = width
        self.height = height
        self.pixels = pixels
        self.ballPixels = ballPixels
    }

    /// How much a pixel looks like a ball: its brightness, plus a lift for
    /// strong yellow/orange. Grass, even sunlit, has too little to be lifted.
    @inline(__always) static func ballness(luma: Int, cb: Int) -> UInt8 {
        let yellow = max(0, (128 - cb) - 40)
        return UInt8(min(255, luma + 2 * yellow))
    }

    /// Grey copy of an upright still image (a frame read back from a saved video),
    /// with its longer side at most `maxSide`.
    init?(cgImage: CGImage, time: TimeInterval, maxSide: Int = 1920) {
        let scale = min(1, Double(maxSide) / Double(max(cgImage.width, cgImage.height)))
        let w = max(1, Int(Double(cgImage.width) * scale)), h = max(1, Int(Double(cgImage.height) * scale))
        var out = [UInt8](repeating: 0, count: w * h)
        let drawn = out.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        self.init(time: time, width: w, height: h, pixels: out)
    }

    /// Downscales the luma of a 420 (video or full range) or BGRA buffer so
    /// its longer side is at most `maxSide`, turning it upright on the way.
    init?(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up, time: TimeInterval,
          maxSide: Int = 720, ballChannel: Bool = false) {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let planar = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        guard planar || format == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let base = planar ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) : CVPixelBufferGetBaseAddress(pixelBuffer)
        guard let base else { return nil }
        let w0 = planar ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) : CVPixelBufferGetWidth(pixelBuffer)
        let h0 = planar ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) : CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = planar ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) : CVPixelBufferGetBytesPerRow(pixelBuffer)
        let src = base.assumingMemoryBound(to: UInt8.self)

        let sideways = orientation == .left || orientation == .right
        let (uw, uh) = sideways ? (h0, w0) : (w0, h0)
        let scale = min(1, Double(maxSide) / Double(max(uw, uh)))
        let ow = max(1, Int(Double(uw) * scale)), oh = max(1, Int(Double(uh) * scale))
        var out = [UInt8](repeating: 0, count: ow * oh)
        var ball = ballChannel ? [UInt8](repeating: 0, count: ow * oh) : nil
        let chroma = planar ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1)?.assumingMemoryBound(to: UInt8.self) : nil
        let chromaRow = planar ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1) : 0
        /// Blue-difference chroma (Cb) at a stored point, 128 = no colour.
        @inline(__always) func blueDifference(_ sx: Int, _ sy: Int) -> Int {
            let x = min(max(sx, 0), w0 - 1), y = min(max(sy, 0), h0 - 1)
            if planar {
                guard let chroma else { return 128 }
                return Int(chroma[(y / 2) * chromaRow + (x / 2) * 2])
            }
            let p = src + y * rowBytes + x * 4
            return 128 + ((-43 * Int(p[2]) - 85 * Int(p[1]) + 128 * Int(p[0])) >> 8)
        }

        @inline(__always) func luma(_ sx: Int, _ sy: Int) -> Int {
            let x = min(max(sx, 0), w0 - 1), y = min(max(sy, 0), h0 - 1)
            if planar { return Int(src[y * rowBytes + x]) }
            let p = src + y * rowBytes + x * 4
            return (Int(p[2]) * 77 + Int(p[1]) * 150 + Int(p[0]) * 29) >> 8
        }
        /// Upright point to stored point.
        @inline(__always) func source(_ ux: Int, _ uy: Int) -> (Int, Int) {
            switch orientation {
            case .right: return (uy, h0 - 1 - ux)
            case .left: return (w0 - 1 - uy, ux)
            case .down: return (w0 - 1 - ux, h0 - 1 - uy)
            default: return (ux, uy)
            }
        }
        let step = 1 / scale
        for y in 0..<oh {
            let uy = Int((Double(y) + 0.5) * step)
            for x in 0..<ow {
                let ux = Int((Double(x) + 0.5) * step)
                // 2×2 average so a thin shaft does not vanish between samples.
                let (a, b) = source(ux, uy), (c, d) = source(ux + 1, uy + 1)
                let l = (luma(a, b) + luma(c, d) + luma(a, d) + luma(c, b)) >> 2
                out[y * ow + x] = UInt8(l)
                if ball != nil {
                    ball![y * ow + x] = Self.ballness(luma: l, cb: blueDifference(a, b))
                }
            }
        }
        self.init(time: time, width: ow, height: oh, pixels: out, ballPixels: ball)
    }

    /// Bilinear sample at a pixel position; 0 outside the frame.
    @inline(__always) func sample(_ x: Double, _ y: Double) -> Double {
        guard x >= 0, y >= 0, x < Double(width - 1), y < Double(height - 1) else { return .nan }
        let x0 = Int(x), y0 = Int(y)
        let fx = x - Double(x0), fy = y - Double(y0)
        let i = y0 * width + x0
        let a = Double(pixels[i]), b = Double(pixels[i + 1])
        let c = Double(pixels[i + width]), d = Double(pixels[i + width + 1])
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }
}

/// The last few seconds of frames, plus the latest frame at address.
struct FrameRing {
    var window: TimeInterval = 3.0
    var maxCount = 180
    private(set) var frames: [LumaFrame] = []
    /// The newest frame taken while the golfer was still at address.
    var addressFrame: LumaFrame?

    mutating func append(_ frame: LumaFrame) {
        // Only the newest frame keeps its colour channel (the address frame
        // keeps its own copy), so the ring stays small.
        if !frames.isEmpty { frames[frames.count - 1].ballPixels = nil }
        frames.append(frame)
        let cutoff = frame.time - window
        let drop = frames.firstIndex { $0.time >= cutoff } ?? frames.count
        if drop > 0 { frames.removeFirst(drop) }
        if frames.count > maxCount { frames.removeFirst(frames.count - maxCount) }
    }

    mutating func removeAll() {
        frames.removeAll()
        addressFrame = nil
    }

    /// The frame nearest `time`, if one is within `tolerance` seconds.
    func frame(at time: TimeInterval, tolerance: TimeInterval = 0.03) -> LumaFrame? {
        var best: LumaFrame?
        for f in frames where best == nil || abs(f.time - time) < abs(best!.time - time) { best = f }
        if let addressFrame, best == nil || abs(addressFrame.time - time) < abs(best!.time - time) { best = addressFrame }
        guard let best, abs(best.time - time) <= tolerance else { return nil }
        return best
    }
}
