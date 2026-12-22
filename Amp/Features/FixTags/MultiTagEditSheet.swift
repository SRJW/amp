import SwiftUI
import ImageIO
import PhotosUI
import UniformTypeIdentifiers
import UIKit

/// AudioShell-style multi-tag editor limited strictly to General tab metadata across multiple tracks.
/// Only fields whose checkbox is enabled are written or cleared across every selected song;
/// unchecked fields leave each track's existing value untouched.
struct MultiTagEditSheet: View {
    enum Field: Hashable, CaseIterable {
        case title
        case artist
        case albumArtist
        case album
        case year
        case genre
        case trackNumber
        case discNumber
        case rating
        case mood
        case bpm
        case compilation
        case comment
        case composer
        case originalArtist
        case copyright
        case url
        case encodedBy
        case artwork
    }

    enum CompilationState: Hashable {
        case yes
        case no
        case mixed
    }

    struct Draft: Equatable {
        var checked: Set<Field> = []
        var title = ""
        var artist = ""
        var albumArtist = ""
        var album = ""
        var year = ""
        var genre = ""
        var trackNumber = ""
        var trackTotal = ""
        var trackNumberMixed = false
        var trackTotalMixed = false
        var discNumber = ""
        var discTotal = ""
        var discNumberMixed = false
        var discTotalMixed = false
        var rating: Int? = nil
        var mood = ""
        var bpm = ""
        var compilation: CompilationState = .no
        var comment = ""
        var composer = ""
        var originalArtist = ""
        var copyright = ""
        var url = ""
        var encodedBy = ""
        var pickedArtworkData: Data? = nil
        var existingArtworkData: Data? = nil
        var removeArtwork = false
    }

    enum SaveFailure: LocalizedError {
        case invalidYear(String)
        case invalidTrackNumber(String)
        case invalidTrackTotal(String)
        case invalidDiscNumber(String)
        case invalidDiscTotal(String)
        case invalidBpm(String)

        var errorDescription: String? {
            switch self {
            case .invalidYear(let value):
                return "Invalid year or date '\(value)'. Use YYYY or YYYY-MM-DD."
            case .invalidTrackNumber(let value):
                return "Invalid track number '\(value)'."
            case .invalidTrackTotal(let value):
                return "Invalid track total '\(value)'."
            case .invalidDiscNumber(let value):
                return "Invalid disc number '\(value)'."
            case .invalidDiscTotal(let value):
                return "Invalid disc total '\(value)'."
            case .invalidBpm(let value):
                return "Invalid BPM '\(value)'."
            }
        }
    }

    let songs: [Song]
    var album: Album? = nil
    /// True when pushed inside Album Info's NavigationStack.
    var embedded = false

    @Environment(LibraryStore.self) private var library
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var draft = Draft()
    @State private var mixedFields: Set<Field> = []
    @State private var loaded = false

    // Artwork UI state
    @State private var existingArtworkPreview: UIImage?
    @State private var existingArtworkInfo: String?
    @State private var mixedArtworkCount = 0
    @State private var tracksWithArtworkCount = 0
    @State private var pickedArtworkPreview: UIImage?
    @State private var pickedArtworkInfo: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var importingImageFile = false
    @State private var exportingArtwork = false
    @State private var showsOnlineArtwork = false

    @State private var saving = false
    @State private var saveProgress: (completed: Int, total: Int)? = nil
    @State private var error: String?

    private static let moodPresets = [
        "Energetic", "Chill", "Happy", "Melancholic", "Focus", "Workout", "Party", "Romantic", "Atmospheric", "Aggressive",
    ]

    private var displayedArtwork: UIImage? {
        if draft.removeArtwork { return nil }
        return pickedArtworkPreview ?? existingArtworkPreview
    }

    private var displayedArtworkData: Data? {
        if draft.removeArtwork { return nil }
        return draft.pickedArtworkData ?? draft.existingArtworkData
    }

