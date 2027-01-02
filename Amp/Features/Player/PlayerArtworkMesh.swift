import CoreGraphics
import Foundation
import SwiftUI
import UIKit

/// Exact port of BitChord's `ArtworkMesh` + `PlayerMeshBackdrop`:
/// averages the cover into a 6×6 grid flipped vertically so row 0 sits against the
/// artwork's bottom seam, lifts saturation/lightness floor, rotates rows below the seam
/// sideways to break literal reflection while preserving organic neighbor gradients,
/// resamples smoothly to 32×32 (or renders via `MeshGradient` on iOS 18+), blurs at 32 pt,
/// and applies a subtle readability scrim.
struct PlayerArtworkMesh: Hashable, Sendable {
    static let gridSize = 6
    static let textureSize = 32
    static let decodePixels = 120
    static let sampleLimit = 128
    static let vibrance: Float = 1.12
    static let lightnessFloor: Float = 0.045
    static let defaultBlurRadius: CGFloat = 32
    static let heroFadeFraction: CGFloat = 0.42
    static let fallbackColor = Color(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x12 / 255.0)

    enum AnchorEdge {
        case bottom
        case top
    }

    let columns: Int
    let rows: Int
    /// `rows × columns` ARGB values, row-major. Row 0 is the artwork's anchored edge (bottom or top).
    let controlPoints: [UInt32]
    /// `textureSize × textureSize` ARGB values, smoothly resampled with `smoothstep`.
    let textureARGB: [UInt32]

    init?(image: UIImage, seedString: String?, edge: AnchorEdge = .bottom) {
        guard let cgImage = image.cgImage else { return nil }
        self.init(cgImage: cgImage, seed: Self.seed(for: seedString), edge: edge)
    }

    init?(cgImage: CGImage, seed: Int32, edge: AnchorEdge = .bottom) {
        guard let decoded = Self.decodeSRGBPixels(image: cgImage, fittingLongestSide: Self.decodePixels) else {
            return nil
        }
        let width = decoded.width
        let height = decoded.height
        guard width >= 1, height >= 1 else { return nil }

        let cols = min(Self.gridSize, width)
        let rows = min(Self.gridSize, height)
        let rowStep = max(height / Self.sampleLimit, 1)
        let colStep = max(width / Self.sampleLimit, 1)

        let cells = rows * cols
        var red = [Int](repeating: 0, count: cells)
        var green = [Int](repeating: 0, count: cells)
        var blue = [Int](repeating: 0, count: cells)
        var count = [Int](repeating: 0, count: cells)

        var y = 0
        while y < height {
            let sampledRow = edge == .bottom ? (height - 1 - y) : y
            let rowBase = (sampledRow * rows / height) * cols
            var x = 0
            while x < width {
                let cell = rowBase + x * cols / width
                let pixel = decoded.argb[y * width + x]
                red[cell] += redOf(pixel)
                green[cell] += greenOf(pixel)
                blue[cell] += blueOf(pixel)
                count[cell] += 1
                x += colStep
            }
            y += rowStep
        }

        let grid = (0..<cells).map { cell -> UInt32 in
            let n = max(count[cell], 1)
            return Self.lifted(opaqueARGB(red: red[cell] / n, green: green[cell] / n, blue: blue[cell] / n))
        }
        let arranged = Self.rotatedBelowSeam(grid, cols: cols, rows: rows, seed: seed)
        self.columns = cols
        self.rows = rows
        self.controlPoints = arranged
        self.textureARGB = Self.resampled(arranged, cols: cols, rows: rows, size: Self.textureSize)
    }

    static func seed(for string: String?) -> Int32 {
        guard let string else { return 0 }
        return javaStringHashCode(string)
    }

    func textureImage() -> CGImage? {
        Self.makeCGImage(width: Self.textureSize, height: Self.textureSize, argb: textureARGB)
    }

    func seamRowImage() -> CGImage? {
        Self.makeCGImage(width: Self.textureSize, height: 1, argb: Array(textureARGB[0..<Self.textureSize]))
    }

