import PhotosUI
import SwiftUI
import UIKit

/// The shared top of a collection page: big cover, title, subtitle, facts, Play / Shuffle.
struct CollectionHeader<Cover: View>: View {
    let title: String
    let subtitle: String?
    let facts: String
    var note: String?
    var coverShape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
    var coverInset: CGFloat = 64
    let canPlay: Bool
    let onPlay: () -> Void
    let onShuffle: () -> Void
    @ViewBuilder let cover: () -> Cover
    @Environment(\.palette) private var palette
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { cover() }
                .clipShape(coverShape)
                .frame(maxWidth: ArtworkSize.heroMax)
                .padding(.horizontal, coverInset)
                .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                .padding(.bottom, Spacing.lg)
            Text(title).font(.title.weight(.bold)).multilineTextAlignment(.center).lineLimit(2)
            if let subtitle { Text(subtitle).font(.headline).foregroundStyle(palette.onSurface).lineLimit(1) }
            if let note { Text(note).font(.caption).foregroundStyle(palette.onSurfaceVariant).multilineTextAlignment(.center) }
            Text(facts).font(.caption).foregroundStyle(palette.onSurfaceVariant).lineLimit(1)
            GlassGroup(spacing: Spacing.md, enabled: settings.glassEnabled) {
                HStack(spacing: Spacing.md) {
                    Button(action: onPlay) {
                        Label("Play", systemImage: "play.fill")
                            .font(.headline)
                            .foregroundStyle(palette.onFilledButton)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Capsule().fill(palette.filledButton))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    Button(action: onShuffle) {
                        Label("Shuffle", systemImage: "shuffle")
                            .font(.headline)
                            .foregroundStyle(palette.onSurface)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(FloatingControlPressStyle())
                }
            }
            .disabled(!canPlay)
            .opacity(canPlay ? 1 : 0.4)
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.md)
        }
        .padding(.horizontal, Spacing.heroGutter)
        .padding(.top, Spacing.sm)
    }
}

/// "2018 · 12 songs · 43 min"; unknown parts are left out.
func collectionFacts(year: Int? = nil, songs: [Song]) -> String {
    let minutes = songs.reduce(Int64(0)) { $0 + $1.durationMs } / 60_000
    let duration: String? = minutes <= 0 ? nil : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr \(minutes % 60) min"
    let yearText = year.flatMap { (1900...2099).contains($0) ? String($0) : nil }
    return [yearText, countLabel(songs.count, "song"), duration].compactMap { $0 }.joined(separator: " · ")
}

/// An album: centered cover, title/artist/genre·year, Shuffle / Play / Add controls,
/// numbered hairline-divided tracks, footer summary, and Transition Studio.
struct AlbumDetailView: View {
    @Environment(\.radioAvailable) private var radioAvailable
    let albumId: Int64
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var themeScheme
    @State private var songs: [Song] = []
    @State private var showsAlbumInfo = false
    @State private var selecting = false
    @State private var selected: Set<Int64> = []
    @State private var pendingAlbumDeletion = false
    @State private var artworkPalette = ArtworkPaletteState()
    @State private var artworkRevision = 0

