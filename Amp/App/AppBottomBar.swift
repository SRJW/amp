import SwiftUI
import UIKit

enum AppNavigationMetrics {
    static let duration = 0.3
    static let stripHeight: CGFloat = MiniPlayerMetrics.height
    static let buttonsHeight: CGFloat = 46
    static let horizontalInset: CGFloat = Spacing.gutter
    static let capsuleHeight: CGFloat = 54
    static let stripSpacing: CGFloat = 8
    static let compactHeight: CGFloat = MiniPlayerMetrics.compactHeight
    static let compactDiameter: CGFloat = 48
    static let compactGap: CGFloat = 10
    static let compactCornerRadius: CGFloat = MiniPlayerMetrics.compactCornerRadius
    static let selectionInset: CGFloat = 3
    static let selectionWidthFraction: CGFloat = 1.0 / 3.0
    static let selectionDuration = 0.30
    static let bottomPadding: CGFloat = Spacing.xs
    /// On Face ID devices (safeAreaBottom ≈ 34 pt), float the glass navigation capsule lower
    /// near the home indicator (~20 pt from the screen bottom) like iOS 26/27's floating tab bar,
    /// while keeping zero-inset devices safely above the bottom edge.
    static func effectiveBottomInset(_ safeAreaBottom: CGFloat) -> CGFloat {
        safeAreaBottom > 20 ? max(safeAreaBottom - 14, 14) : max(safeAreaBottom, 8)
    }
    static func centreY(height: CGFloat, safeAreaBottom: CGFloat) -> CGFloat {
        height - effectiveBottomInset(safeAreaBottom) - bottomPadding - buttonsHeight / 2
    }
    static let reservedHeight: CGFloat = stripHeight + buttonsHeight + 26
    static let compactReservedHeight: CGFloat = compactHeight + 18
    static let emptyTitle = "No song loaded"
    static let menuLabel = "Menu"
}

/// The same song strip and navigation controls are used by every app section and tool.
struct AppBottomBar: View {
    var showsButtons = true
    @Environment(\.appKeyboardVisible) private var keyboardVisible
    @Environment(\.appNavigationBottomInset) private var safeAreaBottom
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryChromeState.self) private var chrome
    @Environment(\.palette) private var palette

    var body: some View {
        let c: CGFloat = (!keyboardVisible && !showsButtons && router.presentedTool == nil) ? chrome.compactLevel : 0
        let pillHeight = AppNavigationMetrics.stripHeight + (AppNavigationMetrics.compactHeight - AppNavigationMetrics.stripHeight) * c
        let pillCorner = MiniPlayerMetrics.cornerRadius + (AppNavigationMetrics.compactCornerRadius - MiniPlayerMetrics.cornerRadius) * c
        let sideCompactOffset = (AppNavigationMetrics.compactDiameter + AppNavigationMetrics.compactGap) * c
        let baseBottom = AppNavigationMetrics.effectiveBottomInset(safeAreaBottom) + AppNavigationMetrics.bottomPadding
        let compactOverflow = (AppNavigationMetrics.compactHeight - AppNavigationMetrics.buttonsHeight) / 2
        let nativeRestBottom = chrome.nativeNavigationMetrics.bottomClearance
        let expandedBarBottom = max(nativeRestBottom ?? (baseBottom + AppNavigationMetrics.buttonsHeight),
                                    baseBottom + AppNavigationMetrics.buttonsHeight)
        let expandedMiniBottom = expandedBarBottom + AppNavigationMetrics.stripSpacing
        let compactMiniBottom = baseBottom - compactOverflow
        let targetBottomFromScreen = max(
            expandedMiniBottom * (1 - c) + compactMiniBottom * c,
            6
        )
        let aboveSafeArea = targetBottomFromScreen - safeAreaBottom

        Group {
            if showsButtons {
                GlassGroup(spacing: AppNavigationMetrics.stripSpacing, enabled: settings.glassEnabled) {
                    VStack(spacing: AppNavigationMetrics.stripSpacing) {
                        miniPlayerStrip(height: pillHeight, cornerRadius: pillCorner, compactFraction: c)
                        if !keyboardVisible {
                            GeometryReader { geometry in
                                AppNavigationButtons(width: geometry.size.width)
                            }
                            .frame(height: AppNavigationMetrics.buttonsHeight)
                        }
                    }
                }
                .padding(.horizontal, AppNavigationMetrics.horizontalInset)
                .padding(.bottom, AppNavigationMetrics.bottomPadding)
            } else {
                miniPlayerStrip(height: pillHeight, cornerRadius: pillCorner, compactFraction: c)
                    .padding(.leading, AppNavigationMetrics.horizontalInset + sideCompactOffset)
                    .padding(.trailing, AppNavigationMetrics.horizontalInset + sideCompactOffset)
                    .padding(.bottom, keyboardVisible ? AppNavigationMetrics.bottomPadding : max(aboveSafeArea, 0))
                    .offset(y: keyboardVisible ? 0 : max(-aboveSafeArea, 0))
            }
        }
    }

    private func miniPlayerStrip(height: CGFloat, cornerRadius: CGFloat, compactFraction: CGFloat) -> some View {
        MiniPlayerPillHost(cornerRadius: cornerRadius) {
            Group {
                if let song = player.state.currentSong {
                    MiniPlayer(song: song, compactFraction: compactFraction) { router.openPlayer() }
                } else {
                    Label(L(AppNavigationMetrics.emptyTitle), systemImage: "music.note")
                        .font(compactFraction > 0.5 ? .footnote.weight(.medium) : .body)
                        .lineLimit(1)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .frame(maxWidth: .infinity, minHeight: height)
                }
            }
            .frame(height: height)
            .modifier(FloatingControlGlass(enabled: settings.glassEnabled, cornerRadius: cornerRadius, isContainer: true))
        }
    }
}

