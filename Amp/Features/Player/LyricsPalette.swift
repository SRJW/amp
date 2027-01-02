import SwiftUI
import UIKit

/// Embedded album artwork and a saved artist photo need different decoding paths.
enum ArtworkPaletteSource: Equatable, Sendable {
    case track(URL?)
    case image(URL?)

    var url: URL? {
        switch self {
        case .track(let url), .image(let url): url
        }
    }

    var isImage: Bool { if case .image = self { true } else { false } }
}

/// Now Playing's lyrics colours, taken from the album artwork: a calm [surface] in the artwork's
/// own hue (muted, so text reads well), a [gradient] around it (a lighter tone, the
/// surface and a deeper tone in the same hue),
/// and text colours chosen for contrast against every stop. Dark and light appearances share
/// the sampled hues; the image itself stays unchanged. ARGB values.
struct LyricsPalette: Equatable, Sendable {
    let surface: UInt32
    /// Unmodified sampled artwork colour, independent of the readable lyrics theme.
    var artworkDominant: UInt32 = ArtworkColors.fallback.primary
    /// Vivid chromatic colour extracted from the artwork for hero action buttons (like Artist Play/i/★).
    var artworkAccent: UInt32 = ArtworkColors.fallback.primary
    /// Rich colour sampled from the lower quarter of the artwork so album pages melt cleanly into the backdrop.
    var bottomEdgeColor: UInt32 = ArtworkColors.fallback.primary
    /// Top to bottom; [surface] in the middle.
    let gradient: [UInt32]
    /// Headings and the active line.
    let content: UInt32
    /// Inactive lines: secondary, still readable (at least 3:1).
    let secondary: UInt32
    /// A restrained accent in the artwork's hue (the timed word), at least 4.5:1.
    let accent: UInt32
    /// The card's diagonal gradient: a lighter tone of the hue, [surface], and a deeper tone in the
    /// artwork's second colour when it has one (otherwise the same hue). [content] reads on every stop.
    let cardGradient: [UInt32]
    /// A light (or, under dark text, deep) tint of the hue for a card's rim.
    let rim: UInt32
    private struct Seed: Equatable, Sendable {
        let hue: Float
        let saturation: Float
        let lightness: Float
        let secondHue: Float?
    }
    private let seed: Seed
    private let lightAppearance: Bool

    /// No artwork (or still loading): neutral, so another hue never flashes over a real cover.
    static let fallback = from(hue: 210, saturation: 0, artworkLightness: 0.16)

    static let textContrast = 4.5

    /// Below this weighted saturation the artwork reads as black and white: a neutral surface.
    private static let neutralSaturation: Float = 0.08
    private static let hueBins = 24
    private static let neutralColourfulness = 0.05
    /// The second colour's band starts this many bins (15° each) from the first...
    private static let secondHueMinBins = 3
    /// ...and needs at least this share of the first colour's votes.
    private static let secondHueShare = 0.3
    private static let opaque: UInt32 = 128

    private static let cardUpperSaturation: Float = 0.95
    private static let cardLowerSaturation: Float = 0.8
    private static let cardLighter: Float = 0.06
    private static let cardDeeper: Float = 0.1
    private static let rimSaturationBoost: Float = 0.1
    private static let rimLight: Float = 0.52
    private static let rimDeep: Float = 0.38
    private static let upperSaturation: Float = 0.85
    private static let lowerSaturation: Float = 0.75
    private static let lighter: Float = 0.06
    private static let deeper: Float = 0.09
    private static let maxStop: Float = 0.94
    private static let minStop: Float = 0.07
    private static let half = 0.18
    private static let neutralSurface: Float = 0.12
    private static let neutralLift: Float = 0.04
    private static let darkSurface: Float = 0.12
    private static let darkLift: Float = 0.06
    private static let maxDarkSurface: Float = 0.18
    private static let saturationGain: Float = 1.2
    private static let minSurfaceSaturation: Float = 0.18
    private static let maxSurfaceSaturation: Float = 0.4
    private static let secondaryAlpha: Float = 0.66
    private static let secondaryContrast = 3.0
    private static let lightText: UInt32 = 0xFFF7_F3F2
    private static let darkText: UInt32 = 0xFF17_141A
    private static let stopStep: Float = 0.02
    private static let accentLightStart: Float = 0.62
    private static let accentDarkStart: Float = 0.32
    private static let accentStep: Float = 0.04
    private static let accentSteps = 6
    private static let accentSaturation: Float = 0.45
    private static let blendStep: Float = 0.05

