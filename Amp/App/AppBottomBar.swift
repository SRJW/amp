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
    static let compactGap: CGFloat = 8
    static let compactCornerRadius: CGFloat = MiniPlayerMetrics.compactCornerRadius
    static let selectionInset: CGFloat = 3
    static let selectionWidthFraction: CGFloat = 0.238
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
    static let reservedHeight: CGFloat = stripHeight + buttonsHeight + 22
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
        let targetBottomFromScreen = max(
            baseBottom + (AppNavigationMetrics.buttonsHeight + AppNavigationMetrics.stripSpacing) * (1 - c) - compactOverflow * c,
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
    @Environment(PlayerDock.self) private var dock
    @Environment(LibraryChromeState.self) private var chrome
    @Environment(\.appNavigationBottomInset) private var bottomInset
    @Environment(\.playerReduceMotion) private var reduceMotion

    var body: some View {
        let playerProgress: CGFloat = (dock.isPresented && router.presentedTool == nil) ? dock.fraction : 0
        let compactProgress: CGFloat = router.presentedTool == nil ? chrome.compactLevel : 0
        let handedOffToPlayer = compactProgress > 0.01 && playerProgress >= 0.35
        let effectiveCompact = handedOffToPlayer ? 0 : compactProgress
        let hiddenByLyrics = router.showsLyrics && router.showsNowPlaying && router.presentedTool == nil
        Group {
            if !keyboardVisible {
                GeometryReader { geometry in
                    let fullWidth = max(geometry.size.width - 2 * AppNavigationMetrics.horizontalInset, 0)
                    let activeWidth = fullWidth + (AppNavigationMetrics.compactDiameter - fullWidth) * effectiveCompact
                    let barCentreY = AppNavigationMetrics.centreY(height: geometry.size.height, safeAreaBottom: bottomInset)
                    AppNavigationButtons(
                        width: fullWidth,
                        compactFraction: effectiveCompact,
                        compactWasActive: compactProgress > 0.01,
                        inPlayer: router.showsNowPlaying && router.presentedTool == nil,
                        playerProgress: playerProgress,
                        onExpandBar: { chrome.expand(reduceMotion: reduceMotion) }
                    )
                    .frame(width: activeWidth, height: AppNavigationMetrics.buttonsHeight)
                    .position(x: AppNavigationMetrics.horizontalInset + activeWidth / 2, y: barCentreY)

                    if effectiveCompact > 0.01 {
                        let searchEase = PlayerDockMotion.smoothstep(0.00, 1.00, effectiveCompact)
                        let startX = AppNavigationMetrics.horizontalInset + fullWidth * PlayerLayoutMetrics.navigationCentresW[2]
                        let endX = geometry.size.width - AppNavigationMetrics.horizontalInset - AppNavigationMetrics.compactDiameter / 2
                        let orbX = startX + (endX - startX) * searchEase
                        let orbReveal = Double(PlayerDockMotion.smoothstep(0.18, 0.72, effectiveCompact))
                        let orbPlayerFade = compactProgress > 0.01
                            ? (1 - Double(PlayerDockMotion.smoothstep(0.00, 0.22, playerProgress)))
                            : 1.0
                        AppCompactSearchOrb(
                            visibility: orbReveal * orbPlayerFade,
                            scale: 0.78 + 0.22 * effectiveCompact,
                            enabled: effectiveCompact >= 0.5 && playerProgress < 0.2
                        )
                        .position(x: orbX, y: barCentreY)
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

/// Detached right-side Search orb shown when the bottom dock compacts during scroll (Apple Music iOS 27).
private struct AppCompactSearchOrb: View {
    let visibility: Double
    let scale: CGFloat
    let enabled: Bool
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isSearchActive = router.section == .search && router.presentedTool == nil
        let idleInk: Color = settings.glassEnabled ? (colorScheme == .dark ? .white : .black) : palette.onSurface
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration)) {
                router.activate(.search)
            }
        } label: {
            ZStack {
                Color.clear
                    .frame(width: AppNavigationMetrics.compactDiameter, height: AppNavigationMetrics.compactDiameter)
                    .modifier(FloatingControlGlass(enabled: settings.glassEnabled,
                                                   cornerRadius: AppNavigationMetrics.compactDiameter / 2,
                                                   surfaceOpacity: visibility,
                                                   isContainer: true))
                    .allowsHitTesting(false)
                PlayerSearchGlyph()
                    .scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                    .font(.system(size: 28 * PlayerLayoutMetrics.navigationIconScale, weight: .heavy))
                    .foregroundStyle(isSearchActive ? palette.primary : idleInk)
            }
            .frame(width: AppNavigationMetrics.compactDiameter, height: AppNavigationMetrics.compactDiameter)
            .contentShape(Circle())
        }
        .buttonStyle(FloatingControlPressStyle(enabled: enabled))
        .scaleEffect(scale)
        .opacity(visibility)
        .allowsHitTesting(enabled)
        .accessibilityLabel(L("Search"))
        .accessibilityIdentifier("compactSearchOrb")
    }
}

/// Inside the full player only these four controls appear, at its existing positions.
struct AppNavigationButtons: View {
    let width: CGFloat
    var compactFraction: CGFloat = 0
    var compactWasActive = false
    var inPlayer = false
    var playerProgress: CGFloat? = nil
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
        if router.presentedTool != nil { return 3 }
        switch router.section { case .library: return 0; case .equalizer: return 1; case .search: return 2 }
    }
    private func activate(_ index: Int) {
        router.activate([LibrarySection.library, .equalizer, .search][index])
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
        let interactiveBarEnabled = (settings.playerBackground.navBarCapsule || resolvedProgress < 0.5) && compactFraction < 0.05
        let activeSectionIndex: Int = switch router.section {
        case .library: 0
        case .equalizer: 1
        case .search: 2
        }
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
            playerCapsuleFill: playerCapsuleFill,
            selectionFallbackFill: colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
            librarySelectedColor: libraryTint(selected: true),
            libraryIdleColor: libraryTint(selected: false),
            playerSelectedColor: playerTint(selected: true),
            playerIdleColor: playerTint(selected: false),
            onSelectSection: { section in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration)) { router.activate(section) }
            },
            onOpenTool: { tool in router.open(tool) },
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
                    var instant = Transaction(animation: nil)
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

/// Continuously interpolates the bottom navigation capsule, selection pill, and icon colors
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
    let playerCapsuleFill: Color
    let selectionFallbackFill: Color
    let librarySelectedColor: Color
    let libraryIdleColor: Color
    let playerSelectedColor: Color
    let playerIdleColor: Color
    let onSelectSection: (LibrarySection) -> Void
    let onOpenTool: (Tool) -> Void
    let onExpandBar: () -> Void
    @Environment(\.self) private var environment

    var animatableData: CGFloat {
        get { playerProgress }
        set { playerProgress = newValue }
    }

    private var leftCompactIndex: Int { selectedIndex == 2 ? 0 : selectedIndex }

    private func tabX(for index: Int, compact c: CGFloat, ease: CGFloat) -> CGFloat {
        let expandedX = width * PlayerLayoutMetrics.navigationCentresW[index]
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
        let currentWidth = width + (AppNavigationMetrics.compactDiameter - width) * c
        let currentCapsuleHeight = AppNavigationMetrics.capsuleHeight + (AppNavigationMetrics.compactDiameter - AppNavigationMetrics.capsuleHeight) * c
        let verticalOutset = (currentCapsuleHeight - AppNavigationMetrics.buttonsHeight) / 2
        let compactEase = PlayerDockMotion.smoothstep(0.00, 1.00, c)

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
        let lensCompactOpacity = Double(1 - PlayerDockMotion.smoothstep(0.00, 0.32, c))
        let lensX = contact?.lensX ?? width * PlayerLayoutMetrics.navigationCentresW[selectedIndex]
        let liftAnimation: Animation? = environment.accessibilityReduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)

        ZStack(alignment: .leading) {
            // Layer 1 (Back): Outer Liquid Glass track (morphs from full pill into a 48 pt orb when scrolled).
            ZStack {
                Color.clear
                    .frame(width: currentWidth, height: AppNavigationMetrics.buttonsHeight)
                    .modifier(FloatingControlGlass(enabled: glassEnabled,
                                                   verticalOutset: verticalOutset,
                                                   surfaceOpacity: barOpacity,
                                                   isContainer: true))
                if showsPlayerCapsule && playerCapsuleBlend > 0.001 {
                    let tintOpacity = glassEnabled ? (environment.colorScheme == .light ? 0.14 : 0.24) : 1.0
                    Capsule().fill(playerCapsuleFill.opacity(tintOpacity))
                        .frame(width: currentWidth, height: currentCapsuleHeight)
                        .opacity(playerCapsuleBlend)
                }
                if !usesFloatingLens {
                    Capsule().fill(selectionFallbackFill)
                        .frame(width: lensWidth, height: lensHeight)
                        .position(x: lensX, y: AppNavigationMetrics.buttonsHeight / 2)
                        .opacity(barOpacity * lensCompactOpacity)
                }
            }
            .frame(width: currentWidth, height: AppNavigationMetrics.buttonsHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            // Layer 2 (Middle): Always-live iOS 26/27 Liquid Glass thumb pill.
            raisedLens
                .frame(width: lensWidth * lensScaleX, height: lensHeight * lensScaleY)
                .animation(environment.accessibilityReduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.86), value: contact?.speed)
                .position(x: lensX, y: AppNavigationMetrics.buttonsHeight / 2)
                .opacity(barOpacity * lensCompactOpacity)
                .animation(liftAnimation, value: contact != nil)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            // Layer 3 (Front): 4-section row clipped to the capsule shape so nothing pokes out while shrinking.
            // The left orb icon stays at 100% opacity and glides smoothly to the center of the 48 pt orb.
            ZStack {
                button(L("Library"), section: .library, index: 0, blend: glyphBlend, x: tabX(for: 0, compact: c, ease: compactEase)) {
                    PlayerLibraryGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                }
                .opacity(tabOpacity(for: 0, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))
                button(L("Equalizer"), section: .equalizer, index: 1, blend: glyphBlend, x: tabX(for: 1, compact: c, ease: compactEase)) {
                    PlayerEqualizerGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                }
                .opacity(tabOpacity(for: 1, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))
                button(L("Search"), section: .search, index: 2, blend: glyphBlend, x: tabX(for: 2, compact: c, ease: compactEase)) {
                    PlayerSearchGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale)
                }
                .opacity(tabOpacity(for: 2, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))
                Menu {
                    Section(L(AppNavigationMetrics.menuLabel)) {
                        ForEach(Tool.available) { tool in
                            Button { onOpenTool(tool) } label: {
                                Label(L(tool.label), systemImage: tool.icon)
                            }
                            .accessibilityIdentifier("appMenu.\(tool.rawValue)")
                        }
                    }
                } label: {
                    navigationLabel(L("Menu")) { PlayerQueueGlyph().scaleEffect(PlayerLayoutMetrics.navigationIconScale) }
                        .foregroundStyle(blendedColor(
                            from: libraryColor(at: 3),
                            to: playerColor(at: 3),
                            amount: glyphBlend
                        ))
                }
                .menuStyle(.button)
                .menuOrder(.fixed)
                .accessibilityLabel(L(AppNavigationMetrics.menuLabel))
                .accessibilityIdentifier("appMenu")
                .position(x: tabX(for: 3, compact: c, ease: compactEase), y: AppNavigationMetrics.buttonsHeight / 2)
                .opacity(tabOpacity(for: 3, inactiveOpacity: inactiveCompactOpacity, masterOpacity: glyphMasterOpacity))
            }
            .frame(width: width, height: AppNavigationMetrics.buttonsHeight)
            .font(.system(size: 28 * PlayerLayoutMetrics.navigationIconScale, weight: .heavy))
            .buttonStyle(FloatingControlPressStyle(enabled: (showsPlayerCapsule || playerProgress < 0.5) && c < 0.5))
            .allowsHitTesting(c < 0.5 && (!compactWasActive || playerProgress >= 0.35 || playerProgress < 0.05))
            .frame(width: currentWidth, height: AppNavigationMetrics.buttonsHeight, alignment: .leading)
            .mask {
                Capsule()
                    .frame(width: currentWidth, height: currentCapsuleHeight)
                    .frame(width: currentWidth, height: AppNavigationMetrics.buttonsHeight)
            }

            // Layer 4: Transparent circular tap target over the compacted orb to expand the full 4-tab bar.
            if c >= 0.5 && playerProgress < 0.2 {
                Button(action: onExpandBar) {
                    Color.clear
                        .frame(width: AppNavigationMetrics.compactDiameter, height: AppNavigationMetrics.compactDiameter)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: AppNavigationMetrics.compactDiameter, height: AppNavigationMetrics.buttonsHeight)
                .position(x: currentWidth / 2, y: AppNavigationMetrics.buttonsHeight / 2)
                .accessibilityLabel(L("Expand navigation bar"))
                .accessibilityIdentifier("expandBottomBar")
            }
        }
        .frame(width: currentWidth, height: AppNavigationMetrics.buttonsHeight)
    }

    private var lensWidth: CGFloat { width * AppNavigationMetrics.selectionWidthFraction - AppNavigationMetrics.selectionInset * 2 }
    private var lensHeight: CGFloat { AppNavigationMetrics.capsuleHeight - AppNavigationMetrics.selectionInset * 2 }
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

    private func navigationLabel<Icon: View>(_ title: String, @ViewBuilder icon: () -> Icon) -> some View {
        ZStack {
            icon().position(x: 24, y: 24)
        }
        .frame(width: 48, height: 48).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }

    private func button<Icon: View>(_ title: String, section: LibrarySection, index: Int, blend: Double, x: CGFloat, @ViewBuilder icon: () -> Icon) -> some View {
        let isPlayerSelected = !hasPresentedTool && activeSectionIndex == index
        return Button { onSelectSection(section) } label: { navigationLabel(title, icon: icon) }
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