private struct MiniPlayerPillHost<Content: View>: View {
    let cornerRadius: CGFloat
    @ViewBuilder let content: () -> Content
    @Environment(PlayerDock.self) private var dock

    var body: some View {
        content()
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { rect in
                guard rect.width > 0, rect.height > 0 else { return }
                dock.reportMiniPill(MiniPill(rect: rect, corner: cornerRadius))
            }
            .modifier(MiniPlayerPillOpacity())
    }
}

private struct MiniPlayerPillOpacity: ViewModifier {
    @Environment(PlayerDock.self) private var dock

    func body(content: Content) -> some View {
        let opacity: Double = dock.isPresented ? Double(PlayerDockMotion.miniPillFade(dock.frame().t)) : 1
        content.opacity(opacity)
    }
}

/// One persistent row, outside both fading screens. Only the surfaces behind it change.
struct AppFixedNavigation: View {
    @Environment(\.appKeyboardVisible) private var keyboardVisible
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerDock.self) private var dock
    @Environment(LibraryChromeState.self) private var chrome
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appNavigationBottomInset) private var bottomInset
    @Environment(\.playerReduceMotion) private var reduceMotion

    private var nativeGlassSupported: Bool {
        if #available(iOS 26.0, *) { return settings.glassEnabled && !reduceTransparency }
        return false
    }

    var body: some View {
        let playerProgress: CGFloat = (dock.isPresented && router.presentedTool == nil) ? dock.fraction : 0
        let compactProgress: CGFloat = router.presentedTool == nil ? chrome.compactLevel : 0
        let handedOffToPlayer = compactProgress > 0.01 && playerProgress >= 0.35
        let effectiveCompact = handedOffToPlayer ? 0 : compactProgress
        let hiddenByLyrics = router.showsLyrics && router.showsNowPlaying && router.presentedTool == nil
        let inPlayer = (router.showsNowPlaying || playerProgress > 0.001) && router.presentedTool == nil
        let useNativeGlass = nativeGlassSupported
        let nativeBarActive = useNativeGlass && !inPlayer && effectiveCompact < 0.02 && !hiddenByLyrics
        let activeMetrics = useNativeGlass ? chrome.nativeNavigationMetrics : NativeNavigationMetrics()

        Group {
            if !keyboardVisible {
                ZStack {
                    GeometryReader { geometry in
                        let fullWidth = max(geometry.size.width - 2 * AppNavigationMetrics.horizontalInset, 0)
                        let defaultCentreY = AppNavigationMetrics.centreY(height: geometry.size.height, safeAreaBottom: bottomInset)
                        let measuredMidY = activeMetrics.buttonFrames.values.first?.midY
                        let barCentreY = (measuredMidY ?? defaultCentreY) * (1 - effectiveCompact) + defaultCentreY * effectiveCompact
                        AppNavigationButtons(
                            width: fullWidth,
                            compactFraction: effectiveCompact,
                            compactWasActive: compactProgress > 0.01,
                            inPlayer: router.showsNowPlaying && router.presentedTool == nil,
                            playerProgress: playerProgress,
                            disablesTouchObserver: nativeBarActive,
                            measuredMetrics: activeMetrics,
                            onExpandBar: { chrome.expand(reduceMotion: reduceMotion) }
                        )
                        .frame(width: fullWidth, height: AppNavigationMetrics.buttonsHeight)
                        .position(x: AppNavigationMetrics.horizontalInset + fullWidth / 2, y: barCentreY)
                        .opacity(nativeBarActive ? 0 : 1)
                        .allowsHitTesting(!nativeBarActive)
                        .accessibilityHidden(nativeBarActive)
                    }

                    if #available(iOS 26.0, *), useNativeGlass {
                        NativeNavigationGlass(
                            section: router.section,
                            primaryTint: palette.primary,
                            colorScheme: colorScheme,
                            isActive: nativeBarActive,
                            onSelectSection: { section in
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration)) {
                                    router.activate(section)
                                }
                            },
                            onMeasureMetrics: { metrics in
                                chrome.nativeNavigationMetrics = metrics
                            }
                        )
                        .opacity(nativeBarActive ? 1 : 0)
                        .allowsHitTesting(nativeBarActive)
                        .accessibilityHidden(!nativeBarActive)
                    }
                }
                .ignoresSafeArea()
                .offset(y: hiddenByLyrics && !reduceMotion ? 22 : 0)
                .opacity(hiddenByLyrics ? 0 : 1)
                .allowsHitTesting(!hiddenByLyrics)
                .accessibilityHidden(hiddenByLyrics)
                .animation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration), value: router.presentedTool == nil)
                .animation(
                    hiddenByLyrics
                        ? .easeOut(duration: reduceMotion ? 0.12 : 0.18)
                        : AppLyricsMotion.animation(reduceMotion: reduceMotion),
                    value: hiddenByLyrics
                )
            }
        }
    }
}

