import SwiftUI
import UIKit

enum AppNavigationMetrics {
    static let duration = 0.3
    static let stripHeight: CGFloat = MiniPlayerMetrics.height
    static let buttonsHeight: CGFloat = 52
    static let horizontalInset: CGFloat = Spacing.gutter
    static let capsuleHeight: CGFloat = 62
    static let stripSpacing: CGFloat = 8
    static let compactHeight: CGFloat = MiniPlayerMetrics.compactHeight
    static let compactDiameter: CGFloat = 48
    static let compactGap: CGFloat = 8
    static let compactCornerRadius: CGFloat = MiniPlayerMetrics.compactCornerRadius
    static let selectionInset: CGFloat = 3
    static let selectionWidthFraction: CGFloat = 1.0 / 3.0
    static let selectionDuration = 0.30
    static let bottomPadding: CGFloat = Spacing.xs
    /// On Face ID devices (safeAreaBottom ≈ 34 pt), float the glass navigation capsule lower
    /// near the home indicator (~21 pt from the screen bottom) like iOS 26/27's floating tab bar,
    /// while keeping zero-inset devices safely above the bottom edge.
    static func effectiveBottomInset(_ safeAreaBottom: CGFloat) -> CGFloat {
        safeAreaBottom > 20 ? max(safeAreaBottom - 12, 18) : max(safeAreaBottom, 8)
    }
    static func centreY(height: CGFloat, safeAreaBottom: CGFloat, measuredCentreYFromBottom: CGFloat? = nil) -> CGFloat {
        let fallbackFromBottom = effectiveBottomInset(safeAreaBottom) + bottomPadding + buttonsHeight / 2
        return height - (measuredCentreYFromBottom ?? fallbackFromBottom)
    }
    static let reservedHeight: CGFloat = stripHeight + capsuleHeight + 26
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let c: CGFloat = (!keyboardVisible && !showsButtons && router.presentedTool == nil) ? chrome.compactLevel : 0
        let pillHeight = AppNavigationMetrics.stripHeight + (AppNavigationMetrics.compactHeight - AppNavigationMetrics.stripHeight) * c
        let pillCorner = MiniPlayerMetrics.cornerRadius + (AppNavigationMetrics.compactCornerRadius - MiniPlayerMetrics.cornerRadius) * c
        let sideCompactOffset = (AppNavigationMetrics.compactDiameter + AppNavigationMetrics.compactGap) * c
        let baseBottom = AppNavigationMetrics.effectiveBottomInset(safeAreaBottom) + AppNavigationMetrics.bottomPadding
        let compactCentreFromBottom = baseBottom + AppNavigationMetrics.buttonsHeight / 2
        let compactMiniBottom = compactCentreFromBottom - AppNavigationMetrics.compactHeight / 2
        let nativeRestBottom = chrome.nativeBarBottomClearance
        let fallbackExpandedBottom = baseBottom + (chrome.nativeNavigationLayout?.platterHeight ?? AppNavigationMetrics.capsuleHeight)
        let expandedBarBottom = max(nativeRestBottom ?? fallbackExpandedBottom, fallbackExpandedBottom)
        let expandedMiniBottom = expandedBarBottom + AppNavigationMetrics.stripSpacing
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
                let expandedHInset = chrome.nativeNavigationLayout?.barHorizontalInset ?? 20
                let compactHInset = AppNavigationMetrics.horizontalInset + sideCompactOffset
                let resolvedHInset = expandedHInset + (compactHInset - expandedHInset) * c
                miniPlayerStrip(height: pillHeight, cornerRadius: pillCorner, compactFraction: c)
                    .padding(.leading, resolvedHInset)
                    .padding(.trailing, resolvedHInset)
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
            .background {
                if #available(iOS 26.0, *), settings.glassEnabled {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.06))
                        }
                        .opacity(colorScheme == .dark ? 0.78 : 0.40)
                        .padding(0.75)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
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
        let showsPlayerCapsule = settings.playerBackground.navBarCapsule
        let compactWasActive = compactProgress > 0.01
        let nativeInteractive = useNativeGlass && !inPlayer && effectiveCompact < 0.02 && !hiddenByLyrics
        let nativeTransitionVisible = useNativeGlass && effectiveCompact < 0.02 && !hiddenByLyrics
            && !compactWasActive && !showsPlayerCapsule && playerProgress < 0.19
        let nativeVisible = nativeInteractive || nativeTransitionVisible
        let nativeOpacity: Double = nativeInteractive
            ? 1.0
            : (nativeTransitionVisible ? (1.0 - Double(PlayerDockMotion.smoothstep(0.02, 0.18, playerProgress))) : 0.0)
        let suppressSwiftUISurface = nativeVisible || (useNativeGlass && !compactWasActive && !showsPlayerCapsule)
        let swiftUIGlyphFade: Double = if nativeInteractive {
            0.0
        } else if suppressSwiftUISurface && inPlayer {
            Double(PlayerDockMotion.smoothstep(0.00, 0.08, playerProgress))
        } else {
            1.0
        }

