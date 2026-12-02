import SwiftUI

/// Release notes shown once after the app was updated to a new version.
enum WhatsNewNotes {
    struct Entry: Codable, Identifiable {
        let symbol: String
        let text: String
        var id: String { text }
    }

    struct Content: Codable {
        let new: [Entry]
        let fixes: [Entry]
        var isEmpty: Bool { new.isEmpty && fixes.isEmpty }
    }

    // This resource ships inside the binary: it describes this installed version,
    // never the newest online release or a cumulative history of older features.
    static let current: Content = {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode(Content.self, from: data) else {
            return Content(new: [], fixes: [])
        }
        return notes
    }()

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

    static func notes(for tag: String, installed: String?) -> Content? {
        guard tag == installed, !current.isEmpty else { return nil }
        return current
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

    private var notes: WhatsNewNotes.Content {
        WhatsNewNotes.notes(for: tag, installed: AppBuildVersion.release(in: Bundle.main.infoDictionary ?? [:]))
            ?? .init(new: [], fixes: [])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("What's new in amp"))
                    .font(.headline).foregroundStyle(palette.onSurface)
                Spacer()
                Text(tag).font(.caption).foregroundStyle(palette.onSurfaceVariant)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.md)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if !notes.new.isEmpty {
                        section(L("New"), notes.new)
                    }
                    if !notes.fixes.isEmpty {
                        section(L("Fixes"), notes.fixes)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.lg)
            }
            .accessibilityIdentifier("whatsNewChanges")

            Button(action: done) {
                Text(L("Continue")).font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .padding(Spacing.lg)
        }
        .background(palette.background)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(palette.background)
    }

    private func section(_ title: String, _ entries: [WhatsNewNotes.Entry]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.onSurfaceVariant)
            ForEach(entries) { entry in
                HStack(alignment: .top, spacing: Spacing.sm) {
                    Image(systemName: entry.symbol).foregroundStyle(palette.primary).frame(width: 22)
                    Text(L(entry.text)).font(.subheadline).foregroundStyle(palette.onSurface)
                }
            }
        }
    }
}
