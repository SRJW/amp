#if DEBUG
import SwiftUI
import AVFoundation
import UIKit

/// Native automation exercises production controls without a music import or network request.
struct InteractionProbeView: View {
    let page: String
    @Environment(AppRouter.self) private var router
    @State private var query = ""
    @State private var showsSearch = false
    @State private var chrome: LibraryChromeState = {
        let state = LibraryChromeState()
        state.tracksScroll = true
        return state
    }()

    var body: some View {
        @Bindable var router = router
        Group {
            if page == "background-settings" {
                NavigationStack { SettingsDestinationView(page: .playerBackground) }
            } else if page == "whats-new" {
                WhatsNewInteractionProbe()
            } else if page == "updates-library" {
                UpdateLibraryInteractionProbe()
            } else if page == "introduction" {
                IntroductionInteractionProbe()
            } else if page == "player" || page == "player-reduced-motion" || page == "player-artwork" || page == "player-light" || page == "player-dark" {
                PlayerInteractionProbe(reduceMotion: page == "player-reduced-motion", withArtwork: page == "player-artwork",
                                       forcedTheme: page == "player-light" ? .light : page == "player-dark" ? .dark : nil)
            } else if page == "songs" || page == "songs-reveal" || page == "artist" || page.hasPrefix("songs-alphabet") {
                SongsInteractionProbe(showArtist: page == "artist", denseAlphabet: page.hasPrefix("songs-alphabet"), lightMode: page == "songs-alphabet-light")
            } else if page == "search" {
                Button("Open search") { router.showsSearch = true }
                    .accessibilityIdentifier("openSearchProbe")
                    .sheet(isPresented: $router.showsSearch) { SearchView() }
            } else if page == "browse" {
                NavigationStack {
                    LibraryBrowseScrollView(title: "Albums", query: $query, showsSearch: $showsSearch) {
                        Text("Sort by title").accessibilityIdentifier("sortProbe")
                    } content: {
                        LazyVStack { ForEach(0..<100) { Text("Album \($0)").frame(height: 60) } }
                    }
                }.environment(chrome).environment(\.artworkSection, router.section)
            } else if page == "tools" {
                NavigationStack {
                    ToolView(tool: .autoFixTags).tracksLibraryScrolling(usesUIKit: true)
                        .overlay(alignment: .bottom) {
                            Text(String(format: "%.2f", Double(chrome.fraction))).accessibilityIdentifier("chromeFraction")
                        }
                }.environment(chrome).environment(\.artworkSection, router.section)
            } else if page == "animated-covers" {
                #if AMP_ANIMATED_ART
                NavigationStack { AnimatedArtworkView() }
                #endif
            } else {
                NavigationStack { TransitionStudioRow(collection: .album(42)) }
            }
        }
    }
}

private struct WhatsNewInteractionProbe: View {
    @State private var presented = true
    var body: some View {
        Text("What's new dismissed").sheet(isPresented: $presented) {
            WhatsNewSheet(tag: AppBuildVersion.release(in: Bundle.main.infoDictionary ?? [:]) ?? "v1.1.0") {
                presented = false
            }
        }
    }
}

private struct UpdateLibraryInteractionProbe: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @State private var checker: ReleaseChecker?

    var body: some View {
        Group {
            if let checker { RootView(releases: checker) }
            else { ProgressView() }
        }
        .task {
            guard checker == nil else { return }
            settings.introductionCompleted = true
            router.activate(.library)
            let defaults = UserDefaults(suiteName: "amp-update-probe." + UUID().uuidString)!
            let release = AppRelease(id: 999, tag_name: "v999.0.0", name: "Library update fixture", body: "Automatic update from Library",
                                     html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/v999.0.0")!,
                                     draft: false, prerelease: true,
                                     assets: [.init(name: "amp.ipa", browser_download_url: URL(string: "https://github.com/SRJW/amp/releases/download/v999.0.0/amp.ipa")!)])
            checker = ReleaseChecker(client: UpdateProbeHTTP(payload: try! JSONEncoder().encode([release])),
                                     installed: "v1.0.0", defaults: defaults, animated: false, automaticChecksEnabled: true)
        }
    }
}