/// Inside the full player only these four controls appear, at their existing positions.
struct AppNavigationButtons: View {
    let width: CGFloat
    var compactFraction: CGFloat = 0
    var compactWasActive = false
    var inPlayer = false
    var playerProgress: CGFloat? = nil
    var disablesTouchObserver = false
    var measuredMetrics = NativeNavigationMetrics()
    var onExpandBar: () -> Void = {}
    @Environment(\.playerForegroundInk) private var playerInk
    @Environment(\.playerArtworkPresent) private var playerArtworkPresent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSettings.self) private var settings
    @State private var contact: NavigationGlassContact?
    @State private var artworkDominant: UInt32 = LyricsPalette.fallback.artworkDominant
    @State private var artworkRevision = 0

    private var selectedIndex: Int {
        switch router.section {
        case .library: 0
        case .equalizer: 1
        case .settings: 2
        case .search: 3
        }
    }
    private func activate(_ index: Int) {
        let sections: [LibrarySection] = [.library, .equalizer, .settings, .search]
        guard sections.indices.contains(index) else { return }
        router.activate(sections[index])
    }

    private var usesArtworkControlPalette: Bool {
        playerArtworkPresent && settings.customTheme == nil
    }

    private var controlColors: PlayerBackdropPalette.ControlColors {
        PlayerBackdropPalette.controlColors(
            for: Color(argb: artworkDominant),
            style: settings.playerBackground.gradientStyle,
            scheme: colorScheme,
            colorStyle: settings.playerBackground.controlColorStyle
        )
    }

    private var playerCapsuleFill: Color {
        if !playerArtworkPresent {
            return colorScheme == .light ? Color.black.opacity(0.06) : Color.white.opacity(0.10)
        }
        return controlColors.navCapsule
    }

    private func playerTint(selected: Bool) -> Color {
        if usesArtworkControlPalette {
            // When Glass is active, the translucent capsule sits on Now Playing's dark backdrop,
            // so keep light accentInk instead of dark Light Mode ink meant for an opaque light pill.
            let useOpaqueCapsuleInk = settings.playerBackground.navBarCapsule && !settings.glassEnabled
            return useOpaqueCapsuleInk
                ? controlColors.navIcon.opacity(selected ? 1 : 0.72)
                : controlColors.accentInk.opacity(selected ? 1 : 0.68)
        }
        return settings.playerBackground.navBarCapsule
            ? playerInk.opacity(selected ? 1 : 0.72)
            : playerInk.opacity(selected ? 1 : 0.6)
    }

    private func libraryTint(selected: Bool) -> Color {
        selected ? palette.primary : (settings.glassEnabled ? (colorScheme == .dark ? .white : .black) : palette.onSurface)
    }

    var body: some View {
        let artworkURL = player.state.currentSong?.url
        let resolvedProgress = playerProgress ?? (inPlayer ? 1 : 0)
        let interactiveBarEnabled = !disablesTouchObserver && (settings.playerBackground.navBarCapsule || resolvedProgress < 0.5) && compactFraction < 0.05
        let activeSectionIndex = selectedIndex
        AppNavigationBarContent(
            width: width,
            compactFraction: compactFraction,
            compactWasActive: compactWasActive,
            playerProgress: resolvedProgress,
            selectedIndex: selectedIndex,
            activeSectionIndex: activeSectionIndex,
            hasPresentedTool: router.presentedTool != nil,
            showsPlayerCapsule: settings.playerBackground.navBarCapsule,
            glassEnabled: settings.glassEnabled,
            contact: contact,
            measuredMetrics: measuredMetrics,
            playerCapsuleFill: playerCapsuleFill,
            selectionFallbackFill: colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
            librarySelectedColor: libraryTint(selected: true),
            libraryIdleColor: libraryTint(selected: false),
            playerSelectedColor: playerTint(selected: true),
            playerIdleColor: playerTint(selected: false),
            onSelectSection: { section in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration)) { router.activate(section) }
            },
            onExpandBar: onExpandBar
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: artworkDominant)
        .animation(reduceMotion ? nil : .spring(response: AppNavigationMetrics.selectionDuration, dampingFraction: 0.86), value: selectedIndex)
        .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { note in
            if note.object as? String == artworkURL?.path { artworkRevision += 1 }
        }
        .task(id: "\(settings.customTheme == nil)|\(artworkURL?.path ?? "")|\(artworkRevision)") {
            guard settings.customTheme == nil, let artworkURL else { return }
            let sampled = await LyricsPaletteCache.shared.palette(for: artworkURL)
            guard !Task.isCancelled else { return }
            artworkDominant = sampled.artworkDominant
        }
        .background {
            NavigationGlassTouchObserver(enabled: interactiveBarEnabled, changed: { sample in
                guard abs(sample.width - width) < 0.5 else { return }
                let height = AppNavigationMetrics.buttonsHeight
                guard sample.point.y >= -height / 2, sample.point.y <= height * 1.5 else {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { contact = nil }
                    return
                }
                if contact == nil {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) { contact = sample }
                } else {
                    let instant = Transaction(animation: nil)
                    withTransaction(instant) { contact = sample }
                }
            }, ended: { sample, cancelled in
                let destination = !cancelled && abs(sample.width - width) < 0.5
                    ? sample.draggedSection(height: AppNavigationMetrics.buttonsHeight) : nil
                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                    contact = nil
                    if let destination { activate(destination) }
                }
            })
            .accessibilityHidden(true)
        }
        .onChange(of: interactiveBarEnabled) { _, enabled in if !enabled { contact = nil } }
        .onChange(of: width) { _, _ in contact = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in contact = nil }
    }
}

