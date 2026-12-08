import CoreGraphics
import Foundation
import SwiftUI
import UIKit

/// Exact port of BitChord's `MeshPalette` + `PlayerLegacyMeshBackdrop`:
/// extracts 4 population-weighted distinct colors from the cover, boosts saturation
/// (+35%) and clamps lightness (0.28–0.58) with a 0.12-lightness base, draws 4 large
/// radial gradient blobs at `anchors`, blurs at 64 pt with 1.3× overscale, and drifts
/// only when the track changes (settling over 8 s instead of orbiting continuously).
struct PlayerLegacyMeshPalette: Hashable, Sendable {
    static let decodePixels = 128
    static let fallbackARGB: [UInt32] = [
        0xFF3A_1C71,
        0xFFD7_6D77,
        0xFF2B_5876,
        0xFFFF_AF7B,
    ]
    static let fallback = PlayerLegacyMeshPalette(rawColors: fallbackARGB)

    let blobs: [UInt32]
    let base: UInt32

    init(rawColors: [UInt32]) {
        let source = (rawColors.isEmpty ? Self.fallbackARGB : rawColors) + Self.fallbackARGB
        let tuned = source.prefix(4).map(Self.tuned)
        self.blobs = tuned
        self.base = Self.dimmed(tuned[0])
    }

    init?(image: UIImage) {
        guard let cgImage = image.cgImage else { return nil }
        self.init(cgImage: cgImage)
    }

    init?(cgImage: CGImage) {
        guard let pixels = Self.decodeSRGBPixels(image: cgImage, fittingLongestSide: Self.decodePixels) else {
            return nil
        }
        var found = Self.quantizedSwatches(pixels: pixels.argb, filterExtremes: true)
        if found.isEmpty {
            found = Self.quantizedSwatches(pixels: pixels.argb, filterExtremes: false)
        }
        let distinct = Self.distinctEnough(found)
        let resolved: [UInt32]
        if distinct.isEmpty {
            resolved = Self.fallbackARGB
        } else if distinct.count >= 4 {
            resolved = Array(distinct.prefix(4))
        } else {
            resolved = Self.expandedToFour(distinct)
        }
        self.init(rawColors: resolved)
    }

    // MARK: - Tuning & Palette Extraction

    private static func tuned(_ argb: UInt32) -> UInt32 {
        var hsl = rgbToHSL(argb: argb)
        hsl.s = min(hsl.s * 1.35, 1)
        hsl.l = min(max(hsl.l, 0.28), 0.58)
        return hslToARGB(hsl)
    }

    private static func dimmed(_ argb: UInt32) -> UInt32 {
        var hsl = rgbToHSL(argb: argb)
        hsl.l = 0.12
        return hslToARGB(hsl)
    }

    private static func quantizedSwatches(pixels: [UInt32], filterExtremes: Bool) -> [UInt32] {
        var counts = [Int: Int]()
        var rSum = [Int: Int]()
        var gSum = [Int: Int]()
        var bSum = [Int: Int]()

        for pixel in pixels {
            let r = redOf(pixel)
            let g = greenOf(pixel)
            let b = blueOf(pixel)
            if filterExtremes {
                let hsl = rgbToHSL(argb: pixel)
                if hsl.l <= 0.05 || hsl.l >= 0.95 { continue }
            }
            let key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)
            counts[key, default: 0] += 1
            rSum[key, default: 0] += r
            gSum[key, default: 0] += g
            bSum[key, default: 0] += b
        }