private struct UpdateProbeHTTP: HTTPClient {
    let payload: Data
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

private struct IntroductionInteractionProbe: View {
    @Environment(AppSettings.self) private var settings
    @State private var ready = false
    var body: some View {
        ZStack {
            if ready {
                if settings.introductionCompleted { Text("Introduction completed").accessibilityIdentifier("introductionFinished") }
                else { IntroductionView(firstLaunch: true) }
            } else { ProgressView() }
        }.task {
            guard !ready else { return }
            settings.introductionCompleted = false; ready = true
        }
    }
}

/// Uses the real root, mini player, presentation and transport. A local silent track
/// removes imports, network access, artwork availability and audio fixtures as prerequisites.
private struct PlayerInteractionProbe: View {
    let reduceMotion: Bool
    var withArtwork = false
    var forcedTheme: ThemeChoice? = nil
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @State private var ready = false
    @State private var failure: String?

    var body: some View {
        Group {
            if ready { RootView() }
            else if let failure { Text(failure).accessibilityIdentifier("playerProbeFailure") }
            else { ProgressView() }
        }
        .environment(\.playerReduceMotion, reduceMotion)
        .task {
            guard !ready else { return }
            settings.introductionCompleted = true
            if let forcedTheme { settings.useCustomTheme(nil); settings.theme = forcedTheme }
            router.showsNowPlaying = false
            // The controller restores persisted playback asynchronously on launch.
            for _ in 0..<100 {
                if player.restoreFinished { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard player.restoreFinished else { failure = "Playback restore did not finish"; return }
            do {
                try FileManager.default.createDirectory(at: LibraryPaths.musicFolder, withIntermediateDirectories: true)
                let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
                buffer.frameLength = buffer.frameCapacity
                for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][frame] = 0 }
                var songs: [Song] = []
                for index in 0..<2 {
                    let name = withArtwork ? "player-cover-probe-\(index).m4a" : "player-interaction-probe.wav"
                    let url = LibraryPaths.musicFolder.appendingPathComponent(name)
                    if withArtwork || index == 0 {
                        let settings: [String: Any] = withArtwork
                            ? [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44_100.0,
                               AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16]
                            : format.settings
                        // Close the file before adding tags or starting playback.
                        do {
                            let file = try AVAudioFile(forWriting: url, settings: settings)
                            for _ in 0..<120 { try file.write(from: buffer) }
                        }
                        if withArtwork {
                            let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
                                (index == 0 ? UIColor.red : UIColor.blue).setFill()
                                context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
                            }
                            var edit = TagWriteRequest(); edit.artwork = image.pngData()
                            try TagWriter.write(edit, to: url)
                            ArtworkLoader.shared.forget(path: url.path)
                            _ = await ArtworkLoader.shared.image(for: url, maxPixels: 1600)
                            _ = await LyricsPaletteCache.shared.palette(for: url)
                        }
                    }
                    songs.append(Song(id: Int64(-9001 - index),
                        title: index == 0 ? "Player presentation regression" : "Second player track",
                        artist: "Local fixture", album: withArtwork ? "Colour cover fixture" : "No artwork",
                        durationMs: 120_000, path: name))
                }
                player.playSongs(songs)
                ready = true
            } catch { failure = error.localizedDescription }
        }
    }
}
/// A real, owned-file library fixture for search persistence, selection and confirmed deletion.
private struct SongsInteractionProbe: View {
    var showArtist = false
    var denseAlphabet = false
    var lightMode = false
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @State private var ready = false
    @State private var failure: String?