/// Continuously interpolates the 3-tab bottom navigation capsule + detached right Search orb
/// in lockstep with both scroll-compacting and Now Playing's presentation progress.
private struct AppNavigationBarContent: View, Animatable {
    let width: CGFloat
    let compactFraction: CGFloat
    let compactWasActive: Bool
    var playerProgress: CGFloat
    let selectedIndex: Int
    let activeSectionIndex: Int
    let hasPresentedTool: Bool
    let showsPlayerCapsule: Bool
    let glassEnabled: Bool
    let contact: NavigationGlassContact?
    let measuredMetrics: NativeNavigationMetrics
    let playerCapsuleFill: Color
    let selectionFallbackFill: Color
    let librarySelectedColor: Color
    let libraryIdleColor: Color
    let playerSelectedColor: Color
    let playerIdleColor: Color
    let onSelectSection: (LibrarySection) -> Void
    let onExpandBar: () -> Void
    @Environment(\.self) private var environment

    var animatableData: CGFloat {
        get { playerProgress }
        set { playerProgress = newValue }
    }

    private var leftCompactIndex: Int { selectedIndex >= 3 ? 0 : selectedIndex }

    private var orbExpandedDiameter: CGFloat {
        measuredMetrics.searchFrame.width > 0 ? measuredMetrics.searchFrame.width : AppNavigationMetrics.capsuleHeight
    }
    private var pillExpandedWidth: CGFloat {
        measuredMetrics.pillFrame.width > 0 ? measuredMetrics.pillFrame.width : max(width - orbExpandedDiameter - AppNavigationMetrics.compactGap, 0)
    }
    private var pillExpandedHeight: CGFloat {
        measuredMetrics.pillFrame.height > 0 ? measuredMetrics.pillFrame.height : AppNavigationMetrics.capsuleHeight
    }
    private var pillExpandedOriginX: CGFloat {
        measuredMetrics.pillFrame.width > 0 ? max(measuredMetrics.pillFrame.minX - AppNavigationMetrics.horizontalInset, 0) : 0
    }

