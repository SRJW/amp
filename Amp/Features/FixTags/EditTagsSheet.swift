import SwiftUI
import ImageIO
import PhotosUI
import UniformTypeIdentifiers
import UIKit

///Edits one file's tags and embedded cover art by hand, optionally starting from an online match.
/// Only fields that differ from the file's values are written; a blank field keeps what the file has.
struct EditTagsSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general = "General"
        case lyrics = "Lyrics"
        case additional = "Additional"
        case moreAdditional = "More Additional"
        case sorting = "Sorting"

        var id: String { rawValue }
    }

    let song: Song
    var queueItemID: Int64? = nil
    var requestedFields: Set<MetadataField>? = nil
    var proposedRequest: TagWriteRequest? = nil
    /// True when pushed inside another sheet's NavigationStack: uses the back button instead of Cancel.
    var embedded = false
    var onFinished: (() -> Void)? = nil
    @Environment(FixTagsStore.self) private var fixTags
    @Environment(ArtworkFetcherStore.self) private var artworkStore
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var selectedTab: Tab = .general
    @State private var original = FileTags()

    // General
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var year = ""
    @State private var genre = ""
    @State private var bpm = ""
    @State private var trackNumber = ""
    @State private var trackTotal = ""
    @State private var discNumber = ""
    @State private var discTotal = ""
    @State private var rating: Int? = nil
    @State private var isCompilation = false
    @State private var composer = ""

    // Lyrics
    @State private var lyrics = ""
    @State private var importingLyricsFile = false
    @State private var exportingLyrics = false

    // Additional / More Additional / Sorting flags & numbers
    @State private var albumArtist = ""
    @State private var isPodcast = false
    @State private var mediaKind: MediaKind? = nil
    @State private var seasonNumber = ""
    @State private var episodeNumber = ""
    @State private var extendedFields: [ExtendedTagKey: String] = [:]

    // Artwork & online search
    @State private var existingArtwork: UIImage?
    @State private var existingArtworkData: Data?
    @State private var pickedArtworkData: Data?
    @State private var pickedArtworkPreview: UIImage?
    @State private var existingArtworkInfo: String?
    @State private var pickedArtworkInfo: String?
    @State private var removeArtwork = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var importingImageFile = false
    @State private var exportingArtwork = false
    @State private var showsOnlineArtwork = false
    @State private var candidates: [MetadataCandidate] = []
    @State private var searching = false
    @State private var searchNote: String?
    @State private var saving = false
    @State private var error: String?
    @State private var editableFields = Set(MetadataField.allCases)

    private static let moodPresets = [
        "Energetic", "Chill", "Happy", "Melancholic", "Focus", "Workout", "Party", "Romantic", "Atmospheric", "Aggressive",
    ]

    private var displayedArtwork: UIImage? {
        if removeArtwork { return nil }
        return pickedArtworkPreview ?? existingArtwork
    }

    private var displayedArtworkData: Data? {
        if removeArtwork { return nil }
        return pickedArtworkData ?? existingArtworkData
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    /// Form plus its modifiers; pushed inside Info & tags (`embedded`) or wrapped in its own stack as a sheet.
    @ViewBuilder
    private var content: some View {
        Form {
            if queueItemID == nil {
                tabSelectorSection
                switch selectedTab {
                case .general:
                    generalTabSections
                case .lyrics:
                    lyricsTabSections
                case .additional:
                    additionalTabSections
                case .moreAdditional:
                    moreAdditionalTabSections
                case .sorting:
                    sortingTabSections
                }
            } else {
                queueCompletionSections
            }
            if let error {
                Section { Text(error).foregroundStyle(.red).font(.footnote) }
            }
        }
        .navigationTitle(queueItemID == nil ? L("Edit tags") : "Enter remaining tags")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onFinished {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { onFinished() } }
            } else if !embedded {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Save")) { Task { await save() } }.disabled(saving || request == nil)
            }
        }
        .task { await load() }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) {
                        applyPickedArtwork(data)
                    } else {
                        error = L("The selected photo could not be loaded.")
                    }
                } catch {
                    self.error = error.localizedDescription
                }
                selectedPhoto = nil
            }
        }
        .navigationDestination(isPresented: $showsOnlineArtwork) {
            let candidateAlbum = album.nonBlank ?? (isUsableTag(song.album) ? song.album : nil) ?? title.nonBlank ?? song.title
            SongOnlineArtworkSheet(
                initialAlbum: candidateAlbum,
                initialArtist: artist.nonBlank ?? (isUsableTag(song.artist) ? song.artist : ""),
                initialYear: TagReader.year(year) ?? song.year
            ) { data in
                applyPickedArtwork(data)
            }
        }
    }

    @ViewBuilder
    private var tabSelectorSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xs) {
                    ForEach(Tab.allCases) { tab in
                        let selected = selectedTab == tab
                        Button {
                            selectedTab = tab
                        } label: {
                            Text(L(tab.rawValue))
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.onPrimary : palette.onSurface)
                                .padding(.horizontal, Spacing.md)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? palette.primary : palette.onSurface.opacity(0.08),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: Spacing.md, bottom: 6, trailing: Spacing.md))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var queueCompletionSections: some View {
        Section {
            if editableFields.contains(.title) { TextField("Title", text: $title) }
            if editableFields.contains(.artist) { TextField("Artist", text: $artist) }
            if editableFields.contains(.album) { TextField("Album", text: $album) }
            if editableFields.contains(.trackNumber) { TextField("Track number", text: $trackNumber).keyboardType(.numberPad) }
            if editableFields.contains(.discNumber) { TextField("Disc number", text: $discNumber).keyboardType(.numberPad) }
            if editableFields.contains(.year) { TextField("Year or date (2019 or 2019-05-17)", text: $year).keyboardType(.numbersAndPunctuation) }
            if editableFields.contains(.genre) { TextField("Genre (separate several with ;)", text: $genre) }
            if editableFields.contains(.bpm) { TextField("BPM", text: $bpm).keyboardType(.numberPad) }
            if let requestedFields, editableFields != requestedFields {
                Button("Show all selected fields") { editableFields = requestedFields }
            }
        } footer: {
            Text("Found online values are held for you. All selected tags must be complete before anything is saved. Blank fields stay unresolved.")
        }
        onlineSearchSection
    }

    @ViewBuilder
    private var generalTabSections: some View {
        artworkSection
        Section {
            labeledField(L("Title"), placeholder: L("Title"), text: $title)
            labeledField(L("Artist"), placeholder: L("Artist"), text: $artist)
            labeledField(L("Album"), placeholder: L("Album"), text: $album)
            HStack(spacing: Spacing.sm) {
                Text(L("Track #")).foregroundStyle(.secondary)
                Spacer()
                TextField("#", text: $trackNumber)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 58)
                Text("/").foregroundStyle(.secondary)
                TextField(L("Total"), text: $trackTotal)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
            }
            HStack(spacing: Spacing.sm) {
                Text(L("Disc #")).foregroundStyle(.secondary)
                Spacer()
                TextField("#", text: $discNumber)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 58)
                Text("/").foregroundStyle(.secondary)
                TextField(L("Total"), text: $discTotal)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
            }
            labeledField(L("Year"), placeholder: "2019 or 2019-05-17", text: $year, keyboard: .numbersAndPunctuation)
            labeledField(L("Genre"), placeholder: L("Genre (separate several with ;)"), text: $genre)
            labeledField("BPM", placeholder: "BPM", text: $bpm, keyboard: .numberPad)
        } footer: {
            Text("Saved into the file itself (\(song.url.pathExtension.uppercased())).")
        }

        Section(L("Rating & Mood")) {
            Picker(L("Rating"), selection: $rating) {
                Text(L("Unrated")).tag(Optional<Int>.none)
                ForEach(1...5, id: \.self) { stars in
                    Text(String(repeating: "★", count: stars)).tag(Optional(stars))
                }
            }
            HStack(spacing: Spacing.sm) {
                Text(L("Mood")).foregroundStyle(.secondary)
                TextField(L("Mood"), text: binding(for: .mood))
                    .multilineTextAlignment(.trailing)
                Menu {
                    ForEach(Self.moodPresets, id: \.self) { preset in
                        Button(preset) { extendedFields[.mood] = preset }
                    }
                    if !(extendedFields[.mood] ?? "").isEmpty {
                        Divider()
                        Button(L("Clear"), role: .destructive) { extendedFields[.mood] = "" }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(L("Part of a compilation"), isOn: $isCompilation)
        }

        Section(L("Credits & Notes")) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Comment")).font(.caption).foregroundStyle(.secondary)
                TextEditor(text: binding(for: .comment))
                    .frame(minHeight: 76)
            }
            labeledField(L("Composer"), placeholder: L("Composer"), text: $composer)
            labeledField(L("Orig. Artist"), placeholder: L("Orig. Artist"), text: binding(for: .originalArtist))
            labeledField(L("Copyright"), placeholder: L("Copyright"), text: binding(for: .copyright))
            urlField(L("URL"), text: binding(for: .url))
            labeledField(L("Encoded by"), placeholder: L("Encoded by"), text: binding(for: .encodedBy))
        }

        onlineSearchSection
    }

    @ViewBuilder
    private var lyricsTabSections: some View {
        Section {
            TextEditor(text: $lyrics)
                .font(.callout.monospaced())
                .frame(minHeight: 260)
        } header: {
            Text(L("Lyrics"))
        } footer: {
            Text(L("Embedded lyrics stored inside the audio file (plain text or synced .lrc timestamps)."))
        }
        Section {
            Button {
                lyrics = Self.removingLeadingSpaces(from: lyrics)
            } label: {
                Label(L("Remove Leading Spaces"), systemImage: "text.alignleft")
            }
            .disabled(lyrics.isEmpty)

            Button {
                importingLyricsFile = true
            } label: {
                Label(L("Load from Text File"), systemImage: "doc.text")
            }

            Button {
                exportingLyrics = true
            } label: {
                Label(L("Save to Text File"), systemImage: "square.and.arrow.down")
            }
            .disabled(lyrics.trimmed.isEmpty)

            Button(role: .destructive) {
                lyrics = ""
            } label: {
                Label(L("Clear"), systemImage: "trash")
            }
            .disabled(lyrics.isEmpty)
        }
        .nativeFileImporter(
            isPresented: $importingLyricsFile,
            allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "lrc") ?? .plainText]
        ) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    SystemDocumentPicker.removeTemporaryCopyIfNeeded(url)
                }
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    lyrics = text
                    error = nil
                } catch {
                    if let latin = try? String(contentsOf: url, encoding: .isoLatin1) {
                        lyrics = latin
                        self.error = nil
                    } else {
                        self.error = error.localizedDescription
                    }
                }
            case .failure(let err):
                if (err as NSError).code != NSUserCancelledError {
                    self.error = err.localizedDescription
                }
            }
        }
        .fileExporter(
            isPresented: $exportingLyrics,
            document: ExportedLyricsDocument(text: lyrics),
            contentType: .plainText,
            defaultFilename: Self.exportLyricsFilename(title: title.nonBlank ?? song.title, lyrics: lyrics)
        ) { result in
            if case .failure(let err) = result, (err as NSError).code != NSUserCancelledError {
                self.error = err.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var additionalTabSections: some View {
        Section(L("Production & Release")) {
            labeledField(L("Album Artist"), placeholder: L("Album Artist"), text: $albumArtist)
            labeledField(L("Conductor"), placeholder: L("Conductor"), text: binding(for: .conductor))
            labeledField(L("Lyricist"), placeholder: L("Lyricist"), text: binding(for: .lyricist))
            labeledField(L("Original lyricist"), placeholder: L("Original lyricist"), text: binding(for: .originalLyricist))
            labeledField(L("Label"), placeholder: L("Label"), text: binding(for: .label))
            labeledField(L("Remixed by"), placeholder: L("Remixed by"), text: binding(for: .remixedBy))
            labeledField(L("Radio station name"), placeholder: L("Radio station name"), text: binding(for: .radioStationName))
        }
        Section(L("Catalog & Key")) {
            labeledField("ISRC #", placeholder: "USRC17607839", text: binding(for: .isrc))
            labeledField(L("Catalog #"), placeholder: L("Catalog #"), text: binding(for: .catalogNumber))
            labeledField(L("Initial Key"), placeholder: "Am", text: binding(for: .initialKey))
        }
        Section(L("Webpages")) {
            urlField(L("Audio file information webpage"), text: binding(for: .audioFileWebpage))
            urlField(L("Artist webpage"), text: binding(for: .artistWebpage))
            urlField(L("Audio source webpage"), text: binding(for: .audioSourceWebpage))
            urlField(L("Radio station webpage"), text: binding(for: .radioStationWebpage))
            urlField(L("Buy CD webpage"), text: binding(for: .buyCDWebpage))
        }
    }

    @ViewBuilder
    private var moreAdditionalTabSections: some View {
        Section(L("Structure")) {
            labeledField(L("Grouping"), placeholder: L("Grouping"), text: binding(for: .grouping))
            labeledField(L("Subtitle"), placeholder: L("Subtitle"), text: binding(for: .subtitle))
            labeledField(L("Release Time"), placeholder: "2024-05-01T00:00:00Z", text: binding(for: .releaseTime))
        }
        Section(L("Podcast")) {
            Toggle(L("Podcast"), isOn: $isPodcast)
            labeledField(L("Podcast Category"), placeholder: L("Podcast Category"), text: binding(for: .podcastCategory))
            labeledField(L("Podcast Description"), placeholder: L("Podcast Description"), text: binding(for: .podcastDescription))
            labeledField(L("Podcast ID"), placeholder: L("Podcast ID"), text: binding(for: .podcastId))
            urlField(L("Podcast URL"), text: binding(for: .podcastUrl))
        }
        Section(L("Media & Show")) {
            Picker(L("Music/Video Kind"), selection: $mediaKind) {
                Text(L("Unset")).tag(Optional<MediaKind>.none)
                ForEach(MediaKind.allCases) { kind in
                    Text(L(kind.displayName)).tag(Optional(kind))
                }
            }
            labeledField(L("Show Title"), placeholder: L("Show Title"), text: binding(for: .showTitle))
            labeledField(L("Season Number"), placeholder: "1", text: $seasonNumber, keyboard: .numberPad)
            labeledField(L("Episode ID"), placeholder: L("Episode ID"), text: binding(for: .episodeId))
            labeledField(L("Episode Number"), placeholder: "1", text: $episodeNumber, keyboard: .numberPad)
        }
    }

    @ViewBuilder
    private var sortingTabSections: some View {
        Section {
            labeledField(L("Sort Title"), placeholder: title.nonBlank ?? L("Sort Title"), text: binding(for: .sortTitle))
            labeledField(L("Sort Artist"), placeholder: artist.nonBlank ?? L("Sort Artist"), text: binding(for: .sortArtist))
            labeledField(L("Sort Album Artist"), placeholder: albumArtist.nonBlank ?? L("Sort Album Artist"), text: binding(for: .sortAlbumArtist))
            labeledField(L("Sort Album"), placeholder: album.nonBlank ?? L("Sort Album"), text: binding(for: .sortAlbum))
            labeledField(L("Sort Composer"), placeholder: composer.nonBlank ?? L("Sort Composer"), text: binding(for: .sortComposer))
            labeledField(L("Sort Show"), placeholder: (extendedFields[.showTitle] ?? "").nonBlank ?? L("Sort Show"), text: binding(for: .sortShow))
        } footer: {
            Text(L("Optional custom sort names used for alphabetical ordering without changing displayed names."))
        }
    }

    @ViewBuilder
    private var onlineSearchSection: some View {
        Section {
            Button {
                Task { await search() }
            } label: {
                HStack {
                    Label("Search online", systemImage: "magnifyingglass")
                    if searching { Spacer(); ProgressView() }
                }
            }
            .disabled(searching || title.isBlank)
            if let searchNote { Text(searchNote).font(.footnote).foregroundStyle(.secondary) }
            ForEach(candidates) { candidate in
                Button { use(candidate) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(candidate.title).foregroundStyle(.primary)
                        Text([candidate.artist, candidate.album, candidate.releaseDate].compactMap { $0?.nonBlank }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                        Text("\(Int(candidate.confidenceScore * 100)) % · \(candidate.sourceName)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Fill from an online match")
        } footer: {
            Text("Sends only the title, artist, album and length. Tap a match to copy its values into the fields above, then check them before saving.")
        }
    }

    private func binding(for key: ExtendedTagKey) -> Binding<String> {
        Binding(
            get: { extendedFields[key] ?? "" },
            set: { extendedFields[key] = $0 }
        )
    }

    @ViewBuilder
    private func labeledField(_ label: String, placeholder: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        HStack(spacing: Spacing.sm) {
            Text(label).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func urlField(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: Spacing.sm) {
            Text(label).foregroundStyle(.secondary)
            TextField("https://", text: text)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
            if let parsed = URL(string: text.wrappedValue.trimmed), let scheme = parsed.scheme, !scheme.isEmpty {
                Button {
                    openURL(parsed)
                } label: {
                    Image(systemName: "safari")
                        .foregroundStyle(palette.primary)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var artworkSection: some View {
        Section(L("Album Art")) {
            HStack(spacing: Spacing.md) {
                Group {
                    if let image = displayedArtwork {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Color.secondary.opacity(0.14)
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label(L("Choose from Photos"), systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.borderless)

                    Button {
                        importingImageFile = true
                    } label: {
                        Label(L("Import from Files"), systemImage: "folder")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.borderless)

                    Button {
                        showsOnlineArtwork = true
                    } label: {
                        Label(L("Search online"), systemImage: "magnifyingglass")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 4)

            if let info = existingArtworkInfo {
                LabeledContent(L("Current cover"), value: info)
                    .font(.footnote)
                    .foregroundStyle(removeArtwork ? .tertiary : .secondary)
            } else if !original.hasArtwork {
                LabeledContent(L("Current cover"), value: L("None"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if pickedArtworkData != nil, let info = pickedArtworkInfo {
                LabeledContent(L("New cover"), value: info)
                    .font(.footnote.weight(.semibold))
            }

            if pickedArtworkData != nil {
                Button(L("Undo cover change")) {
                    pickedArtworkData = nil
                    pickedArtworkPreview = nil
                    removeArtwork = false
                }
            } else if !removeArtwork && original.hasArtwork {
                Button(L("Remove embedded cover"), role: .destructive) {
                    removeArtwork = true
                }
            } else if removeArtwork {
                Button(L("Keep original cover")) {
                    removeArtwork = false
                }
            }
            if displayedArtworkData != nil {
                Button {
                    exportingArtwork = true
                } label: {
                    Label(L("Save cover"), systemImage: "square.and.arrow.down")
                }
            }
        }
        .nativeFileImporter(isPresented: $importingImageFile, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    SystemDocumentPicker.removeTemporaryCopyIfNeeded(url)
                }
                do {
                    let data = try Data(contentsOf: url)
                    applyPickedArtwork(data)
                } catch {
                    self.error = error.localizedDescription
                }
            case .failure(let err):
                if (err as NSError).code != NSUserCancelledError {
                    self.error = err.localizedDescription
                }
            }
        }
        .fileExporter(
            isPresented: $exportingArtwork,
            document: ExportedArtworkDocument(data: displayedArtworkData ?? Data()),
            contentType: Self.artworkContentType(for: displayedArtworkData),
            defaultFilename: Self.exportArtworkFilename(title: title.nonBlank ?? song.title, data: displayedArtworkData)
        ) { result in
            if case .failure(let err) = result, (err as NSError).code != NSUserCancelledError {
                self.error = err.localizedDescription
            }
        }
    }

    private func applyPickedArtwork(_ data: Data) {
        guard let cg = ArtworkImageFacts.thumbnail(data, maxPixels: 600) else {
            error = L("The selected image could not be decoded.")
            return
        }
        error = nil
        removeArtwork = false
        pickedArtworkData = data
        pickedArtworkPreview = UIImage(cgImage: cg)
        pickedArtworkInfo = Self.artworkSummary(data)
    }

    /// "1400 × 1400 · 412 KB" for an encoded image, so covers can be compared by size and weight.
    nonisolated private static func artworkSummary(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        return "\(w) × \(h) · \(size)"
    }

    nonisolated private static func artworkContentType(for data: Data?) -> UTType {
        guard let data, data.count >= 4 else { return .jpeg }
        let bytes = [UInt8](data.prefix(4))
        if bytes == [0x89, 0x50, 0x4E, 0x47] { return .png }
        return .jpeg
    }

    nonisolated private static func exportArtworkFilename(title: String, data: Data?) -> String {
        let ext = artworkContentType(for: data) == .png ? "png" : "jpg"
        let cleaned = title.replacingOccurrences(of: "/", with: "-").trimmed
        let base = cleaned.isEmpty ? "Cover" : "\(cleaned) - Cover"
        return "\(base).\(ext)"
    }

    nonisolated static func removingLeadingSpaces(from text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .map { line in
                String(line.drop { $0 == " " || $0 == "\t" })
            }
            .joined(separator: "\n")
    }

    nonisolated private static func exportLyricsFilename(title: String, lyrics: String) -> String {
        let cleaned = title.replacingOccurrences(of: "/", with: "-").trimmed
        let base = cleaned.isEmpty ? "Lyrics" : cleaned
        let looksSynced = lyrics.range(of: #"\[\d{1,2}:\d{2}"#, options: .regularExpression) != nil
        return "\(base).\(looksSynced ? "lrc" : "txt")"
    }

    private func load() async {
        let url = song.url
        let loaded = await Task.detached(priority: .utility) { () -> (FileTags, UIImage?, Data?, String?) in
            let tags = TagReader.read(url)
            let data = TagReader.artwork(url)
            let art = data.flatMap { ArtworkImageFacts.thumbnail($0, maxPixels: 400) }.map { UIImage(cgImage: $0) }
            return (tags, art, data, data.flatMap(Self.artworkSummary))
        }.value
        guard !Task.isCancelled else { return }
        original = loaded.0
        existingArtwork = loaded.1
        existingArtworkData = loaded.2
        existingArtworkInfo = loaded.3
        let preview = MetadataCompleteness.applying(proposedRequest, to: loaded.0)
        title = preview.title ?? song.title
        artist = preview.artist ?? ""
        album = preview.album ?? ""
        year = preview.dateText ?? ""
        genre = Genres.join(preview.genres) ?? ""
        bpm = preview.bpmText ?? ""
        lyrics = preview.lyrics ?? ""
        trackNumber = preview.trackNumber.map(String.init) ?? ""
        trackTotal = preview.trackTotal.map(String.init) ?? ""
        discNumber = preview.discNumber.map(String.init) ?? ""
        discTotal = preview.discTotal.map(String.init) ?? ""
        rating = preview.rating
        isCompilation = preview.isCompilation
        composer = preview.composer ?? ""
        albumArtist = preview.albumArtist ?? ""
        isPodcast = preview.isPodcast
        mediaKind = preview.mediaKind
        seasonNumber = preview.seasonNumber.map(String.init) ?? ""
        episodeNumber = preview.episodeNumber.map(String.init) ?? ""
        extendedFields = preview.extended
        if let proposedArt = proposedRequest?.artwork {
            applyPickedArtwork(proposedArt)
        }
        if let requestedFields {
            let missing = Set(MetadataCompleteness.missing(preview, fields: requestedFields))
            editableFields = missing.isEmpty ? requestedFields : missing
        }
    }

    /// Only real changes: unchanged fields keep what the file has; optional/extended fields can also be cleared.
    private var request: TagWriteRequest? {
        func changed(_ edited: String, _ current: String?) -> String? {
            let value = edited.trimmed
            return value.isEmpty || value == (current ?? "").trimmed ? nil : value
        }
        var request = TagWriteRequest()
        if editableFields.contains(.title) { request.title = changed(title, original.title) }
        if editableFields.contains(.artist) { request.artist = changed(artist, original.artist) }
        if editableFields.contains(.album) { request.album = changed(album, original.album) }
        if editableFields.contains(.trackNumber), let value = changed(trackNumber, original.trackNumber.map(String.init)) {
            guard let number = Int(value), (1...65535).contains(number) else { return nil }
            request.trackNumber = number
        }
        if editableFields.contains(.discNumber), let value = changed(discNumber, original.discNumber.map(String.init)) {
            guard let number = Int(value), (1...65535).contains(number) else { return nil }
            request.discNumber = number
        }
        if editableFields.contains(.year), let date = changed(year, original.dateText) {
            guard let parsed = ReleaseDate.parse(date) else { return nil }
            request.releaseDate = parsed.tagValue
        }
        if editableFields.contains(.genre), let value = changed(genre, Genres.join(original.genres)), !Genres.same(value, Genres.join(original.genres)) {
            request.genre = value
        }
        if editableFields.contains(.bpm), let value = changed(bpm, original.bpmText) {
            guard let tempo = Int(value), plausibleBpm.contains(tempo) else { return nil }
            request.bpm = tempo
        }
        if queueItemID == nil {
            let trimmedTotalTrack = trackTotal.trimmed
            if trimmedTotalTrack.isEmpty {
                if original.trackTotal != nil { request.clearTrackTotal = true }
            } else if trimmedTotalTrack != original.trackTotal.map(String.init) {
                guard let total = Int(trimmedTotalTrack), (1...65535).contains(total) else { return nil }
                request.trackTotal = total
            }

            let trimmedTotalDisc = discTotal.trimmed
            if trimmedTotalDisc.isEmpty {
                if original.discTotal != nil { request.clearDiscTotal = true }
            } else if trimmedTotalDisc != original.discTotal.map(String.init) {
                guard let total = Int(trimmedTotalDisc), (1...65535).contains(total) else { return nil }
                request.discTotal = total
            }

            let trimmedLyrics = lyrics.trimmed
            if trimmedLyrics.isEmpty {
                if !(original.lyrics ?? "").trimmed.isEmpty { request.clearLyrics = true }
            } else if trimmedLyrics != (original.lyrics ?? "").trimmed {
                request.lyrics = lyrics
            }

            let trimmedComposer = composer.trimmed
            if trimmedComposer.isEmpty {
                if !(original.composer ?? "").trimmed.isEmpty { request.clearComposer = true }
            } else if trimmedComposer != (original.composer ?? "").trimmed {
                request.composer = trimmedComposer
            }

            let trimmedAlbumArtist = albumArtist.trimmed
            if trimmedAlbumArtist.isEmpty {
                if !(original.albumArtist ?? "").trimmed.isEmpty { request.clearAlbumArtist = true }
            } else if trimmedAlbumArtist != (original.albumArtist ?? "").trimmed {
                request.albumArtist = trimmedAlbumArtist
            }

            if rating != original.rating {
                if let rating { request.rating = rating }
                else if original.rating != nil { request.clearRating = true }
            }

            if isCompilation != original.isCompilation {
                request.isCompilation = isCompilation
            }

            if isPodcast != original.isPodcast {
                request.isPodcast = isPodcast
            }

            if mediaKind != original.mediaKind {
                if let mediaKind { request.mediaKind = mediaKind }
                else if original.mediaKind != nil { request.clearMediaKind = true }
            }

            let trimmedSeason = seasonNumber.trimmed
            if trimmedSeason.isEmpty {
                if original.seasonNumber != nil { request.clearSeasonNumber = true }
            } else if trimmedSeason != original.seasonNumber.map(String.init) {
                guard let season = Int(trimmedSeason), (0...65535).contains(season) else { return nil }
                request.seasonNumber = season
            }

            let trimmedEpisode = episodeNumber.trimmed
            if trimmedEpisode.isEmpty {
                if original.episodeNumber != nil { request.clearEpisodeNumber = true }
            } else if trimmedEpisode != original.episodeNumber.map(String.init) {
                guard let episode = Int(trimmedEpisode), (0...65535).contains(episode) else { return nil }
                request.episodeNumber = episode
            }

            for key in ExtendedTagKey.allCases {
                let edited = (extendedFields[key] ?? "").trimmed
                let current = (original.extended[key] ?? "").trimmed
                if edited != current {
                    request.extended[key] = edited
                }
            }
        }
        if let pickedArtworkData {
            request.artwork = pickedArtworkData
        } else if removeArtwork && original.hasArtwork {
            request.clearArtwork = true
        }
        return request.hasChanges ? request : nil
    }

    private func search() async {
        searching = true
        searchNote = nil
        let response = await fixTags.service.search(title: title.trimmed, artist: artist.nonBlank, album: album.nonBlank,
                                                    durationMs: song.durationMs > 0 ? song.durationMs : nil, selection: MetadataSources.all)
        candidates = Array(response.candidates.prefix(8))
        if candidates.isEmpty {
            let failures = response.outcomes.filter { !$0.status.answered && $0.status != .skipped }
            searchNote = failures.isEmpty ? "No matches found." : failures.map { "\($0.providerName): \($0.errorMessage ?? $0.status.label)" }.joined(separator: "; ")
        }
        searching = false
    }

    private func use(_ candidate: MetadataCandidate) {
        if isUsableTag(candidate.title) { title = candidate.title }
        if isUsableTag(candidate.artist) { artist = candidate.artist }
        if isUsableTag(candidate.album) { album = candidate.album }
        if let date = candidate.releaseDate { year = date }
        if let tempo = candidate.bpm { bpm = String(tempo) }
        if candidate.trackNumber > 0 { trackNumber = String(candidate.trackNumber) }
        if candidate.discNumber > 0 { discNumber = String(candidate.discNumber) }
        Task {
            if case .found(let genres, _) = await fixTags.service.lookupGenre(candidate, candidates: candidates), let joined = Genres.join(genres) { genre = joined }
        }
    }

    private func save() async {
        guard let request else { return }
        saving = true
        error = nil
        let url = song.url
        do {
            if let queueItemID {
                try await fixTags.saveManual(request, to: queueItemID, checkedFields: requestedFields ?? fixTags.selectedFields)
            } else {
                try await Task.detached(priority: .userInitiated) { try TagWriter.write(request, to: url) }.value
                ArtworkLoader.shared.forget(path: url.path)
                library.scan()
            }
            if let onFinished {
                onFinished()
            } else {
                dismiss()
            }
        } catch {
            self.error = error.localizedDescription
        }
        saving = false
    }
}

/// Online cover search page pushed inside Edit Tags using the app's existing ArtworkSearch providers
/// (iTunes, MusicBrainz, Deezer and Wikimedia Commons).
struct SongOnlineArtworkSheet: View {
    @State var queryAlbum: String
    @State var queryArtist: String
    let initialYear: Int
    let onSelect: (Data) -> Void

    @Environment(ArtworkFetcherStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var themeScheme
    @Environment(\.dismiss) private var dismiss

    @State private var candidates: [ArtworkCandidate] = []
    @State private var loading = false
    @State private var preparingPreview = false
    @State private var preview: ArtworkPreview?
    @State private var errorMessage: String?

    init(initialAlbum: String, initialArtist: String, initialYear: Int, onSelect: @escaping (Data) -> Void) {
        _queryAlbum = State(initialValue: initialAlbum)
        _queryArtist = State(initialValue: initialArtist)
        self.initialYear = initialYear
        self.onSelect = onSelect
    }

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    VStack(spacing: Spacing.sm) {
                        TextField(L("Album"), text: $queryAlbum)
                            .textFieldStyle(.roundedBorder)
                        HStack(spacing: Spacing.sm) {
                            TextField(L("Artist"), text: $queryArtist)
                                .textFieldStyle(.roundedBorder)
                            Button {
                                Task { await runSearch() }
                            } label: {
                                Label(L("Search"), systemImage: "magnifyingglass")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(loading || queryAlbum.trimmed.isEmpty)
                        }
                    }

                    if loading {
                        HStack(spacing: Spacing.sm) {
                            ProgressView()
                            Text(L("Searching iTunes, MusicBrainz, Deezer and Wikimedia…"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else if candidates.isEmpty {
                        Text(L("Nothing found online."))
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Spacing.sm)], spacing: Spacing.sm) {
                            ForEach(candidates) { candidate in
                                ArtworkCandidateTile(candidate: candidate) {
                                    Task { await preparePreview(candidate) }
                                }
                            }
                        }
                    }
                }
                .padding(Spacing.lg)
            }
            .disabled(preparingPreview)
            .overlay {
                if preparingPreview {
                    ProgressView(L("Loading preview…"))
                        .padding(.horizontal, Spacing.lg)
                        .padding(.vertical, Spacing.md)
                        .glassSurface(cornerRadius: 18, enabled: settings.glassEnabled)
                }
            }
            .alert(L("Couldn’t load artwork"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .navigationTitle(L("Search Album Art"))
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if !queryAlbum.trimmed.isEmpty {
                    await runSearch()
                }
            }
            .sheet(item: $preview) { item in
                ArtworkPreviewView(preview: item, saving: false) {
                    onSelect(item.data)
                    preview = nil
                    dismiss()
                }
                .preferredColorScheme(themeScheme)
            }
        }
    }

    private func runSearch() async {
        let albumName = queryAlbum.trimmed
        guard !albumName.isEmpty else { return }
        loading = true
        candidates = await store.search.albumCovers(
            album: albumName,
            artist: queryArtist.nonBlank,
            year: initialYear
        )
        loading = false
    }

    private func preparePreview(_ candidate: ArtworkCandidate) async {
        guard !preparingPreview else { return }
        preparingPreview = true
        defer { preparingPreview = false }
        do {
            let bytes = try await store.search.imageData(candidate)
            guard !Task.isCancelled else { return }
            var checked = candidate
            checked.image = ArtworkImageFacts.inspect(bytes)
            preview = ArtworkPreview(candidate: checked, data: bytes)
        } catch {
            errorMessage = L("The full image could not be verified. Try another image.")
        }
    }
}

struct ExportedArtworkDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.jpeg, .png, .image] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct ExportedLyricsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
