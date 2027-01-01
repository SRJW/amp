import SwiftUI
import UIKit

private enum HomeZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var homeZoomNamespace: Namespace.ID? {
        get { self[HomeZoomNamespaceKey.self] }
        set { self[HomeZoomNamespaceKey.self] = newValue }
    }
}

private enum HomeRecentlyPlayedItem: Identifiable, Equatable {
    case artist(Artist, Int64)
    case album(Album, Int64)
    case playlist(Playlist, Int64)

    var id: String {
        switch self {
        case .artist(let a, _): "artist.\(a.id)"
        case .album(let a, _): "album.\(a.id)"
        case .playlist(let p, _): "playlist.\(p.id)"
        }
    }

    var playedAt: Int64 {
        switch self {
        case .artist(_, let ts), .album(_, let ts), .playlist(_, let ts): ts
        }
    }
}

private struct HomeSnapshot {
    var recentlyPlayed: [HomeRecentlyPlayedItem] = []
    var genreMixes: [HomeGenreMix] = []
    var moodMixes: [HomeMoodMix] = []
    var mostPlayedSongs: [Song] = []
    var favoriteAlbums: [Album] = []
    var artists: [Artist] = []
}

/// Home tab matching Apple Music iOS 26/27: Top Picks for You, Recently Played,
/// Recently Added, New by Genre, Find Your Mood, Most Played, Favorite Albums & Artists.
struct HomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @Environment(\.palette) private var palette
    @Environment(\.homeZoomNamespace) private var zoomNamespace
    @State private var snapshot = HomeSnapshot()

    private var computeToken: String {
        let favIds = settings.stored.favoriteAlbumIds.map(String.init).joined(separator: ",")
        return "\(library.contentRevision)|\(library.statsRevision)|\(favIds)"
    }

    var body: some View {
        LibraryRootScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if library.songs.isEmpty {
                    emptyHomePrompt
                        .padding(.horizontal, Spacing.gutter)
                        .padding(.top, 12)
                } else {
                    topPicksSection

                    if !snapshot.recentlyPlayed.isEmpty {
                        recentlyPlayedSection
                    }

                    if !library.recentlyAddedAlbums.isEmpty {
                        recentlyAddedSection
                    }

                    if !snapshot.genreMixes.isEmpty {
                        newByGenreSection
                    }

                    if !snapshot.moodMixes.isEmpty {
                        findYourMoodSection
                    }

                    if !snapshot.mostPlayedSongs.isEmpty {
                        mostPlayedSection
                    }

                    if !snapshot.favoriteAlbums.isEmpty {
                        favoriteAlbumsSection
                    }

                    if !snapshot.artists.isEmpty {
                        artistsSection
                    }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
        .tracksLibraryScrolling()
        .refreshable { library.scan(force: true) }
        .navigationTitle(L("Home"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.showsAddMusic = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                }
                .buttonBorderShape(.circle)
                .accessibilityLabel(L("Import music"))
                .accessibilityIdentifier("homeImportButton")
            }
        }
        .task(id: computeToken) {
            await rebuildSnapshot()
        }
    }

    // MARK: - Sections

    private var topPicksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Top Picks for You"))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.onSurface)
                .padding(.horizontal, Spacing.gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    shuffleAllCard
                    favoriteSongsHeroCard
                    heavyRotationHeroCard
                    recentlyAddedHeroCard
                    if let featured = library.featuredAlbums.first {
                        featuredAlbumHeroCard(featured)
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private var shuffleAllCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
            actions.playShuffled(library.songs, source: .library)
        } label: {
            ZStack(alignment: .bottomLeading) {
                HomeShuffleArtwork()

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Your Library"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                    Text(L("Shuffle All"))
                        .font(.system(size: 18.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(16)
            }
            .frame(width: 240, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.outline.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(L("Shuffle All"))
    }

    private var favoriteSongsHeroCard: some View {
        Button {
            router.open(.homeCollection(.favoriteSongs))
        } label: {
            ZStack(alignment: .bottomLeading) {
                HomeFavoriteSongsArtwork(starSize: 114, starOffsetY: -26)

                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.16), Color.black.opacity(0.38)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)
                .frame(maxHeight: .infinity, alignment: .bottom)

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Playlist"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                    Text(L("Favorite Songs"))
                        .font(.system(size: 18.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(16)
            }
            .frame(width: 240, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.outline.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
        }
        .buttonStyle(PressScaleStyle())
        .modifier(ZoomTransitionSourceModifier(id: HomeCollectionDestination.favoriteSongs.zoomSourceID, namespace: zoomNamespace))
        .accessibilityLabel(L("Favorite Songs"))
    }

    private var heavyRotationAlbumIds: [Int64] {
        var ids: [Int64] = []
        var seen: Set<Int64> = []
        func append(_ id: Int64) {
            guard id != 0, seen.insert(id).inserted else { return }
            ids.append(id)
        }
        for song in snapshot.mostPlayedSongs {
            append(song.albumId)
            if ids.count >= 4 { return ids }
        }
        for item in snapshot.recentlyPlayed {
            if case .album(let album, _) = item {
                append(album.id)
                if ids.count >= 4 { return ids }
            }
        }
        for album in library.albums {
            append(album.id)
            if ids.count >= 4 { return ids }
        }
        return ids
    }

    private var heavyRotationHeroCard: some View {
        let albumIds = heavyRotationAlbumIds
        return Button {
            router.open(.homeCollection(.heavyRotation))
        } label: {
            HomeAdaptiveHeroFooterCard(
                subtitle: L("Your Most Played"),
                title: L("Heavy Rotation"),
                sampleAlbumIds: albumIds
            ) {
                HomeRecentlyAddedCollage(albumIds: albumIds, fallbackIcon: "chart.bar.fill")
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.outline.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
        }
        .buttonStyle(PressScaleStyle())
        .modifier(ZoomTransitionSourceModifier(id: HomeCollectionDestination.heavyRotation.zoomSourceID, namespace: zoomNamespace))
        .accessibilityLabel(L("Heavy Rotation"))
    }

    private var recentlyAddedHeroCard: some View {
        let recentAlbumIds = Array(library.recentlyAddedAlbums.prefix(4).map(\.id))
        return Button {
            router.open(.homeCollection(.recentlyAdded))
        } label: {
            HomeAdaptiveHeroFooterCard(
                subtitle: L("New in Your Library"),
                title: L("Recently Added"),
                sampleAlbumIds: recentAlbumIds
            ) {
                HomeRecentlyAddedCollage(albumIds: recentAlbumIds)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.outline.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
        }
        .buttonStyle(PressScaleStyle())
        .modifier(ZoomTransitionSourceModifier(id: HomeCollectionDestination.recentlyAdded.zoomSourceID, namespace: zoomNamespace))
        .accessibilityLabel(L("Recently Added"))
    }

    private func featuredAlbumHeroCard(_ album: Album) -> some View {
        Button {
            router.open(.album(album.id))
        } label: {
            ZStack(alignment: .bottomLeading) {
                AlbumArtworkView(albumId: album.id, maxPixels: 640)

                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.25), Color.black.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 118)
                .frame(maxHeight: .infinity, alignment: .bottom)

                VStack(alignment: .leading, spacing: 2) {
                    Text(album.artist)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                    Text(CollectionDisplayTitle.normalized(album.title))
                        .font(.system(size: 18.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(16)
            }
            .frame(width: 240, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.outline.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
        }
        .buttonStyle(PressScaleStyle())
    }

    private var recentlyPlayedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(L("Recently Played")) {
                router.open(.category(.recentlyPlayed))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(snapshot.recentlyPlayed) { item in
                        recentlyPlayedCard(item)
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    @ViewBuilder
    private func recentlyPlayedCard(_ item: HomeRecentlyPlayedItem) -> some View {
        switch item {
        case .artist(let artist, _):
            Button {
                router.open(.artist(artist.id))
            } label: {
                VStack(spacing: 8) {
                    ArtistArtworkView(artist: artist, fontSize: 48, maxPixels: 340)
                        .frame(width: 154, height: 154)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 3)
                    Text(artist.name)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)
                }
                .frame(width: 154)
            }
            .buttonStyle(PressScaleStyle())
        case .album(let album, _):
            Button {
                router.open(.album(album.id))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    AlbumArtworkView(albumId: album.id, maxPixels: 340)
                        .frame(width: 154, height: 154)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CollectionDisplayTitle.normalized(album.title))
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(1)
                        Text(album.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                .frame(width: 154)
            }
            .buttonStyle(PressScaleStyle())
        case .playlist(let playlist, _):
            Button {
                router.open(.playlist(playlist.id))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    PlaylistCoverView(playlist: playlist)
                        .frame(width: 154, height: 154)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 3)
                    Text(playlist.name)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)
                }
                .frame(width: 154)
            }
            .buttonStyle(PressScaleStyle())
        }
    }

    private var recentlyAddedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(L("Recently Added")) {
                router.open(.category(.recentlyAdded))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(library.recentlyAddedAlbums.prefix(12)) { album in
                        albumShelfCard(album, side: 154, cornerRadius: 14)
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private var newByGenreSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("New by Genre"))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.onSurface)
                .padding(.horizontal, Spacing.gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(snapshot.genreMixes) { mix in
                        let dest = HomeCollectionDestination.genreMix(mix.key)
                        Button {
                            router.open(.homeCollection(dest))
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                HomeGenreArtwork(genre: mix.title)

                                LinearGradient(
                                    colors: [.clear, Color.black.opacity(0.32), Color.black.opacity(0.68)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("Recently Added"))
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.84))
                                    Text(L("New in %@", mix.title))
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                }
                                .padding(16)
                            }
                            .frame(width: 240, height: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(palette.outline.opacity(0.35), lineWidth: 0.5)
                            )
                            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
                        }
                        .buttonStyle(PressScaleStyle())
                        .modifier(ZoomTransitionSourceModifier(id: dest.zoomSourceID, namespace: zoomNamespace))
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private var findYourMoodSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Find Your Mood"))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.onSurface)
                .padding(.horizontal, Spacing.gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(snapshot.moodMixes) { mix in
                        let dest = HomeCollectionDestination.moodMix(mix.mood)
                        Button {
                            router.open(.homeCollection(dest))
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HomeMoodArtwork(mood: mix.mood)
                                    .frame(width: 154, height: 154)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(HomeMoodTheme.displayTitle(for: mix.mood))
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(palette.onSurface)
                                        .lineLimit(1)
                                    Text(countLabel(mix.songs.count, "song"))
                                        .font(.system(size: 13))
                                        .foregroundStyle(palette.onSurfaceVariant)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 154)
                        }
                        .buttonStyle(PressScaleStyle())
                        .modifier(ZoomTransitionSourceModifier(id: dest.zoomSourceID, namespace: zoomNamespace))
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private var mostPlayedSection: some View {
        let rows = Array(snapshot.mostPlayedSongs.prefix(4))
        let songActions = router.songActions(actions, source: .smartPlaylist(SmartPlaylist.mostPlayed.rawValue))

        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader(L("Most Played")) {
                router.open(.category(.mostPlayed))
            }

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, song in
                    let isPlaying = player.currentSongID == song.id
                    HStack(spacing: 12) {
                        Button {
                            actions.play(snapshot.mostPlayedSongs, startIndex: index, origin: nil, source: .smartPlaylist(SmartPlaylist.mostPlayed.rawValue))
                            router.openPlayer()
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    SongArtworkView(song: song, maxPixels: 180)
                                    if isPlaying {
                                        Color.black.opacity(0.45)
                                        PlayingWaveformIndicator(
                                            color: .white,
                                            isPlaying: player.state.isPlaying
                                        )
                                    }
                                }
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(isPlaying ? palette.primary : palette.onSurface)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(palette.onSurfaceVariant)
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
                                .foregroundStyle(palette.onSurfaceVariant)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(L("More"))
                    }
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.vertical, 7)

                    if index < rows.count - 1 {
                        Divider()
                            .padding(.leading, Spacing.gutter + 62)
                    }
                }
            }
        }
    }

    private var favoriteAlbumsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(L("Favorite Albums")) {
                router.open(.homeCollection(.favoriteAlbums))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(snapshot.favoriteAlbums.prefix(12)) { album in
                        albumShelfCard(album, side: 154, cornerRadius: 14)
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private var artistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(L("Artists")) {
                router.open(.category(.artists))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(snapshot.artists.prefix(12)) { artist in
                        Button {
                            router.open(.artist(artist.id))
                        } label: {
                            VStack(spacing: 8) {
                                ArtistArtworkView(artist: artist, fontSize: 48, maxPixels: 340)
                                    .frame(width: 154, height: 154)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle()
                                            .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(0.08), radius: 6, y: 3)
                                Text(artist.name)
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(palette.onSurface)
                                    .lineLimit(1)
                            }
                            .frame(width: 154)
                        }
                        .buttonStyle(PressScaleStyle())
                        .contextMenu {
                            Button { settings.togglePin(PinnedLibraryItem(kind: .artist, id: artist.id)) } label: {
                                Label(settings.isPinned(.artist, id: artist.id) ? L("Unpin from Library") : L("Pin to Library"),
                                      systemImage: settings.isPinned(.artist, id: artist.id) ? "pin.slash" : "pin")
                            }
                            Button { settings.toggleFavoriteArtist(artist.id) } label: {
                                Label(settings.isArtistFavorite(artist.id) ? L("Remove from Favorites") : L("Add to Favorites"),
                                      systemImage: settings.isArtistFavorite(artist.id) ? "star.slash" : "star")
                            }
                        }
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private func albumShelfCard(_ album: Album, side: CGFloat, cornerRadius: CGFloat) -> some View {
        Button {
            router.open(.album(album.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AlbumArtworkView(albumId: album.id, maxPixels: 340)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(palette.outline.opacity(0.45), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CollectionDisplayTitle.normalized(album.title))
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)
                    Text(album.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .frame(width: side)
        }
        .buttonStyle(PressScaleStyle())
        .contextMenu {
            Button { settings.togglePin(PinnedLibraryItem(kind: .album, id: album.id)) } label: {
                Label(settings.isPinned(.album, id: album.id) ? L("Unpin from Library") : L("Pin to Library"),
                      systemImage: settings.isPinned(.album, id: album.id) ? "pin.slash" : "pin")
            }
            Button { settings.toggleFavoriteAlbum(album.id) } label: {
                Label(settings.isAlbumFavorite(album.id) ? L("Remove from Favorites") : L("Add to Favorites"),
                      systemImage: settings.isAlbumFavorite(album.id) ? "star.slash" : "star")
            }
        }
    }

    private func sectionHeader(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(palette.onSurface)
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(palette.onSurfaceVariant)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.gutter)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyHomePrompt: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "music.note.house.fill")
                .font(.system(size: 46))
                .foregroundStyle(palette.primary)
            Text(L("Welcome to amp"))
                .font(.title2.weight(.bold))
            Text(L("Add music with Files, the + button, or Wi-Fi Transfer."))
                .font(.subheadline)
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button {
                    router.showsImporter = true
                } label: {
                    Label(L("Import music"), systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(Capsule().fill(palette.primary))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    router.open(.wifiTransfer)
                } label: {
                    Label(L("Wi-Fi Transfer"), systemImage: "wifi")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(palette.surface))
    }

    // MARK: - Snapshot Builder

    private func rebuildSnapshot() async {
        let songs = library.songs
        let albums = library.albums
        let artists = library.artists
        let playlists = library.playlists
        let facts = library.browseFacts
        let albumLastPlayed = library.albumLastPlayed
        let recentAlbums = library.recentAlbums
        let recentPlaylists = library.recentPlaylists
        let favIds = settings.stored.favoriteAlbumIds
        let favArtistIds = Set(settings.stored.favoriteArtistIds)

        let built = await Task.detached(priority: .userInitiated) {
            Self.buildSnapshot(
                songs: songs,
                albums: albums,
                artists: artists,
                playlists: playlists,
                facts: facts,
                albumLastPlayed: albumLastPlayed,
                recentAlbums: recentAlbums,
                recentPlaylists: recentPlaylists,
                favoriteAlbumIds: favIds,
                favoriteArtistIds: favArtistIds
            )
        }.value
        guard !Task.isCancelled else { return }
        snapshot = built
    }

    private nonisolated static func buildSnapshot(
        songs: [Song],
        albums: [Album],
        artists: [Artist],
        playlists: [Playlist],
        facts: [Int64: LibraryBrowseFact],
        albumLastPlayed: [Int64: Int64],
        recentAlbums: [Album],
        recentPlaylists: [Playlist],
        favoriteAlbumIds: [Int64],
        favoriteArtistIds: Set<Int64>
    ) -> HomeSnapshot {
        let artistsById = Dictionary(artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let albumsById = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 1. Recently Played shelf mixing artists + albums + playlists
        var artistLastPlayed: [Int64: Int64] = [:]
        var artistPlays: [Int64: Int] = [:]
        for song in songs {
            let f = facts[song.id]
            let lp = f?.lastPlayedAt ?? 0
            if lp > 0, song.artistId != 0 {
                artistLastPlayed[song.artistId] = max(artistLastPlayed[song.artistId, default: 0], lp)
            }
            if (f?.plays ?? 0) > 0, song.artistId != 0 {
                artistPlays[song.artistId, default: 0] += f?.plays ?? 0
            }
        }

        var playedItems: [HomeRecentlyPlayedItem] = []
        for album in recentAlbums {
            let ts = albumLastPlayed[album.id] ?? 0
            if ts > 0 {
                playedItems.append(.album(album, ts))
            }
        }
        for (artistId, ts) in artistLastPlayed {
            if let artist = artistsById[artistId] {
                playedItems.append(.artist(artist, ts))
            }
        }
        let fallbackRecentTs = max(albumLastPlayed.values.max() ?? 0, artistLastPlayed.values.max() ?? 0)
        for (idx, playlist) in recentPlaylists.enumerated() {
            playedItems.append(.playlist(playlist, max(fallbackRecentTs - Int64(idx + 1), Int64(recentPlaylists.count - idx))))
        }
        playedItems.sort { a, b in
            if a.playedAt != b.playedAt { return a.playedAt > b.playedAt }
            return a.id < b.id
        }

        // 2. Genre mixes ordered by newest addition
        struct GenreAccum {
            var title: String
            var songs: [Song]
            var albumIds: [Int64]
            var albumSet: Set<Int64>
            var latestAdded: Int64
        }
        var genreBuckets: [String: GenreAccum] = [:]
        for song in songs {
            let addedAt = facts[song.id]?.addedAt ?? song.dateModified
            for genre in Genres.parse(song.genre) {
                let key = SectionSearch.key(genre)
                var bucket = genreBuckets[key] ?? GenreAccum(title: genre, songs: [], albumIds: [], albumSet: [], latestAdded: 0)
                bucket.songs.append(song)
                bucket.latestAdded = max(bucket.latestAdded, addedAt)
                if song.albumId != 0 && bucket.albumSet.insert(song.albumId).inserted {
                    bucket.albumIds.append(song.albumId)
                }
                genreBuckets[key] = bucket
            }
        }
        let genreMixes = genreBuckets.map { key, bucket in
            HomeGenreMix(
                key: key,
                title: bucket.title,
                songs: bucket.songs,
                sampleAlbumIds: Array(bucket.albumIds.prefix(4)),
                latestAddedAt: bucket.latestAdded
            )
        }
        .sorted { a, b in
            if a.latestAddedAt != b.latestAddedAt { return a.latestAddedAt > b.latestAddedAt }
            if a.songs.count != b.songs.count { return a.songs.count > b.songs.count }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }

        // 3. Mood mixes from LibraryMood (single pass over songs to avoid 10x per-song allocations)
        let year = Calendar.current.component(.year, from: Date())
        let activeMoods = LibraryMood.allCases.filter { $0 != .all }
        var moodSongs: [LibraryMood: [Song]] = [:]
        for song in songs {
            let track = TrackFacts(
                songId: song.id, title: song.title, artistId: song.artistId, artist: song.artist,
                albumId: song.albumId, album: song.album, genre: song.genre, bpm: song.bpm,
                durationMs: song.durationMs, isFavorite: song.isFavorite, addedAt: song.dateModified,
                year: song.year
            )
            for mood in activeMoods {
                let matched: Bool = switch mood {
                case .all: false
                case .chill: Moods.isChill(track)
                case .highEnergy: Moods.isHighEnergy(track)
                case .lateNight: Moods.isLateNight(track)
                case .feelGood: Moods.isFeelGood(track)
                case .party: Moods.isParty(track)
                case .romantic: Moods.isRomantic(track)
                case .sad: Moods.isSad(track)
                case .dark: Moods.isDark(track)
                case .focus: Moods.isFocus(track)
                case .throwback: Moods.isThrowback(track, currentYear: year)
                }
                if matched {
                    moodSongs[mood, default: []].append(song)
                }
            }
        }
        let moodMixes = activeMoods.compactMap { mood -> HomeMoodMix? in
            guard let matching = moodSongs[mood], !matching.isEmpty else { return nil }
            return HomeMoodMix(mood: mood, songs: matching)
        }
        .sorted { a, b in
            if a.mood == .chill { return true }
            if b.mood == .chill { return false }
            return a.songs.count > b.songs.count
        }

        // 4. Most played songs
        let mostPlayed = songs
            .filter { (facts[$0.id]?.plays ?? 0) > 0 }
            .sorted { a, b in
                let pa = facts[a.id]?.plays ?? 0
                let pb = facts[b.id]?.plays ?? 0
                if pa != pb { return pa > pb }
                let la = facts[a.id]?.lastPlayedAt ?? 0
                let lb = facts[b.id]?.lastPlayedAt ?? 0
                if la != lb { return la > lb }
                return a.id < b.id
            }

        // 5. Favorite albums
        var favAlbums: [Album] = []
        for id in favoriteAlbumIds.reversed() {
            if let album = albumsById[id] {
                favAlbums.append(album)
            }
        }

        // 6. Featured artists (favorited / played / highest catalog first)
        let sortedArtists = artists.sorted { a, b in
            let fa = favoriteArtistIds.contains(a.id)
            let fb = favoriteArtistIds.contains(b.id)
            if fa != fb { return fa }
            let pa = artistPlays[a.id, default: 0]
            let pb = artistPlays[b.id, default: 0]
            if pa != pb { return pa > pb }
            if a.songCount != b.songCount { return a.songCount > b.songCount }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        return HomeSnapshot(
            recentlyPlayed: Array(playedItems.prefix(12)),
            genreMixes: Array(genreMixes.prefix(10)),
            moodMixes: Array(moodMixes.prefix(10)),
            mostPlayedSongs: Array(mostPlayed.prefix(30)),
            favoriteAlbums: favAlbums,
            artists: Array(sortedArtists.prefix(12))
        )
    }
}

private struct ZoomTransitionSourceModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}
