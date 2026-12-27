import AppKit
import CoreGraphics
import CoreText
import Foundation

let outputPath = CommandLine.arguments.dropFirst().first ?? "/tmp/iNet-AppIcon-1024.png"
let size = 1_024
let colorSpace = CGColorSpaceCreateDeviceRGB()

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    let red = CGFloat((hex >> 16) & 0xFF) / 255
    let green = CGFloat((hex >> 8) & 0xFF) / 255
    let blue = CGFloat(hex & 0xFF) / 255
    return CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}

let deepOrange = color(0xE96A00)
let brightOrange = color(0xFFB321)
let borderOrange = color(0xFFD9A6)
let shadowOrange = color(0xFF8A00, alpha: 0.16)

func textPath(_ text: String, fontName: String, fontSize: CGFloat, tracking: CGFloat = 0) -> CGPath {
    let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTKernAttributeName as String): tracking
    ]
    let attributed = NSAttributedString(string: text, attributes: attributes)
    let line = CTLineCreateWithAttributedString(attributed)
    let runs = CTLineGetGlyphRuns(line) as NSArray
    let result = CGMutablePath()

    for case let run as CTRun in runs {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { continue }
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        let runFont: CTFont
        if let value = attributes[kCTFontAttributeName] {
            runFont = value as! CTFont
        } else {
            runFont = font
        }

        for index in 0..<count {
            guard let glyphPath = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
            var transform = CGAffineTransform(translationX: positions[index].x, y: positions[index].y)
            if let transformed = glyphPath.copy(using: &transform) {
                result.addPath(transformed)
            }
        }
    }
    return result
}

func fittedPath(_ path: CGPath, in rect: CGRect) -> CGPath {
    let bounds = path.boundingBoxOfPath
    guard bounds.width > 0, bounds.height > 0 else { return path }
    let scale = min(rect.width / bounds.width, rect.height / bounds.height)
    var transform = CGAffineTransform(
        a: scale,
        b: 0,
        c: 0,
        d: scale,
        tx: rect.midX - bounds.midX * scale,
        ty: rect.midY - bounds.midY * scale
    )
    return path.copy(using: &transform) ?? path
}

func drawGradientText(_ path: CGPath, in rect: CGRect, context: CGContext) {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 26, color: color(0xFF7A00, alpha: 0.22))
    context.setFillColor(deepOrange)
    context.addPath(path)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(path)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [deepOrange, brightOrange] as CFArray,
        locations: [0.0, 1.0]
    )!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )
    context.restoreGState()
}

guard let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Unable to create bitmap context")
}

context.clear(CGRect(x: 0, y: 0, width: size, height: size))
context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)
context.interpolationQuality = .high

let tileRect = CGRect(x: 58, y: 58, width: 908, height: 908)
let tilePath = CGPath(
    roundedRect: tileRect,
    cornerWidth: 210,
    cornerHeight: 210,
    transform: nil
)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -18), blur: 44, color: color(0x8A4A00, alpha: 0.22))
context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
context.addPath(tilePath)
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(tilePath)
context.clip()
let backgroundGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0xFFFFFF), color(0xFFF9EF)] as CFArray,
    locations: [0.0, 1.0]
)!
context.drawLinearGradient(
    backgroundGradient,
    start: CGPoint(x: 512, y: 966),
    end: CGPoint(x: 512, y: 58),
    options: []
)
context.restoreGState()

context.saveGState()
context.addPath(tilePath)
context.setStrokeColor(borderOrange)
context.setLineWidth(8)
context.strokePath()
context.restoreGState()

// 轻微的蓝色内描边，保持白底干净，同时让图标在浅色桌面也清晰。
let innerRect = tileRect.insetBy(dx: 26, dy: 26)
let innerPath = CGPath(roundedRect: innerRect, cornerWidth: 188, cornerHeight: 188, transform: nil)
context.saveGState()
context.addPath(innerPath)
context.setStrokeColor(color(0xFF9A2E, alpha: 0.14))
context.setLineWidth(3)
context.strokePath()
context.restoreGState()

// 参考图比例：白色圆角底板上，大号艺术字占主要面积，右下角放小号终端提示符。
let monogramRect = CGRect(x: 150, y: 392, width: 724, height: 372)
let monogram = fittedPath(
    textPath("iNet", fontName: "SnellRoundhand-Black", fontSize: 720, tracking: -10),
    in: monogramRect
)
drawGradientText(monogram, in: monogramRect, context: context)

let promptRect = CGRect(x: 628, y: 224, width: 238, height: 132)
let prompt = fittedPath(
    textPath(">_", fontName: "Menlo-Bold", fontSize: 180, tracking: 4),
    in: promptRect
)
drawGradientText(prompt, in: promptRect, context: context)

guard let image = context.makeImage() else {
    fatalError("Unable to create image")
}
let representation = NSBitmapImageRep(cgImage: image)
guard let png = representation.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode PNG")
}
try png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
print(outputPath)
