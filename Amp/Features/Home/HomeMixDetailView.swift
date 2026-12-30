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

    static func displayTitle(for mood: LibraryMood) -> String {
        switch mood {
        case .chill: L("Relax")
        default: L(mood.label)
        }
    }
}

/// 2×2 album mosaic artwork used for Recently Added hero card & detail screen.
struct HomeRecentlyAddedCollage: View {
    let albumIds: [Int64]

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
                    Image(systemName: "square.stack.fill")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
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
        case .recentlyAdded: L("Recently Added")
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
            } else {
                mixTracksPage
            }
        }
    }

    private var mixTracksPage: some View {
        let list = songs
        let origin: CollectionRef? = nil
        let songActions = router.songActions(actions, source: .library)

        ScrollView {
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
                            let playing = player.currentSongID == song.id
                            HStack(spacing: 12) {
                                Button {
                                    actions.play(list, startIndex: index, origin: origin, source: .library)
                                    router.openPlayer()
                                } label: {
                                    HStack(spacing: 12) {
                                        SongArtworkView(song: song, maxPixels: 180)
                                            .frame(width: 50, height: 50)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                                    SongContextMenu(song: song, actions: songActions)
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

                            if index < list.count - 1 {
                                Divider()
                                    .overlay(Color.white.opacity(0.12))
                                    .padding(.leading, 80)
                            }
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

    @ViewBuilder
    private var heroArtwork: some View {
        switch destination {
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
}