        let sorted = counts.sorted { $0.value > $1.value }.prefix(24)
        return sorted.map { entry in
            let key = entry.key
            let n = max(entry.value, 1)
            return opaqueARGB(
                red: (rSum[key] ?? 0) / n,
                green: (gSum[key] ?? 0) / n,
                blue: (bSum[key] ?? 0) / n
            )
        }
    }

    private static func distinctEnough(_ colors: [UInt32]) -> [UInt32] {
        var kept = [UInt32]()
        for color in colors where !kept.contains(where: { isClose($0, color) }) {
            kept.append(color)
        }
        return kept
    }

    private static func isClose(_ a: UInt32, _ b: UInt32) -> Bool {
        let first = rgbToHSL(argb: a)
        let second = rgbToHSL(argb: b)
        let rawGap = abs(first.h - second.h)
        let hueGap = min(rawGap, 360 - rawGap)
        let lightGap = abs(first.l - second.l)
        let satGap = abs(first.s - second.s)
        if first.s < 0.12 && second.s < 0.12 {
            return lightGap < 0.16
        }
        return hueGap < 24 && lightGap < 0.22 && satGap < 0.25
    }

    private static func expandedToFour(_ seed: [UInt32]) -> [UInt32] {
        var out = seed
        var step = 0
        while out.count < 4 {
            let base = seed[step % seed.count]
            var hsl = rgbToHSL(argb: base)
            hsl.h = (hsl.h + Float(step + 1) * 32).truncatingRemainder(dividingBy: 360)
            hsl.l = min(max(hsl.l + (step.isMultiple(of: 2) ? 0.12 : -0.10), 0.18), 0.72)
            out.append(hslToARGB(hsl))
            step += 1
        }
        return out
    }

    private static func decodeSRGBPixels(image: CGImage, fittingLongestSide side: Int) -> (width: Int, height: Int, argb: [UInt32])? {
        var width = image.width
        var height = image.height
        guard width > 0, height > 0 else { return nil }
        let scale = Double(side) / Double(max(width, height))
        width = max(1, Int((Double(width) * scale).rounded()))
        height = max(1, Int((Double(height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        var buffer = [UInt32](repeating: 0, count: width * height)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return (width, height, buffer)
    }
}

// MARK: - Backdrop View

struct PlayerLegacyMeshBackdropView: View {
    let palette: PlayerLegacyMeshPalette?
    var secondaryPalette: PlayerLegacyMeshPalette? = nil
    var blend: Double = 0
    var trackKey: String? = nil
    var blurRadius: CGFloat = 64
    var reduceMotion: Bool = false

    @State private var phase: Double = 0

    private static let driftDuration: TimeInterval = 8
    private static let driftRadians: Double = Double(Float(Double.pi * 0.45))
    private static let colorFadeDuration: TimeInterval = 1.4
    private static let overscale: CGFloat = 1.3

    var body: some View {
        let activePalette = palette ?? .fallback
        GeometryReader { proxy in
            ZStack {
                LegacyMeshBlobLayer(palette: activePalette, phase: phase)
                    .id(activePalette)
                    .transition(.opacity)
                if let secondaryPalette, blend > 0.001 {
                    LegacyMeshBlobLayer(palette: secondaryPalette, phase: phase)
                        .opacity(min(max(blend, 0), 1))
                }
            }
            .blur(radius: blurRadius, opaque: true)
            .scaleEffect(Self.overscale)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .overlay(
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.10), location: 0),
                    .init(color: .black.opacity(0.38), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: Self.colorFadeDuration), value: activePalette)
        .accessibilityHidden(true)
        .onChange(of: trackKey, initial: true) {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: Self.driftDuration)) {
                phase += Self.driftRadians
            }
        }
    }
}

private struct LegacyMeshBlobLayer: View, Animatable {
    let palette: PlayerLegacyMeshPalette
    var phase: Double

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    private static let anchors: [CGPoint] = [
        CGPoint(x: 0.20, y: 0.25),
        CGPoint(x: 0.80, y: 0.20),
        CGPoint(x: 0.75, y: 0.80),
        CGPoint(x: 0.25, y: 0.75),
    ]
    private static let speeds: [Double] = [1, -0.7, 0.85, -1.15]
    private static let driftAmplitude: Double = 0.16
    private static let radiusFraction: CGFloat = 0.62
    private static let blobCenterAlpha: Double = 0.85

