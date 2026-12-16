import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// y down
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// Background: deep green to fairway green.
let bg = CGGradient(colorsSpace: space, colors: [rgb(0x0B2E24), rgb(0x16624A), rgb(0x2E9A5E)] as CFArray,
                    locations: [0, 0.6, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 1024), options: [])

// Soft ground glow.
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 880), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 880), endRadius: 420, options: [])

// Swing arc (the yellow hand trail), with a glow.
func swingArc(width: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 700, y: 820))
    path.addCurve(to: CGPoint(x: 300, y: 250), control1: CGPoint(x: 330, y: 860), control2: CGPoint(x: 170, y: 520))
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}
swingArc(width: 64, color: rgb(0xFFD23F, 0.18))
swingArc(width: 30, color: rgb(0xFFD23F, 0.95))

// Skeleton golfer at the top of the backswing, seen from behind.
let head = CGPoint(x: 560, y: 330)
let neck = CGPoint(x: 520, y: 420)
let hip = CGPoint(x: 410, y: 600)
let knee = CGPoint(x: 470, y: 730)
let ankle = CGPoint(x: 440, y: 860)
let knee2 = CGPoint(x: 500, y: 735)
let ankle2 = CGPoint(x: 500, y: 865)
let elbow = CGPoint(x: 430, y: 360)
let hands = CGPoint(x: 360, y: 280)
let clubEnd = CGPoint(x: 640, y: 215)

func bone(_ a: CGPoint, _ b: CGPoint, width: CGFloat = 34, color: CGColor = rgb(0xFFFFFF)) {
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.move(to: a)
    ctx.addLine(to: b)
    ctx.strokePath()
}

// Club shaft first (behind the body).
bone(hands, clubEnd, width: 14, color: rgb(0xE8F0EC))
bone(neck, hip); bone(neck, head, width: 30)
bone(hip, knee); bone(knee, ankle)
bone(hip, knee2, width: 30, color: rgb(0xD8E6DF)); bone(knee2, ankle2, width: 30, color: rgb(0xD8E6DF))
bone(neck, elbow); bone(elbow, hands)

ctx.setFillColor(rgb(0xFFFFFF))
ctx.fillEllipse(in: CGRect(x: head.x - 52, y: head.y - 52, width: 104, height: 104))

// Joint dots, hands in yellow like the live overlay.
for p in [neck, hip, knee, elbow] {
    ctx.setFillColor(rgb(0x1E7A52))
    ctx.fillEllipse(in: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22))
}
ctx.setFillColor(rgb(0xFFD23F))
ctx.fillEllipse(in: CGRect(x: hands.x - 26, y: hands.y - 26, width: 52, height: 52))

// Ball.
ctx.setFillColor(rgb(0xFFFFFF))
ctx.fillEllipse(in: CGRect(x: 690, y: 838, width: 52, height: 52))

// Sound waves from the head: spoken feedback.
ctx.setStrokeColor(rgb(0xFFFFFF, 0.9))
ctx.setLineCap(.round)
for (i, r) in [70.0, 115.0, 160.0].enumerated() {
    ctx.setLineWidth(22 - CGFloat(i) * 3)
    ctx.setAlpha(1 - CGFloat(i) * 0.25)
    ctx.addArc(center: head, radius: r + 30, startAngle: -.pi / 5, endAngle: .pi / 5, clockwise: false)
    ctx.strokePath()
}
ctx.setAlpha(1)

let image = ctx.makeImage()!
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out.path)")
