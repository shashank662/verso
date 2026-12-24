import AppKit
import VersoCore
import SwiftUI

/// How see-through the windows are.
///
/// The glass itself is Apple's, so it follows the Liquid Glass slider in System Settings, Reduce Transparency and
/// Increase Contrast without any help. What Verso adds is a wash of the theme's own colour on top, and this decides how strong.
enum Glass {
    /// Where macOS 27 keeps the position of its Liquid Glass slider: 0 is clear, 1 is tinted. Apple does not document it,
    /// so when it is missing Verso assumes the middle, and the glass underneath still follows the real setting.
    static let systemKey = "NSGlassTintAmount"

    static func systemTint() -> Double {
        let value: Double? = switch UserDefaults.standard.object(forKey: systemKey) {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text)
        default: nil
        }
        return value.map { min(max($0, 0), 1) } ?? 0.5
    }

    /// Even at its clearest, text has to be readable over a white web page.
    static let clearest = 0.62

    static func opacity(systemTint: Double) -> Double { clearest + (1 - clearest) * systemTint }

    /// `chosen` is the user's own setting, or nil to go along with macOS.
    static func opacity(chosen: Double?) -> Double {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { return 1 }
        return min(max(chosen ?? opacity(systemTint: systemTint()), 0), 1)
    }

    /// Apple's regular glass darkens a white page by more than half all by itself. Below this the clear one takes over.
    static let frosted = 0.2
    static func style(_ opacity: Double) -> NSGlassEffectView.Style { opacity < frosted ? .clear : .regular }
    /// How strongly the theme's ground covers the glass. Where the two styles meet, both look equally dark.
    static func wash(_ opacity: Double) -> Double { opacity < frosted ? opacity / frosted * 0.57 : opacity }
    /// On clear glass, words get a soft edge in the colour of the ground, as subtitles do. Otherwise light words vanish on a white page.
    static func glow(_ opacity: Double) -> Double { max(0, 1 - opacity / frosted) }
}

/// Apple's glass under a window's content. It casts a shadow of its own, and the straight edges of the window cut that off, which
/// left a grey square behind the round corners. So nothing outside the rounded shape is drawn at all.
final class Pane: NSView {
    let glass = NSGlassEffectView()
    var corner: CGFloat { didSet { shape() } }

    init(_ surface: Surface) {
        corner = surface.layer?.cornerRadius ?? 0
        super.init(frame: surface.frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        glass.style = Glass.style(Look.shared.opacity)
        glass.contentView = surface
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        shape()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Created in code only") }

    private func shape() {
        glass.cornerRadius = corner
        layer?.cornerRadius = corner
    }
}

/// What a window's content stands on: the theme's ground, as see-through as the user wants it, with a rounded outline.
///
/// A layer of its own instead of a part of the SwiftUI view. The opacity slider then changes a single colour, and a window that
/// grows or shrinks by itself does not lay out its content again for every frame on the way.
final class Surface: NSView {
    let content: NSView
    /// Stays at the top and is always as wide as the window.
    let header: NSView?
    private let top: CGFloat, corner: CGFloat
    private final class Pages: NSView { override var isFlipped: Bool { true } }
    let pages: NSView = Pages()
    var accent = Look.shared.accent
    private var glow = 0.0

    init(_ content: NSView, corner: CGFloat, header: NSView? = nil, top: CGFloat = 0) {
        (self.content, self.header, self.top) = (content, header, header == nil ? 0 : top)
        self.corner = corner
        super.init(frame: content.frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        autoresizesSubviews = false
        layer?.cornerRadius = corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        pages.wantsLayer = true
        pages.autoresizesSubviews = false
        addSubview(pages)
        if let header { pages.addSubview(header) }
        pages.addSubview(content)
        place()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Created in code only") }

    /// Laid out once for the final size. While travelling the page holds on to one edge. When opening and closing
    /// it is drawn smaller, along with the header.
    struct Destination: Equatable { var size: CGSize; var keepsRight = false, scales = false }
    var settled: Destination? { didSet { if settled != oldValue { place() } } }

    // From the top down, so the content keeps still while the window grows upwards.
    override var isFlipped: Bool { true }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); place() }
    private func place() {
        let size = settled?.size ?? bounds.size
        func put(_ view: NSView, _ frame: CGRect) { if view.frame != frame { view.frame = frame } }
        let paper = settled?.scales == true ? size : bounds.size
        put(pages, CGRect(origin: .zero, size: paper))
        // Only the drawing. In a view with a scale of its own, lists round where they are at every step, and end up scrolled a little.
        let drawn = paper.width > 0 && paper.height > 0 ? CATransform3DMakeScale(bounds.width / paper.width, bounds.height / paper.height, 1) : CATransform3DIdentity
        if let layer = pages.layer, !CATransform3DEqualToTransform(layer.sublayerTransform, drawn) { layer.sublayerTransform = drawn }
        if let header { put(header, CGRect(x: 0, y: 0, width: paper.width, height: top)) }
        put(content, CGRect(x: settled?.keepsRight == true ? bounds.width - size.width : 0, y: top, width: size.width, height: max(0, size.height - top)))
    }

    func shine(_ amount: CGFloat, showing opacity: CGFloat) {
        if pages.alphaValue != opacity { pages.alphaValue = opacity }
        let radius = min(corner, min(bounds.width, bounds.height) / 3)
        if layer?.cornerRadius != radius {
            layer?.cornerRadius = radius
            (window?.contentView as? Pane)?.corner = radius
        }
        if glow != amount { glow = amount; outline() }
    }

    private func outline() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let side = dark ? Look.shared.tones.dark : Look.shared.tones.light
        let line = Theme.hex(side.ink, 0.13)
        layer?.borderColor = (glow > 0 ? line.blended(withFraction: glow, of: dark ? accent.dark : accent.light) : line)?.cgColor
    }

    override var wantsUpdateLayer: Bool { true }
    /// Called again whenever macOS changes between light and dark.
    override func updateLayer() {
        let look = Look.shared, isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, side = isDark ? look.tones.dark : look.tones.light
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        layer?.backgroundColor = Theme.hex(side.ground, Glass.wash(look.opacity)).cgColor
        // A tight edge around every letter, and a wide one around that.
        for (view, width) in [(header, 1.5), (content, 1.5), (pages, 5)] as [(NSView?, CGFloat)] {
            let strength = Glass.glow(look.opacity), glow = NSShadow()
            (glow.shadowColor, glow.shadowBlurRadius, glow.shadowOffset) = (Theme.hex(side.ground, strength), width, .zero)
            view?.shadow = strength > 0 ? glow : nil
        }
        outline()
    }
    /// After the theme or the opacity has changed.
    func repaint() {
        needsDisplay = true
        (window?.contentView as? Pane)?.glass.style = Glass.style(Look.shared.opacity)
    }
}
