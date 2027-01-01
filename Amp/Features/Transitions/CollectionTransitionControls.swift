import SwiftUI

/// The ordinary collection song list, with direct access to each adjacent pair's editor.
struct CollectionTransitionTrackList: View {
    let collection: CollectionRef
    let tracks: [StudioTrack]
    var showTrackNumbers = false
    var albumStyle = false
    var albumArtist: String? = nil
    var showConnectors: Bool? = nil
    var songActions: SongActions? = nil
    var selection: Binding<Set<Int64>>? = nil
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(TransitionSettingsStore.self) private var transitions
    @Environment(\.palette) private var palette
    @State private var draft: EditorDraft?

    var body: some View {
        let songs = tracks.map(\.song)
        let slots = collection.kind == .playlist ? tracks.compactMap(\.occurrence.slot) : nil
        let pairs = collectionTransitionPairs(collection, tracks: tracks, config: transitions.config)
        let rowActions = songActions ?? router.songActions(actions, source: PlaybackSource(collection))
        let isSelecting = selection != nil
        let displaysConnectors = !isSelecting && (showConnectors ?? !albumStyle)
        let rows = ForEach(Array(tracks.enumerated()), id: \.element.occurrence) { index, track in
            let isCurrent = track.song.id == player.state.currentSong?.id
            let isSelected = selection?.wrappedValue.contains(track.song.id) ?? false
            let anchorID = tracks.firstIndex(where: { $0.song.id == track.song.id }) == index
                ? "amp-song-\(track.song.id)" : "amp-occurrence-\(index)"
            let toggleSelection = {
                guard let selection else { return }
                if selection.wrappedValue.contains(track.song.id) {
                    selection.wrappedValue.remove(track.song.id)
                } else {
                    selection.wrappedValue.insert(track.song.id)
                }
            }
            let playSong = {
                actions.play(songs, startIndex: index, origin: collection, slots: slots)
            }
            TransitionTrackEntryView(
                song: track.song,
                index: index,
                isLast: index == tracks.count - 1,
                isCurrent: isCurrent,
                albumStyle: albumStyle,
                albumArtist: albumArtist,
                showTrackNumbers: showTrackNumbers,
                isSelecting: isSelecting,
                isSelected: isSelected,
                actions: rowActions,
                onToggleSelect: toggleSelection,
                onTap: isSelecting ? toggleSelection : playSong
            )
            .id(anchorID)

            if displaysConnectors && pairs.indices.contains(index) {
                CollectionTransitionConnector(pair: pairs[index]) {
                    draft = EditorDraft.open(.pair(pairs[index]), config: transitions.config)
                }
            }
        }

        Group {
            if tracks.count <= 100 {
                VStack(spacing: 0) {
                    topRule
                    rows
                }
            } else {
                LazyVStack(spacing: 0) {
                    topRule
                    rows
                }
            }
        }
        .sheet(item: $draft) { _ in
            TransitionEditorView(draft: $draft, noun: collection.kind == .album ? "album" : "playlist")
        }
    }

    @ViewBuilder
    private var topRule: some View {
        if albumStyle && !tracks.isEmpty {
            Rectangle()
                .fill(palette.onSurface.opacity(0.22))
                .frame(height: 0.5)
                .padding(.horizontal, Spacing.lg)
        }
    }
}

private struct TransitionTrackEntryView: View {
    let song: Song
    let index: Int
    let isLast: Bool
    let isCurrent: Bool
    let albumStyle: Bool
    let albumArtist: String?
    let showTrackNumbers: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let actions: SongActions
    let onToggleSelect: () -> Void
    let onTap: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if isSelecting {
                    Button(action: onToggleSelect) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? palette.primary : palette.onSurfaceVariant)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, Spacing.xs)
                    .accessibilityLabel(SongRowText.accessibilityLabel(song, includingFileDetails: !albumStyle))
                    .accessibilityValue(isSelected ? L("Selected") : L("Not selected"))
                }

                if albumStyle {
                    let displayNumber = song.trackNumber > 0 ? song.trackNumber : index + 1
                    AlbumTrackRow(
                        song: song,
                        albumArtist: albumArtist,
                        isCurrent: isCurrent,
                        trackNumber: displayNumber,
                        showsActions: !isSelecting,
                        actions: actions,
                        onTap: onTap
                    )
                } else {
                    TrackRow(
                        song: song,
                        isCurrent: isCurrent,
                        showTrackNumber: showTrackNumbers,
                        displayTrackNumber: showTrackNumbers ? index + 1 : nil,
                        showsActions: !isSelecting,
                        showsDivider: false,
                        actions: actions,
                        onTap: onTap
                    )
                }
            }

            if albumStyle || isSelecting {
                Rectangle()
                    .fill(palette.onSurface.opacity(albumStyle ? 0.22 : 0.24))
                    .frame(height: 0.5)
                    .padding(.leading, albumStyle ? (isLast ? Spacing.lg : (isSelecting ? 104 : 58)) : (isSelecting ? 60 : Spacing.lg))
                    .padding(.trailing, Spacing.lg)
            } else {
                Rectangle()
                    .fill(palette.outline)
                    .frame(height: 0.5)
                    .padding(.leading, Spacing.md + 52 + Spacing.md)
                    .padding(.trailing, Spacing.md)
            }
        }
    }
}

