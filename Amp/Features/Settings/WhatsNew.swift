import SwiftUI

/// Release notes shown once after the app was updated to a new version.
enum WhatsNewNotes {
    struct Entry: Identifiable {
        let id = UUID()
        let symbol: String
        let text: String
    }

    static let new: [Entry] = [
        Entry(symbol: "ellipsis.circle", text: "Now Playing: tapping ⋯ opens a Liquid Glass track card with cover preview and quick actions."),
        Entry(symbol: "photo.on.rectangle", text: "Info / Tags & Artwork Fetcher now download 3000×3000 JPG covers from Apple Music and embed art from Photos, Files, or online."),
        Entry(symbol: "slider.horizontal.3", text: "Now Playing: choose the size of the waveform and the transport buttons."),
        Entry(symbol: "sparkles", text: "Optional Liquid Glass style for the transport buttons (Settings → Now Playing)."),
        Entry(symbol: "tag", text: "Edit WAV metadata (title, artist, album, year, genre, track, cover) and keep it embedded in the file."),
        Entry(symbol: "magnifyingglass", text: "Smoother Search animations."),
        Entry(symbol: "list.bullet.indent", text: "Songs now has A–Z section dividers and Now Playing has Go to Album / Go to Artist."),
    ]

    static let fixes: [Entry] = [
        Entry(symbol: "waveform.path.ecg", text: "Audio details and Music information no longer flicker."),
        Entry(symbol: "arrow.down.circle", text: "The update notice is back in Library and opens Updates."),
        Entry(symbol: "square.stack", text: "Removed Featured Albums from Albums."),
    ]

    private static let key = "amp.whatsNew.lastSeenTag"

    /// The installed tag when the notes should be shown now, otherwise nil. A first install only
    /// records the tag, so new users are not shown notes for a version they never upgraded from.
    static func pending(installed: String?, defaults: UserDefaults = .standard) -> String? {
        guard let installed else { return nil }
        guard let seen = defaults.string(forKey: key) else {
            defaults.set(installed, forKey: key)
            return nil
        }
        return seen == installed ? nil : installed
    }

    static func markSeen(_ tag: String, defaults: UserDefaults = .standard) {
        defaults.set(tag, forKey: key)
    }
}

struct WhatsNewItem: Identifiable {
    let tag: String
    var id: String { tag }
}

struct WhatsNewSheet: View {
    let tag: String
    let done: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text(L("What's new in amp")).font(.title.bold()).foregroundStyle(palette.onSurface)
                    Text(tag).font(.subheadline).foregroundStyle(palette.onSurfaceVariant)
                    section(L("New"), WhatsNewNotes.new)
                    section(L("Fixes"), WhatsNewNotes.fixes)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.lg)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: done) {
                    Text(L("Continue")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .padding(Spacing.lg)
            }
            .background(palette.background)
        }
        .interactiveDismissDisabled()
        .presentationDetents([.large])
    }

    private func section(_ title: String, _ entries: [WhatsNewNotes.Entry]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(title).font(.title3.weight(.bold)).foregroundStyle(palette.onSurface)
            ForEach(entries) { entry in
                HStack(alignment: .top, spacing: Spacing.md) {
                    Image(systemName: entry.symbol).foregroundStyle(palette.primary).frame(width: 28)
                    Text(L(entry.text)).foregroundStyle(palette.onSurface)
                }
            }
        }
    }
}