    func gridLayout(seamFraction: Double) -> (width: Int, height: Int, points: [SIMD2<Float>], colors: [Color]) {
        let seam = Float(constrain(seamFraction.isFinite ? seamFraction : 0, 0, 1))

        var xs: [Float] = [0]
        var columnSources: [Int] = [0]
        for c in 0..<columns {
            xs.append((Float(c) + 0.5) / Float(columns))
            columnSources.append(c)
        }
        xs.append(1)
        columnSources.append(columns - 1)

        var ys: [Float] = [0]
        var rowSources: [Int] = [0]
        if seam >= 1 {
            ys.append(1)
            rowSources.append(0)
        } else {
            if seam > 0 {
                ys.append(seam)
                rowSources.append(0)
            }
            for r in 0..<rows {
                ys.append(seam + (Float(r) + 0.5) / Float(rows) * (1 - seam))
                rowSources.append(r)
            }
            ys.append(1)
            rowSources.append(rows - 1)
        }

        var points = [SIMD2<Float>]()
        var colors = [Color]()
        points.reserveCapacity(xs.count * ys.count)
        colors.reserveCapacity(xs.count * ys.count)
        for (y, sourceRow) in zip(ys, rowSources) {
            for (x, sourceColumn) in zip(xs, columnSources) {
                points.append(SIMD2(x, y))
                colors.append(Color(argb: controlPoints[sourceRow * columns + sourceColumn]))
            }
        }
        return (xs.count, ys.count, points, colors)
    }

    static func textureRegions(in size: CGSize, seam: CGFloat) -> (held: CGRect, body: CGRect) {
        let seamY = constrain(seam, 0, size.height)
        let held = seamY > 0.5 ? CGRect(x: 0, y: 0, width: size.width, height: seamY.rounded()) : .zero
        let body = CGRect(x: 0, y: seamY.rounded(), width: size.width, height: (size.height - seamY).rounded())
        return (held, body)
    }

    // MARK: - Color & Resampling

    private static func lifted(_ argb: UInt32) -> UInt32 {
        var hsl = rgbToHSL(argb: argb)
        hsl.s = min(hsl.s * vibrance, 1)
        hsl.l = max(hsl.l, lightnessFloor)
        return hslToARGB(hsl)
    }

    private static func rotatedBelowSeam(_ grid: [UInt32], cols: Int, rows: Int, seed: Int32) -> [UInt32] {
        if rows <= 1 { return grid }
        var random = KotlinXorWowRandom(seed: seed)
        let mirror = random.nextBoolean()
        let shift = Int(random.nextInt(until: Int32(cols)))
        var out = grid
        for row in 1..<rows {
            let base = row * cols
            for x in 0..<cols {
                let src = mirror ? cols - 1 - x : x
                out[base + x] = grid[base + (src + shift) % cols]
            }
        }
        return out
    }