    /// The palette of artwork with these [pixels] (ARGB, a small sample is plenty).
    static func fromPixels(_ pixels: [UInt32]) -> LyricsPalette {
        // The artwork's strongest colour: pixels vote for their hue with their colourfulness
        // (saturation that is visible, i.e. not near black or white); the winning hue band and its
        // neighbours set the hue. Averaging every hue instead lets competing colours cancel out
        // into grey. Lightness is the plain average.
        var votes = [Double](repeating: 0, count: hueBins)
        var xs = [Double](repeating: 0, count: hueBins)
        var ys = [Double](repeating: 0, count: hueBins)
        var colourfulness = 0.0
        var lightness = 0.0
        var counted = 0
        for pixel in pixels where pixel >> 24 >= opaque {
            let hsl = hslOf(pixel)
            let chroma = Double(hsl.s * (1 - abs(hsl.l * 2 - 1)))
            let bin = binOf(hsl.h)
            let angle = Double(hsl.h) * .pi / 180
            votes[bin] += chroma
            xs[bin] += cos(angle) * chroma
            ys[bin] += sin(angle) * chroma
            colourfulness += chroma
            lightness += Double(hsl.l)
            counted += 1
        }
        if counted == 0 { return fallback }
        var best = 0
        for bin in votes.indices where votes[bin] > votes[best] { best = bin }
        let band = [best - 1, best, best + 1].map { ($0 % hueBins + hueBins) % hueBins }
        let x = band.reduce(0.0) { $0 + xs[$1] }
        let y = band.reduce(0.0) { $0 + ys[$1] }
        let bandVotes = band.reduce(0.0) { $0 + votes[$1] }
        let hue = Float(degrees(atan2(y, x)))
        // A second colour: the strongest hue band well away from the first, if it carries real weight.
        var secondBin: Int?
        for bin in votes.indices where binDistance(bin, best) >= secondHueMinBins {
            if secondBin == nil || votes[bin] > votes[secondBin!] { secondBin = bin }
        }
        let second = secondBin.flatMap { bin in
            votes[bin] >= votes[best] * secondHueShare ? Float(degrees(atan2(ys[bin], xs[bin]))) : nil
        }
        // Neutral when the artwork as a whole has hardly any colour; otherwise as colourful as its strongest colour.
        let overall = colourfulness / Double(counted)
        let saturation: Float = overall < neutralColourfulness ? 0 : Float(bandVotes / bandPixels(pixels, band))
        var palette = from(hue: hue, saturation: saturation, artworkLightness: Float(lightness / Double(counted)), secondHue: second)
        let extracted = DominantColorExtractor.colors(pixels: pixels)
        palette.artworkDominant = extracted.primary
        palette.artworkAccent = saturation < neutralSaturation ? extracted.primary : extracted.accent
        let bottomCount = max(pixels.count / 4, 1)
        palette.bottomEdgeColor = edgeColor(in: pixels.suffix(bottomCount), fallback: extracted.primary)
        return palette
    }