    private func pillSection(at index: Int) -> LibrarySection {
        [.library, .equalizer, .settings][index]
    }

    private func expandedPillTabX(for index: Int) -> CGFloat {
        let section = pillSection(at: index)
        if let rect = measuredMetrics.buttonFrames[section] {
            return rect.midX - AppNavigationMetrics.horizontalInset
        }
        return pillExpandedOriginX + pillExpandedWidth * (CGFloat(index) + 0.5) / 3.0
    }

    private func pillLocalTabX(for index: Int, originX: CGFloat, compact c: CGFloat, ease: CGFloat) -> CGFloat {
        let expandedX = expandedPillTabX(for: index) - originX
        guard index == leftCompactIndex, c > 0.0001 else { return expandedX }
        let compactX = AppNavigationMetrics.compactDiameter / 2
        return expandedX + (compactX - expandedX) * ease
    }

    private func buttonSize(for section: LibrarySection, compact c: CGFloat) -> CGSize {
        guard c < 0.01, let rect = measuredMetrics.buttonFrames[section], rect.width > 10, rect.height > 10 else {
            return CGSize(width: 48, height: 48)
        }
        return rect.size
    }

    private func tabOpacity(for index: Int, inactiveOpacity: Double, masterOpacity: Double) -> Double {
        let compactFactor = index == leftCompactIndex ? 1.0 : inactiveOpacity
        return compactFactor * masterOpacity
    }

