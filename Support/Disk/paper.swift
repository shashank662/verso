// swift Support/Disk/paper.swift
// Add --preview to see the labels in both appearances in .build.
import AppKit

func colour(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
}
/// The words stay in the upper 400 points. Below that the path bar may cover it.
let size = CGSize(width: 640, height: 440)
let ink = colour(0x251E42), purple = colour(0x5440CC), gold = colour(0xFFC44D)

func words(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ colour: NSColor, _ x: CGFloat, _ y: CGFloat) {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour])
    line.draw(at: CGPoint(x: x - line.size().width / 2, y: y - line.size().height / 2))
}

func paper(_ pen: CGContext, label: NSColor?) {
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func paint(_ path: CGPath, _ fill: NSColor, width: CGFloat = 0) {
        pen.addPath(path)
        pen.setFillColor(fill.cgColor)
        pen.setStrokeColor(ink.cgColor)
        pen.setLineWidth(width)
        pen.drawPath(using: width == 0 ? .fill : .fillStroke)
    }
    func dots(_ x: CGFloat, _ y: CGFloat, _ spread: Int, _ tint: NSColor) {
        pen.setFillColor(tint.cgColor)
        for row in 0..<spread {
            for col in 0..<(spread - row) {
                let r = 2.2 * CGFloat(spread - col - row) / CGFloat(spread)
                pen.fillEllipse(in: CGRect(x: x - CGFloat(col * 9 + row % 2 * 4) - r, y: y - CGFloat(row * 6) - r, width: r * 2, height: r * 2))
            }
        }
    }
    pen.setLineJoin(.round)
    pen.setLineCap(.round)
    pen.setFillColor(colour(0xFFF9ED).cgColor)
    pen.fill(CGRect(origin: .zero, size: size))

    let hill = CGMutablePath()
    hill.move(to: point(0, 304))
    hill.addCurve(to: point(640, 306), control1: point(220, 316), control2: point(420, 294))
    hill.addLine(to: point(640, size.height))
    hill.addLine(to: point(0, size.height))
    paint(hill, colour(0xEBE8FA))
    dots(638, size.height - 3, 21, colour(0xCDC6F1))
    pen.saveGState()
    pen.translateBy(x: 640, y: 0)
    pen.scaleBy(x: -1, y: 1)
    dots(638, size.height - 3, 21, colour(0xCDC6F1))
    pen.restoreGState()

    let bubble = CGMutablePath()
    bubble.move(to: point(63, 34))
    bubble.addQuadCurve(to: point(270, 34), control: point(162, 26))
    bubble.addCurve(to: point(288, 81), control1: point(292, 34), control2: point(291, 56))
    bubble.addQuadCurve(to: point(270, 96), control: point(287, 95))
    bubble.addQuadCurve(to: point(187, 99), control: point(235, 99))
    bubble.addQuadCurve(to: point(155, 121), control: point(182, 118))
    bubble.addQuadCurve(to: point(161, 99), control: point(167, 110))
    bubble.addQuadCurve(to: point(63, 96), control: point(102, 99))
    bubble.addQuadCurve(to: point(43, 80), control: point(45, 96))
    bubble.addCurve(to: point(63, 34), control1: point(41, 55), control2: point(40, 34))
    bubble.closeSubpath()
    pen.saveGState()
    pen.translateBy(x: 4, y: 4)
    paint(bubble, purple, width: 2)
    pen.restoreGState()
    paint(bubble, .white, width: 2.7)
    pen.saveGState()
    pen.addPath(bubble)
    pen.clip()
    dots(287, 94, 10, colour(0xDCD7FA))
    pen.restoreGState()
    let star = CGMutablePath()
    for i in 0..<22 {
        let angle = CGFloat(i) * .pi / 11 + 0.16, r: CGFloat = i.isMultiple(of: 2) ? 20 : 15
        let tip = point(49 + cos(angle) * r, 40 + sin(angle) * r)
        if i == 0 { star.move(to: tip) } else { star.addLine(to: tip) }
    }
    star.closeSubpath()
    paint(star, gold, width: 2)
    words("!", 21, .heavy, ink, 49, 40)
    words("Drag me over there", 22, .heavy, ink, 166, 64)

    let arrow = CGMutablePath()
    arrow.move(to: point(245, 191))
    arrow.addCurve(to: point(355, 166), control1: point(269, 165), control2: point(310, 154))
    arrow.addQuadCurve(to: point(347, 143), control: point(354, 156))
    arrow.addQuadCurve(to: point(395, 183), control: point(375, 158))
    arrow.addQuadCurve(to: point(343, 205), control: point(368, 190))
    arrow.addQuadCurve(to: point(356, 183), control: point(349, 194))
    arrow.addCurve(to: point(245, 191), control1: point(324, 172), control2: point(283, 170))
    arrow.closeSubpath()
    pen.saveGState()
    pen.translateBy(x: 2, y: 3)
    paint(arrow, ink, width: 2)
    pen.restoreGState()
    paint(arrow, gold, width: 2.6)
    pen.setStrokeColor(purple.cgColor)
    pen.setLineWidth(4)
    for (a, b) in [(point(461, 118), point(451, 104)), (point(479, 111), point(481, 89)), (point(496, 117), point(511, 103))] {
        pen.strokeLineSegments(between: [a, b])
    }
    for (x, name) in [(CGFloat(160), "Verso"), (480, "Applications")] {
        let tag = CGRect(x: x - 67, y: 259, width: 134, height: 26)
        paint(CGPath(roundedRect: tag, cornerWidth: 13, cornerHeight: 13, transform: nil), colour(0x757391))
        if let label { words(name, 13, .regular, label, x, 271) }
    }
    words("Then open me from Applications. If macOS stops me, click Done and allow me in", 15, .medium, ink, 320, 340)
    words("System Settings → Privacy & Security → Open Anyway", 16, .bold, purple, 320, 365)
}

func draw(_ scale: Int, label: NSColor? = nil) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.translateBy(x: 0, y: size.height * CGFloat(scale))
    context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    paper(context, label: label)
    NSGraphicsContext.restoreGraphicsState()
    bitmap.size = size
    return bitmap
}

let images = [draw(1), draw(2)]
let tiff = NSBitmapImageRep.tiffRepresentationOfImageReps(in: images, using: .lzw, factor: 1)!
try tiff.write(to: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Paper.tiff"))
if CommandLine.arguments.contains("--preview") {
    for scale in [1, 2] {
        for (name, label) in [("dark", NSColor.white), ("light", NSColor.black)] {
            let png = draw(scale, label: label).representation(using: .png, properties: [:])!
            try png.write(to: URL(filePath: ".build/\(name)-\(scale).png"))
        }
    }
}
