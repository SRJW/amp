import SwiftUI

struct HomeGenreMix: Identifiable, Hashable, Sendable {
    var id: String { key }
    let key: String
    let title: String
    let songs: [Song]
    let sampleAlbumIds: [Int64]
    let latestAddedAt: Int64
}

struct HomeMoodMix: Identifiable, Hashable, Sendable {
    var id: String { mood.rawValue }
    let mood: LibraryMood
    let songs: [Song]
}

enum HomeGenreTheme {
    struct Palette {
        let top: Color
        let middle: Color
        let bottom: Color
        let orbHighlight: Color
        let orbShadow: Color
        let deepBackdrop: [Color]
    }

    static func palette(for genre: String) -> Palette {
        let lower = genre.lowercased()
        if lower.contains("electronic") || lower.contains("house") || lower.contains("techno")
            || lower.contains("edm") || lower.contains("trance") || lower.contains("dance")
            || lower.contains("dubstep") || lower.contains("synth") {
            return Palette(
                top: Color(red: 0.30, green: 0.68, blue: 0.96),
                middle: Color(red: 0.04, green: 0.34, blue: 0.85),
                bottom: Color(red: 0.02, green: 0.11, blue: 0.42),
                orbHighlight: Color(red: 0.72, green: 0.92, blue: 1.0),
                orbShadow: Color(red: 0.05, green: 0.24, blue: 0.72),
                deepBackdrop: [Color(red: 0.06, green: 0.20, blue: 0.46), Color(red: 0.05, green: 0.10, blue: 0.22), Color(red: 0.04, green: 0.06, blue: 0.12)]
            )
        }
        if lower.contains("alternative") || lower.contains("indie") || lower.contains("rock") || lower.contains("punk") {
            return Palette(
                top: Color(red: 0.98, green: 0.78, blue: 0.20),
                middle: Color(red: 0.86, green: 0.48, blue: 0.06),
                bottom: Color(red: 0.52, green: 0.20, blue: 0.03),
                orbHighlight: Color(red: 1.0, green: 0.92, blue: 0.55),
                orbShadow: Color(red: 0.65, green: 0.28, blue: 0.03),
                deepBackdrop: [Color(red: 0.40, green: 0.24, blue: 0.07), Color(red: 0.22, green: 0.13, blue: 0.05), Color(red: 0.10, green: 0.07, blue: 0.05)]
            )
        }
        if lower.contains("pop") || lower.contains("latin") || lower.contains("reggaeton") || lower.contains("tropical") {
            return Palette(
                top: Color(red: 0.99, green: 0.45, blue: 0.52),
                middle: Color(red: 0.88, green: 0.18, blue: 0.42),
                bottom: Color(red: 0.44, green: 0.06, blue: 0.26),
                orbHighlight: Color(red: 1.0, green: 0.78, blue: 0.84),
                orbShadow: Color(red: 0.60, green: 0.10, blue: 0.28),
                deepBackdrop: [Color(red: 0.42, green: 0.12, blue: 0.24), Color(red: 0.22, green: 0.07, blue: 0.14), Color(red: 0.11, green: 0.05, blue: 0.09)]
            )
        }
        if lower.contains("hip") || lower.contains("rap") || lower.contains("trap") || lower.contains("r&b") || lower.contains("soul") {
            return Palette(
                top: Color(red: 0.66, green: 0.42, blue: 0.98),
                middle: Color(red: 0.40, green: 0.16, blue: 0.80),
                bottom: Color(red: 0.16, green: 0.05, blue: 0.42),
                orbHighlight: Color(red: 0.86, green: 0.74, blue: 1.0),
                orbShadow: Color(red: 0.26, green: 0.09, blue: 0.58),
                deepBackdrop: [Color(red: 0.28, green: 0.14, blue: 0.46), Color(red: 0.15, green: 0.08, blue: 0.26), Color(red: 0.08, green: 0.05, blue: 0.14)]
            )
        }
        if lower.contains("world") || lower.contains("folk") || lower.contains("acoustic") || lower.contains("jazz") {
            return Palette(
                top: Color(red: 0.22, green: 0.82, blue: 0.68),
                middle: Color(red: 0.06, green: 0.52, blue: 0.46),
                bottom: Color(red: 0.03, green: 0.24, blue: 0.25),
                orbHighlight: Color(red: 0.74, green: 0.98, blue: 0.90),
                orbShadow: Color(red: 0.04, green: 0.34, blue: 0.32),
                deepBackdrop: [Color(red: 0.08, green: 0.30, blue: 0.28), Color(red: 0.05, green: 0.16, blue: 0.16), Color(red: 0.04, green: 0.09, blue: 0.10)]
            )
        }
        if lower.contains("classical") || lower.contains("soundtrack") || lower.contains("ambient") {
            return Palette(
                top: Color(red: 0.74, green: 0.80, blue: 0.88),
                middle: Color(red: 0.42, green: 0.50, blue: 0.62),
                bottom: Color(red: 0.18, green: 0.23, blue: 0.32),
                orbHighlight: Color(red: 0.95, green: 0.97, blue: 1.0),
                orbShadow: Color(red: 0.26, green: 0.32, blue: 0.44),
                deepBackdrop: [Color(red: 0.22, green: 0.26, blue: 0.35), Color(red: 0.12, green: 0.15, blue: 0.21), Color(red: 0.07, green: 0.08, blue: 0.12)]
            )
        }
        let palettes: [Palette] = [
            Palette(
                top: Color(red: 0.26, green: 0.72, blue: 0.96),
                middle: Color(red: 0.08, green: 0.40, blue: 0.86),
                bottom: Color(red: 0.04, green: 0.15, blue: 0.46),
                orbHighlight: Color(red: 0.76, green: 0.94, blue: 1.0),
                orbShadow: Color(red: 0.06, green: 0.24, blue: 0.66),
                deepBackdrop: [Color(red: 0.10, green: 0.24, blue: 0.48), Color(red: 0.06, green: 0.13, blue: 0.26), Color(red: 0.04, green: 0.07, blue: 0.14)]
            ),
            Palette(
                top: Color(red: 0.98, green: 0.64, blue: 0.26),
                middle: Color(red: 0.84, green: 0.32, blue: 0.14),
                bottom: Color(red: 0.44, green: 0.12, blue: 0.06),
                orbHighlight: Color(red: 1.0, green: 0.88, blue: 0.64),
                orbShadow: Color(red: 0.62, green: 0.20, blue: 0.08),
                deepBackdrop: [Color(red: 0.42, green: 0.19, blue: 0.10), Color(red: 0.22, green: 0.10, blue: 0.06), Color(red: 0.11, green: 0.06, blue: 0.05)]
            ),
            Palette(
                top: Color(red: 0.32, green: 0.84, blue: 0.72),
                middle: Color(red: 0.10, green: 0.56, blue: 0.54),
                bottom: Color(red: 0.04, green: 0.26, blue: 0.30),
                orbHighlight: Color(red: 0.76, green: 0.98, blue: 0.94),
                orbShadow: Color(red: 0.06, green: 0.36, blue: 0.38),
                deepBackdrop: [Color(red: 0.09, green: 0.30, blue: 0.32), Color(red: 0.05, green: 0.16, blue: 0.18), Color(red: 0.04, green: 0.09, blue: 0.11)]
            ),
            Palette(
                top: Color(red: 0.82, green: 0.48, blue: 0.96),
                middle: Color(red: 0.54, green: 0.20, blue: 0.80),
                bottom: Color(red: 0.24, green: 0.08, blue: 0.44),
                orbHighlight: Color(red: 0.94, green: 0.80, blue: 1.0),
                orbShadow: Color(red: 0.36, green: 0.12, blue: 0.58),
                deepBackdrop: [Color(red: 0.30, green: 0.14, blue: 0.44), Color(red: 0.16, green: 0.08, blue: 0.24), Color(red: 0.09, green: 0.05, blue: 0.14)]
            )
        ]
        let hash = genre.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return palettes[abs(hash) % palettes.count]
    }
}