    private static func edgeColor(in slice: ArraySlice<UInt32>, fallback: UInt32) -> UInt32 {
        var votes = [Double](repeating: 0, count: hueBins)
        var xs = [Double](repeating: 0, count: hueBins)
        var ys = [Double](repeating: 0, count: hueBins)
        var satSum = [Double](repeating: 0, count: hueBins)
        var lightSum = [Double](repeating: 0, count: hueBins)
        var countByBin = [Int](repeating: 0, count: hueBins)
        var totalL = 0.0
        var totalS = 0.0
        var totalCount = 0
        for pixel in slice where pixel >> 24 >= opaque {
            let hsl = hslOf(pixel)
            let chroma = Double(hsl.s * (1 - abs(hsl.l * 2 - 1))) + 0.05
            let bin = binOf(hsl.h)
            let angle = Double(hsl.h) * .pi / 180
            votes[bin] += chroma
            xs[bin] += cos(angle) * chroma
            ys[bin] += sin(angle) * chroma
            satSum[bin] += Double(hsl.s)
            lightSum[bin] += Double(hsl.l)
            countByBin[bin] += 1
            totalS += Double(hsl.s)
            totalL += Double(hsl.l)
            totalCount += 1
        }
        guard totalCount > 0 else { return fallback }
        var best = 0
        for bin in votes.indices where votes[bin] > votes[best] { best = bin }
        let band = [best - 1, best, best + 1].map { ($0 % hueBins + hueBins) % hueBins }
        let bandCount = band.reduce(0) { $0 + countByBin[$1] }
        guard bandCount > 0 else { return fallback }
        let x = band.reduce(0.0) { $0 + xs[$1] }
        let y = band.reduce(0.0) { $0 + ys[$1] }
        let hue = Float(degrees(atan2(y, x)))
        let avgSat = Float(band.reduce(0.0) { $0 + satSum[$1] } / Double(bandCount))
        let avgLight = Float(band.reduce(0.0) { $0 + lightSum[$1] } / Double(bandCount))
        if Float(totalS / Double(totalCount)) < 0.08 && avgSat < 0.12 {
            return hslToArgb(hue, 0, Float(totalL / Double(totalCount)).clamped(0.14, 0.30))
        }
        return hslToArgb(hue, avgSat.clamped(0.28, 0.90), avgLight.clamped(0.16, 0.42))
    }