/// Clean numbered track row for album detail pages: aligned playing dot + track number,
/// title + optional featured artist subtitle, trailing duration, golden favorite star,
/// swipe-to-queue/favorite, and horizontal options menu.
private struct AlbumTrackRow: View {
    let song: Song
    let albumArtist: String?
    let isCurrent: Bool
    let trackNumber: Int
    var showsActions = true
    let actions: SongActions
    let onTap: () -> Void
    @Environment(PlayerController.self) private var player
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swipe: CGFloat = 0

    private var featuredArtistLine: String? {
        let trimmedAlbumArtist = albumArtist?.trimmed ?? ""
        let trimmedSongArtist = song.artist.trimmed
        guard !trimmedSongArtist.isEmpty,
              trimmedAlbumArtist.isEmpty || trimmedSongArtist.caseInsensitiveCompare(trimmedAlbumArtist) != .orderedSame
        else { return nil }
        return trimmedSongArtist
    }

    var body: some View {
        let activeColor = isCurrent ? palette.primary : palette.onSurface
        HStack(spacing: 6) {
            HStack(spacing: 10) {
                Group {
                    if isCurrent {
                        PlayingWaveformIndicator(color: palette.primary, isPlaying: player.state.isPlaying)
                            .frame(width: 24, alignment: .leading)
                    } else {
                        Text(trackNumber < 100 ? String(format: "%02d", trackNumber) : "\(trackNumber)")
                            .font(.system(size: 15, weight: .regular).monospacedDigit())
                            .foregroundStyle(palette.onSurfaceVariant)
                            .frame(minWidth: 24, alignment: .leading)
                    }
                }
                .frame(width: 32, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 16, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(activeColor)
                        .lineLimit(1)
                    if let featuredArtistLine {
                        Text(featuredArtistLine)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)

                if song.durationMs > 0 {
                    Text(formatDuration(song.durationMs))
                        .font(.system(size: 14, weight: isCurrent ? .medium : .regular).monospacedDigit())
                        .foregroundStyle(isCurrent ? palette.primary : palette.onSurfaceVariant)
                }
            }
            .contentShape(Rectangle())
            .overlay {
                PanInteraction(canBegin: { _, delta in showsActions && HorizontalGestureIntent.accepts(delta) },
                               change: { sample in
                                   var transaction = Transaction()
                                   transaction.disablesAnimations = true
                                   withTransaction(transaction) { swipe = sample.translation.width.clamped(-112, 112) }
                               },
                               end: { sample in
                                   resetSwipe()
                                   switch SongSwipeAction.committed(translation: sample.translation, startedHorizontally: true) {
                                   case .queue: actions.addToQueue(song)
                                   case .like: actions.toggleFavorite(song)
                                   case nil: break
                                   }
                               },
                               cancel: resetSwipe,
                               tap: { _ in onTap() })
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SongRowText.accessibilityLabel(song, includingFileDetails: false))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap() }

            if song.isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FavoriteStarColor.gold)
                    .padding(.leading, 2)
                    .accessibilityHidden(true)
            }

            if showsActions {
                Menu {
                    SongActionItems(song: song, actions: actions)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.onSurfaceVariant)
                        .frame(width: 32, height: 42)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel(L("More options"))
            }
        }
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.sm)
        .padding(.vertical, 10)
        .offset(x: swipe)
        .background(alignment: swipe >= 0 ? .leading : .trailing) {
            if swipe != 0 {
                let swipeColor: Color = swipe > 0 ? palette.primary : FavoriteStarColor.gold
                Image(systemName: swipe > 0 ? "text.badge.plus" : (song.isFavorite ? "star.slash" : "star.fill"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(swipeColor)
                    .frame(width: 64)
                    .frame(maxHeight: .infinity)
                    .background(swipeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                    .opacity(min(Double(abs(swipe) / 60), 1))
                    .frame(width: abs(swipe), alignment: swipe > 0 ? .leading : .trailing)
                    .clipped()
            }
        }
        .modifier(PlayerRevealedSong(songID: song.id))
        .onDisappear { swipe = 0 }
        .accessibilityAction(named: "Add to queue") { actions.addToQueue(song) }
        .accessibilityAction(named: song.isFavorite ? "Remove from favorites" : "Add to favorites") { actions.toggleFavorite(song) }
        .contextMenu {
            SongActionItems(song: song, actions: actions)
        } preview: {
            HStack(spacing: Spacing.md) {
                SongArtworkView(url: song.url, maxPixels: 144)
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(2)
                    if !song.artist.isBlank {
                        Text(song.artist)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.onSurfaceVariant.opacity(0.6))
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 14)
            .frame(minWidth: 300)
            .background(palette.surface)
        }
    }

    private func resetSwipe() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { swipe = 0 }
    }
}

private struct CollectionTransitionConnector: View {
    let pair: StudioPair
    let open: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            connectorLine
            Button(action: open) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "slider.horizontal.3")
                    Text(pairLabel(pair.choice))
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.onSurface)
                .padding(.horizontal, Spacing.sm).padding(.vertical, 6)
                .background(palette.surfaceVariant.opacity(0.6), in: Capsule())
                .overlay(Capsule().stroke(palette.outline, lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit transition from \(pair.from.song.title) to \(pair.to.song.title): \(pairLabel(pair.choice))")
            .accessibilityHint("Opens preview and settings for this pair")
            connectorLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, Spacing.gutter + 16)
    }

    private var connectorLine: some View {
        Rectangle().fill(palette.outline).frame(width: 1, height: 6).padding(.leading, 12).accessibilityHidden(true)
    }
}