enum HomeMoodTheme {
    struct Visual {
        let top: Color
        let bottom: Color
        let symbol: String
    }

    static func visual(for mood: LibraryMood) -> Visual {
        switch mood {
        case .chill:
            Visual(top: Color(red: 0.18, green: 0.70, blue: 0.98), bottom: Color(red: 0.08, green: 0.54, blue: 0.92), symbol: "chillPebbles")
        case .highEnergy:
            Visual(top: Color(red: 1.0, green: 0.42, blue: 0.26), bottom: Color(red: 0.88, green: 0.16, blue: 0.24), symbol: "bolt.fill")
        case .feelGood:
            Visual(top: Color(red: 1.0, green: 0.74, blue: 0.20), bottom: Color(red: 0.96, green: 0.48, blue: 0.10), symbol: "sun.max.fill")
        case .focus:
            Visual(top: Color(red: 0.34, green: 0.44, blue: 0.96), bottom: Color(red: 0.18, green: 0.24, blue: 0.68), symbol: "circle.hexagongrid.fill")
        case .lateNight:
            Visual(top: Color(red: 0.30, green: 0.22, blue: 0.66), bottom: Color(red: 0.11, green: 0.10, blue: 0.34), symbol: "moon.stars.fill")
        case .party:
            Visual(top: Color(red: 0.94, green: 0.28, blue: 0.72), bottom: Color(red: 0.58, green: 0.12, blue: 0.64), symbol: "sparkles")
        case .romantic:
            Visual(top: Color(red: 0.98, green: 0.38, blue: 0.56), bottom: Color(red: 0.76, green: 0.14, blue: 0.38), symbol: "heart.fill")
        case .sad:
            Visual(top: Color(red: 0.38, green: 0.54, blue: 0.74), bottom: Color(red: 0.18, green: 0.28, blue: 0.46), symbol: "cloud.rain.fill")
        case .dark:
            Visual(top: Color(red: 0.28, green: 0.24, blue: 0.36), bottom: Color(red: 0.10, green: 0.09, blue: 0.16), symbol: "moon.fill")
        case .throwback:
            Visual(top: Color(red: 0.16, green: 0.72, blue: 0.68), bottom: Color(red: 0.06, green: 0.42, blue: 0.48), symbol: "record.circle")
        case .all:
            Visual(top: Color.blue, bottom: Color.indigo, symbol: "music.note")
        }
    }