    private var canSave: Bool {
        loaded && !songs.isEmpty && !saving && !draft.checked.isEmpty
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    @ViewBuilder
    private var content: some View {
        Form {
            headerSection
            primaryFieldsSection
            ratingMoodSection
            creditsSection
            artworkSection
            bulkActionsSection
            if let error {
                Section {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
        }
        .navigationTitle(L("Edit tags"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? L("Saving…") : L("Save")) {
                    Task { await save() }
                }
                .disabled(!canSave)
            }
        }
        .overlay {
            if let saveProgress {
                ProgressView("\(L("Saving")) \(saveProgress.completed)/\(saveProgress.total)…")
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.md)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .task { await load() }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) {
                        applyPickedArtwork(data)
                    }
                } catch {
                    self.error = error.localizedDescription
                }
                selectedPhoto = nil
            }
        }
        .sheet(isPresented: $showsOnlineArtwork) {
            NavigationStack {
                SongOnlineArtworkSheet(
                    initialAlbum: draft.album.nonBlank ?? album?.title ?? songs.first?.album ?? "",
                    initialArtist: draft.artist.nonBlank ?? album?.artist ?? songs.first?.artist ?? "",
                    initialYear: TagReader.year(draft.year) ?? album?.year ?? songs.first?.year ?? 0
                ) { data in
                    applyPickedArtwork(data)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Cancel")) { showsOnlineArtwork = false }
                    }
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
            defaultFilename: Self.exportArtworkFilename(
                title: draft.album.nonBlank ?? album?.title ?? songs.first?.album ?? "Album",
                data: displayedArtworkData
            )
        ) { result in
            if case .failure(let err) = result, (err as NSError).code != NSUserCancelledError {
                self.error = err.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var headerSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(album?.title ?? songs.first?.album ?? L("Selected tracks"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(songs.count) \(songs.count == 1 ? L("song") : L("songs"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !draft.checked.isEmpty {
                    Text("\(draft.checked.count) \(L("selected"))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.primary)
                }
            }
        } footer: {
            Text(L("Only checked fields will be applied to all selected songs. Unchecked fields keep each song's current value."))
        }
    }

    @ViewBuilder
    private var primaryFieldsSection: some View {
        Section(L("General")) {
            checkedTextRow(
                field: .title,
                label: L("Title"),
                placeholder: mixedPlaceholder(.title, fallback: L("Title")),
                text: checkedTextBinding(.title, get: { draft.title }, set: { draft.title = $0 })
            )
            checkedTextRow(
                field: .artist,
                label: L("Artist"),
                placeholder: mixedPlaceholder(.artist, fallback: L("Artist")),
                text: checkedTextBinding(.artist, get: { draft.artist }, set: { draft.artist = $0 })
            )
            checkedTextRow(
                field: .albumArtist,
                label: L("Album Artist"),
                placeholder: mixedPlaceholder(.albumArtist, fallback: L("Album Artist")),
                text: checkedTextBinding(.albumArtist, get: { draft.albumArtist }, set: { draft.albumArtist = $0 })
            )
            checkedTextRow(
                field: .album,
                label: L("Album"),
                placeholder: mixedPlaceholder(.album, fallback: L("Album")),
                text: checkedTextBinding(.album, get: { draft.album }, set: { draft.album = $0 })
            )
            checkedTextRow(
                field: .year,
                label: L("Year"),
                placeholder: mixedPlaceholder(.year, fallback: "2019 / 2019-05-17"),
                text: checkedTextBinding(.year, get: { draft.year }, set: { draft.year = $0 }),
                keyboard: .numbersAndPunctuation
            )
            checkedTextRow(
                field: .genre,
                label: L("Genre"),
                placeholder: mixedPlaceholder(.genre, fallback: L("Genre (separate several with ;)")),
                text: checkedTextBinding(.genre, get: { draft.genre }, set: { draft.genre = $0 })
            )

            // Track # and Total
            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .trackNumber)
                Text(L("Track #")).foregroundStyle(.secondary)
                Spacer()
                TextField(draft.trackNumberMixed ? L("Mixed") : "#", text: Binding(
                    get: { draft.trackNumber },
                    set: {
                        draft.trackNumber = $0
                        draft.trackNumberMixed = false
                        draft.checked.insert(.trackNumber)
                        mixedFields.remove(.trackNumber)
                    }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                Text("/").foregroundStyle(.secondary)
                TextField(draft.trackTotalMixed ? L("Mixed") : L("Total"), text: Binding(
                    get: { draft.trackTotal },
                    set: {
                        draft.trackTotal = $0
                        draft.trackTotalMixed = false
                        draft.checked.insert(.trackNumber)
                        mixedFields.remove(.trackNumber)
                    }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
            }

            // Disc # and Total
            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .discNumber)
                Text(L("Disc #")).foregroundStyle(.secondary)
                Spacer()
                TextField(draft.discNumberMixed ? L("Mixed") : "#", text: Binding(
                    get: { draft.discNumber },
                    set: {
                        draft.discNumber = $0
                        draft.discNumberMixed = false
                        draft.checked.insert(.discNumber)
                        mixedFields.remove(.discNumber)
                    }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                Text("/").foregroundStyle(.secondary)
                TextField(draft.discTotalMixed ? L("Mixed") : L("Total"), text: Binding(
                    get: { draft.discTotal },
                    set: {
                        draft.discTotal = $0
                        draft.discTotalMixed = false
                        draft.checked.insert(.discNumber)
                        mixedFields.remove(.discNumber)
                    }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
            }
        }
    }

    @ViewBuilder
    private var ratingMoodSection: some View {
        Section(L("Rating & Mood")) {
            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .rating)
                Picker(L("Rating"), selection: Binding(
                    get: { draft.rating },
                    set: {
                        draft.rating = $0
                        draft.checked.insert(.rating)
                        mixedFields.remove(.rating)
                    }
                )) {
                    Text(mixedFields.contains(.rating) ? L("Mixed (keep)") : L("Unrated"))
                        .tag(Optional<Int>.none)
                    ForEach(1...5, id: \.self) { stars in
                        Text(String(repeating: "★", count: stars)).tag(Optional(stars))
                    }
                }
            }

            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .mood)
                Text(L("Mood")).foregroundStyle(.secondary)
                TextField(
                    mixedPlaceholder(.mood, fallback: L("Mood")),
                    text: checkedTextBinding(.mood, get: { draft.mood }, set: { draft.mood = $0 })
                )
                .multilineTextAlignment(.trailing)
                Menu {
                    ForEach(Self.moodPresets, id: \.self) { preset in
                        Button(preset) {
                            draft.mood = preset
                            draft.checked.insert(.mood)
                            mixedFields.remove(.mood)
                        }
                    }
                    if !draft.mood.isEmpty || draft.checked.contains(.mood) {
                        Divider()
                        Button(L("Clear"), role: .destructive) {
                            draft.mood = ""
                            draft.checked.insert(.mood)
                            mixedFields.remove(.mood)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            checkedTextRow(
                field: .bpm,
                label: "BPM",
                placeholder: mixedPlaceholder(.bpm, fallback: "BPM"),
                text: checkedTextBinding(.bpm, get: { draft.bpm }, set: { draft.bpm = $0 }),
                keyboard: .numberPad
            )

            // Tri-state Part of a compilation
            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .compilation)
                Picker(L("Part of a compilation"), selection: Binding(
                    get: { draft.compilation },
                    set: {
                        draft.compilation = $0
                        if $0 != .mixed {
                            draft.checked.insert(.compilation)
                            mixedFields.remove(.compilation)
                        }
                    }
                )) {
                    if draft.compilation == .mixed {
                        Text("[-] " + L("Mixed")).tag(CompilationState.mixed)
                    }
                    Text(L("No")).tag(CompilationState.no)
                    Text(L("Yes")).tag(CompilationState.yes)
                }
            }
        }
    }

    @ViewBuilder
    private var creditsSection: some View {
        Section(L("Credits & Notes")) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Spacing.sm) {
                    checkboxButton(for: .comment)
                    Text(L("Comment")).font(.caption).foregroundStyle(.secondary)
                    if mixedFields.contains(.comment) && draft.comment.isEmpty {
                        Text("· " + L("Mixed values")).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                TextEditor(text: checkedTextBinding(.comment, get: { draft.comment }, set: { draft.comment = $0 }))
                    .frame(minHeight: 72)
            }

            checkedTextRow(
                field: .composer,
                label: L("Composer"),
                placeholder: mixedPlaceholder(.composer, fallback: L("Composer")),
                text: checkedTextBinding(.composer, get: { draft.composer }, set: { draft.composer = $0 })
            )
            checkedTextRow(
                field: .originalArtist,
                label: L("Orig. Artist"),
                placeholder: mixedPlaceholder(.originalArtist, fallback: L("Orig. Artist")),
                text: checkedTextBinding(.originalArtist, get: { draft.originalArtist }, set: { draft.originalArtist = $0 })
            )
            checkedTextRow(
                field: .copyright,
                label: L("Copyright"),
                placeholder: mixedPlaceholder(.copyright, fallback: L("Copyright")),
                text: checkedTextBinding(.copyright, get: { draft.copyright }, set: { draft.copyright = $0 })
            )

            // URL with Safari preview button
            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .url)
                Text(L("URL")).foregroundStyle(.secondary)
                TextField(
                    mixedPlaceholder(.url, fallback: "https://"),
                    text: checkedTextBinding(.url, get: { draft.url }, set: { draft.url = $0 })
                )
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                if let parsed = URL(string: draft.url.trimmed), let scheme = parsed.scheme, !scheme.isEmpty {
                    Button {
                        openURL(parsed)
                    } label: {
                        Image(systemName: "safari")
                            .foregroundStyle(palette.primary)
                    }
                    .buttonStyle(.borderless)
                }
            }

            checkedTextRow(
                field: .encodedBy,
                label: L("Encoded by"),
                placeholder: mixedPlaceholder(.encodedBy, fallback: L("Encoded by")),
                text: checkedTextBinding(.encodedBy, get: { draft.encodedBy }, set: { draft.encodedBy = $0 })
            )
        }
    }

    @ViewBuilder
    private var artworkSection: some View {
        Section {
            HStack(spacing: Spacing.sm) {
                checkboxButton(for: .artwork)
                Text(L("Art")).font(.subheadline.weight(.medium))
                Spacer()
                if draft.removeArtwork {
                    Text(L("Will remove")).font(.caption).foregroundStyle(.red)
                } else if let info = pickedArtworkInfo {
                    Text(info).font(.caption).foregroundStyle(palette.primary)
                } else if mixedArtworkCount > 1 {
                    Text("\(L("Mixed")) (\(tracksWithArtworkCount)/\(songs.count))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let info = existingArtworkInfo {
                    Text(info).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(L("None")).font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: Spacing.md) {
                Group {
                    if let image = displayedArtwork {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Color.secondary.opacity(0.14)
                            Image(systemName: draft.removeArtwork ? "photo.badge.minus" : "photo")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Menu {
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            Label(L("Choose from Photos"), systemImage: "photo.on.rectangle")
                        }
                        Button {
                            importingImageFile = true
                        } label: {
                            Label(L("Import from Files"), systemImage: "folder")
                        }
                        Button {
                            showsOnlineArtwork = true
                        } label: {
                            Label(L("Search online"), systemImage: "magnifyingglass")
                        }
                    } label: {
                        Label(L("Add"), systemImage: "plus.circle")
                            .font(.subheadline.weight(.medium))
                    }

                    if displayedArtworkData != nil {
                        Button {
                            exportingArtwork = true
                        } label: {
                            Label(L("Save to File"), systemImage: "square.and.arrow.down")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    }

                    if draft.pickedArtworkData != nil {
                        Button {
                            draft.pickedArtworkData = nil
                            pickedArtworkPreview = nil
                            pickedArtworkInfo = nil
                            draft.removeArtwork = false
                        } label: {
                            Label(L("Undo cover change"), systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    } else if !draft.removeArtwork && tracksWithArtworkCount > 0 {
                        Button(role: .destructive) {
                            draft.removeArtwork = true
                            draft.checked.insert(.artwork)
                        } label: {
                            Label(L("Remove"), systemImage: "trash")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    } else if draft.removeArtwork {
                        Button {
                            draft.removeArtwork = false
                        } label: {
                            Label(L("Keep current cover"), systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(L("Art"))
        }
    }

    @ViewBuilder
    private var bulkActionsSection: some View {
        Section {
            HStack(spacing: Spacing.sm) {
                Button {
                    checkAll()
                } label: {
                    Text(L("Check All"))
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    uncheckAll()
                } label: {
                    Text(L("Uncheck All"))
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    clearAll()
                } label: {
                    Text(L("Clear All"))
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Bulk Actions

    private func checkAll() {
        error = nil
        draft.checked = Set(Field.allCases)
        mixedFields.removeAll()
        draft.trackNumberMixed = false
        draft.trackTotalMixed = false
        draft.discNumberMixed = false
        draft.discTotalMixed = false
        if draft.compilation == .mixed {
            draft.compilation = .no
        }
    }

    private func uncheckAll() {
        error = nil
        draft.checked.removeAll()
    }

    private func clearAll() {
        error = nil
        draft = Draft(
            checked: Set(Field.allCases),
            compilation: .no,
            removeArtwork: true
        )
        pickedArtworkPreview = nil
        pickedArtworkInfo = nil
        mixedFields.removeAll()
    }

    // MARK: - Row Helpers

    @ViewBuilder
    private func checkboxButton(for field: Field) -> some View {
        let isChecked = draft.checked.contains(field)
        Button {
            if isChecked {
                draft.checked.remove(field)
            } else {
                draft.checked.insert(field)
                mixedFields.remove(field)
                if field == .trackNumber {
                    draft.trackNumberMixed = false
                    draft.trackTotalMixed = false
                } else if field == .discNumber {
                    draft.discNumberMixed = false
                    draft.discTotalMixed = false
                } else if field == .compilation && draft.compilation == .mixed {
                    draft.compilation = .no
                }
            }
        } label: {
            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                .font(.title3)
                .foregroundStyle(isChecked ? palette.primary : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isChecked ? L("Uncheck field") : L("Check field"))
    }

    @ViewBuilder
    private func checkedTextRow(
        field: Field,
        label: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        HStack(spacing: Spacing.sm) {
            checkboxButton(for: field)
            Text(label).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
        }
    }

    private func checkedTextBinding(_ field: Field, get: @escaping () -> String, set: @escaping (String) -> Void) -> Binding<String> {
        Binding(
            get: get,
            set: { newValue in
                set(newValue)
                draft.checked.insert(field)
                mixedFields.remove(field)
            }
        )
    }

    private func mixedPlaceholder(_ field: Field, fallback: String) -> String {
        mixedFields.contains(field) ? L("Mixed values") : fallback
    }

    // MARK: - Request Builder (Tested)

    static func buildRequest(from draft: Draft) throws -> TagWriteRequest? {
        guard !draft.checked.isEmpty else { return nil }
        var request = TagWriteRequest()

        func applyText(_ field: Field, value: String, assign: (String) -> Void, clear: () -> Void) {
            guard draft.checked.contains(field) else { return }
            let trimmed = value.trimmed
            if trimmed.isEmpty { clear() } else { assign(trimmed) }
        }

        applyText(.title, value: draft.title, assign: { request.title = $0 }, clear: { request.clearTitle = true })
        applyText(.artist, value: draft.artist, assign: { request.artist = $0 }, clear: { request.clearArtist = true })
        applyText(.albumArtist, value: draft.albumArtist, assign: { request.albumArtist = $0 }, clear: { request.clearAlbumArtist = true })
        applyText(.album, value: draft.album, assign: { request.album = $0 }, clear: { request.clearAlbum = true })
        applyText(.genre, value: draft.genre, assign: { request.genre = $0 }, clear: { request.clearGenre = true })
        applyText(.composer, value: draft.composer, assign: { request.composer = $0 }, clear: { request.clearComposer = true })

        if draft.checked.contains(.year) {
            let trimmed = draft.year.trimmed
            if trimmed.isEmpty {
                request.clearYear = true
            } else {
                guard let parsed = ReleaseDate.parse(trimmed) else {
                    throw SaveFailure.invalidYear(trimmed)
                }
                request.releaseDate = parsed.tagValue
            }
        }

        if draft.checked.contains(.trackNumber) {
            let trimmedTrack = draft.trackNumber.trimmed
            if trimmedTrack.isEmpty {
                if !draft.trackNumberMixed { request.clearTrackNumber = true }
            } else {
                guard let number = Int(trimmedTrack), (1...65535).contains(number) else {
                    throw SaveFailure.invalidTrackNumber(trimmedTrack)
                }
                request.trackNumber = number
            }

            let trimmedTotal = draft.trackTotal.trimmed
            if trimmedTotal.isEmpty {
                if !draft.trackTotalMixed { request.clearTrackTotal = true }
            } else {
                guard let total = Int(trimmedTotal), (1...65535).contains(total) else {
                    throw SaveFailure.invalidTrackTotal(trimmedTotal)
                }
                request.trackTotal = total
            }
        }

        if draft.checked.contains(.discNumber) {
            let trimmedDisc = draft.discNumber.trimmed
            if trimmedDisc.isEmpty {
                if !draft.discNumberMixed { request.clearDiscNumber = true }
            } else {
                guard let number = Int(trimmedDisc), (1...65535).contains(number) else {
                    throw SaveFailure.invalidDiscNumber(trimmedDisc)
                }
                request.discNumber = number
            }

            let trimmedTotal = draft.discTotal.trimmed
            if trimmedTotal.isEmpty {
                if !draft.discTotalMixed { request.clearDiscTotal = true }
            } else {
                guard let total = Int(trimmedTotal), (1...65535).contains(total) else {
                    throw SaveFailure.invalidDiscTotal(trimmedTotal)
                }
                request.discTotal = total
            }
        }

        if draft.checked.contains(.rating) {
            if let rating = draft.rating {
                request.rating = rating
            } else {
                request.clearRating = true
            }
        }

        if draft.checked.contains(.mood) {
            request.extended[.mood] = draft.mood.trimmed
        }

        if draft.checked.contains(.bpm) {
            let trimmed = draft.bpm.trimmed
            if trimmed.isEmpty {
                request.clearBpm = true
            } else {
                guard let tempo = Int(trimmed), plausibleBpm.contains(tempo) else {
                    throw SaveFailure.invalidBpm(trimmed)
                }
                request.bpm = tempo
            }
        }

        if draft.checked.contains(.compilation) {
            switch draft.compilation {
            case .yes: request.isCompilation = true
            case .no: request.isCompilation = false
            case .mixed: break
            }
        }

        if draft.checked.contains(.comment) { request.extended[.comment] = draft.comment.trimmed }
        if draft.checked.contains(.originalArtist) { request.extended[.originalArtist] = draft.originalArtist.trimmed }
        if draft.checked.contains(.copyright) { request.extended[.copyright] = draft.copyright.trimmed }
        if draft.checked.contains(.url) { request.extended[.url] = draft.url.trimmed }
        if draft.checked.contains(.encodedBy) { request.extended[.encodedBy] = draft.encodedBy.trimmed }

        if draft.checked.contains(.artwork) {
            if let picked = draft.pickedArtworkData {
                request.artwork = picked
            } else if draft.removeArtwork {
                request.clearArtwork = true
            } else if let existing = draft.existingArtworkData {
                request.artwork = existing
            } else {
                request.clearArtwork = true
            }
        }

        return request.hasChanges ? request : nil
    }

    // MARK: - Loading & Saving

    private struct LoadedSummary {
        var draft: Draft
        var mixedFields: Set<Field>
        var existingArtworkPreview: UIImage?
        var existingArtworkInfo: String?
        var mixedArtworkCount: Int
        var tracksWithArtworkCount: Int
    }

    private func load() async {
        let urls = songs.map(\.url)
        let summary = await Task.detached(priority: .utility) { () -> LoadedSummary in
            var tagsList: [FileTags] = []
            tagsList.reserveCapacity(urls.count)
            var uniqueArtworkHashes = Set<Int>()
            var firstArtwork: Data?
            var artCount = 0

            for url in urls {
                let tags = TagReader.read(url)
                tagsList.append(tags)
                if let data = TagReader.artwork(url), !data.isEmpty {
                    artCount += 1
                    uniqueArtworkHashes.insert(data.hashValue)
                    if firstArtwork == nil { firstArtwork = data }
                } else {
                    uniqueArtworkHashes.insert(0)
                }
            }

            func resolveString(_ extract: (FileTags) -> String?) -> (value: String, mixed: Bool) {
                let values = tagsList.map { (extract($0) ?? "").trimmed }
                guard let first = values.first else { return ("", false) }
                if values.allSatisfy({ $0 == first }) { return (first, false) }
                return ("", true)
            }

            func resolveInt(_ extract: (FileTags) -> Int?) -> (value: Int?, mixed: Bool) {
                let values = tagsList.map(extract)
                guard let first = values.first else { return (nil, false) }
                if values.allSatisfy({ $0 == first }) { return (first, false) }
                return (nil, true)
            }

            var d = Draft()
            var mixed: Set<Field> = []

            let titleRes = resolveString(\.title); d.title = titleRes.value; if titleRes.mixed { mixed.insert(.title) }
            let artistRes = resolveString(\.artist); d.artist = artistRes.value; if artistRes.mixed { mixed.insert(.artist) }
            let albumArtistRes = resolveString(\.albumArtist); d.albumArtist = albumArtistRes.value; if albumArtistRes.mixed { mixed.insert(.albumArtist) }
            let albumRes = resolveString(\.album); d.album = albumRes.value; if albumRes.mixed { mixed.insert(.album) }
            let yearRes = resolveString(\.dateText); d.year = yearRes.value; if yearRes.mixed { mixed.insert(.year) }
            let genreRes = resolveString { Genres.join($0.genres) }; d.genre = genreRes.value; if genreRes.mixed { mixed.insert(.genre) }

            let trkRes = resolveInt(\.trackNumber); d.trackNumber = trkRes.value.map(String.init) ?? ""; d.trackNumberMixed = trkRes.mixed
            let trkTotRes = resolveInt(\.trackTotal); d.trackTotal = trkTotRes.value.map(String.init) ?? ""; d.trackTotalMixed = trkTotRes.mixed
            if trkRes.mixed || trkTotRes.mixed { mixed.insert(.trackNumber) }

            let dscRes = resolveInt(\.discNumber); d.discNumber = dscRes.value.map(String.init) ?? ""; d.discNumberMixed = dscRes.mixed
            let dscTotRes = resolveInt(\.discTotal); d.discTotal = dscTotRes.value.map(String.init) ?? ""; d.discTotalMixed = dscTotRes.mixed
            if dscRes.mixed || dscTotRes.mixed { mixed.insert(.discNumber) }

            let ratingRes = resolveInt(\.rating); d.rating = ratingRes.value; if ratingRes.mixed { mixed.insert(.rating) }
            let moodRes = resolveString { $0.extended[.mood] }; d.mood = moodRes.value; if moodRes.mixed { mixed.insert(.mood) }
            let bpmRes = resolveString(\.bpmText); d.bpm = bpmRes.value; if bpmRes.mixed { mixed.insert(.bpm) }

            let compValues = tagsList.map(\.isCompilation)
            if let firstComp = compValues.first, compValues.allSatisfy({ $0 == firstComp }) {
                d.compilation = firstComp ? .yes : .no
            } else {
                d.compilation = .mixed
                mixed.insert(.compilation)
            }

            let commentRes = resolveString { $0.extended[.comment] }; d.comment = commentRes.value; if commentRes.mixed { mixed.insert(.comment) }
            let composerRes = resolveString(\.composer); d.composer = composerRes.value; if composerRes.mixed { mixed.insert(.composer) }
            let origRes = resolveString { $0.extended[.originalArtist] }; d.originalArtist = origRes.value; if origRes.mixed { mixed.insert(.originalArtist) }
            let copyRes = resolveString { $0.extended[.copyright] }; d.copyright = copyRes.value; if copyRes.mixed { mixed.insert(.copyright) }
            let urlRes = resolveString { $0.extended[.url] }; d.url = urlRes.value; if urlRes.mixed { mixed.insert(.url) }
            let encRes = resolveString { $0.extended[.encodedBy] }; d.encodedBy = encRes.value; if encRes.mixed { mixed.insert(.encodedBy) }

            let artMixedCount = uniqueArtworkHashes.count
            if artMixedCount == 1, let commonArt = firstArtwork {
                d.existingArtworkData = commonArt
            } else if artMixedCount > 1 {
                mixed.insert(.artwork)
            }
            let previewImg = firstArtwork.flatMap { ArtworkImageFacts.thumbnail($0, maxPixels: 400) }.map { UIImage(cgImage: $0) }
            let artInfo = firstArtwork.flatMap(Self.artworkSummary)

            return LoadedSummary(
                draft: d,
                mixedFields: mixed,
                existingArtworkPreview: previewImg,
                existingArtworkInfo: artInfo,
                mixedArtworkCount: artMixedCount,
                tracksWithArtworkCount: artCount
            )
        }.value

        guard !Task.isCancelled else { return }
        draft = summary.draft
        mixedFields = summary.mixedFields
        existingArtworkPreview = summary.existingArtworkPreview
        existingArtworkInfo = summary.existingArtworkInfo
        mixedArtworkCount = summary.mixedArtworkCount
        tracksWithArtworkCount = summary.tracksWithArtworkCount
        loaded = true
    }

    private func save() async {
        let request: TagWriteRequest
        do {
            guard let built = try Self.buildRequest(from: draft) else { return }
            request = built
        } catch {
            self.error = error.localizedDescription
            return
        }

        saving = true
        error = nil
        let urls = songs.map(\.url)
        saveProgress = (0, urls.count)

        var failures: [String] = []
        for (index, url) in urls.enumerated() {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try TagWriter.write(request, to: url)
                }.value
                ArtworkLoader.shared.forget(path: url.path)
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
            saveProgress = (index + 1, urls.count)
        }

        library.scan()
        saveProgress = nil
        saving = false

        if failures.isEmpty {
            dismiss()
        } else {
            self.error = failures.prefix(3).joined(separator: "\n")
        }
    }

    private func applyPickedArtwork(_ data: Data) {
        guard let cg = ArtworkImageFacts.thumbnail(data, maxPixels: 600) else {
            error = L("The selected image could not be decoded.")
            return
        }
        error = nil
        draft.removeArtwork = false
        draft.pickedArtworkData = data
        draft.checked.insert(.artwork)
        mixedFields.remove(.artwork)
        pickedArtworkPreview = UIImage(cgImage: cg)
        pickedArtworkInfo = Self.artworkSummary(data)
    }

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
}