    private static func resampled(_ grid: [UInt32], cols: Int, rows: Int, size: Int) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: size * size)
        for ty in 0..<size {
            let fy = (Float(ty) + 0.5) / Float(size) * Float(rows) - 0.5
            let y0 = constrain(Int(fy.rounded(.down)), 0, rows - 1)
            let y1 = min(y0 + 1, rows - 1)
            let wy = smoothstep(fy - Float(y0))
            for tx in 0..<size {
                let fx = (Float(tx) + 0.5) / Float(size) * Float(cols) - 0.5
                let x0 = constrain(Int(fx.rounded(.down)), 0, cols - 1)
                let x1 = min(x0 + 1, cols - 1)
                let wx = smoothstep(fx - Float(x0))
                let top = lerpARGB(grid[y0 * cols + x0], grid[y0 * cols + x1], wx)
                let bottom = lerpARGB(grid[y1 * cols + x0], grid[y1 * cols + x1], wx)
                out[ty * size + tx] = lerpARGB(top, bottom, wy)
            }
        }
        return out
    }

    private static func smoothstep(_ t: Float) -> Float {
        let x = constrain(t, 0, 1)
        return x * x * (3 - 2 * x)
    }

    private static func lerpARGB(_ from: UInt32, _ to: UInt32, _ t: Float) -> UInt32 {
        if t <= 0 { return from }
        if t >= 1 { return to }
        func channel(_ a: Int, _ b: Int) -> Int {
            constrain(javaRound(Float(a) + Float(b - a) * t), 0, 255)
        }
        return opaqueARGB(
            red: channel(redOf(from), redOf(to)),
            green: channel(greenOf(from), greenOf(to)),
            blue: channel(blueOf(from), blueOf(to))
        )
    }

    // MARK: - Pixel Decoding / Encoding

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

        for index in buffer.indices {
            let pixel = buffer[index]
            let alpha = pixel >> 24
            if alpha == 0xFF { continue }
            if alpha == 0 {
                buffer[index] = 0
                continue
            }
            func straight(_ channel: UInt32) -> UInt32 {
                min(255, (channel * 255 + alpha / 2) / alpha)
            }
            buffer[index] = (alpha << 24)
                | (straight((pixel >> 16) & 0xFF) << 16)
                | (straight((pixel >> 8) & 0xFF) << 8)
                | straight(pixel & 0xFF)
        }
        return (width, height, buffer)
    }

    private static func makeCGImage(width: Int, height: Int, argb: [UInt32]) -> CGImage? {
        guard width > 0, height > 0, argb.count == width * height,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let data = argb.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.first.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

// MARK: - Backdrop View

struct PlayerMeshBackdropView: View {
    let mesh: PlayerArtworkMesh?
    var secondaryMesh: PlayerArtworkMesh? = nil
    var blend: Double = 0
    var seam: CGFloat = 0
    var blurRadius: CGFloat = PlayerArtworkMesh.defaultBlurRadius
    var showScrim: Bool = true

    var body: some View {
        GeometryReader { proxy in
            let fraction = proxy.size.height > 0 ? min(max(seam / proxy.size.height, 0), 1) : 0
            let meshContent = ZStack {
                PlayerArtworkMesh.fallbackColor
                if let mesh {
                    PlayerMeshLayerView(mesh: mesh, seamFraction: fraction)
                }
                if let secondaryMesh {
                    let phase = min(max(blend, 0), 1)
                    if phase > 0.001 {
                        PlayerMeshLayerView(mesh: secondaryMesh, seamFraction: fraction)
                            .opacity(phase)
                    }
                }
            }
            .blur(radius: blurRadius, opaque: true)
            .overlay {
                if showScrim {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.06), location: 0),
                            .init(color: .black.opacity(0.30), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
            }

            if secondaryMesh == nil {
                meshContent.drawingGroup(opaque: true)
            } else {
                meshContent
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PlayerMeshLayerView: View {
    let mesh: PlayerArtworkMesh
    let seamFraction: Double

    var body: some View {
        if #available(iOS 18.0, *) {
            let grid = mesh.gridLayout(seamFraction: seamFraction)
            MeshGradient(
                width: grid.width,
                height: grid.height,
                points: grid.points,
                colors: grid.colors,
                smoothsColors: true
            )
        } else {
            Canvas { context, size in
                let regions = PlayerArtworkMesh.textureRegions(in: size, seam: size.height * seamFraction)
                if regions.held.height > 0, let row = mesh.seamRowImage() {
                    context.draw(Image(decorative: row, scale: 1).interpolation(.medium).resizable(), in: regions.held)
                }
                if let texture = mesh.textureImage() {
                    context.draw(Image(decorative: texture, scale: 1).interpolation(.medium).resizable(), in: regions.body)
                }
            }
        }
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

private func javaStringHashCode(_ string: String) -> Int32 {
    var hash: Int32 = 0
    for unit in string.utf16 {
        hash = hash &* 31 &+ Int32(unit)
    }
    return hash
}

private struct KotlinXorWowRandom {
    private var x: Int32
    private var y: Int32
    private var z: Int32
    private var w: Int32
    private var v: Int32
    private var addend: Int32

    init(seed: Int32) {
        self.init(seed1: seed, seed2: seed >> 31)
    }

    init(seed1: Int32, seed2: Int32) {
        x = seed1
        y = seed2
        z = 0
        w = 0
        v = ~seed1
        addend = (seed1 << 10) ^ Int32(bitPattern: UInt32(bitPattern: seed2) >> 4)
        for _ in 0..<64 {
            _ = nextInt()
        }
    }

    mutating func nextInt() -> Int32 {
        var t = x
        t = t ^ Int32(bitPattern: UInt32(bitPattern: t) >> 2)
        x = y
        y = z
        z = w
        let v0 = v
        w = v0
        t = (t ^ (t << 1)) ^ v0 ^ (v0 << 4)
        v = t
        addend = addend &+ 362_437
        return t &+ addend
    }

    mutating func nextBits(_ bitCount: Int) -> Int32 {
        let shifted = Int32(bitPattern: UInt32(bitPattern: nextInt()) >> UInt32((32 - bitCount) & 31))
        return shifted & (Int32(truncatingIfNeeded: -bitCount) >> 31)
    }

    mutating func nextBoolean() -> Bool {
        nextBits(1) != 0
    }

    mutating func nextInt(until n: Int32) -> Int32 {
        precondition(n > 0, "bound must be positive")
        if n & (0 &- n) == n {
            return nextBits(31 - n.leadingZeroBitCount)
        }
        var bits: Int32
        var value: Int32
        repeat {
            bits = Int32(bitPattern: UInt32(bitPattern: nextInt()) >> 1)
            value = bits % n
        } while bits &- value &+ (n - 1) < 0
        return value
    }
}
