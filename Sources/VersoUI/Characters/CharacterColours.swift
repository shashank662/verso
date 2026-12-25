import CoreGraphics
import Foundation

/// Keep the two colours as worn. The same pair gives us both halves, whatever the window opacity.
struct CharacterColours: Hashable, Codable, Sendable {
    var ground: UInt32, accent: UInt32
    static let quiet = CharacterColours(ground: 0x555555, accent: Palette.named(.verso).dark.accent)

    func applying(_ traits: CharacterTraits?) -> Self {
        Self(ground: traits?.ground ?? ground, accent: traits?.accent ?? accent)
    }

    func side(dark: Bool) -> Palette.Side {
        let base = Oklab(0xff000000 | ground), highlight = Oklab(0xff000000 | accent)
        let gh = base.degrees, gc = base.chroma, ah = highlight.degrees
        func background(_ lightness: Double, _ factor: Double) -> UInt32 {
            Oklab(lightness: lightness, hue: base.hue, chroma: gc * factor).rgb
        }
        let paper = dark ? background(0.185, 0.42) : background(0.945, 0.16)
        let raised = dark ? background(0.225, 0.5) : background(0.985, 0.07)
        let hover = dark ? background(0.30, 0.68) : background(0.90, 0.26)
        let surfaces = [paper, raised, hover]
        func legible(_ lightness: Double, _ chroma: Double, _ degrees: Double, minimum: Double = 4.5) -> UInt32 {
            var light = lightness
            while true {
                let color = Oklab(lightness: light, hue: degrees * .pi / 180, chroma: chroma).rgb
                if light <= 0.02 || light >= 0.99 || surfaces.allSatisfy({ Contrast.ratio(color, $0) >= minimum }) { return color }
                light += dark ? 0.01 : -0.01
            }
        }
        // Use the red farther from the accent so a late date stands out.
        let crimson = 350.0, scarlet = 22.0
        let red = highlight.distance(to: crimson) > highlight.distance(to: scarlet) ? crimson : scarlet
        let late = legible(dark ? 0.72 : 0.52, dark ? 0.17 : 0.2, red)
        let good = legible(dark ? 0.78 : 0.5, 0.15, highlight.distance(to: 145) > 25 ? 150 : 175)
        let warn = legible(dark ? 0.80 : 0.53, 0.14, highlight.distance(to: 75) > 28 ? 65 : 48)
        return Palette.Side(ground: paper, raised: raised, hover: hover,
                            ink: legible(dark ? 0.93 : 0.25, gc * (dark ? 0.13 : 0.4), gh, minimum: 9),
                            ink2: legible(dark ? 0.77 : 0.45, gc * 0.25, gh, minimum: 4.8),
                            ink3: legible(dark ? 0.64 : 0.55, gc * 0.25, gh),
                            accent: legible(dark ? max(highlight.lightness, 0.66) : min(highlight.lightness, 0.58), max(highlight.chroma, 0.12), ah),
                            late: late, good: good, warn: warn,
                            hues: (0..<8).map { legible(dark ? 0.78 : 0.5, 0.12, ah + Double($0 * 45)) })
    }
}

private extension Oklab {
    var degrees: Double { hue * 180 / .pi }
    func distance(to angle: Double) -> Double { abs((degrees - angle).remainder(dividingBy: 360)) }
    var isRed: Bool { distance(to: 25) < 28 }
}

extension CharacterColours {
    /// The first resting frame is already cut out. Never sample a festive outfit or a moving gesture.
    static func sample(_ image: CGImage) -> Self {
        let pixels = IconLoader.swatch(image)
        var figure = 0, neutral = 0
        var bright = [Group](repeating: Group(), count: 36), all = bright
        for pixel in pixels where pixel >> 24 > 127 {
            let tint = Oklab(pixel)
            figure += 1
            guard tint.chroma >= 0.04 else { neutral += 1; continue }
            if (45...80).contains(tint.degrees), tint.chroma <= 0.12, (0.5...0.9).contains(tint.lightness) { continue }
            let index = Int(tint.degrees / 10) % all.count
            all[index].add(tint)
            if tint.chroma >= 0.09 { bright[index].add(tint) }
        }
        let groups = grouped(bright).filter { Double($0.count) > Double(figure) * 0.025 }.map(\.mean)
        let choices = groups.filter { !$0.isRed }
        let accent = (choices.isEmpty ? groups : choices).max { $0.chroma < $1.chroma }
        var colours = quiet
        if let accent { colours.accent = accent.rgb }
        if neutral * 2 <= figure {
            let other = grouped(all).filter { group in
                guard let accent else { return true }
                return accent.distance(to: group.mean.degrees) > 25
            }
            if let ground = other.max(by: { $0.count < $1.count }) { colours.ground = ground.mean.rgb }
        }
        return colours
    }

    private struct Group {
        var count = 0
        var l = 0.0, a = 0.0, b = 0.0
        mutating func add(_ color: Oklab) {
            count += 1; l += color.lightness; a += color.a; b += color.b
        }
        var mean: Oklab {
            Oklab(lightness: l / Double(count), hue: atan2(b, a), chroma: hypot(a, b) / Double(count))
        }
    }

    /// Give neighbouring hues to the strongest peak, including reds on both sides of zero.
    private static func grouped(_ histogram: [Group]) -> [Group] {
        var bins = histogram, result: [Group] = []
        while let peak = bins.indices.max(by: { bins[$0].count < bins[$1].count }), bins[peak].count > 0 {
            var group = Group()
            for offset in -1...1 {
                let index = (peak + bins.count + offset) % bins.count, part = bins[index]
                group.count += part.count; group.l += part.l; group.a += part.a; group.b += part.b
                bins[index] = Group()
            }
            result.append(group)
        }
        return result
    }
}