    @MainActor static func displayTitle(for mood: LibraryMood) -> String {
        switch mood {
        case .chill: L("Relax")
        default: L(mood.label)
        }
    }
}

/// 2×2 album mosaic artwork used for Recently Added / Heavy Rotation hero cards & detail screens.
struct HomeRecentlyAddedCollage: View {
    let albumIds: [Int64]
    var fallbackIcon: String = "square.stack.fill"

    var body: some View {
        let slots = Array(albumIds.prefix(4))
        GeometryReader { geo in
            if slots.count >= 4 {
                let halfW = geo.size.width / 2
                let halfH = geo.size.height / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        AlbumArtworkView(albumId: slots[0], maxPixels: 500)
                            .frame(width: halfW, height: halfH)
                            .clipped()
                        AlbumArtworkView(albumId: slots[1], maxPixels: 500)
                            .frame(width: halfW, height: halfH)
                            .clipped()
                    }
                    HStack(spacing: 0) {
                        AlbumArtworkView(albumId: slots[2], maxPixels: 500)
                            .frame(width: halfW, height: halfH)
                            .clipped()
                        AlbumArtworkView(albumId: slots[3], maxPixels: 500)
                            .frame(width: halfW, height: halfH)
                            .clipped()
                    }
                }
            } else if let first = slots.first {
                AlbumArtworkView(albumId: first, maxPixels: 700)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.46, blue: 0.94), Color(red: 0.08, green: 0.20, blue: 0.48)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: fallbackIcon)
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
    }
}

/// Electric cobalt-to-aqua Shuffle All hero artwork matching Apple Music (IMG_4340 / IMG_4330).
struct HomeShuffleArtwork: View {
    var body: some View {
        ZStack {
            if #available(iOS 18.0, *) {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2(0.0, 0.0), SIMD2(0.52, 0.0), SIMD2(1.0, 0.0),
                        SIMD2(0.0, 0.50), SIMD2(0.46, 0.48), SIMD2(1.0, 0.50),
                        SIMD2(0.0, 1.0), SIMD2(0.48, 1.0), SIMD2(1.0, 1.0)
                    ],
                    colors: [
                        Color(red: 0.106, green: 0.392, blue: 0.941),
                        Color(red: 0.055, green: 0.322, blue: 0.914),
                        Color(red: 0.016, green: 0.161, blue: 0.765),

                        Color(red: 0.153, green: 0.620, blue: 0.839),
                        Color(red: 0.110, green: 0.486, blue: 0.945),
                        Color(red: 0.012, green: 0.392, blue: 0.996),

                        Color(red: 0.067, green: 0.718, blue: 0.761),
                        Color(red: 0.118, green: 0.722, blue: 0.965),
                        Color(red: 0.125, green: 0.678, blue: 0.812)
                    ]
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.36, blue: 0.94),
                        Color(red: 0.04, green: 0.48, blue: 0.96),
                        Color(red: 0.10, green: 0.70, blue: 0.86)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [Color(red: 0.016, green: 0.161, blue: 0.765).opacity(0.85), .clear],
                    center: UnitPoint(x: 0.96, y: 0.04),
                    startRadius: 6,
                    endRadius: 210
                )

                RadialGradient(
                    colors: [Color(red: 0.067, green: 0.718, blue: 0.761).opacity(0.85), .clear],
                    center: UnitPoint(x: 0.06, y: 0.94),
                    startRadius: 8,
                    endRadius: 215
                )
            }

            Image(systemName: "shuffle")
                .font(.system(size: 84, weight: .semibold))
                .foregroundStyle(Color(red: 0.965, green: 0.97, blue: 0.98))
                .offset(y: -28)
        }
    }
}

/// Coral, crimson-rose, and warm tangerine mesh gradient + crisp rounded 5-point star matching IMG_4340 / IMG_4331.
struct HomeFavoriteSongsArtwork: View {
    var starSize: CGFloat = 104
    var starOffsetY: CGFloat = -24