    var body: some View {
        Group {
            if ready { RootView() }
            else if let failure { Text(failure).accessibilityIdentifier("songsProbeFailure") }
            else { ProgressView() }
        }
        .task {
            guard !ready else { return }
            settings.introductionCompleted = true
            settings.theme = lightMode ? .light : .dark
            for _ in 0..<100 {
                if player.restoreFinished { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard player.restoreFinished else { failure = "Playback restore did not finish"; return }
            player.pause()
            // Finish the launch scan before constructing the complete owned-file fixture.
            // Otherwise an older directory snapshot can overwrite the fixture's final scan.
            for _ in 0..<200 {
                if !library.isScanning { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !library.isScanning else { failure = "Initial library scan did not finish"; return }
            do {
                let folder = LibraryPaths.musicFolder.appendingPathComponent("__songs-ui-fixture", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
                buffer.frameLength = buffer.frameCapacity
                for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][frame] = 0 }
                for name in ["History fixture one", "History fixture two"] {
                    let url = folder.appendingPathComponent(name + ".m4a")
                    do {
                        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatAppleLossless,
                            AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16])
                        try file.write(from: buffer); try file.write(from: buffer)
                    }
                    var tags = TagWriteRequest()
                    tags.title = name; tags.artist = "Fixture artist"; tags.album = "Fixture album"
                    tags.genre = name == "History fixture one" ? "Jazz" : "Rock"
                    try TagWriter.write(tags, to: url)
                }
                // All library tests share one complete fixture; no launch mode deletes
                // another case's offscreen targets while the library is being scanned.
                if denseAlphabet {
                    for prefix in Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init) + ["0"] {
                        let title = prefix + " alphabet fixture"
                        let url = folder.appendingPathComponent(title + ".m4a")
                        if !FileManager.default.fileExists(atPath: url.path) {
                            try FileManager.default.copyItem(at: folder.appendingPathComponent("History fixture two.m4a"), to: url)
                            var tags = TagWriteRequest(); tags.title = title
                            try TagWriter.write(tags, to: url)
                        }
                    }
                }
                do {
                    for index in 0..<32 {
                        let url = folder.appendingPathComponent(String(format: "Y scroll fixture %02d.m4a", index))
                        if !FileManager.default.fileExists(atPath: url.path) {
                            try FileManager.default.copyItem(at: folder.appendingPathComponent("History fixture one.m4a"), to: url)
                            var tags = TagWriteRequest(); tags.title = String(format: "Y scroll fixture %02d", index)
                            try TagWriter.write(tags, to: url)
                        }
                    }
                    let url = folder.appendingPathComponent("ZZZ offscreen song.m4a")
                    do {
                        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatAppleLossless,
                            AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16])
                        for _ in 0..<120 { try file.write(from: buffer) }
                    }
                    var tags = TagWriteRequest(); tags.title = "ZZZ offscreen song"
                    try TagWriter.write(tags, to: url)
                    UserDefaults.standard.set(LibrarySort.title.rawValue, forKey: "library.songs.sort")
                }
                _ = try LibraryScanner(database: library.database).scan()
                if !(try library.database.playlists()).contains(where: { $0.name == "Songs UI playlist" }) {
                    _ = try library.database.createPlaylist(name: "Songs UI playlist")
                }
                library.reload()
                guard library.songs.contains(where: { $0.title == "ZZZ offscreen song" }),
                      library.songs.filter({ $0.title.hasPrefix("Y scroll fixture ") }).count == 32 else {
                    failure = "Incomplete songs fixture after scan: \(library.songs.count) songs"
                    return
                }
                if denseAlphabet, let song = library.songs.first(where: { $0.title == "ZZZ offscreen song" }) {
                    player.playSongs([song])
                    player.pause()
                }
                router.select(.library)
                if showArtist, let artist = library.artists.first(where: { $0.name == "Fixture artist" }) {
                    let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 700)).image { ctx in
                        UIColor(red: 0.22, green: 0.30, blue: 0.42, alpha: 1).setFill()
                        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 700))
                        for row in 0..<14 {
                            UIColor(white: row.isMultiple(of: 2) ? 0.8 : 0.3, alpha: 1).setFill()
                            ctx.fill(CGRect(x: 180, y: row * 50, width: 240, height: 25))
                        }
                    }
                    let photo = folder.appendingPathComponent("artist-motion.png")
                    try image.pngData()!.write(to: photo)
                    try library.database.setArtistArtwork(key: artist.artistKey, path: photo.path, source: "manual")
                    library.reload()
                    router.open(.artist(artist.id))
                } else { router.open(.allSongs) }
                ready = true
            } catch { failure = error.localizedDescription }
        }
    }
}
#endif