    var body: some View {
        let origin = CollectionRef.album(albumId)
        let coverURL = library.albumCoverSong[albumId]?.url
        let source = ArtworkPaletteSource.track(coverURL)
        let isLight = themeScheme == .light
        let heroInk: Color = isLight ? Color(red: 0.07, green: 0.07, blue: 0.09) : .white
        let sampled = artworkPalette.palette(for: source).forScheme(themeScheme)
        let stops = PlayerBackdropPalette.albumStops(for: resolvedAlbumBackdropColor(sampled), scheme: themeScheme)

        PlayerSongReveal(destination: .album(albumId), songs: songs) {
            GeometryReader { geo in
                let width = geo.size.width
                let realSafeTop = max(geo.safeAreaInsets.top, windowTopSafeAreaInset())
                let topBarOffset = realSafeTop + 56
                let coverSide = min(max(width - 60, 200), 350)
                let metaTopSpacer = topBarOffset + coverSide + 18
                ScrollView {
                    if let album = library.album(albumId) {
                        let moreAlbums = library.albums.filter { other in
                            other.id != album.id && (
                                (album.artistId != 0 && other.artistId == album.artistId) ||
                                (!album.artist.isBlank && other.artist.caseInsensitiveCompare(album.artist) == .orderedSame)
                            )
                        }.sorted { ($0.year, $0.id) > ($1.year, $1.id) }

                        ZStack(alignment: .top) {
                            AlbumScrollArtwork(albumId: album.id, width: width, topOffset: topBarOffset, coverSide: coverSide)

                            LazyVStack(alignment: .leading, spacing: 0) {
                                Color.clear
                                    .frame(height: metaTopSpacer)
                                    .allowsHitTesting(false)

                                AlbumHeroHeader(
                                    album: album,
                                    songs: songs,
                                    canPlay: !songs.isEmpty,
                                    isFavorite: settings.isAlbumFavorite(albumId),
                                    playInk: stops.top,
                                    heroInk: heroInk,
                                    isLight: isLight,
                                    onPlay: { actions.playInOrder(songs, origin: origin) },
                                    onShuffle: { actions.playShuffled(songs, origin: origin) },
                                    onToggleFavorite: { settings.toggleFavoriteAlbum(albumId) },
                                    onOpenArtist: album.artistId != 0 ? { router.open(.artist(album.artistId)) } : nil
                                )

                                ScopedTagRepairSummary(songs: songs)

                                let showsTrackArtwork = album.title == unknownAlbum
                                CollectionTransitionTrackList(
                                    collection: origin,
                                    tracks: songs.map { StudioTrack(song: $0, occurrence: TrackOccurrence($0.id)) },
                                    showTrackNumbers: !showsTrackArtwork,
                                    albumStyle: !showsTrackArtwork,
                                    albumArtist: album.artist,
                                    showConnectors: false,
                                    selection: selecting ? $selected : nil
                                )

                                AlbumFooterSummary(album: album, songs: songs, heroInk: heroInk, isLight: isLight)

                                if !moreAlbums.isEmpty && !album.artist.isBlank {
                                    AlbumMoreByArtistShelf(
                                        artistName: album.artist,
                                        artistId: album.artistId,
                                        albums: moreAlbums,
                                        heroInk: heroInk,
                                        isLight: isLight
                                    )
                                }

                                Color.clear
                                    .frame(height: AppNavigationMetrics.reservedHeight + 24)
                            }
                            .frame(width: width)
                        }
                        .frame(width: width)
                    } else {
                        EmptyState(message: "This album is no longer in your library.", systemImage: "square.stack")
                            .padding(.top, 120)
                    }
                }
                .coordinateSpace(name: AlbumScrollArtwork.coordinateSpace)
                .scrollIndicators(.hidden)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if selecting {
                SongSelectionBar(songs: songs, selected: $selected, album: library.album(albumId)) {
                    selecting = false
                    selected.removeAll()
                }
                .padding(.vertical, Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(heroInk.opacity(0.14)).frame(height: 0.5)
                }
            }
        }
        .tracksLibraryScrolling()
        .ignoresSafeArea(.container, edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(themeScheme, for: .navigationBar)
        .modifier(CollectionTopEdgeEffect())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if selecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) {
                        selecting = false
                        selected.removeAll()
                    }
                    .foregroundStyle(heroInk)
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { songs.reversed().forEach { actions.playNext($0) } } label: { Label(L("Play next"), systemImage: "text.line.first.and.arrowtriangle.forward") }
                        Button { songs.forEach { actions.addToQueue($0) } } label: { Label(L("Add to queue"), systemImage: "text.badge.plus") }
                        if radioAvailable { Button { router.open(.radio(.album(albumId))) } label: { Label(L("Browse radio"), systemImage: "dot.radiowaves.left.and.right") } }
                        Button { router.songsForPlaylist = songs } label: { Label(L("Add to playlist"), systemImage: "music.note.list") }
                        if !songs.isEmpty {
                            Button { selecting = true } label: {
                                Label(L("Select"), systemImage: "checklist")
                            }
                            Button { router.editTags(songs, album: library.album(albumId)) } label: {
                                Label(L("Edit tags"), systemImage: "pencil")
                            }
                        }
                        if library.album(albumId) != nil {
                            Button { settings.togglePin(PinnedLibraryItem(kind: .album, id: albumId)) } label: {
                                Label(settings.isPinned(.album, id: albumId) ? L("Unpin from Library") : L("Pin to Library"),
                                      systemImage: settings.isPinned(.album, id: albumId) ? "pin.slash" : "pin")
                            }
                            Button { showsAlbumInfo = true } label: {
                                Label(L("Info & tags"), systemImage: "info.circle")
                            }
                        }
                        if !songs.isEmpty {
                            Divider()
                            Button(role: .destructive) { pendingAlbumDeletion = true } label: {
                                Label(L("Delete from device"), systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(heroInk)
                    }
                    .buttonBorderShape(.circle)
                    .tint(heroInk)
                    .accessibilityLabel("Album options")
                }
            }
        }
        .tint(heroInk)
        .confirmationDialog(
            L("Delete album from device?"),
            isPresented: $pendingAlbumDeletion,
            titleVisibility: .visible
        ) {
            Button(L("Delete from device"), role: .destructive) {
                let targetSongs = songs
                let deleted = actions.deleteFromDevice(targetSongs)
                if deleted.count == targetSongs.count && !deleted.isEmpty {
                    dismiss()
                }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            let albumTitle = library.album(albumId).map { CollectionDisplayTitle.normalized($0.title) } ?? ""
            Text(L("Permanently delete %d songs from “%@” from amp's folder in Files, the library and playlists? This cannot be undone.", songs.count, albumTitle))
        }
        .sheet(isPresented: $showsAlbumInfo) {
            if let album = library.album(albumId) {
                AlbumInfoSheet(album: album, songs: songs)
                    .preferredColorScheme(themeScheme)
            }
        }
        .task(id: "\(albumId)-\(library.contentRevision)") { songs = (try? library.database.songsOfAlbum(albumId)) ?? [] }
        .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { note in
            if note.object as? String == coverURL?.path { artworkRevision += 1 }
        }
        .task(id: "\(coverURL?.path ?? "")|\(artworkRevision)") {
            guard let coverURL else { return }
            let revision = ArtworkLoader.shared.revision(for: coverURL.path)
            let palette = await LyricsPaletteCache.shared.palette(for: .track(coverURL))
            guard !Task.isCancelled else { return }
            artworkPalette.set(palette, for: .track(coverURL), revision: revision)
        }
        .background { AlbumPageBackground(stops: stops) }
        .collectionArtworkTheme(source, alwaysFollowArtwork: true)
    }

    private func resolvedAlbumBackdropColor(_ sampled: LyricsPalette) -> Color {
        let edgeColor = UIColor(Color(argb: sampled.bottomEdgeColor))
        var h: CGFloat = 0, edgeSat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if edgeColor.getHue(&h, saturation: &edgeSat, brightness: &b, alpha: &a), edgeSat >= 0.18 {
            return Color(argb: sampled.bottomEdgeColor)
        }
        let dominantColor = UIColor(Color(argb: sampled.artworkDominant))
        var domSat: CGFloat = 0
        if dominantColor.getHue(&h, saturation: &domSat, brightness: &b, alpha: &a), domSat >= 0.16 {
            return Color(argb: sampled.artworkDominant)
        }
        return Color(argb: sampled.bottomEdgeColor)
    }

    private func windowTopSafeAreaInset() -> CGFloat {
        let top = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .safeAreaInsets.top ?? 0
        return max(top, 47)
    }
}

/// Framed 1:1 album cover sitting cleanly below the top navigation buttons, with a soft blurred
/// ambient halo behind it dissolving into the lower album backdrop.
private struct AlbumScrollArtwork: View {
    static var coordinateSpace: String { "album-hero-scroll" }
    let albumId: Int64
    let width: CGFloat
    let topOffset: CGFloat
    let coverSide: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let totalHeight = topOffset + coverSide + 36
        let isLight = colorScheme == .light
        GeometryReader { geo in
            let offset = geo.frame(in: .named(Self.coordinateSpace)).minY
            let pull = reduceMotion ? 0 : max(offset, 0)
            let scale = 1 + pull / max(width * 1.4, 1)

            ZStack(alignment: .top) {
                AlbumArtworkView(albumId: albumId, maxPixels: 600)
                    .frame(width: width, height: totalHeight)
                    .blur(radius: 44)
                    .opacity(isLight ? 0.34 : 0.56)
                    .mask(LinearGradient(stops: [
                        .init(color: .white, location: 0.0),
                        .init(color: .white.opacity(0.75), location: 0.72),
                        .init(color: .clear, location: 1.0)
                    ], startPoint: .top, endPoint: .bottom))

                AlbumArtworkView(albumId: albumId, maxPixels: 1200)
                    .frame(width: coverSide, height: coverSide)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(isLight ? 0.16 : 0.32), radius: 18, y: 10)
                    .padding(.top, topOffset)
            }
            .frame(width: width, height: totalHeight, alignment: .top)
            .scaleEffect(x: scale, y: scale, anchor: .top)
            .offset(y: -pull)
        }
        .frame(width: width, height: totalHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct AlbumPageBackground: View {
    let stops: PlayerBackdropPalette.Stops

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: stops.top, location: 0.0),
                .init(color: stops.top, location: 0.34),
                .init(color: stops.mid, location: 0.62),
                .init(color: stops.bottom, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

private struct AlbumHeroHeader: View {
    let album: Album
    let songs: [Song]
    let canPlay: Bool
    let isFavorite: Bool
    let playInk: Color
    let heroInk: Color
    let isLight: Bool
    let onPlay: () -> Void
    let onShuffle: () -> Void
    let onToggleFavorite: () -> Void
    let onOpenArtist: (() -> Void)?
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var metadataLine: String {
        let genre = songs.compactMap { $0.genre?.trimmed }.first(where: { !$0.isEmpty })
        let resolvedYear = (1900...2099).contains(album.year)
            ? album.year
            : songs.map(\.year).first(where: { (1900...2099).contains($0) })
        let yearText = resolvedYear.map(String.init)
        let lossless = songs.contains(where: \.isLossless) ? "Lossless" : nil
        return [genre, yearText, lossless].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let playCircleFill = isLight ? Color(red: 0.08, green: 0.08, blue: 0.10) : Color.white
        let playIconInk = isLight ? Color.white : playInk

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(CollectionDisplayTitle.normalized(album.title))
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(heroInk)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .shadow(color: isLight ? .clear : .black.opacity(0.22), radius: 10, y: 2)
                    .accessibilityIdentifier("collectionHeroTitle")

                if let onOpenArtist, !album.artist.isBlank {
                    Button(action: onOpenArtist) {
                        Text(album.artist)
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(heroInk.opacity(isLight ? 0.82 : 0.88))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                } else if !album.artist.isBlank {
                    Text(album.artist)
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(heroInk.opacity(isLight ? 0.82 : 0.88))
                        .lineLimit(1)
                }

                if !metadataLine.isEmpty {
                    Text(metadataLine)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(heroInk.opacity(isLight ? 0.60 : 0.72))
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 20)

            GlassGroup(spacing: 12, enabled: settings.glassEnabled) {
                HStack(spacing: 12) {
                    AppleMusicFavoriteButton(
                        itemID: album.id,
                        isFavorite: isFavorite,
                        iconSize: 19,
                        hitSize: 48,
                        ink: heroInk,
                        reduceMotion: reduceMotion,
                        addLabel: L("Favorite album"),
                        removeLabel: L("Remove album from favorites"),
                        glassCircle: settings.glassEnabled,
                        glassTint: isFavorite ? FavoriteStarColor.gold.opacity(0.20) : nil,
                        action: onToggleFavorite
                    )

                    Spacer(minLength: 12)

                    Button(action: onShuffle) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(heroInk)
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                            .glassCircle(enabled: settings.glassEnabled, interactive: true)
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .accessibilityLabel(L("Shuffle"))

                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(playIconInk)
                            .offset(x: 1.5)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(playCircleFill))
                            .shadow(color: .black.opacity(isLight ? 0.14 : 0.22), radius: 12, y: 5)
                            .contentShape(Circle())
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .accessibilityLabel(L("Play"))
                }
            }
            .disabled(!canPlay)
            .opacity(canPlay ? 1 : 0.4)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AlbumFooterSummary: View {
    let album: Album
    let songs: [Song]
    let heroInk: Color
    let isLight: Bool

    @Environment(PlayerController.self) private var player
    @State private var metadata: AlbumAppleMusicMetadata?

    private var summaryLine: String {
        let totalMs = songs.reduce(Int64(0)) { $0 + $1.durationMs }
        let duration: String?
        if totalMs <= 0 {
            duration = nil
        } else if songs.count == 1 {
            duration = formatDuration(totalMs)
        } else {
            let totalMinutes = max(1, Int((totalMs + 30_000) / 60_000))
            if totalMinutes < 60 {
                duration = "\(totalMinutes) \(totalMinutes == 1 ? "minute" : "minutes")"
            } else {
                let hours = totalMinutes / 60
                let mins = totalMinutes % 60
                let hText = "\(hours) \(hours == 1 ? "hour" : "hours")"
                duration = mins > 0 ? "\(hText), \(mins) \(mins == 1 ? "minute" : "minutes")" : hText
            }
        }
        return [countLabel(songs.count, "song"), duration].compactMap { $0 }.joined(separator: "   ")
    }

    private var isLosslessAlbum: Bool {
        songs.contains(where: \.isLossless)
    }

    private var isHiResLosslessAlbum: Bool {
        songs.contains(where: { $0.isLossless && ($0.sampleRate > 48_000 || $0.bitDepth >= 24) })
    }

    private var formatTag: String? {
        if isHiResLosslessAlbum {
            return "HI-RES LOSSLESS"
        }
        if isLosslessAlbum {
            return "LOSSLESS"
        }
        return songs.compactMap { $0.codec?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })?.uppercased()
    }

    private var yearLine: String? {
        if let dateText = metadata?.releaseDateText, !dateText.isEmpty {
            return dateText
        }
        let resolvedYear = (1900...2099).contains(album.year)
            ? album.year
            : songs.map(\.year).first(where: { (1900...2099).contains($0) })
        return resolvedYear.map(String.init)
    }

    private var activeAlbumSong: Song? {
        if let current = player.state.currentSong, current.albumId == album.id {
            return current
        }
        return songs.first
    }

    private var resolvedAppleMusicURL: URL? {
        if let active = activeAlbumSong,
           let trackURLString = metadata?.trackURLsByTitle[AlbumBarcodeLookup.normalizeKey(active.title)],
           let trackURL = URL(string: trackURLString) {
            return trackURL
        }
        if let albumURLString = metadata?.albumURLString, let albumURL = URL(string: albumURLString) {
            return albumURL
        }
        return AlbumBarcodeLookup.fallbackURL(
            artist: album.artist,
            album: CollectionDisplayTitle.normalized(album.title),
            trackTitle: activeAlbumSong?.title
        )
    }

    var body: some View {
        if !songs.isEmpty {
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(summaryLine)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(heroInk.opacity(isLight ? 0.84 : 0.90))

                    if let formatTag {
                        HStack(spacing: 6) {
                            if isLosslessAlbum {
                                LosslessWaveGlyph(
                                    color: heroInk.opacity(isLight ? 0.62 : 0.66),
                                    width: 18,
                                    height: 10
                                )
                            }
                            Text(formatTag)
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(heroInk.opacity(isLight ? 0.62 : 0.66))
                        }
                        .padding(.top, 1)
                    }

                    if let yearLine {
                        Text(yearLine)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(heroInk.opacity(isLight ? 0.56 : 0.62))
                            .padding(.top, 2)
                    }

                    if let copyright = metadata?.copyright, !copyright.isEmpty {
                        Text(copyright)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(heroInk.opacity(isLight ? 0.52 : 0.58))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                AlbumBarcodeView(
                    upc: metadata?.upc ?? AlbumBarcodeLookup.fallbackUPC(album: album),
                    destinationURL: resolvedAppleMusicURL,
                    ink: heroInk,
                    isLight: isLight
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 18)
            .task(id: "\(album.id)|\(album.artist)|\(album.title)|\(songs.count)") {
                let titles = songs.map(\.title)
                let resolved = await AlbumBarcodeLookup.shared.resolve(album: album, songTitles: titles)
                guard !Task.isCancelled else { return }
                metadata = resolved
            }
        }
    }
}

private struct AlbumMoreByArtistShelf: View {
    let artistName: String
    let artistId: Int64
    let albums: [Album]
    let heroInk: Color
    let isLight: Bool
    @Environment(AppRouter.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Rectangle()
                .fill(heroInk.opacity(isLight ? 0.22 : 0.24))
                .frame(height: 0.5)
                .padding(.horizontal, 20)

            Button {
                if artistId != 0 {
                    router.open(.artist(artistId))
                }
            } label: {
                HStack(spacing: 4) {
                    Text(L("More by %@", artistName))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(heroInk)
                        .lineLimit(1)
                    if artistId != 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(heroInk.opacity(isLight ? 0.54 : 0.62))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(artistId == 0)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(albums.prefix(12)) { album in
                        Button {
                            router.open(.album(album.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                AlbumArtworkView(albumId: album.id, maxPixels: 340)
                                    .frame(width: 152, height: 152)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .shadow(color: .black.opacity(isLight ? 0.14 : 0.24), radius: 8, y: 4)
                                Text(CollectionDisplayTitle.normalized(album.title))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(heroInk)
                                    .lineLimit(1)
                                if (1900...2099).contains(album.year) {
                                    Text(String(album.year))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(heroInk.opacity(isLight ? 0.60 : 0.66))
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 152)
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.top, 4)
    }
}

/// Organizes an artist's discography and tracks into Apple Music–style editorial sections.
enum ArtistPageOrganizer {
    struct Sections {
        let topSongs: [Song]
        let featuredAlbum: Album?
        let essentialAlbums: [Album]
        let fullAlbums: [Album]
        let singlesAndEPs: [Album]
    }

    static func organize(albums: [Album], songs: [Song], facts: [Int64: LibraryBrowseFact]) -> Sections {
        let sortedSongs = songs.sorted { a, b in
            let playsA = facts[a.id]?.plays ?? 0
            let playsB = facts[b.id]?.plays ?? 0
            if playsA != playsB { return playsA > playsB }
            if a.isFavorite != b.isFavorite { return a.isFavorite && !b.isFavorite }
            if a.year != b.year { return a.year > b.year }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        let topSongs = Array(sortedSongs.prefix(5))

        var playsByAlbum: [Int64: Int] = [:]
        for song in songs {
            playsByAlbum[song.albumId, default: 0] += facts[song.id]?.plays ?? 0
        }

        let chronologicalAlbums = albums.sorted { a, b in
            if a.year != b.year { return a.year > b.year }
            if a.songCount != b.songCount { return a.songCount > b.songCount }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        let featuredAlbum = chronologicalAlbums.first

        let fullAlbums = chronologicalAlbums.filter { $0.songCount >= 7 }
        let singlesAndEPs = chronologicalAlbums.filter { $0.songCount < 7 }

        let essentialPool = fullAlbums.isEmpty ? chronologicalAlbums : fullAlbums
        let essentialAlbums = Array(essentialPool.sorted { a, b in
            let pA = playsByAlbum[a.id, default: 0]
            let pB = playsByAlbum[b.id, default: 0]
            if pA != pB { return pA > pB }
            if a.songCount != b.songCount { return a.songCount > b.songCount }
            return a.year > b.year
        }.prefix(3))

        return Sections(
            topSongs: topSongs,
            featuredAlbum: featuredAlbum,
            essentialAlbums: essentialAlbums,
            fullAlbums: fullAlbums,
            singlesAndEPs: singlesAndEPs
        )
    }
}

/// Editorial Apple Music–style artist page: full-bleed artist portrait dissolving into a rich
/// photo-tinted canvas, centered Info / Play / Favorite actions, Featured Release card,
/// Top Songs, Essential Albums, and Albums horizontal carousel.
struct ArtistDetailView: View {
    @Environment(\.radioAvailable) private var radioAvailable
    let artistId: Int64
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var themeScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var albums: [Album] = []
    @State private var primary: [Song] = []
    @State private var featured: [Song] = []
    @State private var unverified: [Song] = []
    @State private var artworkTarget: ArtworkTarget?
    @State private var showsInfoSheet = false
    @State private var showsAllSongsSheet = false
    @State private var artworkPalette = ArtworkPaletteState()
    @State private var artworkRevision = 0

    private var allArtistSongs: [Song] { primary.isEmpty ? featured : primary }

    private func paletteSource(for artist: Artist?) -> ArtworkPaletteSource {
        if let path = artist?.artworkPath {
            return .image(URL(fileURLWithPath: LibraryPaths.resolveImage(path)))
        }
        if let firstAlbum = albums.sorted(by: { $0.year > $1.year }).first,
           let coverURL = library.albumCoverSong[firstAlbum.id]?.url {
            return .track(coverURL)
        }
        return .track(allArtistSongs.first?.url)
    }

    var body: some View {
        let artist = library.artist(artistId)
        let source = paletteSource(for: artist)
        let sampled = artworkPalette.palette(for: source).forScheme(.dark)
        let colors = LyricsColors(sampled)
        let baseTone = colors.gradient.first ?? colors.surface
        let midTone = colors.surface
        let deepTone = colors.gradient.last ?? colors.surface
        let allSongs = allArtistSongs
        let sections = ArtistPageOrganizer.organize(albums: albums, songs: allSongs, facts: library.browseFacts)
        let songActions = router.songActions(actions, source: .artist(artistId))
        let isPlayingArtist = player.state.isPlaying && allSongs.contains(where: { $0.id == player.currentSongID })

        GeometryReader { geo in
            let width = geo.size.width
            // Tall seamless portrait backdrop that dissolves smoothly behind BOTH the artist name
            // and the i / Play / Star controls — zero hard horizontal cut line anywhere.
            let heroBackdropHeight = min(max(width * 1.28, 470), 545)
            let nameTopSpacer = min(max(width * 0.80, 305), 350)
            ScrollView {
                if let artist {
                    ZStack(alignment: .top) {
                        ArtistScrollPortrait(hasPhoto: artist.artworkPath != nil) {
                            ArtistArtworkView(artist: artist, fontSize: 112, maxPixels: 1200)
                        }
                        .frame(width: width, height: heroBackdropHeight)

                        // Layer 2: Foreground editorial content matching Apple Music (IMG_1683.PNG) vertical rhythm.
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear
                                .frame(height: nameTopSpacer)
                                .allowsHitTesting(false)

                            Text(artist.name)
                                .font(.system(size: 34, weight: .bold))
                                .tracking(-0.4)
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .shadow(color: .black.opacity(0.24), radius: 10, y: 2)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 16)
                                .accessibilityIdentifier("collectionHeroTitle")

                            // Centered 4-button Apple Music + amp action row: Info (i) · Play · Shuffle · Star (favorite).
                            let accent = colors.buttonAccent
                            let onAccent = colors.onButtonAccent
                            HStack(spacing: 18) {
                                Button { showsInfoSheet = true } label: {
                                    Image(systemName: "info")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .frame(width: 48, height: 48)
                                        .background(Circle().fill(Color.white.opacity(0.14)))
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
                                }
                                .buttonStyle(FloatingControlPressStyle())
                                .accessibilityLabel(L("Artist info"))
                                .accessibilityIdentifier("artistInfo")

                                Button {
                                    if isPlayingArtist {
                                        player.togglePlayPause()
                                    } else if !allSongs.isEmpty {
                                        actions.playInOrder(sections.topSongs + allSongs.filter { s in !sections.topSongs.contains(where: { $0.id == s.id }) }, source: .artist(artistId))
                                    }
                                } label: {
                                    Image(systemName: isPlayingArtist ? "pause.fill" : "play.fill")
                                        .font(.system(size: 25, weight: .bold))
                                        .foregroundStyle(onAccent)
                                        .offset(x: isPlayingArtist ? 0 : 2)
                                        .frame(width: 66, height: 66)
                                        .background(Circle().fill(accent))
                                        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
                                }
                                .buttonStyle(FloatingControlPressStyle())
                                .disabled(allSongs.isEmpty)
                                .opacity(allSongs.isEmpty ? 0.45 : 1)
                                .accessibilityLabel(isPlayingArtist ? L("Pause") : L("Play"))
                                .accessibilityIdentifier("artistPlayPause")

                                Button {
                                    actions.playShuffled(allSongs, source: .artist(artistId))
                                } label: {
                                    Image(systemName: "shuffle")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .frame(width: 48, height: 48)
                                        .background(Circle().fill(Color.white.opacity(0.14)))
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
                                }
                                .buttonStyle(FloatingControlPressStyle())
                                .disabled(allSongs.isEmpty)
                                .opacity(allSongs.isEmpty ? 0.45 : 1)
                                .accessibilityLabel(L("Shuffle"))
                                .accessibilityIdentifier("artistShuffle")

                                let isFav = settings.isArtistFavorite(artistId)
                                AppleMusicFavoriteButton(
                                    itemID: artistId,
                                    isFavorite: isFav,
                                    iconSize: 20,
                                    hitSize: 48,
                                    ink: accent,
                                    activeInk: accent,
                                    reduceMotion: reduceMotion,
                                    addLabel: L("Favorite artist"),
                                    removeLabel: L("Remove artist from favorites")
                                ) {
                                    settings.toggleFavoriteArtist(artistId)
                                }
                                .background(Circle().fill(isFav ? accent.opacity(0.22) : Color.white.opacity(0.14)))
                                .overlay(Circle().strokeBorder(isFav ? accent.opacity(0.42) : Color.white.opacity(0.16), lineWidth: 0.6))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 22)

                            // Featured / Latest Release frosted glass card (matching Apple Music IMG_1683.PNG).
                            if let featuredAlbum = sections.featuredAlbum {
                                Button { router.open(.album(featuredAlbum.id)) } label: {
                                    HStack(spacing: 14) {
                                        AlbumArtworkView(albumId: featuredAlbum.id, maxPixels: 320)
                                            .frame(width: 92, height: 92)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .shadow(color: .black.opacity(0.20), radius: 8, y: 3)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(featuredEyebrow(featuredAlbum))
                                                .font(.system(size: 13, weight: .regular))
                                                .foregroundStyle(Color.white.opacity(0.76))
                                                .lineLimit(1)
                                            Text(featuredAlbum.title)
                                                .font(.system(size: 16.5, weight: .bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Text(featuredSubtitle(featuredAlbum))
                                                .font(.system(size: 13.5, weight: .regular))
                                                .foregroundStyle(Color.white.opacity(0.76))
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(13)
                                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.11)))
                                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
                                }
                                .buttonStyle(PressScaleStyle())
                                .padding(.horizontal, 20)
                                .padding(.bottom, 22)
                            }

                        // Top Songs >
                        if !sections.topSongs.isEmpty {
                            Button { showsAllSongsSheet = true } label: {
                                HStack(spacing: 5) {
                                    Text(L("Top Songs"))
                                        .font(.system(size: 21, weight: .bold))
                                        .foregroundStyle(.white)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(Color.white.opacity(0.62))
                                    Spacer()
                                }
                                .padding(.horizontal, 20)
                                .padding(.bottom, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            ForEach(Array(sections.topSongs.enumerated()), id: \.element.id) { index, song in
                                artistSongRow(song: song, list: sections.topSongs, index: index, songActions: songActions,
                                              showsDivider: index < sections.topSongs.count - 1)
                            }
                        }

                        // Essential Albums (vertical 96×96 feature cards when the artist has full albums).
                        if !sections.fullAlbums.isEmpty && !sections.essentialAlbums.isEmpty {
                            Text(L("Essential Albums"))
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .padding(.top, 28)
                                .padding(.bottom, 14)

                            VStack(spacing: 16) {
                                ForEach(sections.essentialAlbums) { album in
                                    Button { router.open(.album(album.id)) } label: {
                                        HStack(spacing: 14) {
                                            AlbumArtworkView(albumId: album.id, maxPixels: 320)
                                                .frame(width: 96, height: 96)
                                                .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                                                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(album.title)
                                                    .font(.system(size: 16.5, weight: .semibold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                Text(albumDescription(album))
                                                    .font(.system(size: 13.5, weight: .regular))
                                                    .foregroundStyle(Color.white.opacity(0.72))
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                            Spacer(minLength: 4)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.48))
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PressScaleStyle())
                                    .padding(.horizontal, 20)
                                }
                            }
                        }

                        // Albums horizontal carousel (full albums, or all releases if none are >= 7 tracks).
                        let carouselAlbums = sections.fullAlbums.isEmpty ? albums.sorted(by: { $0.year > $1.year }) : sections.fullAlbums
                        if !carouselAlbums.isEmpty {
                            artistAlbumCarousel(title: sections.fullAlbums.isEmpty ? L("Singles & EPs") : L("Albums"), items: carouselAlbums)
                        }

                        // Singles & EPs horizontal carousel (shown separately when full albums also exist).
                        if !sections.fullAlbums.isEmpty && !sections.singlesAndEPs.isEmpty {
                            artistAlbumCarousel(title: L("Singles & EPs"), items: sections.singlesAndEPs)
                        }

                        // Features & Credited sections (if present).
                        if !featured.isEmpty {
                            Text(L("Features"))
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .padding(.top, 28)
                                .padding(.bottom, 10)
                            ForEach(Array(featured.prefix(10).enumerated()), id: \.element.id) { index, song in
                                artistSongRow(song: song, list: featured, index: index, songActions: songActions,
                                              showsDivider: index < min(featured.count, 10) - 1)
                            }
                        }

                        if !unverified.isEmpty {
                            Text(L("Credited"))
                                .font(.system(size: 21, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .padding(.top, 28)
                                .padding(.bottom, 10)
                            ForEach(Array(unverified.prefix(10).enumerated()), id: \.element.id) { index, song in
                                artistSongRow(song: song, list: unverified, index: index, songActions: songActions,
                                              showsDivider: index < min(unverified.count, 10) - 1)
                            }
                        }

                        if primary.isEmpty && featured.isEmpty {
                            EmptyState(message: "No tracks found for this artist.")
                                .padding(.top, 24)
                        }

                        Color.clear.frame(height: AppNavigationMetrics.reservedHeight + 28)
                        }
                        .frame(width: width)
                    }
                    .frame(width: width)
                } else {
                    EmptyState(message: "This artist is no longer in your library.", systemImage: "music.mic")
                        .padding(.top, 120)
                }
            }
            .coordinateSpace(name: ArtistScrollPortrait<EmptyView>.coordinateSpace)
            .accessibilityIdentifier("artistPage")
            .scrollIndicators(.hidden)
        }
        .tracksLibraryScrolling()
        .ignoresSafeArea(.container, edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .modifier(CollectionTopEdgeEffect())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { actions.playShuffled(allSongs, source: .artist(artistId)) } label: {
                        Label(L("Shuffle"), systemImage: "shuffle")
                    }
                    .disabled(allSongs.isEmpty)
                    Button { allSongs.reversed().forEach { actions.playNext($0) } } label: {
                        Label(L("Play next"), systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    .disabled(allSongs.isEmpty)
                    Button { allSongs.forEach { actions.addToQueue($0) } } label: {
                        Label(L("Add to queue"), systemImage: "text.badge.plus")
                    }
                    .disabled(allSongs.isEmpty)
                    if !allSongs.isEmpty {
                        Button { router.editTags(allSongs) } label: {
                            Label(L("Edit tags"), systemImage: "pencil")
                        }
                    }
                    if radioAvailable || library.artist(artistId) != nil {
                        Divider()
                    }
                    if radioAvailable {
                        Button { router.open(.radio(.artist(artistId))) } label: {
                            Label(L("Browse radio"), systemImage: "dot.radiowaves.left.and.right")
                        }
                    }
                    if let artist = library.artist(artistId) {
                        Button { settings.togglePin(PinnedLibraryItem(kind: .artist, id: artistId)) } label: {
                            Label(settings.isPinned(.artist, id: artistId) ? L("Unpin from Library") : L("Pin to Library"),
                                  systemImage: settings.isPinned(.artist, id: artistId) ? "pin.slash" : "pin")
                        }
                        Button { artworkTarget = .artist(artist) } label: {
                            Label(L("Find a photo"), systemImage: "person.crop.square")
                        }
                        if artist.artworkPath != nil {
                            Button(role: .destructive) { AppServices.shared.artwork.removePhoto(artist) } label: {
                                Label(L("Remove photo"), systemImage: "trash")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.white)
                }
                .buttonBorderShape(.circle)
                .tint(.white)
                .accessibilityLabel("Artist options")
            }
        }
        .tint(.white)
        .sheet(item: $artworkTarget) { ArtworkPickerSheet(target: $0).preferredColorScheme(themeScheme) }
        .sheet(isPresented: $showsInfoSheet) {
            if let artist = library.artist(artistId) {
                ArtistInfoSheet(
                    artist: artist,
                    songs: allSongs,
                    albums: albums,
                    facts: library.browseFacts,
                    radioAvailable: radioAvailable,
                    onFindPhoto: {
                        showsInfoSheet = false
                        artworkTarget = .artist(artist)
                    },
                    onBrowseRadio: {
                        showsInfoSheet = false
                        router.open(.radio(.artist(artistId)))
                    }
                )
                .environment(\.palette, palette.tinted(for: baseTone, scheme: themeScheme))
                .preferredColorScheme(themeScheme)
            }
        }
        .sheet(isPresented: $showsAllSongsSheet) {
            if let artist = library.artist(artistId) {
                ArtistAllSongsSheet(
                    artistName: artist.name,
                    songs: allSongs,
                    artistId: artistId,
                    songActions: songActions
                )
                .environment(\.palette, palette.tinted(for: baseTone, scheme: themeScheme))
                .preferredColorScheme(themeScheme)
            }
        }
        .task(id: "\(artistId)-\(library.contentRevision)") { load() }
        .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { _ in artworkRevision += 1 }
        .task(id: "\(source.isImage)|\(source.url?.path ?? "")|\(artworkRevision)") {
            guard let url = source.url else { return }
            let revision = ArtworkLoader.shared.revision(for: url.path)
            let next = await LyricsPaletteCache.shared.palette(for: source)
            guard !Task.isCancelled else { return }
            artworkPalette.set(next, for: source, revision: revision)
        }
        .background {
            ZStack {
                LinearGradient(
                    colors: [baseTone, midTone, deepTone],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Color.white.opacity(0.05)
            }
            .ignoresSafeArea()
        }
    }

    private func load() {
        let db = library.database
        albums = (try? db.albumsOfArtist(artistId)) ?? []
        primary = (try? db.songsOfArtist(artistId, role: .primary)) ?? []
        featured = (try? db.songsOfArtist(artistId, role: .featured)) ?? []
        if let key = library.artist(artistId)?.artistKey, !key.isEmpty {
            unverified = (try? db.unverifiedSongs(artistKey: key)) ?? []
        }
    }

    private func featuredEyebrow(_ album: Album) -> String {
        if (1900...2099).contains(album.year) {
            return String(album.year)
        }
        return L("Latest Release")
    }

    private func featuredSubtitle(_ album: Album) -> String {
        let albumSongs = (primary + featured).filter { $0.albumId == album.id }
        return countLabel(max(album.songCount, albumSongs.count), "song")
    }

    private func albumDescription(_ album: Album) -> String {
        let albumSongs = (primary + featured).filter { $0.albumId == album.id }
        let baseFacts = albumSongs.isEmpty
            ? [((1900...2099).contains(album.year) ? String(album.year) : nil), countLabel(album.songCount, "song")].compactMap { $0 }.joined(separator: " · ")
            : collectionFacts(year: album.year, songs: albumSongs)
        let genres = Array(Set(albumSongs.compactMap { $0.genre?.nonBlank })).sorted().prefix(2).joined(separator: ", ")
        return genres.isEmpty ? baseFacts : "\(baseFacts) · \(genres)"
    }

    private func artistSongRow(song: Song, list: [Song], index: Int, songActions: SongActions, showsDivider: Bool) -> some View {
        let isCurrent = player.currentSongID == song.id
        let subtitleParts: [String] = [
            song.album.nonBlank,
            (1900...2099).contains(song.year) ? String(song.year) : nil,
        ].compactMap { $0 }
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    actions.play(list, startIndex: index, origin: nil, source: .artist(artistId))
                    router.openPlayer()
                } label: {
                    HStack(spacing: 12) {
                        SongArtworkView(song: song, maxPixels: 160)
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(song.title)
                                    .font(.system(size: 16, weight: isCurrent ? .bold : .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if isCurrent {
                                    PlayingWaveformIndicator(
                                        color: Color.white.opacity(0.92),
                                        isPlaying: player.state.isPlaying,
                                        barWidth: 2.0,
                                        barSpacing: 1.6,
                                        maxHeight: 11
                                    )
                                }
                            }
                            if !subtitleParts.isEmpty {
                                Text(subtitleParts.joined(separator: " · "))
                                    .font(.system(size: 13.5, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.68))
                                    .lineLimit(1)
                            }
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
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel(L("Song options"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .contextMenu {
                SongActionItems(song: song, actions: songActions)
            }

            if showsDivider {
                Rectangle()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: 0.5)
                    .padding(.leading, 78)
                    .padding(.trailing, 20)
            }
        }
    }

    private func artistAlbumCarousel(title: String, items: [Album]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { album in
                        Button { router.open(.album(album.id)) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                AlbumArtworkView(albumId: album.id, maxPixels: 360)
                                    .frame(width: 168, height: 168)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                                    .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                                Text(album.title)
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if (1900...2099).contains(album.year) {
                                    Text(String(album.year))
                                        .font(.system(size: 13, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 168, alignment: .leading)
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.top, 28)
    }
}

private struct ArtistInfoSheet: View {
    let artist: Artist
    let songs: [Song]
    let albums: [Album]
    let facts: [Int64: LibraryBrowseFact]
    let radioAvailable: Bool
    let onFindPhoto: () -> Void
    let onBrowseRadio: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let totalPlays = songs.reduce(0) { $0 + (facts[$1.id]?.plays ?? 0) }
        let genres = Array(Set(songs.compactMap { $0.genre?.nonBlank })).sorted()
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtistArtworkView(artist: artist, fontSize: 28, maxPixels: 240)
                            .frame(width: 68, height: 68)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(artist.name).font(.title3.weight(.bold)).foregroundStyle(palette.onSurface)
                            Text(collectionFacts(songs: songs))
                                .font(.subheadline)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                    }
                    .padding(.vertical, 4)
                }.toolSectionAppearance()
                Section(L("Library summary")) {
                    LabeledContent(L("Songs"), value: "\(songs.count)")
                    LabeledContent(L("Albums"), value: "\(albums.count)")
                    LabeledContent(L("Total plays"), value: "\(totalPlays)")
                    if !genres.isEmpty {
                        LabeledContent(L("Genres"), value: genres.prefix(4).joined(separator: ", "))
                    }
                }.toolSectionAppearance()
                Section {
                    Button(action: onFindPhoto) { Label(L("Find a photo"), systemImage: "person.crop.square").foregroundStyle(palette.primary) }
                    if radioAvailable {
                        Button(action: onBrowseRadio) { Label(L("Browse radio"), systemImage: "dot.radiowaves.left.and.right").foregroundStyle(palette.primary) }
                    }
                }.toolSectionAppearance()
            }
            .modifier(ToolPageAppearance())
            .navigationTitle(L("Artist info"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Unified "Info & tags" sheet for an album: summary, cover size/weight, Change Album Art,
/// Edit Album Tags (batch write across all tracks), and Fix tags online — all pushed in one sheet.
private struct AlbumInfoSheet: View {
    let album: Album
    let songs: [Song]
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var coverSummary: String?
    @State private var editingAlbumTags = false
    @State private var pickingCover = false

    private var liveAlbum: Album {
        library.album(album.id) ?? album
    }

    var body: some View {
        let current = liveAlbum
        let totalBytes = songs.reduce(Int64(0)) { $0 + max($1.fileSize, 0) }
        let codecs = Array(Set(songs.compactMap { ($0.codec ?? $0.url.pathExtension).nonBlank?.uppercased() })).sorted()
        let genres = Array(Set(songs.compactMap { $0.genre?.nonBlank })).sorted()
        let resolvedYear = (1900...2099).contains(current.year)
            ? current.year
            : songs.map(\.year).first(where: { (1900...2099).contains($0) })

        NavigationStack {
            List {
                Section {
                    HStack(spacing: Spacing.md) {
                        AlbumArtworkView(albumId: current.id, maxPixels: 300)
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(CollectionDisplayTitle.normalized(current.title))
                                .font(.headline)
                                .foregroundStyle(palette.onSurface)
                            if !current.artist.isBlank {
                                Text(current.artist)
                                    .foregroundStyle(palette.onSurfaceVariant)
                            }
                            Text(collectionFacts(year: resolvedYear, songs: songs))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                    }
                    Button {
                        pickingCover = true
                    } label: {
                        Label(L("Album Art"), systemImage: "photo")
                            .foregroundStyle(palette.primary)
                    }
                    Button {
                        editingAlbumTags = true
                    } label: {
                        Label(L("Edit tags"), systemImage: "pencil")
                            .foregroundStyle(palette.primary)
                    }
                    if !songs.isEmpty {
                        Button {
                            dismiss()
                            actions.fixTags(songs)
                        } label: {
                            Label(L("Fix tags online"), systemImage: "wand.and.stars")
                                .foregroundStyle(palette.primary)
                        }
                    }
                }.toolSectionAppearance()

                Section(L("Tags")) {
                    row(L("Album"), CollectionDisplayTitle.normalized(current.title))
                    row(L("Artist"), current.artist)
                    row(L("Year"), resolvedYear.map(String.init))
                    row(L("Genre"), genres.joined(separator: ", "))
                    row(L("Current cover"), coverSummary)
                }.toolSectionAppearance()

                Section(L("Files")) {
                    row(L("Songs"), "\(songs.count)")
                    row(L("Format"), codecs.joined(separator: ", "))
                    if totalBytes > 0 {
                        row(L("Size"), ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                    }
                }.toolSectionAppearance()
            }
            .modifier(ToolPageAppearance())
            .navigationTitle(L("Info & tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .navigationDestination(isPresented: $pickingCover) {
                ArtworkPickerSheet(target: .album(current), embedded: true)
            }
            .navigationDestination(isPresented: $editingAlbumTags) {
                if songs.count == 1, let only = songs.first {
                    EditTagsSheet(song: only, embedded: true)
                } else {
                    MultiTagEditSheet(songs: songs, album: current, embedded: true)
                }
            }
        }
        .task(id: "\(current.id)-\(library.contentRevision)") {
            let coverURL = library.albumCoverSong[current.id]?.url ?? songs.first?.url
            guard let coverURL else { return }
            let info = await Task.detached(priority: .utility) { () -> String? in
                guard let data = TagReader.artwork(coverURL),
                      let facts = ArtworkImageFacts.inspect(data) else { return nil }
                let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                return "\(facts.resolution) · \(size)"
            }.value
            if !Task.isCancelled { coverSummary = info }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isBlank {
            LabeledContent(label) {
                Text(value)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
        }
    }
}

private struct ArtistAllSongsSheet: View {
    let artistName: String
    let songs: [Song]
    let artistId: Int64
    let songActions: SongActions
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    HStack(spacing: Spacing.md) {
                        Button {
                            actions.playInOrder(songs, source: .artist(artistId))
                            dismiss()
                            router.openPlayer()
                        } label: {
                            Label(L("Play"), systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Capsule().fill(palette.primary))
                        }
                        .buttonStyle(.plain)
                        Button {
                            actions.playShuffled(songs, source: .artist(artistId))
                            dismiss()
                            router.openPlayer()
                        } label: {
                            Label(L("Shuffle"), systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.onSurface)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Capsule().fill(palette.surfaceVariant))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.md)

                    SongList(songs: songs, source: .artist(artistId))
                }
            }
            .modifier(ToolPageAppearance())
            .navigationTitle(artistName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}

/// A playlist: cover, facts, Play / Shuffle, its songs; rename, delete, remove a song.
struct PlaylistDetailView: View {
    @Environment(\.radioAvailable) private var radioAvailable
    let playlistId: Int64
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [PlaylistEntry] = []
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false
    @State private var coverItem: PhotosPickerItem?
    @State private var choosingCover = false
    @State private var selecting = false
    @State private var selected: Set<Int64> = []

    var body: some View {
        let origin = CollectionRef.playlist(playlistId)
        let songs = entries.map(\.song)
        let slots = entries.map(\.position)
        let songActions = playlistSongActions()
        PlayerSongReveal(destination: .playlist(playlistId), songs: songs, alphabetEnabled: true) {
            ScrollView {
                if let playlist = library.playlist(playlistId) {
                    VStack(spacing: 0) {
                        CollectionHeader(title: playlist.name, subtitle: nil, facts: collectionFacts(songs: songs), canPlay: !songs.isEmpty,
                                         onPlay: { actions.playInOrder(songs, origin: origin, slots: slots) },
                                         onShuffle: { actions.playShuffled(songs, origin: origin, slots: slots) }) { PlaylistCoverView(playlist: playlist) }
                        if songs.count > 1 && !selecting { TransitionStudioRow(collection: origin).padding(.bottom, Spacing.sm) }
                        if songs.isEmpty {
                            EmptyState(message: "This playlist is empty. Add songs from any song's menu.", systemImage: "music.note.list")
                        }
                        ScopedTagRepairSummary(songs: songs)
                        CollectionTransitionTrackList(collection: origin,
                            tracks: entries.map { StudioTrack(song: $0.song, occurrence: TrackOccurrence($0.song.id, $0.position)) },
                            songActions: songActions,
                            selection: selecting ? $selected : nil)
                    }
                } else {
                    EmptyState(message: "This playlist no longer exists.", systemImage: "music.note.list")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if selecting {
                SongSelectionBar(songs: songs, selected: $selected) {
                    selecting = false
                    selected.removeAll()
                }
                .padding(.vertical, Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 0.5)
                }
            }
        }
        .tracksLibraryScrolling()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if selecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) {
                        selecting = false
                        selected.removeAll()
                    }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if radioAvailable {
                            Button { router.open(.radio(.song(songs.first?.id ?? 0))) } label: { Label("Browse radio", systemImage: "dot.radiowaves.left.and.right") }
                                .disabled(songs.isEmpty)
                        }
                        if !songs.isEmpty {
                            Button { selecting = true } label: { Label(L("Select"), systemImage: "checklist") }
                            Button { router.editTags(songs) } label: { Label(L("Edit tags"), systemImage: "pencil") }
                        }
                        Button {
                            newName = library.playlist(playlistId)?.name ?? ""
                            renaming = true
                        } label: { Label("Rename", systemImage: "pencil") }
                        if library.playlist(playlistId) != nil {
                            Button { settings.togglePin(PinnedLibraryItem(kind: .playlist, id: playlistId)) } label: {
                                Label(settings.isPinned(.playlist, id: playlistId) ? L("Unpin from Library") : L("Pin to Library"),
                                      systemImage: settings.isPinned(.playlist, id: playlistId) ? "pin.slash" : "pin")
                            }
                        }
                        Button { actions.fixTags(songs) } label: { Label("Fix tags online", systemImage: "wand.and.stars") }
                        Button { choosingCover = true } label: { Label("Choose cover", systemImage: "photo") }
                        if let playlist = library.playlist(playlistId), playlist.artworkPath != nil {
                            Button { AppServices.shared.artwork.removePlaylistCover(playlist) } label: { Label("Remove cover", systemImage: "photo.badge.minus") }
                        }
                        Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete playlist", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Playlist options")
                }
            }
        }
        .photosPicker(isPresented: $choosingCover, selection: $coverItem, matching: .images)
        .onChange(of: coverItem) { _, item in
            guard let item, let playlist = library.playlist(playlistId) else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    do {
                        try AppServices.shared.artwork.setPlaylistCover(data, playlist: playlist)
                    } catch {
                        actions.show("Couldn't save the cover: \(error.localizedDescription)")
                    }
                }
                coverItem = nil
            }
        }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let trimmed = newName.trimmed
                guard !trimmed.isEmpty else { return }
                try? library.database.renamePlaylist(playlistId, name: trimmed)
            }
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let oldCover = library.playlist(playlistId)?.artworkPath
                try? library.database.deletePlaylist(playlistId)
                if let old = oldCover, !old.hasPrefix("/") {
                    try? FileManager.default.removeItem(atPath: LibraryPaths.resolveImage(old))
                }
                dismiss()
            }
        } message: {
            Text("The songs stay in your library.")
        }
        .task(id: "\(playlistId)-\(library.contentRevision)") { entries = (try? library.database.playlistEntries(playlistId)) ?? [] }
    }

    private func playlistSongActions() -> SongActions {
        var songActions = router.songActions(actions, source: .playlist(playlistId))
        songActions.removeFromPlaylist = { remove($0) }
        return songActions
    }

    private func remove(_ song: Song) {
        try? library.database.removeSong(song.id, fromPlaylist: playlistId)
    }
}