    private static func degrees(_ radians: Double) -> Double {
        (radians * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    private static func binOf(_ hue: Float) -> Int {
        Int(hue / (360 / Float(hueBins))).clamped(0, hueBins - 1)
    }

    private static func binDistance(_ a: Int, _ b: Int) -> Int {
        min(abs(a - b), hueBins - abs(a - b))
    }

    /// How many opaque pixels fall in the hue [band] (for the band's average colourfulness).
    private static func bandPixels(_ pixels: [UInt32], _ band: [Int]) -> Double {
        let n = pixels.filter { pixel in
            let hsl = hslOf(pixel)
            return pixel >> 24 >= opaque && hsl.s > 0 && band.contains(binOf(hsl.h))
        }.count
        return Double(max(n, 1))
    }

    static func from(hue: Float, saturation: Float, artworkLightness: Float, secondHue: Float? = nil, light: Bool = false) -> LyricsPalette {
        let neutral = saturation < neutralSaturation
        let surfaceSaturation = neutral ? 0 : (saturation * saturationGain).clamped(minSurfaceSaturation, maxSurfaceSaturation) * (light ? 0.5 : 1)
        let surfaceLightness: Float
        if light {
            surfaceLightness = 0.90 + 0.03 * artworkLightness
        } else if neutral {
            surfaceLightness = neutralSurface + neutralLift * artworkLightness
        } else {
            surfaceLightness = min(darkSurface + darkLift * artworkLightness, maxDarkSurface)
        }
        let content = readableOn(hslToArgb(hue, surfaceSaturation, surfaceLightness))
        let isLightText = content == lightText
        // Text must read on every part of the gradient: a stop too close to the text steps away from it. No hue is invented to create depth.
        let surface = readableStop(hue, surfaceSaturation, surfaceLightness, content, isLightText)
        let top = readableStop(hue, surfaceSaturation * upperSaturation,
                               min(surfaceLightness + lighter, maxStop), content, isLightText)
        let bottom = readableStop(hue, surfaceSaturation * lowerSaturation,
                                  max(surfaceLightness - deeper, minStop), content, isLightText)
        let gradient = [top, surface, bottom]
        let cardTop = readableStop(hue, surfaceSaturation * cardUpperSaturation,
                                   min(surfaceLightness + cardLighter, maxStop), content, isLightText)
        let cardBottom = readableStop(secondHue ?? hue, surfaceSaturation * cardLowerSaturation,
                                      max(surfaceLightness - cardDeeper, minStop), content, isLightText)
        let cardGradient = [cardTop, surface, cardBottom]
        // Secondary text and the accent read on the lyrics gradient and on the card gradient alike.
        var weakest = gradient[0]
        for stop in gradient + cardGradient where contrast(content, stop) < contrast(content, weakest) { weakest = stop }
        let dark = relativeLuminance(weakest) < half
        let secondary = blendUntil(content, weakest, alpha: secondaryAlpha, minimumContrast: secondaryContrast)
        let accent = neutral ? content : accentOn(weakest, hue: hue, dark: dark)
        let rim = hslToArgb(hue, neutral ? 0 : min(surfaceSaturation + rimSaturationBoost, maxSurfaceSaturation), isLightText ? rimLight : rimDeep)
        return LyricsPalette(surface: surface, gradient: gradient, content: content, secondary: secondary,
                             accent: accent, cardGradient: cardGradient, rim: rim,
                             seed: Seed(hue: hue, saturation: saturation, lightness: artworkLightness, secondHue: secondHue), lightAppearance: light)
    }

    /// Preserve the original sampled hue rather than extracting it again from rounded UI tones.
    func forScheme(_ scheme: ColorScheme) -> LyricsPalette {
        let light = scheme == .light
        guard light != lightAppearance else { return self }
        var palette = Self.from(hue: seed.hue, saturation: seed.saturation, artworkLightness: seed.lightness,
                                secondHue: seed.secondHue, light: light)
        palette.artworkDominant = artworkDominant
        palette.artworkAccent = artworkAccent
        palette.bottomEdgeColor = bottomEdgeColor
        return palette
    }

    /// Light or dark text, whichever contrasts more with [surface].
    static func readableOn(_ surface: UInt32) -> UInt32 {
        contrast(lightText, surface) >= contrast(darkText, surface) ? lightText : darkText
    }

    /// Filled controls can be a deeper shade than foreground links and icons, which still
    /// need to contrast against the page. Both keep the same sampled hue.
    var buttonFill: UInt32 {
        let tone = hslOf(surface)
        return hslToArgb(lightAppearance ? seed.hue : tone.h, tone.s,
                         lightAppearance ? 0.82 : (tone.s < Self.neutralSaturation ? 0.26 : 0.28))
    }

    var onButtonFill: UInt32 { Self.readableOn(buttonFill) }

    /// Luminous accent hue derived from the artist portrait/artwork for hero action buttons
    /// (Play circle fill and i / Shuffle / Star icon tint), falling back to crisp white on monochrome art.
    var vibrantButtonAccent: UInt32 {
        guard seed.saturation >= Self.neutralSaturation else { return 0xFFFF_FFFF }
        let accentHsl = hslOf(artworkAccent)
        let useExtracted = accentHsl.s >= 0.24 && accentHsl.l > 0.14 && accentHsl.l < 0.90
        let chosenHue = useExtracted ? accentHsl.h : seed.hue
        let chosenSat = useExtracted ? accentHsl.s : seed.saturation
        guard chosenSat >= Self.neutralSaturation else { return 0xFFFF_FFFF }
        let targetSat = (chosenSat * 1.25).clamped(0.64, 0.90)
        // Greens and yellows read vibrantly around l ≈ 0.66–0.72; deeper blues/purples need slightly higher lightness on dark backdrops.
        let baseLight: Float = (chosenHue >= 40 && chosenHue <= 175) ? 0.68 : 0.72
        var light = max(baseLight, accentHsl.l.clamped(0.64, 0.78))
        while light <= 0.86 {
            let candidate = hslToArgb(chosenHue, targetSat, light)
            if contrast(candidate, surface) >= Self.textContrast { return candidate }
            light += 0.03
        }
        return hslToArgb(chosenHue, targetSat, 0.74)
    }

    /// High-contrast dark ink drawn inside a filled `vibrantButtonAccent` Play button.
    var onVibrantButtonAccent: UInt32 {
        let accent = vibrantButtonAccent
        let accentHsl = hslOf(accent)
        let tintedDark = hslToArgb(accentHsl.h, min(accentHsl.s * 0.45, 0.42), 0.14)
        return contrast(tintedDark, accent) >= Self.textContrast ? tintedDark : Self.darkText
    }

    /// Vivid accent and button fill tuned for neutral Light/Dark backgrounds without tinting surfaces.
    func accentForNeutralBackground(scheme: ColorScheme) -> (accent: UInt32, onAccent: UInt32, fill: UInt32, onFill: UInt32)? {
        guard seed.saturation >= Self.neutralSaturation else { return nil }
        let accentHsl = hslOf(artworkAccent)
        let useExtracted = accentHsl.s >= 0.22 && accentHsl.l > 0.14 && accentHsl.l < 0.90
        let chosenHue = useExtracted ? accentHsl.h : seed.hue
        let chosenSat = useExtracted ? accentHsl.s : seed.saturation
        guard chosenSat >= Self.neutralSaturation else { return nil }

        let targetSat = (chosenSat * 1.20).clamped(0.62, 0.88)
        if scheme == .dark {
            let darkSurface: UInt32 = 0xFF1E_222A
            var light = max(0.60, accentHsl.l.clamped(0.58, 0.72))
            var accent = hslToArgb(chosenHue, targetSat, light)
            while contrast(accent, darkSurface) < Self.textContrast && light < 0.86 {
                light += 0.03
                accent = hslToArgb(chosenHue, targetSat, light.clamped(0, 1))
            }
            let onAccent = Self.readableOn(accent)
            let fillLight = (light - 0.08).clamped(0.46, 0.74)
            let fill = hslToArgb(chosenHue, targetSat, fillLight)
            let onFill = Self.readableOn(fill)
            return (accent, onAccent, fill, onFill)
        } else {
            let lightSurface: UInt32 = 0xFFFF_FFFF
            var light = min(0.46, accentHsl.l.clamped(0.32, 0.46))
            var accent = hslToArgb(chosenHue, targetSat, light)
            while contrast(accent, lightSurface) < Self.textContrast && light > 0.24 {
                light -= 0.03
                accent = hslToArgb(chosenHue, targetSat, light.clamped(0, 1))
            }
            let onAccent = Self.readableOn(accent)
            return (accent, onAccent, accent, onAccent)
        }
    }

    /// The colour (h, s, l), darkened under light text / lightened under dark text until [content] reads on it.
    private static func readableStop(_ hue: Float, _ saturation: Float, _ lightness: Float, _ content: UInt32, _ isLightText: Bool) -> UInt32 {
        var l = lightness
        var stop = hslToArgb(hue, saturation, l)
        while contrast(content, stop) < textContrast && (minStop...maxStop).contains(l) {
            l += isLightText ? -stopStep : stopStep
            stop = hslToArgb(hue, saturation, l.clamped(0, 1))
        }
        return stop
    }

    /// A vivid tint of [hue] that still reads at [textContrast] on [surface]; the plain text colour if none does.
    private static func accentOn(_ surface: UInt32, hue: Float, dark: Bool) -> UInt32 {
        var l = dark ? accentLightStart : accentDarkStart
        for _ in 0..<accentSteps {
            let candidate = hslToArgb(hue, accentSaturation, l)
            if contrast(candidate, surface) >= textContrast { return candidate }
            l += dark ? accentStep : -accentStep
        }
        return readableOn(surface)
    }

    /// [color] faded towards [surface] by [alpha], stepped back towards [color] until it reaches [minimumContrast].
    private static func blendUntil(_ color: UInt32, _ surface: UInt32, alpha: Float, minimumContrast: Double) -> UInt32 {
        var a = alpha
        while a < 1 {
            let blended = blend(color, surface, a)
            if contrast(blended, surface) >= minimumContrast { return blended }
            a += blendStep
        }
        return color
    }

    private static func blend(_ top: UInt32, _ bottom: UInt32, _ alpha: Float) -> UInt32 {
        func mix(_ shift: UInt32) -> UInt32 {
            let value = Float((top >> shift) & 0xFF) * alpha + Float((bottom >> shift) & 0xFF) * (1 - alpha)
            return (UInt32(Int(value)) & 0xFF) << shift
        }
        return 0xFF00_0000 | mix(16) | mix(8) | mix(0)
    }
}

/// Hue (degrees), saturation and lightness (0..1) of an ARGB colour.
func hslOf(_ argb: UInt32) -> (h: Float, s: Float, l: Float) {
    let r = Float((argb >> 16) & 0xFF) / 255
    let g = Float((argb >> 8) & 0xFF) / 255
    let b = Float(argb & 0xFF) / 255
    let hi = max(r, g, b)
    let lo = min(r, g, b)
    let l = (hi + lo) / 2
    if hi == lo { return (0, 0, l) }
    let d = hi - lo
    let s = l > 0.5 ? d / (2 - hi - lo) : d / (hi + lo)
    let sextant: Float
    if hi == r {
        sextant = (g - b) / d + (g < b ? 6 : 0)
    } else if hi == g {
        sextant = (b - r) / d + 2
    } else {
        sextant = (r - g) / d + 4
    }
    return (sextant * 60, s, l)
}

func hslToArgb(_ hue: Float, _ saturation: Float, _ lightness: Float) -> UInt32 {
    let c = (1 - abs(2 * lightness - 1)) * saturation
    let hp = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let rgb: (Float, Float, Float)
    switch hp {
    case ..<1: rgb = (c, x, 0)
    case ..<2: rgb = (x, c, 0)
    case ..<3: rgb = (0, c, x)
    case ..<4: rgb = (0, x, c)
    case ..<5: rgb = (x, 0, c)
    default: rgb = (c, 0, x)
    }
    let m = lightness - c / 2
    func byte(_ v: Float) -> UInt32 { UInt32(Double((v + m).clamped(0, 1)) * 255) }
    return 0xFF00_0000 | byte(rgb.0) << 16 | byte(rgb.1) << 8 | byte(rgb.2)
}

/// The lyrics colours for drawing.
struct LyricsColors: Equatable {
    let surface: Color
    let gradient: [Color]
    let content: Color
    let secondary: Color
    let accent: Color
    /// A card's diagonal body and its rim (see [LyricsPalette.cardGradient]).
    let cardGradient: [Color]
    let rim: Color
    let buttonAccent: Color
    let onButtonAccent: Color

    init(_ palette: LyricsPalette, scheme: ColorScheme? = nil) {
        let palette = scheme.map { palette.forScheme($0) } ?? palette
        cardGradient = palette.cardGradient.map { Color(argb: $0) }
        rim = Color(argb: palette.rim)
        surface = Color(argb: palette.surface)
        gradient = palette.gradient.map { Color(argb: $0) }
        content = Color(argb: palette.content)
        secondary = Color(argb: palette.secondary)
        accent = Color(argb: palette.accent)
        buttonAccent = Color(argb: palette.vibrantButtonAccent)
        onButtonAccent = Color(argb: palette.onVibrantButtonAccent)
    }
}

/// Derived palettes by artwork file: each artwork is sampled once, small and off the main thread.
actor LyricsPaletteCache {
    static let shared = LyricsPaletteCache()
    private static let samplePixels = 32
    private nonisolated let memory = PaletteMemory()

    /// Safe to read while constructing a view: no actor hop, file IO, decoding or placeholder frame.
    nonisolated func cachedPalette(for url: URL) -> LyricsPalette? {
        cachedPalette(for: .track(url))
    }

    nonisolated func cachedPalette(for source: ArtworkPaletteSource) -> LyricsPalette? {
        guard let url = source.url else { return nil }
        return memory.get(source, revision: ArtworkLoader.shared.revision(for: url.path))
    }

    /// Synchronously derives and caches a palette from an already-decoded image in memory.
    nonisolated func quickPalette(for url: URL, image: UIImage) -> LyricsPalette {
        let source = ArtworkPaletteSource.track(url)
        let revision = ArtworkLoader.shared.revision(for: url.path)
        if let cached = memory.get(source, revision: revision) { return cached }
        let palette = image.cgImage.flatMap(Self.sample).map(LyricsPalette.fromPixels) ?? .fallback
        memory.put(palette, source: source, revision: revision)
        return palette
    }

    func palette(for url: URL) async -> LyricsPalette {
        await palette(for: .track(url))
    }

    func palette(for source: ArtworkPaletteSource) async -> LyricsPalette {
        guard let url = source.url else { return .fallback }
        let revision = ArtworkLoader.shared.revision(for: url.path)
        if let cached = memory.get(source, revision: revision) { return cached }
        let image: UIImage?
        if source.isImage {
            image = await ArtworkLoader.shared.image(atPath: url.path, maxPixels: Self.samplePixels * 4)
        } else {
            image = await ArtworkLoader.shared.image(for: url, maxPixels: Self.samplePixels * 4)
        }
        let palette = image?.cgImage.flatMap(Self.sample).map(LyricsPalette.fromPixels) ?? .fallback
        memory.put(palette, source: source, revision: revision)
        return palette
    }

    /// ARGB pixels of [image] scaled to 32 × 32.
    private nonisolated static func sample(_ image: CGImage) -> [UInt32]? {
        let size = samplePixels
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                          bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return nil }
        var pixels: [UInt32] = []
        pixels.reserveCapacity(size * size)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let alpha = UInt32(rgba[i + 3]) << 24
            let red = UInt32(rgba[i]) << 16
            let green = UInt32(rgba[i + 1]) << 8
            pixels.append(alpha | red | green | UInt32(rgba[i + 2]))
        }
        return pixels
    }
}