    var body: some View {
        Canvas { context, size in
            let radius = max(size.width, size.height) * Self.radiusFraction
            for (index, argb) in palette.blobs.prefix(Self.anchors.count).enumerated() {
                let anchor = Self.anchors[index]
                let i = Double(index)
                let x = (anchor.x + Self.driftAmplitude * cos(phase * Self.speeds[index] + i * 1.7)) * size.width
                let y = (anchor.y + Self.driftAmplitude * sin(phase * Self.speeds[index] * 0.9 + i * 2.3)) * size.height
                let center = CGPoint(x: x, y: y)
                let color = Color(argb: argb)
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(colors: [color.opacity(Self.blobCenterAlpha), color.opacity(0)]),
                        center: center,
                        startRadius: 0,
                        endRadius: radius
                    )
                )
            }
        }
        .background(Color(argb: palette.base))
    }
}

// MARK: - Private Math & Color Helpers

private func constrain<T: Comparable>(_ value: T, _ low: T, _ high: T) -> T {
    min(max(value, low), high)
}

private func javaRound(_ value: Float) -> Int {
    if value.isNaN { return 0 }
    return Int(floor(Double(value) + 0.5))
}

private func opaqueARGB(red: Int, green: Int, blue: Int) -> UInt32 {
    0xFF00_0000
        | (UInt32(constrain(red, 0, 255)) << 16)
        | (UInt32(constrain(green, 0, 255)) << 8)
        | UInt32(constrain(blue, 0, 255))
}

private func redOf(_ argb: UInt32) -> Int { Int((argb >> 16) & 0xFF) }
private func greenOf(_ argb: UInt32) -> Int { Int((argb >> 8) & 0xFF) }
private func blueOf(_ argb: UInt32) -> Int { Int(argb & 0xFF) }

private func rgbToHSL(argb: UInt32) -> (h: Float, s: Float, l: Float) {
    let rf = Float(redOf(argb)) / 255
    let gf = Float(greenOf(argb)) / 255
    let bf = Float(blueOf(argb)) / 255

    let maxC = max(rf, max(gf, bf))
    let minC = min(rf, min(gf, bf))
    let deltaMaxMin = maxC - minC

    var h: Float
    let s: Float
    let l = (maxC + minC) / 2

    if maxC == minC {
        h = 0
        s = 0
    } else {
        if maxC == rf {
            h = ((gf - bf) / deltaMaxMin).truncatingRemainder(dividingBy: 6)
        } else if maxC == gf {
            h = ((bf - rf) / deltaMaxMin) + 2
        } else {
            h = ((rf - gf) / deltaMaxMin) + 4
        }
        s = deltaMaxMin / (1 - abs(2 * l - 1))
    }

    h = (h * 60).truncatingRemainder(dividingBy: 360)
    if h < 0 { h += 360 }
    return (constrain(h, 0, 360), constrain(s, 0, 1), constrain(l, 0, 1))
}

private func hslToARGB(_ hsl: (h: Float, s: Float, l: Float)) -> UInt32 {
    let h = hsl.h
    let s = hsl.s
    let l = hsl.l

    let c = (1 - abs(2 * l - 1)) * s
    let m = l - 0.5 * c
    let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))

    let hueSegment = h.isNaN ? 0 : Int(constrain(h, -1e9, 1e9)) / 60

    var r = 0
    var g = 0
    var b = 0
    switch hueSegment {
    case 0:
        r = javaRound(255 * (c + m)); g = javaRound(255 * (x + m)); b = javaRound(255 * m)
    case 1:
        r = javaRound(255 * (x + m)); g = javaRound(255 * (c + m)); b = javaRound(255 * m)
    case 2:
        r = javaRound(255 * m); g = javaRound(255 * (c + m)); b = javaRound(255 * (x + m))
    case 3:
        r = javaRound(255 * m); g = javaRound(255 * (x + m)); b = javaRound(255 * (c + m))
    case 4:
        r = javaRound(255 * (x + m)); g = javaRound(255 * m); b = javaRound(255 * (c + m))
    case 5, 6:
        r = javaRound(255 * (c + m)); g = javaRound(255 * m); b = javaRound(255 * (x + m))
    default:
        break
    }
    return opaqueARGB(red: constrain(r, 0, 255), green: constrain(g, 0, 255), blue: constrain(b, 0, 255))
}
