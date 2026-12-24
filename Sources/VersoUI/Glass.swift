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
        return min(max(chosen ?? opacity(systemTint: systemTint()), 0.2), 1)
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
    /// it scales along with the header.
    struct Destination: Equatable { var size: CGSize; var keepsRight = false, scales = false }
    var settled: Destination? { didSet { if settled != oldValue { place() } } }

    // From the top down, so the content keeps still while the window grows upwards.
    override var isFlipped: Bool { true }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); place() }
    private func place() {
        let size = settled?.size ?? bounds.size
        func put(_ view: NSView, _ frame: CGRect) { if view.frame != frame { view.frame = frame } }
        // AppKit scales the whole layer, and converts clicks by exactly the same amount.
        put(pages, bounds)
        let paper = settled?.scales == true ? size : bounds.size
        if pages.bounds.size != paper { pages.bounds.size = paper }
        if let header { put(header, CGRect(x: 0, y: 0, width: paper.width, height: top)) }
        put(content, CGRect(x: settled?.keepsRight == true ? bounds.width - size.width : 0, y: top, width: size.width, height: max(0, size.height - top)))
    }

    func shine(_ amount: CGFloat, showing opacity: CGFloat) {
        if pages.alphaValue != opacity { pages.alphaValue = opacity }
        let radius = min(corner, min(bounds.width, bounds.height) / 3)
        if layer?.cornerRadius != radius {
            layer?.cornerRadius = radius
            (window?.contentView as? NSGlassEffectView)?.cornerRadius = radius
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
        layer?.backgroundColor = Theme.hex(side.ground, look.opacity).cgColor
        outline()
    }
    /// After the theme or the opacity has changed.
    func repaint() { needsDisplay = true }
}