    var body: some View {
        ZStack {
            if #available(iOS 18.0, *) {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2(0.0, 0.0), SIMD2(0.52, 0.0), SIMD2(1.0, 0.0),
                        SIMD2(0.0, 0.50), SIMD2(0.50, 0.48), SIMD2(1.0, 0.52),
                        SIMD2(0.0, 1.0), SIMD2(0.50, 1.0), SIMD2(1.0, 1.0)
                    ],
                    colors: [
                        Color(red: 0.784, green: 0.278, blue: 0.275),
                        Color(red: 0.765, green: 0.192, blue: 0.400),
                        Color(red: 0.847, green: 0.282, blue: 0.239),

                        Color(red: 0.914, green: 0.333, blue: 0.294),
                        Color(red: 0.855, green: 0.345, blue: 0.180),
                        Color(red: 0.976, green: 0.455, blue: 0.118),

                        Color(red: 0.961, green: 0.416, blue: 0.118),
                        Color(red: 0.988, green: 0.318, blue: 0.345),
                        Color(red: 0.953, green: 0.243, blue: 0.443)
                    ]
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.78, green: 0.27, blue: 0.32),
                        Color(red: 0.92, green: 0.35, blue: 0.25),
                        Color(red: 0.96, green: 0.25, blue: 0.44)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [Color(red: 0.97, green: 0.45, blue: 0.12).opacity(0.88), .clear],
                    center: UnitPoint(x: 0.10, y: 0.90),
                    startRadius: 10,
                    endRadius: 215
                )

                RadialGradient(
                    colors: [Color(red: 0.765, green: 0.192, blue: 0.400).opacity(0.75), .clear],
                    center: UnitPoint(x: 0.50, y: 0.06),
                    startRadius: 8,
                    endRadius: 180
                )
            }

            RoundedStarShape()
                .fill(Color(red: 0.975, green: 0.96, blue: 0.95))
                .frame(width: starSize, height: starSize)
                .offset(y: starOffsetY)
        }
    }
}

private struct HomeHeroFooterTone: Equatable {
    let base: Color
    let edgeWash: Color
    let text: Color
    let subtitle: Color

    static let darkDefault = HomeHeroFooterTone(
        base: Color(red: 0.055, green: 0.058, blue: 0.068),
        edgeWash: Color(red: 0.075, green: 0.078, blue: 0.088),
        text: .white,
        subtitle: Color.white.opacity(0.74)
    )
}

/// 240×320 editorial collage card with square artwork on top and an adaptive blurred-edge footer below.
struct HomeAdaptiveHeroFooterCard<Artwork: View>: View {
    let subtitle: String
    let title: String
    let sampleAlbumIds: [Int64]
    @ViewBuilder let artwork: () -> Artwork

    @Environment(LibraryStore.self) private var library
    @State private var footerTone: HomeHeroFooterTone = .darkDefault

    var body: some View {
        let cardW: CGFloat = 240
        let cardH: CGFloat = 320
        let squareSide: CGFloat = 240

        ZStack(alignment: .top) {
            footerTone.base

            artwork()
                .frame(width: cardW, height: squareSide)
                .clipped()

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [
                        footerTone.edgeWash.opacity(0.0),
                        footerTone.edgeWash.opacity(0.62),
                        footerTone.base
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(subtitle)
                        .font(.system(size: 14.5, weight: .regular))
                        .foregroundStyle(footerTone.subtitle)
                        .lineLimit(1)
                    Text(title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(footerTone.text)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 16)
                .frame(height: cardH - squareSide, alignment: .bottomLeading)
                .background(footerTone.base)
            }
        }
        .frame(width: cardW, height: cardH)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
        .task(id: sampleAlbumIds.map(String.init).joined(separator: ",")) {
            let resolved = await resolveFooterTone()
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                footerTone = resolved
            }
        }
    }

    private func resolveFooterTone() async -> HomeHeroFooterTone {
        let bottomRowIds: [Int64] = sampleAlbumIds.count >= 4
            ? [sampleAlbumIds[2], sampleAlbumIds[3]]
            : Array(sampleAlbumIds.suffix(1))

        var samples: [UIColor] = []
        for id in bottomRowIds {
            guard let url = library.albumCoverSong[id]?.url else { continue }
            let palette = await LyricsPaletteCache.shared.palette(for: .track(url))
            samples.append(UIColor(Color(argb: palette.bottomEdgeColor)))
        }
        guard !samples.isEmpty else { return .darkDefault }

        var rSum: CGFloat = 0, gSum: CGFloat = 0, bSum: CGFloat = 0, count: CGFloat = 0
        for color in samples {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
                rSum += r; gSum += g; bSum += b; count += 1
            }
        }
        guard count > 0 else { return .darkDefault }
        let r = rSum / count
        let g = gSum / count
        let b = bSum / count
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

        if luma > 0.52 {
            // Soft pastel footer matching bright bottom artwork (IMG_4332 Recently Added).
            let mixR = min(r * 0.72 + 0.28 * 0.88, 0.94)
            let mixG = min(g * 0.72 + 0.28 * 0.90, 0.95)
            let mixB = min(b * 0.72 + 0.28 * 0.94, 0.97)
            let base = Color(red: Double(mixR), green: Double(mixG), blue: Double(mixB))
            return HomeHeroFooterTone(
                base: base,
                edgeWash: base,
                text: Color(red: 0.06, green: 0.06, blue: 0.08),
                subtitle: Color(red: 0.06, green: 0.06, blue: 0.08).opacity(0.66)
            )
        } else {
            // Rich deep charcoal-tinted footer matching dark artwork (IMG_4332 Heavy Rotation).
            let mixR = r * 0.26 + 0.035
            let mixG = g * 0.26 + 0.036
            let mixB = b * 0.26 + 0.042
            let base = Color(red: Double(mixR), green: Double(mixG), blue: Double(mixB))
            return HomeHeroFooterTone(
                base: base,
                edgeWash: base,
                text: .white,
                subtitle: Color.white.opacity(0.74)
            )
        }
    }
}