    var body: some View {
        let c = compactFraction.clamped(0, 1)
        let compactEase = PlayerDockMotion.smoothstep(0.00, 1.00, c)

        let pillCurrentWidth = pillExpandedWidth + (AppNavigationMetrics.compactDiameter - pillExpandedWidth) * c
        let currentCapsuleHeight = pillExpandedHeight + (AppNavigationMetrics.compactDiameter - pillExpandedHeight) * c
        let pillOriginX = pillExpandedOriginX * (1 - compactEase)
        let verticalOutset = (currentCapsuleHeight - AppNavigationMetrics.buttonsHeight) / 2

        let orbCurrentDiameter = orbExpandedDiameter + (AppNavigationMetrics.compactDiameter - orbExpandedDiameter) * c
        let expandedSearchX = measuredMetrics.buttonFrames[.search].map { $0.midX - AppNavigationMetrics.horizontalInset } ?? (width - orbExpandedDiameter / 2)
        let compactSearchX = width - AppNavigationMetrics.compactDiameter / 2
        let searchCenterX = expandedSearchX + (compactSearchX - expandedSearchX) * compactEase

        let capsuleExit = PlayerDockMotion.smoothstep(0.00, 0.28, playerProgress)
        let glyphBlend = Double(PlayerDockMotion.smoothstep(0.22, 0.72, playerProgress))
        let playerCapsuleBlend = PlayerCoverGeometry.chromeOpacity(playerProgress)
        let handedOffToPlayer = compactWasActive && playerProgress >= 0.35

        let barOpacity: Double = if compactWasActive {
            handedOffToPlayer
                ? (showsPlayerCapsule ? Double(PlayerDockMotion.smoothstep(0.35, 0.78, playerProgress)) : 0.0)
                : (1 - Double(PlayerDockMotion.smoothstep(0.00, 0.22, playerProgress)))
        } else {
            showsPlayerCapsule ? 1.0 : (1 - Double(capsuleExit))
        }

        let glyphMasterOpacity: Double = if compactWasActive {
            handedOffToPlayer
                ? Double(PlayerDockMotion.smoothstep(0.35, 0.78, playerProgress))
                : (1 - Double(PlayerDockMotion.smoothstep(0.00, 0.22, playerProgress)))
        } else {
            1.0
        }

        let inactiveCompactOpacity = Double(1 - PlayerDockMotion.smoothstep(0.00, 0.20, c))
        let pillLensActive = (contact != nil || selectedIndex < 3) ? 1.0 : 0.0
        let lensCompactOpacity = Double(1 - PlayerDockMotion.smoothstep(0.00, 0.32, c)) * pillLensActive
        let rawLensX = contact?.lensX ?? expandedPillTabX(for: min(selectedIndex, 2))
        let lensMinX = lensWidth / 2 + AppNavigationMetrics.selectionInset
        let lensMaxX = max(pillExpandedWidth - lensWidth / 2 - AppNavigationMetrics.selectionInset, lensMinX)
        let localLensX = (rawLensX - pillOriginX).clamped(lensMinX, lensMaxX)
        let liftAnimation: Animation? = environment.accessibilityReduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)

