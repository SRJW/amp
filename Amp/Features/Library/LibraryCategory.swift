import SwiftUI

enum LibraryCategory: String, CaseIterable, Identifiable {
    case songs, albums, artists, playlists, mostPlayed, recentlyPlayed, recentlyAdded, favorites, folders, albumArtists, radio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .songs: "Songs"
        case .albums: "Albums"
        case .artists: "Artists"
        case .playlists: "Playlists"
        case .mostPlayed: "Most Played"
        case .recentlyPlayed: "Recently Played"
        case .recentlyAdded: "Recently Added"
        case .favorites: "Favorites"
        case .folders: "Folders"
        case .albumArtists: "Album Artists"
        case .radio: "Radio"
        }
    }
    var icon: String {
        switch self {
        case .songs: "music.note"
        case .albums: "square.stack"
        case .artists, .albumArtists: "person.2"
        case .playlists: "music.note.list"
        case .mostPlayed: "chart.bar"
        case .recentlyPlayed: "clock"
        case .recentlyAdded: "calendar.badge.plus"
        case .favorites: "star"
        case .folders: "folder"
        case .radio: "dot.radiowaves.left.and.right"
        }
    }
    var defaultSort: LibrarySort {
        switch self {
        case .mostPlayed: .mostPlayed
        case .recentlyPlayed: .recentlyPlayed
        case .recentlyAdded: .recentlyAdded
        default: .title
        }
    }
    static func ordered(_ stored: String) -> [Self] {
        var result: [Self] = []
        for raw in stored.split(separator: ",") {
            if let item = Self(rawValue: String(raw)), !result.contains(item) { result.append(item) }
        }
        return result + allCases.filter { !result.contains($0) }
    }

    static func hidden(_ stored: String) -> Set<Self> {
        Set(stored.split(separator: ",").compactMap { Self(rawValue: String($0)) })
    }

    static func visible(order: String, hidden: String) -> [Self] {
        let excluded = Self.hidden(hidden)
        return ordered(order).filter { !excluded.contains($0) }
    }
}

enum LibraryCustomizationText {
    static let action = "Customize Library"
    static let instructions = "Drag to reorder. Tap the eye to show or hide a section."
    static let hide = "Hide"
    static let show = "Show"
    static let visible = "Visible"
    static let hidden = "Hidden"
    static let empty = "All sections are hidden. Choose which sections appear in Library."
}

/// Apple Music–style category header: top-right filter/options capsule pill, large title,
/// inline search bar pill (or active search field in place), and 50/50 Play & Shuffle pill buttons.
struct CategoryHeader<Options: View, SearchContent: View>: View {
    let title: String
    let icon: String
    let count: Int
    let selecting: Bool
    let shuffle: () -> Void
    let play: () -> Void
    let search: () -> Void
    let select: () -> Void
    @ViewBuilder let options: () -> Options
    var showsTitle = true
    var isSearching = false
    var filtersActive = false
    var onToggleFilters: (() -> Void)? = nil
    @ViewBuilder var searchContent: (Namespace.ID) -> SearchContent
    @Namespace private var searchMorph
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private var pillFill: Color {
        palette.onSurface.opacity(colorScheme == .dark ? 0.11 : 0.06)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !showsTitle || !isSearching {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    if showsTitle {
                        Text(L(title))
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("sectionBrowseTitle")
                    }
                    Spacer(minLength: 8)
                    topUtilityCapsule
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if showsTitle {
                if isSearching {
                    searchContent(searchMorph)
                        .transition(.opacity)
                } else {
                    Button(action: search) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.onSurfaceVariant)
                            Text(title == "Songs" ? L("Search songs") : L("Search"))
                                .font(.system(size: 16.5, weight: .regular))
                                .foregroundStyle(palette.onSurfaceVariant)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(pillFill, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .modifier(SearchFieldMorph(namespace: reduceMotion ? nil : searchMorph))
                    .buttonStyle(FloatingControlPressStyle())
                    .accessibilityLabel(L("Search"))
                    .accessibilityIdentifier("sectionSearchButton")
                }
            }

            HStack(spacing: 14) {
                Button(action: play) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15.5, weight: .bold))
                        Text(L("Play"))
                            .font(.system(size: 16.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.onSurface)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(pillFill, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel(L("Play"))
                .accessibilityIdentifier("songsPlayAll")
                .disabled(count == 0 || selecting)
                .opacity(count == 0 || selecting ? 0.45 : 1)

                Button(action: shuffle) {
                    HStack(spacing: 8) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 15.5, weight: .bold))
                        Text(L("Shuffle"))
                            .font(.system(size: 16.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.onSurface)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(pillFill, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel(L("Shuffle"))
                .accessibilityIdentifier("songsShuffle")
                .disabled(count == 0 || selecting)
                .opacity(count == 0 || selecting ? 0.45 : 1)
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .animation(SearchPresentation.animation(reduceMotion: reduceMotion), value: isSearching)
    }

    private var topUtilityCapsule: some View {
        HStack(spacing: 2) {
            if !showsTitle || isSearching {
                Button(action: search) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSearching ? palette.primary : palette.onSurface)
                        .frame(width: 36, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L("Search"))
                .accessibilityIdentifier("sectionSearchButton")
            }
            if let onToggleFilters {
                Button(action: onToggleFilters) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(filtersActive ? palette.primary : palette.onSurface)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(filtersActive ? L("Hide filters") : L("Show filters"))
            } else {
                Menu(content: options) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(filtersActive ? palette.primary : palette.onSurface)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .accessibilityLabel(L("Sort by"))
            }

            Button(action: select) {
                Image(systemName: selecting ? "checkmark.circle.fill" : "checklist")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selecting ? palette.primary : palette.onSurface)
                    .frame(width: 36, height: 38)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(selecting ? L("Done") : L("Select"))
            .accessibilityIdentifier("songsSelect")

            Menu(content: options) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(palette.onSurface)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .accessibilityLabel(L("More options"))
        }
        .padding(.horizontal, 4)
        .frame(height: 40)
        .glassCapsule(enabled: settings.glassEnabled, interactive: false)
        .buttonStyle(FloatingControlPressStyle())
    }
}

extension CategoryHeader where SearchContent == EmptyView {
    init(
        title: String,
        icon: String,
        count: Int,
        selecting: Bool,
        shuffle: @escaping () -> Void,
        play: @escaping () -> Void,
        search: @escaping () -> Void,
        select: @escaping () -> Void,
        @ViewBuilder options: @escaping () -> Options,
        showsTitle: Bool = true,
        isSearching: Bool = false,
        filtersActive: Bool = false,
        onToggleFilters: (() -> Void)? = nil
    ) {
        self.title = title
        self.icon = icon
        self.count = count
        self.selecting = selecting
        self.shuffle = shuffle
        self.play = play
        self.search = search
        self.select = select
        self.options = options
        self.showsTitle = showsTitle
        self.isSearching = isSearching
        self.filtersActive = filtersActive
        self.onToggleFilters = onToggleFilters
        self.searchContent = { _ in EmptyView() }
    }
}


enum LibraryCustomizationPreferences {
    static let orderKey = "library.overview.sectionOrder"
    static let hiddenKey = "library.overview.hiddenSections"
    static let defaultOrder = LibraryCategory.allCases.map(\.rawValue).joined(separator: ",")
}