private struct LyricsColorsKey: EnvironmentKey {
    static let defaultValue: LyricsColors? = nil
}

extension EnvironmentValues {
    /// The playing song's lyrics colours, when lyrics sit on an artwork-coloured surface.
    var lyricsColors: LyricsColors? {
        get { self[LyricsColorsKey.self] }
        set { self[LyricsColorsKey.self] = newValue }
    }
}

/// NSCache is thread-safe; immutable entries can be read from views and written by the cache actor.
private final class PaletteMemory: @unchecked Sendable {
    private final class Entry: NSObject {
        let value: LyricsPalette
        init(_ value: LyricsPalette) { self.value = value }
    }
    private let cache = NSCache<NSString, Entry>()
    init() { cache.countLimit = 64 }
    private func key(_ source: ArtworkPaletteSource, _ revision: Int) -> NSString {
        "\(source.isImage ? "image" : "track")|\(source.url?.path ?? "")|\(revision)" as NSString
    }
    func get(_ source: ArtworkPaletteSource, revision: Int) -> LyricsPalette? { cache.object(forKey: key(source, revision))?.value }
    func put(_ value: LyricsPalette, source: ArtworkPaletteSource, revision: Int) { cache.setObject(Entry(value), forKey: key(source, revision)) }
}

/// A view's async result belongs to one source and file revision, including saved artist photos.
struct ArtworkPaletteState {
    private var source: ArtworkPaletteSource?
    private var revision: Int = -1
    private var value: LyricsPalette?

    func palette(for url: URL?) -> LyricsPalette {
        palette(for: .track(url))
    }
    func palette(for source: ArtworkPaletteSource) -> LyricsPalette {
        guard let url = source.url else { return .fallback }
        if self.source == source, revision == ArtworkLoader.shared.revision(for: url.path), let value { return value }
        return LyricsPaletteCache.shared.cachedPalette(for: source) ?? .fallback
    }
    mutating func set(_ value: LyricsPalette, for url: URL, revision: Int) {
        set(value, for: .track(url), revision: revision)
    }
    mutating func set(_ value: LyricsPalette, for source: ArtworkPaletteSource, revision: Int) {
        self.source = source
        self.revision = revision
        self.value = value
    }
}