/// Glossy sculptural sphere backdrop matching Apple Music's "New by Genre" cards.
struct HomeGenreArtwork: View {
    let genre: String
    var compactBadge = false

    var body: some View {
        let p = HomeGenreTheme.palette(for: genre)
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let orbSize = side * (compactBadge ? 0.56 : 0.62)
            ZStack {
                LinearGradient(
                    colors: [p.top, p.middle, p.bottom],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [Color.white.opacity(0.32), .clear],
                    center: .topLeading,
                    startRadius: 4,
                    endRadius: side * 0.9
                )

                // Soft glowing halo behind the central sphere
                Circle()
                    .fill(p.orbHighlight.opacity(0.35))
                    .frame(width: orbSize * 1.18, height: orbSize * 1.18)
                    .blur(radius: compactBadge ? 18 : 26)
                    .offset(y: -side * 0.05)

                // Glossy layered translucent sphere
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [p.orbHighlight, p.top, p.orbShadow],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.65), Color.white.opacity(0.12), .clear],
                                center: UnitPoint(x: 0.30, y: 0.24),
                                startRadius: 2,
                                endRadius: orbSize * 0.56
                            )
                        )
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                    Ellipse()
                        .stroke(Color.white.opacity(0.24), lineWidth: 2)
                        .frame(width: orbSize * 0.78, height: orbSize * 0.34)
                        .rotationEffect(.degrees(-14))
                        .blur(radius: 1.5)
                }
                .frame(width: orbSize, height: orbSize)
                .shadow(color: p.bottom.opacity(0.55), radius: 22, y: 12)
                .offset(y: compactBadge ? 0 : -side * 0.08)
            }
        }
    }
}

/// Clean geometric/minimalist mood artwork matching Apple Music's "Find Your Mood" tiles.
struct HomeMoodArtwork: View {
    let mood: LibraryMood

    var body: some View {
        let v = HomeMoodTheme.visual(for: mood)
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                LinearGradient(
                    colors: [v.top, v.bottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if mood == .chill {
                    // Stacked glowing pebbles motif seen in reference video ("Relax")
                    VStack(spacing: s * 0.025) {
                        Ellipse()
                            .stroke(Color.white.opacity(0.42), lineWidth: max(2, s * 0.018))
                            .frame(width: s * 0.40, height: s * 0.16)
                        Ellipse()
                            .stroke(Color.white.opacity(0.52), lineWidth: max(2, s * 0.018))
                            .frame(width: s * 0.60, height: s * 0.22)
                        Ellipse()
                            .stroke(Color.white.opacity(0.62), lineWidth: max(2, s * 0.018))
                            .frame(width: s * 0.78, height: s * 0.27)
                    }
                    .shadow(color: Color.white.opacity(0.22), radius: 6)
                } else {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.22), lineWidth: max(2, s * 0.018))
                            .frame(width: s * 0.68, height: s * 0.68)
                        Image(systemName: v.symbol)
                            .font(.system(size: s * 0.34, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.90))
                    }
                }
            }
        }
    }
}

/// Full-bleed colored hero mix screen pushed with zoom transition from Home cards.
struct HomeMixDetailView: View {
    let destination: HomeCollectionDestination
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private var songs: [Song] {
        switch destination {
        case .favoriteSongs:
            return library.songs
                .filter(\.isFavorite)
                .sorted { a, b in
                    let la = library.browseFacts[a.id]?.lastPlayedAt ?? a.dateModified
                    let lb = library.browseFacts[b.id]?.lastPlayedAt ?? b.dateModified
                    if la != lb { return la > lb }
                    return a.title.localizedStandardCompare(b.title) == .orderedAscending
                }
        case .heavyRotation:
            let played = library.songs
                .filter { (library.browseFacts[$0.id]?.plays ?? 0) > 0 }
                .sorted { a, b in
                    let pa = library.browseFacts[a.id]?.plays ?? 0
                    let pb = library.browseFacts[b.id]?.plays ?? 0
                    if pa != pb { return pa > pb }
                    let la = library.browseFacts[a.id]?.lastPlayedAt ?? 0
                    let lb = library.browseFacts[b.id]?.lastPlayedAt ?? 0
                    if la != lb { return la > lb }
                    return a.id < b.id
                }
            return played.isEmpty
                ? SongBrowseRequest(songs: library.songs, facts: library.browseFacts, query: "", sort: .recentlyPlayed).results()
                : Array(played.prefix(50))
        case .recentlyAdded:
            return SongBrowseRequest(songs: library.songs, facts: library.browseFacts, query: "", sort: .recentlyAdded).results()
        case .genreMix(let genre):
            return SongBrowseRequest(songs: library.songs, facts: library.browseFacts, query: "", sort: .recentlyAdded, genre: genre).results()
        case .moodMix(let mood):
            return SongBrowseRequest(songs: library.songs, facts: library.browseFacts, query: "", sort: .recentlyAdded, mood: mood).results()
        case .favoriteAlbums:
            return []
        }
    }