        GlassGroup(spacing: AppNavigationMetrics.compactGap, enabled: glassEnabled) {
            ZStack(alignment: .leading) {
                // Left 3-tab Liquid Glass pill: [Library | Equalizer | Settings] (morphs to 48 pt orb on compact).
                ZStack(alignment: .leading) {
                    ZStack {
                        Color.clear
                            .frame(width: pillCurrentWidth, height: AppNavigationMetrics.buttonsHeight)
                            .modifier(FloatingControlGlass(enabled: glassEnabled,
                                                           verticalOutset: verticalOutset,
                                                           surfaceOpacity: barOpacity,
                                                           isContainer: true))
                        if showsPlayerCapsule && playerCapsuleBlend > 0.001 {
                            let tintOpacity = glassEnabled ? (environment.colorScheme == .light ? 0.14 : 0.24) : 1.0
                            Capsule().fill(playerCapsuleFill.opacity(tintOpacity))
                                .frame(width: pillCurrentWidth, height: currentCapsuleHeight)
                                .opacity(playerCapsuleBlend)
                        }
                        if !usesFloatingLens {
                            Capsule().fill(selectionFallbackFill)
                                .frame(width: lensWidth, height: lensHeight)
                                .position(x: localLensX, y: AppNavigationMetrics.buttonsHeight / 2)
                                .opacity(barOpacity * lensCompactOpacity)
                        }
                    }
                    .frame(width: pillCurrentWidth, height: AppNavigationMetrics.buttonsHeight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                    raisedLens
                        .frame(width: lensWidth * lensScaleX, height: lensHeight * lensScaleY)
                        .animation(environment.accessibilityReduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.86), value: contact?.speed)
                        .position(x: localLensX, y: AppNavigationMetrics.buttonsHeight / 2)
                        .opacity(barOpacity * lensCompactOpacity)
                        .animation(liftAnimation, value: contact != nil)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    ZStack {
                        button(L("Library"), section: .library, index: 0, blend: glyphBlend,
                               x: pillLocalTabX(for: 0, originX: pillOriginX, compact: c, ease: compactEase),
                               size: buttonSize(for: .library, compact: c)) {
                            PlayerLibraryGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                        }
                        .opacity(tabOpacity(for: 0, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))

                        button(L("Equalizer"), section: .equalizer, index: 1, blend: glyphBlend,
                               x: pillLocalTabX(for: 1, originX: pillOriginX, compact: c, ease: compactEase),
                               size: buttonSize(for: .equalizer, compact: c)) {
                            PlayerEqualizerGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                        }
                        .opacity(tabOpacity(for: 1, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))

                        button(L("Settings"), section: .settings, index: 2, blend: glyphBlend,
                               x: pillLocalTabX(for: 2, originX: pillOriginX, compact: c, ease: compactEase),
                               size: buttonSize(for: .settings, compact: c)) {
                            Image(systemName: selectedIndex == 2 ? "gearshape.fill" : "gearshape")
                                .font(.system(size: 21, weight: .semibold))
                                .scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                        }
                        .opacity(tabOpacity(for: 2, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))
                    }
                    .frame(width: pillExpandedWidth, height: AppNavigationMetrics.buttonsHeight, alignment: .leading)
                    .font(.system(size: 28 * PlayerLayoutMetrics.navigationIconScale, weight: .heavy))
                    .buttonStyle(FloatingControlPressStyle(enabled: (showsPlayerCapsule || playerProgress < 0.5) && c < 0.5))
                    .allowsHitTesting(c < 0.5 && (!compactWasActive || playerProgress >= 0.35 || playerProgress < 0.05))
                    .frame(width: pillCurrentWidth, height: AppNavigationMetrics.buttonsHeight, alignment: .leading)
                    .mask {
                        Capsule()
                            .frame(width: pillCurrentWidth, height: currentCapsuleHeight)
                            .frame(width: pillCurrentWidth, height: AppNavigationMetrics.buttonsHeight)
                    }

                    if c >= 0.5 && playerProgress < 0.2 {
                        Button(action: onExpandBar) {
                            Color.clear
                                .frame(width: AppNavigationMetrics.compactDiameter, height: AppNavigationMetrics.compactDiameter)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .frame(width: AppNavigationMetrics.compactDiameter, height: AppNavigationMetrics.buttonsHeight)
                        .position(x: pillCurrentWidth / 2, y: AppNavigationMetrics.buttonsHeight / 2)
                        .accessibilityLabel(L("Expand navigation bar"))
                        .accessibilityIdentifier("expandBottomBar")
                    }
                }
                .frame(width: pillCurrentWidth, height: AppNavigationMetrics.buttonsHeight)
                .position(x: pillOriginX + pillCurrentWidth / 2, y: AppNavigationMetrics.buttonsHeight / 2)

                // Right detached Liquid Glass Search orb (`[🔍]`).
                let searchSize = buttonSize(for: .search, compact: c)
                let searchSelectedOpacity = (selectedIndex == 3 && contact == nil) ? barOpacity : 0.0
                ZStack {
                    Color.clear
                        .frame(width: orbCurrentDiameter, height: orbCurrentDiameter)
                        .modifier(FloatingControlGlass(enabled: glassEnabled,
                                                       cornerRadius: orbCurrentDiameter / 2,
                                                       surfaceOpacity: barOpacity,
                                                       isContainer: true))
                        .overlay {
                            if showsPlayerCapsule && playerCapsuleBlend > 0.001 {
                                let tintOpacity = glassEnabled ? (environment.colorScheme == .light ? 0.14 : 0.24) : 1.0
                                Circle().fill(playerCapsuleFill.opacity(tintOpacity))
                                    .opacity(playerCapsuleBlend)
                            }
                        }
                        .overlay {
                            if !usesFloatingLens {
                                Circle().fill(selectionFallbackFill)
                                    .padding(AppNavigationMetrics.selectionInset)
                                    .opacity(searchSelectedOpacity)
                            } else if searchSelectedOpacity > 0.001 {
                                Circle().fill(Color.white.opacity(environment.colorScheme == .dark ? 0.04 : 0.35))
                                    .padding(AppNavigationMetrics.selectionInset)
                                    .opacity(searchSelectedOpacity)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    Button { onSelectSection(.search) } label: {
                        navigationLabel(L("Search"), size: searchSize) {
                            PlayerSearchGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                        }
                    }
                    .foregroundStyle(blendedColor(
                        from: libraryColor(at: 3),
                        to: playerColor(at: 3),
                        amount: glyphBlend
                    ))
                    .buttonStyle(FloatingControlPressStyle(enabled: showsPlayerCapsule || playerProgress < 0.5 || c >= 0.5))
                    .accessibilityLabel(L("Search"))
                    .accessibilityIdentifier("appSection.search")
                    .accessibilityAddTraits((!hasPresentedTool && activeSectionIndex == 3) ? .isSelected : [])
                }
                .frame(width: max(orbCurrentDiameter, searchSize.width), height: max(orbCurrentDiameter, AppNavigationMetrics.buttonsHeight))
                .opacity(glyphMasterOpacity)
                .position(x: searchCenterX, y: AppNavigationMetrics.buttonsHeight / 2)
            }
            .frame(width: width, height: AppNavigationMetrics.buttonsHeight)
        }
        .frame(width: width, height: AppNavigationMetrics.buttonsHeight)
    }

    private var lensWidth: CGFloat { max(pillExpandedWidth / 3 - AppNavigationMetrics.selectionInset * 2, 0) }
    private var lensHeight: CGFloat { max(pillExpandedHeight - AppNavigationMetrics.selectionInset * 2, 0) }
    private var lensScaleX: CGFloat {
        guard let contact, !environment.accessibilityReduceMotion else { return 1 }
        return 1.24 + contact.speed * 0.08
    }
    private var lensScaleY: CGFloat {
        guard let contact, !environment.accessibilityReduceMotion else { return 1 }
        return 1.15 - contact.speed * 0.04
    }
    private func libraryColor(at index: Int) -> Color {
        let focus = contact?.focus(at: index) ?? (selectedIndex == index ? 1 : 0)
        return blendedColor(from: libraryIdleColor, to: librarySelectedColor, amount: focus)
    }
    private func playerColor(at index: Int) -> Color {
        let focus = contact?.focus(at: index) ?? (!hasPresentedTool && activeSectionIndex == index ? 1 : 0)
        return blendedColor(from: playerIdleColor, to: playerSelectedColor, amount: focus)
    }
    private var usesFloatingLens: Bool {
        if #available(iOS 26.0, *) { return glassEnabled && !environment.accessibilityReduceTransparency }
        return false
    }
    @ViewBuilder private var raisedLens: some View {
        if #available(iOS 26.0, *), usesFloatingLens {
            let isDragging = contact != nil
            Capsule()
                .fill(Color.white.opacity(environment.colorScheme == .dark ? (isDragging ? 0.02 : 0.035) : (isDragging ? 0.18 : 0.50)))
                .glassEffect(isDragging ? .clear : .regular, in: .capsule)
                .shadow(
                    color: Color.black.opacity(environment.colorScheme == .dark ? (isDragging ? 0.30 : 0.22) : (isDragging ? 0.12 : 0.08)),
                    radius: isDragging ? 10 : 6,
                    y: 2
                )
        } else { Color.clear }
    }

    private func navigationLabel<Icon: View>(_ title: String, size: CGSize = CGSize(width: 48, height: 48), @ViewBuilder icon: () -> Icon) -> some View {
        ZStack {
            icon()
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }

    private func button<Icon: View>(_ title: String, section: LibrarySection, index: Int, blend: Double, x: CGFloat, size: CGSize, @ViewBuilder icon: () -> Icon) -> some View {
        let isPlayerSelected = !hasPresentedTool && activeSectionIndex == index
        return Button { onSelectSection(section) } label: { navigationLabel(title, size: size, icon: icon) }
            .foregroundStyle(blendedColor(
                from: libraryColor(at: index),
                to: playerColor(at: index),
                amount: blend
            ))
            .accessibilityLabel(title)
            .accessibilityIdentifier("appSection.\(section.rawValue)")
            .accessibilityAddTraits(isPlayerSelected ? .isSelected : [])
            .position(x: x, y: AppNavigationMetrics.buttonsHeight / 2)
    }

    private func blendedColor(from a: Color, to b: Color, amount: Double) -> Color {
        let t = amount.clamped(0, 1)
        if t <= 0 { return a }
        if t >= 1 { return b }
        let ca = a.resolve(in: environment)
        let cb = b.resolve(in: environment)
        return Color(
            .sRGB,
            red: Double(ca.red) + (Double(cb.red) - Double(ca.red)) * t,
            green: Double(ca.green) + (Double(cb.green) - Double(ca.green)) * t,
            blue: Double(ca.blue) + (Double(cb.blue) - Double(ca.blue)) * t,
            opacity: Double(ca.opacity) + (Double(cb.opacity) - Double(ca.opacity)) * t
        )
    }
}