        Group {
            if !keyboardVisible {
                ZStack {
                    GeometryReader { geometry in
                        let expandedHInset = chrome.nativeNavigationLayout?.barHorizontalInset ?? AppNavigationMetrics.horizontalInset
                        let resolvedHInset = expandedHInset + (AppNavigationMetrics.horizontalInset - expandedHInset) * effectiveCompact
                        let fullWidth = max(geometry.size.width - 2 * resolvedHInset, 0)
                        let fallbackFromBottom = AppNavigationMetrics.effectiveBottomInset(bottomInset)
                            + AppNavigationMetrics.bottomPadding
                            + AppNavigationMetrics.buttonsHeight / 2
                        let measuredFromBottom = chrome.nativeNavigationLayout.map { layout in
                            let expandedY = layout.platterCentreYFromBottom ?? layout.centreYFromBottom
                            return expandedY * (1 - effectiveCompact) + fallbackFromBottom * effectiveCompact
                        }
                        let barCentreY = AppNavigationMetrics.centreY(
                            height: geometry.size.height,
                            safeAreaBottom: bottomInset,
                            measuredCentreYFromBottom: measuredFromBottom
                        )
                        let iconOffsetY: CGFloat = chrome.nativeNavigationLayout.map { layout in
                            guard let platterY = layout.platterCentreYFromBottom else { return 0 }
                            return (platterY - layout.centreYFromBottom)
                        } ?? 0
                        AppNavigationButtons(
                            width: fullWidth,
                            compactFraction: effectiveCompact,
                            compactWasActive: compactProgress > 0.01,
                            inPlayer: inPlayer,
                            playerProgress: playerProgress,
                            disablesTouchObserver: nativeInteractive,
                            disablesSurface: suppressSwiftUISurface,
                            nativeCentresX: chrome.nativeNavigationLayout?.centresX,
                            nativeHorizontalInset: resolvedHInset,
                            nativePlatterHeight: chrome.nativeNavigationLayout?.platterHeight,
                            nativeIconOffsetY: iconOffsetY,
                            onExpandBar: { chrome.expand(reduceMotion: reduceMotion) }
                        )
                        .frame(width: fullWidth, height: AppNavigationMetrics.buttonsHeight)
                        .position(x: resolvedHInset + fullWidth / 2, y: barCentreY)
                        .opacity(swiftUIGlyphFade)
                        .allowsHitTesting(!nativeInteractive)
                        .accessibilityHidden(nativeInteractive)
                    }

                    if #available(iOS 26.0, *), useNativeGlass {
                        NativeNavigationGlass(
                            section: router.section,
                            primaryTint: palette.primary,
                            colorScheme: colorScheme,
                            isActive: nativeVisible,
                            onSelectSection: { section in
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration)) {
                                    router.activate(section)
                                }
                            },
                            onMeasureBottomClearance: { clearance in
                                chrome.nativeBarBottomClearance = clearance
                            },
                            onMeasureLayout: { layout in
                                chrome.nativeNavigationLayout = layout
                            }
                        )
                        .opacity(nativeOpacity)
                        .allowsHitTesting(nativeInteractive)
                        .accessibilityHidden(!nativeInteractive)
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
    var disablesSurface = false
    var nativeCentresX: [CGFloat]? = nil
    var nativeHorizontalInset: CGFloat = AppNavigationMetrics.horizontalInset
    var nativePlatterHeight: CGFloat? = nil
    var nativeIconOffsetY: CGFloat = 0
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
        case .home: 0
        case .library: 1
        case .settings: 2
        case .search: 3
        }
    }
    private func activate(_ index: Int) {
        let sections: [LibrarySection] = [.home, .library, .settings, .search]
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
        let navGlassTint: Color? = nil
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
            disablesSurface: disablesSurface,
            nativeCentresX: nativeCentresX,
            nativeHorizontalInset: nativeHorizontalInset,
            nativePlatterHeight: nativePlatterHeight,
            nativeIconOffsetY: nativeIconOffsetY,
            navGlassTint: navGlassTint,
            contact: contact,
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
    let disablesSurface: Bool
    let nativeCentresX: [CGFloat]?
    let nativeHorizontalInset: CGFloat
    let nativePlatterHeight: CGFloat?
    let nativeIconOffsetY: CGFloat
    let navGlassTint: Color?
    let contact: NavigationGlassContact?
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

    private var expandedBarHeight: CGFloat {
        nativePlatterHeight ?? AppNavigationMetrics.capsuleHeight
    }
    private var orbExpandedDiameter: CGFloat { expandedBarHeight }
    private var pillExpandedWidth: CGFloat {
        max(expandedSearchCentreX - orbExpandedDiameter / 2 - AppNavigationMetrics.compactGap, 0)
    }
    private var pillExpandedHeight: CGFloat { expandedBarHeight }

    private func expandedPillTabX(for index: Int) -> CGFloat {
        let minX = AppNavigationMetrics.compactDiameter / 2
        let maxX = max(pillExpandedWidth - AppNavigationMetrics.compactDiameter / 2, minX)
        if let nativeCentresX, nativeCentresX.count == 4 {
            return (nativeCentresX[index] - nativeHorizontalInset).clamped(minX, maxX)
        }
        return (width * PlayerLayoutMetrics.navigationCentresW[index]).clamped(minX, maxX)
    }

    private var expandedSearchCentreX: CGFloat {
        let minX = width - orbExpandedDiameter
        let maxX = max(width - AppNavigationMetrics.compactDiameter / 2, minX)
        if let nativeCentresX, nativeCentresX.count == 4 {
            return (nativeCentresX[3] - nativeHorizontalInset).clamped(minX, maxX)
        }
        return (width * PlayerLayoutMetrics.navigationCentresW[3]).clamped(minX, maxX)
    }

    private func pillLocalTabX(for index: Int, compact c: CGFloat, ease: CGFloat) -> CGFloat {
        let expandedX = expandedPillTabX(for: index)
        guard index == leftCompactIndex, c > 0.0001 else { return expandedX }
        let compactX = AppNavigationMetrics.compactDiameter / 2
        return expandedX + (compactX - expandedX) * ease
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
        let verticalOutset = (currentCapsuleHeight - AppNavigationMetrics.buttonsHeight) / 2

        let orbCurrentDiameter = orbExpandedDiameter + (AppNavigationMetrics.compactDiameter - orbExpandedDiameter) * c
        let expandedSearchX = expandedSearchCentreX
        let compactSearchX = width - AppNavigationMetrics.compactDiameter / 2
        let searchCenterX = expandedSearchX + (compactSearchX - expandedSearchX) * compactEase

        let iconScale: CGFloat = 1 - 0.08 * c

        let capsuleExit = PlayerDockMotion.smoothstep(0.00, 0.28, playerProgress)
        let glyphBlend = Double(PlayerDockMotion.smoothstep(0.32, 0.78, playerProgress))
        let playerCapsuleBlend = PlayerCoverGeometry.chromeOpacity(playerProgress)
        let handedOffToPlayer = compactWasActive && playerProgress >= 0.35

        let rawBarOpacity: Double = if compactWasActive {
            handedOffToPlayer
                ? (showsPlayerCapsule ? Double(PlayerDockMotion.smoothstep(0.35, 0.78, playerProgress)) : 0.0)
                : (1 - Double(PlayerDockMotion.smoothstep(0.00, 0.22, playerProgress)))
        } else {
            showsPlayerCapsule ? 1.0 : (1 - Double(capsuleExit))
        }
        let barOpacity = disablesSurface ? 0.0 : rawBarOpacity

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
        let localLensX = rawLensX.clamped(lensMinX, lensMaxX)
        let liftAnimation: Animation? = environment.accessibilityReduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)
        let lensVisibility = barOpacity * lensCompactOpacity

        let labelOpacity = disablesSurface
            ? 0.0
            : Double(1 - PlayerDockMotion.smoothstep(0.00, 0.24, max(c, playerProgress)))
        let compactOffsetFactor = Double(1 - PlayerDockMotion.smoothstep(0.00, 0.24, c))
        let playerOffsetFactor = disablesSurface
            ? Double(1 - PlayerDockMotion.smoothstep(0.18, 0.46, playerProgress))
            : Double(1 - PlayerDockMotion.smoothstep(0.00, 0.24, playerProgress))
        let currentIconOffsetY = nativeIconOffsetY * CGFloat(compactOffsetFactor * playerOffsetFactor)

        GlassGroup(spacing: 0, enabled: glassEnabled && barOpacity > 0.001) {
            ZStack(alignment: .leading) {
                // Left 3-tab pill: [Home | Library | Settings] (narrows cleanly to 48 pt orb on compact).
                ZStack(alignment: .leading) {
                    ZStack {
                        button(L("Home"), section: .home, index: 0, blend: glyphBlend,
                               x: pillLocalTabX(for: 0, compact: c, ease: compactEase), labelOpacity: labelOpacity, iconOffsetY: currentIconOffsetY) {
                            Image(systemName: LibrarySection.home.selectedIcon)
                                .font(.system(size: 23.0, weight: .semibold))
                                .scaleEffect(iconScale)
                        }
                        .opacity(tabOpacity(for: 0, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))

                        button(L("Library"), section: .library, index: 1, blend: glyphBlend,
                               x: pillLocalTabX(for: 1, compact: c, ease: compactEase), labelOpacity: labelOpacity, iconOffsetY: currentIconOffsetY) {
                            Image(systemName: LibrarySection.library.selectedIcon)
                                .font(.system(size: 23.0, weight: .semibold))
                                .scaleEffect(iconScale)
                        }
                        .opacity(tabOpacity(for: 1, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))

                        button(L("Settings"), section: .settings, index: 2, blend: glyphBlend,
                               x: pillLocalTabX(for: 2, compact: c, ease: compactEase), labelOpacity: labelOpacity, iconOffsetY: currentIconOffsetY) {
                            Image(systemName: LibrarySection.settings.selectedIcon)
                                .font(.system(size: 23.0, weight: .semibold))
                                .scaleEffect(iconScale)
                        }
                        .opacity(tabOpacity(for: 2, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))
                    }
                    .frame(width: pillExpandedWidth, height: AppNavigationMetrics.buttonsHeight, alignment: .leading)
                    .font(.system(size: 23.0 * iconScale, weight: .semibold))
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
                .background {
                    if barOpacity > 0.001 {
                        ZStack {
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
                                    .opacity(lensVisibility)
                            }
                            if lensVisibility > 0.001 {
                                raisedLens
                                    .frame(width: lensWidth * lensScaleX, height: lensHeight * lensScaleY)
                                    .animation(environment.accessibilityReduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.86), value: contact?.speed)
                                    .position(x: localLensX, y: AppNavigationMetrics.buttonsHeight / 2)
                                    .opacity(lensVisibility)
                                    .animation(liftAnimation, value: contact != nil)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .modifier(FloatingControlGlass(enabled: glassEnabled,
                                               active: barOpacity > 0.001,
                                               verticalOutset: verticalOutset,
                                               surfaceOpacity: barOpacity,
                                               isContainer: true,
                                               tint: navGlassTint))
                .background {
                    if #available(iOS 26.0, *), glassEnabled, barOpacity > 0.001 {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay {
                                Capsule()
                                    .fill(environment.colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.06))
                            }
                            .opacity(barOpacity * (environment.colorScheme == .dark ? 0.78 : 0.40))
                            .padding(0.75)
                            .frame(width: pillCurrentWidth, height: currentCapsuleHeight)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .position(x: pillCurrentWidth / 2, y: AppNavigationMetrics.buttonsHeight / 2)

                // Right detached Search orb (`[🔍]`).
                let searchSelectedOpacity = (selectedIndex == 3 && contact == nil) ? barOpacity : 0.0
                let searchColor = blendedColor(
                    from: libraryColor(at: 3),
                    to: playerColor(at: 3),
                    amount: glyphBlend
                )
                Button { onSelectSection(.search) } label: {
                    ZStack {
                        Image(systemName: LibrarySection.search.selectedIcon)
                            .font(.system(size: 26.0, weight: .semibold))
                            .scaleEffect(iconScale)
                            .foregroundStyle(searchColor)
                    }
                    .frame(width: orbCurrentDiameter, height: orbCurrentDiameter)
                    .background {
                        if barOpacity > 0.001 {
                            ZStack {
                                if showsPlayerCapsule && playerCapsuleBlend > 0.001 {
                                    let tintOpacity = glassEnabled ? (environment.colorScheme == .light ? 0.14 : 0.24) : 1.0
                                    Circle().fill(playerCapsuleFill.opacity(tintOpacity))
                                        .opacity(playerCapsuleBlend)
                                }
                                if searchSelectedOpacity > 0.001 {
                                    Circle()
                                        .fill(usesFloatingLens
                                              ? Color.white.opacity(environment.colorScheme == .dark ? 0.04 : 0.35)
                                              : selectionFallbackFill)
                                        .padding(AppNavigationMetrics.selectionInset)
                                        .opacity(searchSelectedOpacity)
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Circle())
                    .modifier(FloatingControlGlass(enabled: glassEnabled,
                                                   cornerRadius: orbCurrentDiameter / 2,
                                                   active: barOpacity > 0.001,
                                                   surfaceOpacity: barOpacity,
                                                   isContainer: barOpacity < 1,
                                                   tint: navGlassTint))
                    .background {
                        if #available(iOS 26.0, *), glassEnabled, barOpacity > 0.001 {
                            Circle()
                                .fill(.ultraThinMaterial)
                                .overlay {
                                    Circle()
                                        .fill(environment.colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.06))
                                }
                                .opacity(barOpacity * (environment.colorScheme == .dark ? 0.78 : 0.40))
                                .padding(0.75)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(FloatingControlPressStyle(enabled: showsPlayerCapsule || playerProgress < 0.5 || c >= 0.5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Search"))
                .accessibilityIdentifier("appSection.search")
                .accessibilityAddTraits((!hasPresentedTool && activeSectionIndex == 3) ? .isSelected : [])
                .frame(width: orbCurrentDiameter, height: AppNavigationMetrics.buttonsHeight)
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

    private func navigationLabel<Icon: View>(_ title: String, labelOpacity: Double, iconOffsetY: CGFloat, @ViewBuilder icon: () -> Icon) -> some View {
        ZStack {
            icon()
                .frame(width: 34, height: 28)
                .offset(y: iconOffsetY)
            if labelOpacity > 0.02 {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .opacity(labelOpacity)
                    .offset(y: 16)
            }
        }
        .frame(width: 68, height: AppNavigationMetrics.buttonsHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }

    private func button<Icon: View>(_ title: String, section: LibrarySection, index: Int, blend: Double, x: CGFloat, labelOpacity: Double, iconOffsetY: CGFloat, @ViewBuilder icon: () -> Icon) -> some View {
        let isPlayerSelected = !hasPresentedTool && activeSectionIndex == index
        return Button { onSelectSection(section) } label: { navigationLabel(title, labelOpacity: labelOpacity, iconOffsetY: iconOffsetY, icon: icon) }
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