    private var title: String {
        switch destination {
        case .favoriteSongs:
            return L("Favorite Songs")
        case .heavyRotation:
            return L("Heavy Rotation")
        case .recentlyAdded:
            return L("Recently Added")
        case .genreMix(let genre):
            let display = LibraryBrowse.genres(in: library.songs).first { SectionSearch.key($0) == genre } ?? genre
            return L("New in %@", display)
        case .moodMix(let mood):
            return HomeMoodTheme.displayTitle(for: mood)
        case .favoriteAlbums:
            return L("Favorite Albums")
        }
    }

    private var backdropColors: [Color] {
        switch destination {
        case .favoriteSongs:
            return [Color(red: 0.85, green: 0.14, blue: 0.24), Color(red: 0.45, green: 0.04, blue: 0.07), Color(red: 0.26, green: 0.02, blue: 0.04)]
        case .heavyRotation:
            return [Color(red: 0.14, green: 0.14, blue: 0.16), Color(red: 0.08, green: 0.08, blue: 0.10), Color(red: 0.04, green: 0.04, blue: 0.05)]
        case .recentlyAdded:
            return [Color(red: 0.14, green: 0.17, blue: 0.28), Color(red: 0.09, green: 0.11, blue: 0.18), Color(red: 0.06, green: 0.07, blue: 0.12)]
        case .genreMix(let genre):
            return HomeGenreTheme.palette(for: genre).deepBackdrop
        case .moodMix(let mood):
            let visual = HomeMoodTheme.visual(for: mood)
            return [visual.bottom.opacity(0.95), Color(red: 0.08, green: 0.10, blue: 0.18), Color(red: 0.05, green: 0.06, blue: 0.10)]
        case .favoriteAlbums:
            return []
        }
    }

    private var heavyRotationAlbumIds: [Int64] {
        var ids: [Int64] = []
        var seen = Set<Int64>()
        for song in songs where song.albumId != 0 && seen.insert(song.albumId).inserted {
            ids.append(song.albumId)
            if ids.count == 4 { break }
        }
        if ids.count < 4 {
            for album in library.albums where seen.insert(album.id).inserted {
                ids.append(album.id)
                if ids.count == 4 { break }
            }
        }
        return ids
    }

    private var favoriteAlbums: [Album] {
        let favIds = settings.stored.favoriteAlbumIds.reversed()
        var result: [Album] = []
        for id in favIds {
            if let album = library.album(id) {
                result.append(album)
            }
        }
        return result
    }

    var body: some View {
        Group {
            if destination == .favoriteAlbums {
                favoriteAlbumsPage
            } else if destination == .favoriteSongs {
                favoriteSongsPage
            } else {
                mixTracksPage
            }
        }
    }

