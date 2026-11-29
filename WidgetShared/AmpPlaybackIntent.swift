import AppIntents
import Foundation

enum AmpWidgetCommand: String, AppEnum {
    case toggle, previous, next
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Playback"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .toggle: "Play / Pause", .previous: "Previous track", .next: "Next track"
    ]
}

/// AudioPlaybackIntent executes in the containing audio app, without foregrounding its UI.
struct AmpPlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Control amp"
    static var openAppWhenRun: Bool = false
    @Parameter(title: "Action") var command: AmpWidgetCommand
    init() { command = .toggle }
    init(command: AmpWidgetCommand) { self.command = command }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !AMP_WIDGET_EXTENSION
        LifecycleLog.record("widget playback intent command=\(command.rawValue) foregroundRequested=false")
        guard AppServices.shared.databaseOpenError == nil else { throw PlaybackIntentError.libraryUnavailable }
        let player = AppServices.shared.player
        for _ in 0..<200 {
            if player.restoreFinished { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard player.restoreFinished else {
            LifecycleLog.record("widget playback intent restore timeout command=\(command.rawValue)")
            throw PlaybackIntentError.restoreTimedOut
        }
        guard player.state.currentSong != nil else {
            player.refreshSystemPlayback()
            throw PlaybackIntentError.noTrack
        }
        switch command {
        case .toggle: player.togglePlayPause()
        case .previous: player.skipToPreviousItem()
        case .next: player.skipNext()
        }
        // Do not request PlayerLaunchSignal or navigate: this is background playback only.
        player.refreshSystemPlayback()
        #endif
        return .result()
    }
}

private enum PlaybackIntentError: LocalizedError {
    case restoreTimedOut, libraryUnavailable, noTrack
    var errorDescription: String? {
        switch self {
        case .noTrack: "There is no saved track to control. Choose a song in amp first."
        case .restoreTimedOut: "amp is still restoring playback. Try the control again."
        case .libraryUnavailable: "amp couldn't open the saved library. Open amp to retry recovery."
        }
    }
}
