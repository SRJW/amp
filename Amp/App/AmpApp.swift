import SwiftUI

@main
struct AmpApp: App {
    @UIApplicationDelegateAdaptor(AppLifecycleDiagnostics.self) private var lifecycleDiagnostics
    @State private var services = AppServices.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var playerLaunch = PlayerLaunchGate()

    var body: some Scene {
        WindowGroup {
            ThemedRoot { appContent }
                .environment(services.library)
                .environment(services.player)
                .environment(services.actions)
                .environment(services.mixes)
                .environment(services.search)
                .environment(services.router)
                .environment(services.settings)
                .environment(services.sound)
                .environment(services.lyrics)
                .environment(services.transfer)
                .environment(services.fixTags)
                .environment(services.artwork)
                .environment(services.transitions)
                .modifier(AppStatusBarAppearance(settings: services.settings, router: services.router))
                .onOpenURL { url in
                    logLifecycle("onOpenURL scheme=\(url.scheme ?? "nil") accepted=\(PlayerLaunchRequest(url: url) != nil)")
                    guard let request = PlayerLaunchRequest(url: url) else { return }
                    playerLaunch.request(request)
                    openRequestedPlayer()
                }
                .onReceive(NotificationCenter.default.publisher(for: PlayerLaunchSignal.notification)) { _ in
                    if PlayerLaunchSignal.consume() {
                        playerLaunch.request()
                        openRequestedPlayer()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: HomeScreenQuickActionManager.didRequestNotification)) { _ in
                    performPendingQuickAction()
                }
                .onContinueUserActivity("com.amp.nowplaying") { _ in
                    logLifecycle("onContinueUserActivity type=com.amp.nowplaying")
                    playerLaunch.request()
                    openRequestedPlayer()
                }
                .onContinueUserActivity("com.erhu.nowplaying") { _ in
                    playerLaunch.request()
                    openRequestedPlayer()
                }
                .userActivity("com.amp.nowplaying", isActive: services.player.state.currentSong != nil) { activity in
                    activity.title = services.player.state.currentSong?.title
                    activity.userInfo = services.player.state.currentSong.map { ["songID": $0.id] }
                    activity.targetContentIdentifier = services.player.state.currentSong.map { "amp.track.\($0.id)" }
                }
                .onChange(of: services.settings.language) { _, _ in
                    HomeScreenQuickActionManager.shared.refreshShortcutItems()
                }
                .onChange(of: services.player.restoreFinished, initial: true) { _, ready in
                    if ready {
                        openRequestedPlayer()
                        performPendingQuickAction()
                        services.player.refreshSystemPlayback()
                    }
                }
                .onChange(of: scenePhase, initial: true) { previous, phase in
                    logLifecycle(previous == phase ? "scenePhase initial=\(phase)" : "scenePhase \(previous) -> \(phase)")
                    if phase == .active {
                        HomeScreenQuickActionManager.shared.refreshShortcutItems()
                        if PlayerLaunchSignal.consume() { playerLaunch.request() }
                        openRequestedPlayer()
                        performPendingQuickAction()
                        services.player.refreshSystemPlayback()
                    } else if phase == .background {
                        HomeScreenQuickActionManager.shared.refreshShortcutItems()
                    }
                }
        }
    }

    private func performPendingQuickAction() {
        guard services.databaseOpenError == nil else { return }
        guard let action = HomeScreenQuickActionManager.shared.consumePending(restored: services.player.restoreFinished) else { return }
        logLifecycle("performPendingQuickAction action=\(action.rawValue)")
        switch action {
        case .shuffleAll:
            let songs = services.library.songs
            if !songs.isEmpty {
                services.player.setShuffleModeEnabled(true)
                services.player.playSongs(songs.shuffled(), startIndex: 0)
                services.router.openPlayer()
            } else {
                services.router.activate(.library)
            }
        case .search:
            services.router.activate(.search)
        case .favorites:
            services.router.activate(.library)
            services.router.open(.category(.favorites))
        case .wifiTransfer:
            services.router.open(.wifiTransfer)
        }
    }

    private func openRequestedPlayer() {
        guard services.databaseOpenError == nil else { return }
        guard let request = playerLaunch.take(restored: services.player.restoreFinished) else { return }
        logLifecycle("openRequestedPlayer consumed command=\(request.command?.rawValue ?? "none")")
        switch request.command {
        case .toggle: services.player.togglePlayPause()
        case .play: services.player.play()
        case .pause: services.player.pause()
        case .next: services.player.skipNext()
        case .previous: services.player.skipPrevious()
        case nil: break
        }
        if services.player.state.currentSong != nil { services.router.openPlayer() }
        logLifecycle("openRequestedPlayer completed")
    }

    private func logLifecycle(_ event: String) {
        LifecycleLog.record("\(event) restored=\(services.player.restoreFinished) songLoaded=\(services.player.state.currentSong != nil) playing=\(services.player.state.isPlaying) nowPlayingVisible=\(services.router.showsNowPlaying)")
    }

    @ViewBuilder private var appContent: some View {
        if let error = services.databaseOpenError {
            LibraryRecoveryView(error: error) {
                services = try AppServices.retryDatabase()
            }
        } else {
        #if DEBUG
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--amp-interaction-probe=") }),
           let page = argument.split(separator: "=").last {
            InteractionProbeView(page: String(page))
        } else { RootView() }
        #else
        RootView()
        #endif
        }
    }

}