    private var mixTracksPage: some View {
        let list = songs
        let origin: CollectionRef? = nil
        let songActions = router.songActions(actions, source: .library)

        return ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 14) {
                    heroArtwork
                        .frame(width: 248, height: 248)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
                        .padding(.top, 14)

                    VStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Text(countLabel(list.count, "song"))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.68))
                    }
                    .padding(.horizontal, 24)

                    HStack(spacing: 16) {
                        Button {
                            actions.playShuffled(list)
                        } label: {
                            Image(systemName: "shuffle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(Color.white.opacity(0.16)))
                        }
                        .buttonStyle(FloatingControlPressStyle())
                        .disabled(list.isEmpty)
                        .accessibilityLabel(L("Shuffle"))

                        Button {
                            actions.playInOrder(list)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 16, weight: .bold))
                                Text(L("Play"))
                                    .font(.system(size: 17, weight: .semibold))
                            }
                            .foregroundStyle(.black)
                            .frame(width: 172, height: 50)
                            .background(Capsule().fill(Color.white))
                        }
                        .buttonStyle(FloatingControlPressStyle())
                        .disabled(list.isEmpty)
                        .accessibilityLabel(L("Play"))

                        Menu {
                            Button { list.reversed().forEach { actions.playNext($0) } } label: {
                                Label(L("Play next"), systemImage: "text.line.first.and.arrowtriangle.forward")
                            }
                            Button { list.forEach { actions.addToQueue($0) } } label: {
                                Label(L("Add to queue"), systemImage: "text.badge.plus")
                            }
                            Button { router.songsForPlaylist = list } label: {
                                Label(L("Add to playlist"), systemImage: "music.note.list")
                            }
                        } label: {
                            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(Color.white.opacity(0.16)))
                        }
                        .buttonStyle(FloatingControlPressStyle())
                        .disabled(list.isEmpty)
                        .accessibilityLabel(L("Queue options"))
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                }

                LazyVStack(spacing: 0) {
                    if list.isEmpty {
                        EmptyState(message: L("No songs yet"), systemImage: "music.note")
                            .padding(.top, 32)
                    } else {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, song in
                            mixTrackRow(
                                song: song,
                                index: index,
                                list: list,
                                origin: origin,
                                songActions: songActions,
                                showDivider: index < list.count - 1
                            )
                        }
                    }
                }
            }
        }
        .tracksLibraryScrolling()
        .background {
            LinearGradient(
                colors: backdropColors,
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { list.reversed().forEach { actions.playNext($0) } } label: {
                        Label(L("Play next"), systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Button { list.forEach { actions.addToQueue($0) } } label: {
                        Label(L("Add to queue"), systemImage: "text.badge.plus")
                    }
                    Button { router.songsForPlaylist = list } label: {
                        Label(L("Add to playlist"), systemImage: "music.note.list")
                    }
                    if !list.isEmpty {
                        Button { router.editTags(list) } label: {
                            Label(L("Edit tags"), systemImage: "pencil")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.white)
                }
                .buttonBorderShape(.circle)
                .tint(.white)
                .accessibilityLabel(L("More"))
            }
        }
        .preferredColorScheme(.dark)
    }

    private var favoriteSongsPage: some View {
        let list = songs
        let songActions = router.songActions(actions, source: .favorites)
        let totalMs = list.reduce(Int64(0)) { $0 + $1.durationMs }
        let totalMinutes = max(1, Int((totalMs + 30_000) / 60_000))
        let durationLabel: String = if totalMs <= 0 {
            ""
        } else if list.count == 1 {
            formatDuration(totalMs)
        } else if totalMinutes < 60 {
            list.count <= 4 ? formatDuration(totalMs) : "\(totalMinutes) \(totalMinutes == 1 ? "minute" : "minutes")"
        } else {
            "\(totalMinutes / 60) hr \(totalMinutes % 60) min"
        }

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Color.clear
                        .frame(height: 270)
                    RoundedStarShape()
                        .fill(Color(red: 0.975, green: 0.96, blue: 0.95))
                        .frame(width: 122, height: 122)
                        .padding(.top, 54)
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 6) {
                    Text(L("Favorite Songs"))
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                    Image(systemName: "star.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.62))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)

                HStack(spacing: 12) {
                    Menu {
                        Button { list.reversed().forEach { actions.playNext($0) } } label: {
                            Label(L("Play next"), systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        Button { list.forEach { actions.addToQueue($0) } } label: {
                            Label(L("Add to queue"), systemImage: "text.badge.plus")
                        }
                        Button { router.songsForPlaylist = list } label: {
                            Label(L("Add to playlist"), systemImage: "music.note.list")
                        }
                    } label: {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color.white.opacity(0.18)))
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .disabled(list.isEmpty)
                    .accessibilityLabel(L("Queue options"))

                    Spacer(minLength: 12)

                    Button {
                        actions.playShuffled(list, source: .favorites)
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color.white.opacity(0.18)))
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .disabled(list.isEmpty)
                    .accessibilityLabel(L("Shuffle"))

                    Button {
                        actions.playInOrder(list, source: .favorites)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: 1.5)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(Color.white))
                            .shadow(color: Color.black.opacity(0.24), radius: 12, y: 5)
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .disabled(list.isEmpty)
                    .accessibilityLabel(L("Play"))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 22)

                if list.isEmpty {
                    EmptyState(message: L("Star songs you love to see them here."), systemImage: "star")
                        .padding(.top, 24)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, song in
                            let isCurrent = player.currentSongID == song.id
                            VStack(spacing: 0) {
                                Button {
                                    actions.play(list, startIndex: index, origin: nil, source: .favorites)
                                    router.openPlayer()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(0.45))
                                            .frame(width: 14)

                                        Group {
                                            if isCurrent {
                                                PlayingWaveformIndicator(color: .white, isPlaying: player.state.isPlaying)
                                            } else {
                                                Text(String(format: "%02d", index + 1))
                                                    .font(.system(size: 15, weight: .regular).monospacedDigit())
                                                    .foregroundStyle(Color.white.opacity(0.58))
                                            }
                                        }
                                        .frame(width: 26, alignment: .leading)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(song.title)
                                                .font(.system(size: 16, weight: isCurrent ? .semibold : .medium))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(song.artist)
                                                .font(.system(size: 13.5, weight: .regular))
                                                .foregroundStyle(Color.white.opacity(0.64))
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 8)

                                        if song.durationMs > 0 {
                                            Text(formatDuration(song.durationMs))
                                                .font(.system(size: 14, weight: .regular).monospacedDigit())
                                                .foregroundStyle(Color.white.opacity(0.64))
                                        }
                                    }
                                    .padding(.leading, 8)
                                    .padding(.trailing, 20)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    SongActionItems(song: song, actions: songActions)
                                }

                                if index < list.count - 1 {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.16))
                                        .frame(height: 0.5)
                                        .padding(.leading, 58)
                                        .padding(.trailing, 20)
                                }
                            }
                        }
                    }

                    Text([countLabel(list.count, "song"), durationLabel].filter { !$0.isEmpty }.joined(separator: "   "))
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .padding(.horizontal, 20)
                        .padding(.top, 22)
                        .padding(.bottom, AppNavigationMetrics.reservedHeight + 24)
                }
            }
        }
        .tracksLibraryScrolling()
        .ignoresSafeArea(.container, edges: .top)
        .background {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.80, green: 0.12, blue: 0.24),
                        Color(red: 0.42, green: 0.03, blue: 0.06),
                        Color(red: 0.26, green: 0.02, blue: 0.03)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                RadialGradient(
                    colors: [Color(red: 0.98, green: 0.18, blue: 0.22).opacity(0.85), .clear],
                    center: UnitPoint(x: 0.52, y: 0.20),
                    startRadius: 20,
                    endRadius: 340
                )
            }
            .ignoresSafeArea()
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { list.reversed().forEach { actions.playNext($0) } } label: {
                        Label(L("Play next"), systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Button { list.forEach { actions.addToQueue($0) } } label: {
                        Label(L("Add to queue"), systemImage: "text.badge.plus")
                    }
                    Button { router.songsForPlaylist = list } label: {
                        Label(L("Add to playlist"), systemImage: "music.note.list")
                    }
                    if !list.isEmpty {
                        Button { router.editTags(list) } label: {
                            Label(L("Edit tags"), systemImage: "pencil")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.white)
                }
                .buttonBorderShape(.circle)
                .tint(.white)
                .accessibilityLabel(L("More"))
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var heroArtwork: some View {
        switch destination {
        case .favoriteSongs:
            HomeFavoriteSongsArtwork(starSize: 120, starOffsetY: 0)
        case .heavyRotation:
            HomeRecentlyAddedCollage(albumIds: heavyRotationAlbumIds, fallbackIcon: "flame.fill")
        case .recentlyAdded:
            let ids = library.recentlyAddedAlbums.map(\.id)
            HomeRecentlyAddedCollage(albumIds: ids)
        case .genreMix(let genre):
            let display = LibraryBrowse.genres(in: library.songs).first { SectionSearch.key($0) == genre } ?? genre
            HomeGenreArtwork(genre: display, compactBadge: true)
        case .moodMix(let mood):
            HomeMoodArtwork(mood: mood)
        case .favoriteAlbums:
            Color.clear
        }
    }

    private var favoriteAlbumsPage: some View {
        let albums = favoriteAlbums
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if albums.isEmpty {
                    EmptyState(message: L("Star an album to keep it in Favorite Albums."), systemImage: "star")
                        .padding(.top, 40)
                } else {
                    let cols = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                    LazyVGrid(columns: cols, spacing: 18) {
                        ForEach(albums) { album in
                            AlbumTile(album: album) {
                                router.open(.album(album.id))
                            }
                            .contextMenu {
                                Button {
                                    let songs = (try? library.database.songsOfAlbum(album.id)) ?? []
                                    actions.playInOrder(songs, origin: .album(album.id))
                                } label: { Label(L("Play"), systemImage: "play.fill") }
                                Button { settings.togglePin(PinnedLibraryItem(kind: .album, id: album.id)) } label: {
                                    Label(settings.isPinned(.album, id: album.id) ? L("Unpin from Library") : L("Pin to Library"),
                                          systemImage: settings.isPinned(.album, id: album.id) ? "pin.slash" : "pin")
                                }
                                Button { settings.toggleFavoriteAlbum(album.id) } label: {
                                    Label(L("Remove from Favorites"), systemImage: "star.slash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.top, 8)
                }
            }
        }
        .tracksLibraryScrolling()
        .navigationTitle(L("Favorite Albums"))
        .navigationBarTitleDisplayMode(.large)
    }

    @ViewBuilder
    private func mixTrackRow(
        song: Song,
        index: Int,
        list: [Song],
        origin: CollectionRef?,
        songActions: SongActions,
        showDivider: Bool
    ) -> some View {
        let playing = player.currentSongID == song.id
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    actions.play(list, startIndex: index, origin: origin, source: .library)
                    router.openPlayer()
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            SongArtworkView(song: song, maxPixels: 180)
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            if playing {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.black.opacity(0.48))
                                    .frame(width: 50, height: 50)
                                PlayingWaveformIndicator(color: .white, isPlaying: player.state.isPlaying)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(playing ? Color.accentColor : .white)
                                .lineLimit(1)
                            Text(song.artist)
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.66))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    SongActionItems(song: song, actions: songActions)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L("More"))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)

            if showDivider {
                Divider()
                    .overlay(Color.white.opacity(0.24))
                    .padding(.leading, 80)
            }
        }
    }
}
