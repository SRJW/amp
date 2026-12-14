import Foundation
import Observation
import SwiftUI
import UIKit

private struct PlayerCoverProgressKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
private struct PlayerArtworkInFlightKey: EnvironmentKey { static let defaultValue = false }
private struct PlayerReduceMotionKey: EnvironmentKey { static let defaultValue: Bool? = nil }
private struct PlayerMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Follow the system by default; allow deterministic player animation tests
    /// without trying to write SwiftUI's read-only accessibilityReduceMotion value.
    var playerReduceMotion: Bool {
        get { self[PlayerReduceMotionKey.self] ?? accessibilityReduceMotion }
        set { self[PlayerReduceMotionKey.self] = newValue }
    }

    var playerArtworkInFlight: Bool {
        get { self[PlayerArtworkInFlightKey.self] }
        set { self[PlayerArtworkInFlightKey.self] = newValue }
    }
    var playerCoverProgress: CGFloat {
        get { self[PlayerCoverProgressKey.self] }
        set { self[PlayerCoverProgressKey.self] = newValue }
    }
    var playerInMotion: Bool {
        get { self[PlayerMotionKey.self] }
        set { self[PlayerMotionKey.self] = newValue }
    }
}

enum NowPlayingZoom {
    static let sourceID = "now-playing"
    static var isSupported: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }
}

private struct NowPlayingZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var nowPlayingZoomNamespace: Namespace.ID? {
        get { self[NowPlayingZoomNamespaceKey.self] }
        set { self[NowPlayingZoomNamespaceKey.self] = newValue }
    }
}

struct NowPlayingZoomSource: ViewModifier {
    @Environment(\.nowPlayingZoomNamespace) private var zoomNamespace

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let zoomNamespace {
            content.matchedTransitionSource(id: NowPlayingZoom.sourceID, in: zoomNamespace)
        } else {
            content
        }
    }
}

struct NowPlayingZoomDestination: ViewModifier {
    @Environment(\.nowPlayingZoomNamespace) private var zoomNamespace

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let zoomNamespace {
            content.navigationTransition(.zoom(sourceID: NowPlayingZoom.sourceID, in: zoomNamespace))
        } else {
            content
        }
    }
}

enum PlayerArtworkSpace {
    static let root = "player.root"
    static let expanded = "player.expanded"
}

struct PlayerArtworkFrames: Equatable {
    var expanded: CGRect = .zero
    var mini: CGRect = .zero

    mutating func collect(_ next: Self, isMoving: Bool, isReady: Bool) {
        // Initial entrance needs a real source frame; an active flight must keep its endpoints.
        guard !isMoving || !isReady else { return }
        if next.mini.width > 0 { mini = next.mini }
        if next.expanded.width > 0 { expanded = next.expanded }
    }
}

struct PlayerArtworkFrameKey: PreferenceKey {
    static var defaultValue = PlayerArtworkFrames()
    static func reduce(value: inout PlayerArtworkFrames, nextValue: () -> PlayerArtworkFrames) {
        let next = nextValue()
        if next.expanded.width > 0 { value.expanded = next.expanded }
        if next.mini.width > 0 { value.mini = next.mini }
    }
}

extension View {
    func playerArtworkFrame(expanded: Bool) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: PlayerArtworkFrameKey.self,
                    value: expanded
                        ? PlayerArtworkFrames(expanded: geometry.frame(in: .named(PlayerArtworkSpace.expanded)))
                        : PlayerArtworkFrames(mini: geometry.frame(in: .named(PlayerArtworkSpace.root))))
            }
        }
    }
}

/// The full-bleed player has no carousel artwork slot to measure. Start its entrance
/// when mounted, including with missing artwork, an empty queue, and Reduce Motion.
struct PlayerPresentation: View {
    let drag: PlayerDragState
    @Environment(\.playerReduceMotion) private var reduceMotion

    var body: some View {
        NowPlayingView(drag: drag)
            .modifier(PlayerPresentationOpacity(progress: drag.progress, meter: drag.meter))
            .environment(\.playerInMotion, drag.isMoving)
            .onAppear { drag.finishEntrance(reduceMotion: reduceMotion) }
    }
}

/// The player dissolves over the stationary library; no screen edge or navigation row scales.
struct PlayerPresentationOpacity: AnimatableModifier {
    var progress: CGFloat
    let meter: PlayerProgressMeter
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue; meter.record(progress) }
    }
    func body(content: Content) -> some View {
        content
            .opacity(PlayerCoverGeometry.chromeOpacity(progress))
    }
}

private struct PlayerArtworkFramesKey: EnvironmentKey { static let defaultValue = PlayerArtworkFrames() }
extension EnvironmentValues {
    var playerArtworkFrames: PlayerArtworkFrames {
        get { self[PlayerArtworkFramesKey.self] }
        set { self[PlayerArtworkFramesKey.self] = newValue }
    }
}

/// The player stays in place. Only its current artwork is allowed to fly to the mini-player.
/// Keeping this named space outside the art slot lets an untransformed placeholder measure it.
struct PlayerForegroundMotion: ViewModifier {
    let drag: PlayerDragState
    var externallyFaded = false
    @Environment(\.playerReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.playerCoverProgress, drag.progress)
            .environment(\.playerArtworkInFlight, drag.isMoving && drag.isReady && !reduceMotion)
            .coordinateSpace(name: PlayerArtworkSpace.expanded)
            .opacity(!externallyFaded && reduceMotion ? Double(drag.progress) : 1)
    }
}

/// A sibling of the scrolling foreground, so the moving artwork cannot be cropped by the
/// carousel's projection surface or the ScrollView. Production and rendered-image tests use it.
struct PlayerArtworkOverlay<Artwork: View>: View {
    let progress: CGFloat
    let frames: PlayerArtworkFrames
    var visible = true
    var meter: PlayerProgressMeter? = nil
    @ViewBuilder var artwork: () -> Artwork

    var body: some View {
        GeometryReader { _ in
            artwork()
                .frame(width: frames.expanded.width, height: frames.expanded.height)
                .modifier(PlayerArtworkTransform(progress: progress, source: frames.expanded, destination: frames.mini, visible: visible, meter: meter))
                .position(x: frames.expanded.midX, y: frames.expanded.midY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PlayerArtworkTransform: GeometryEffect {
    var progress: CGFloat
    let source: CGRect
    let destination: CGRect
    var visible = true
    var meter: PlayerProgressMeter? = nil
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue; meter?.record(progress) }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(visible ? PlayerCoverGeometry.artworkTransform(progress: progress, source: source, destination: destination)
                            : CGAffineTransform(translationX: -10_000, y: 0))
    }
}

/// Visibility is discrete, while the flight's progress animates. Opacity interpolation would
/// briefly show two covers (or neither) when handing ownership to the overlay.
struct PlayerArtworkSlotVisibility: GeometryEffect {
    let hidden: Bool
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(hidden ? CGAffineTransform(translationX: -10_000, y: 0) : .identity)
    }
}

enum PlayerCoverGeometry {
    static func transform(progress: CGFloat, source: CGRect, destination: CGRect) -> CGAffineTransform {
        guard progress.isFinite, source.width > 0, source.height > 0, destination.width > 0, destination.height > 0 else { return .identity }
        let p = progress.clamped(0, 1)
        let small = max(destination.width / source.width, destination.height / source.height)
        let scale = small + (1 - small) * p
        let x = destination.midX + (source.midX - destination.midX) * p
        let y = destination.midY + (source.midY - destination.midY) * p
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                 tx: x - source.midX * scale, ty: y - source.midY * scale)
    }

    /// An artwork view has its own local origin; conjugate the root-space transform so its
    /// placeholder remains fixed while the painted pixels travel to the measured destination.
    static func artworkTransform(progress: CGFloat, source: CGRect, destination: CGRect) -> CGAffineTransform {
        let root = transform(progress: progress, source: source, destination: destination)
        return CGAffineTransform(translationX: source.minX, y: source.minY)
            .concatenating(root)
            .concatenating(CGAffineTransform(translationX: -source.minX, y: -source.minY))
    }

    static func collapseOpacity(_ fraction: CGFloat) -> Double {
        1 - chromeOpacity(fraction)
    }

    static func chromeOpacity(_ progress: CGFloat) -> Double {
        let p = progress.clamped(0, 1)
        return Double(p * p * (3 - 2 * p))
    }
}

/// Chrome joins the cover's motion, rather than waiting for an all-or-nothing completion flag.
struct PlayerChromeFade: ViewModifier {
    @Environment(PlayerDragState.self) private var drag
    func body(content: Content) -> some View {
        content.modifier(PlayerChromeOpacity(progress: drag.progress))
            .modifier(PlayerCollapseVisibility())
    }
}

/// Fade the stationary player over the first part of a pull. Past that short fade only the
/// artwork travels; layout, measurement and the active recognizer stay mounted throughout.
struct PlayerCollapseVisibility: ViewModifier {
    @Environment(PlayerDragState.self) private var drag
    func body(content: Content) -> some View {
        content.modifier(PlayerCollapseOpacity(fraction: drag.collapseFraction, meter: drag.meter))
    }
}

struct PlayerCollapseOpacity: AnimatableModifier {
    var fraction: CGFloat
    var meter: PlayerProgressMeter? = nil
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue; meter?.recordCollapse(fraction) }
    }
    func body(content: Content) -> some View { content.opacity(PlayerCoverGeometry.collapseOpacity(fraction)) }
}

struct PlayerChromeOpacity: AnimatableModifier {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View { content.opacity(PlayerCoverGeometry.chromeOpacity(progress)) }
}

/// Compensate the artwork's local corner radius for the shrinking foreground scale.
struct PlayerArtworkClip: ViewModifier {
    let isCurrent: Bool
    let side: CGFloat
    @Environment(PlayerDragState.self) private var drag
    @Environment(\.playerArtworkFrames) private var frames
    @Environment(\.playerReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let small = frames.mini.width / max(side, 1)
        let targetRadius = small > 0 ? Radius.small / small : Radius.large
        let progress = isCurrent && !reduceMotion ? drag.progress : 1
        let radius = targetRadius + (Radius.large - targetRadius) * progress
        content.clipShape(RoundedRectangle(cornerRadius: min(radius, side / 2), style: .continuous))
    }
}

/// Smoothly rounds the flying full-bleed cover from 0 pt (open) to MiniPlayer's corner radius (docked).
struct PlayerFlightCornerClip: AnimatableModifier {
    var progress: CGFloat
    let expandedSide: CGFloat
    let miniSide: CGFloat
    let miniCornerRadius: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let small = max(miniSide / max(expandedSide, 1), 0.01)
        let targetRadius = miniCornerRadius / small
        let p = progress.clamped(0, 1)
        let radius = targetRadius * (1 - p)
        content.clipShape(RoundedRectangle(cornerRadius: min(radius, expandedSide / 2), style: .continuous))
    }
}

struct PlayerBackdropFade: ViewModifier {
    let drag: PlayerDragState
    func body(content: Content) -> some View {
        content.modifier(PlayerBackdropOpacity(progress: drag.progress))
    }
}

private struct PlayerBackdropOpacity: AnimatableModifier {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let p = Double(progress.clamped(0, 1))
        content.opacity(1 - pow(1 - p, 2.2))
    }
}

/// The opacity profile the full-bleed player paints over its cover slot (see
/// `PlayerFullBleedBackground`). `s` is the vertical position normalised to the slot height.
enum PlayerCoverFeather {
    static func alpha(_ s: CGFloat, fadeStart: CGFloat, frosted: Bool) -> CGFloat {
        let start = fadeStart.clamped(0, 0.96)
        let span = 1 - start
        let stops: [(CGFloat, CGFloat)] = frosted
            ? [(0, 1), (start * 0.90, 1), (start + span * 0.24, 0.82), (start + span * 0.58, 0.42),
               (start + span * 0.84, 0.12), (1, 0)]
            : [(0, 1), (start, 1), (1, 0)]
        let x = s.clamped(0, 1)
        for index in 1..<stops.count {
            let (l0, a0) = stops[index - 1], (l1, a1) = stops[index]
            if x <= l1 {
                let t = l1 > l0 ? (x - l0) / (l1 - l0) : 1
                return a0 + (a1 - a0) * t
            }
        }
        return stops.last?.1 ?? 1
    }

    /// Gradient stops in the flying cover's own (0…1) space reproducing PlayerAdaptiveArtwork's
    /// vertical fade (top feather in frosted mode + bottom feather + slot backdrop mask).
    static func stops(cover: CGRect, slotHeight: CGFloat, fadeStart: CGFloat, frosted: Bool) -> [Gradient.Stop] {
        guard cover.height > 0, slotHeight > 0 else { return [.init(color: .white, location: 0), .init(color: .white, location: 1)] }
        let samples = 8
        let topBand = frosted ? min(max(0.14, 18 / cover.height), 1) : 0
        let bottomFeather: CGFloat = 0.12
        return (0...samples).map { index in
            let t = CGFloat(index) / CGFloat(samples)
            let s = (cover.minY + t * cover.height) / slotHeight
            let slotAlpha = alpha(s, fadeStart: fadeStart, frosted: frosted)
            let topAlpha: CGFloat = topBand > 0 ? (t / topBand).clamped(0, 1) : 1
            let bottomAlpha: CGFloat = t > (1 - bottomFeather) ? ((1 - t) / bottomFeather).clamped(0, 1) : 1
            return .init(color: .white.opacity(slotAlpha * topAlpha * bottomAlpha), location: t)
        }
    }
}

/// Blends the player's soft fade (applied while docked in Now Playing) into a crisp
/// thumbnail early in the flight, and rounds the corners towards the MiniPlayer radius.
struct PlayerFlightFeather: AnimatableModifier {
    var progress: CGFloat
    let stops: [Gradient.Stop]
    let expandedSize: CGSize
    let miniSide: CGFloat
    let miniCornerRadius: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = progress.clamped(0, 1)
        let lift = ((p - 0.04) / 0.56).clamped(0, 1)
        let feather = Double(lift * lift * (3 - 2 * lift))
        let side = max(min(expandedSize.width, expandedSize.height), 1)
        let small = max(miniSide / side, 0.01)
        let targetRadius = miniCornerRadius / small
        // Corners stay square while the cover sits in Now Playing, then round to MiniPlayer's radius.
        let round = 1 - ((p - 0.12) / 0.88).clamped(0, 1)
        let radius = targetRadius * round * round * (3 - 2 * round)
        // Morph non-square covers smoothly towards 1:1 as they dock into the square MiniPlayer slot.
        let clipWidth = side + (expandedSize.width - side) * p
        let clipHeight = side + (expandedSize.height - side) * p
        let clipRect = CGRect(
            x: (expandedSize.width - clipWidth) / 2,
            y: (expandedSize.height - clipHeight) / 2,
            width: clipWidth,
            height: clipHeight
        )
        content
            .clipShape(
                Path(roundedRect: clipRect, cornerRadius: min(radius, min(clipRect.width, clipRect.height) / 2), style: .continuous)
            )
            .mask {
                ZStack {
                    LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                    Color.white.opacity(1 - feather)
                }
            }
    }
}

/// The artwork that actually travels between Now Playing and the MiniPlayer.
struct PlayerFlightCover: View {
    let drag: PlayerDragState
    let song: Song
    let frames: PlayerArtworkFrames
    let screen: CGSize
    @Environment(AppSettings.self) private var settings
    @State private var image: UIImage?
    @State private var imagePath: String?

    private static let cacheSizes = [800, 600, 500, 320, 150, 144, 120]

    var body: some View {
        let appearance = settings.playerBackground
        let stops = PlayerCoverFeather.stops(
            cover: frames.expanded,
            slotHeight: PlayerArtworkComposition.artworkHeight(in: screen),
            fadeStart: CGFloat(appearance.fadeStart),
            frosted: appearance.gradientStyle == .frostedArtwork
        )
        Group {
            if let image, imagePath == song.url.path {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let cached = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 800, fallbackSizes: Self.cacheSizes) {
                Image(uiImage: cached).resizable().scaledToFill()
            } else {
                SongArtworkView(song: song, maxPixels: 800)
            }
        }
        .frame(width: frames.expanded.width, height: frames.expanded.height)
        .clipped()
        .modifier(PlayerFlightFeather(
            progress: drag.progress,
            stops: stops,
            expandedSize: frames.expanded.size,
            miniSide: frames.mini.width,
            miniCornerRadius: MiniPlayerMetrics.artworkCornerRadius
        ))
        .onChange(of: song.url.path, initial: true) { _, path in
            image = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 800, fallbackSizes: Self.cacheSizes)
            imagePath = path
        }
    }
}

struct MiniArtworkVisibility: ViewModifier {
    var enabled = true
    @Environment(PlayerDragState.self) private var drag
    @Environment(\.appNavigationIsShared) private var sharedNavigation
    @Environment(\.playerReduceMotion) private var reduceMotion
    @Environment(\.playerArtworkFrames) private var frames
    func body(content: Content) -> some View {
        if NowPlayingZoom.isSupported {
            content
        } else {
            let hasEndpoints = frames.expanded.width > 0 && frames.mini.width > 0
            let flightActive = !reduceMotion && drag.isMoving && drag.isReady && hasEndpoints
            let hidden = enabled && drag.isPresented && (flightActive || !sharedNavigation)
            content.opacity(hidden ? (flightActive ? 0 : 1 - PlayerCoverGeometry.chromeOpacity(drag.progress)) : 1)
        }
    }
}

/// The progress observer stays below NowPlayingView: dragging must not rebuild its lyrics,
/// transport, queue neighbourhood or artwork content on every touch event.
struct PlayerArtworkFlight<Artwork: View>: View {
    let drag: PlayerDragState
    let frames: PlayerArtworkFrames
    @ViewBuilder var artwork: (PlayerArtworkFrames) -> Artwork
    @Environment(\.playerReduceMotion) private var reduceMotion
    @State private var endpoints = PlayerArtworkFrames()

    var body: some View {
        if !reduceMotion {
            let fixed = endpoints.expanded.width > 0 && endpoints.mini.width > 0 ? endpoints : frames
            PlayerArtworkOverlay(progress: drag.progress, frames: fixed, visible: drag.isMoving && drag.isReady,
                                 meter: drag.meter) {
                artwork(fixed)
            }
                .environment(\.playerCoverProgress, drag.progress)
                .onChange(of: frames, initial: true) { _, next in
                    if !drag.isMoving || endpoints.expanded.width == 0 || endpoints.mini.width == 0 { endpoints = next }
                }
                .onChange(of: drag.isMoving) { _, _ in endpoints = frames }
        }
    }
}

/// Sampled only by native interpolation, never by target/layout evaluation.
final class PlayerProgressMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: CGFloat?
    private var collapse: CGFloat?
    func record(_ progress: CGFloat) { lock.withLock { value = progress } }
    func recordCollapse(_ fraction: CGFloat) { lock.withLock { collapse = fraction } }
    func read(fallback: CGFloat) -> CGFloat { lock.withLock { value ?? fallback } }
    func readCollapse(fallback: CGFloat) -> CGFloat { lock.withLock { collapse ?? fallback } }
    func reset() { lock.withLock { value = nil; collapse = nil } }
}

enum PlayerMotionTiming {
    static let duration: TimeInterval = 0.36
    static func presentation(reduceMotion: Bool, duration: TimeInterval = PlayerMotionTiming.duration,
                             delta: CGFloat = 1, velocity: CGFloat? = nil) -> Animation {
        guard !reduceMotion else { return .linear(duration: 0.16) }
        guard let velocity, abs(delta) > 0.001 else {
            return .timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)
        }
        // Continue at the released finger's speed, then decelerate on the same soft tail.
        let slope = velocity.isFinite ? max(velocity / delta, 0) : 0
        return .timingCurve(0.22, (Double(slope) * duration * 0.25).clamped(0.2, 0.9), 0.36, 1.0, duration: duration)
    }
}

@MainActor
@Observable
final class PlayerDragState {
    private(set) var translation: CGFloat = 0
    private(set) var progress: CGFloat = 1
    private(set) var collapseFraction: CGFloat = 0
    static let chromeFadeDistance: CGFloat = 90
    private(set) var isPresented = false
    private(set) var isReady = false
    private(set) var isMoving = true
    private(set) var isCollapsing = false
    private(set) var acceptsInput = false
    @ObservationIgnored let meter = PlayerProgressMeter()
    @ObservationIgnored private var animationID = UUID()
    @ObservationIgnored private var settlement: Task<Void, Never>?
    @ObservationIgnored private var wantsPresented = false
    @ObservationIgnored private var dragOrigin: CGFloat?
    @ObservationIgnored private var collapseOrigin: CGFloat?
    @ObservationIgnored var travel: CGFloat = 500

    func setPresented(_ presented: Bool, reduceMotion: Bool, velocity: CGFloat? = nil) {
        // Router notifications and a second close gesture must not restart/cancel removal.
        guard wantsPresented != presented else { return }
        wantsPresented = presented
        acceptsInput = presented
        isCollapsing = !presented
        dragOrigin = nil
        collapseOrigin = nil
        if presented && !isPresented {
            settlement?.cancel(); settlement = nil
            animationID = UUID()
            meter.reset()
            var instant = Transaction(); instant.disablesAnimations = true
            withTransaction(instant) {
                progress = 0
                collapseFraction = 0
                translation = 0
                isMoving = true
                isReady = false
                isPresented = true
            }
        } else {
            animate(to: presented ? 1 : 0, reduceMotion: reduceMotion, velocity: velocity)
        }
    }

    func update(_ distance: CGFloat) {
        guard acceptsInput, isReady, distance.isFinite else { return }
        if dragOrigin == nil {
            settlement?.cancel(); settlement = nil
            animationID = UUID()
            dragOrigin = meter.read(fallback: progress)
            collapseOrigin = meter.readCollapse(fallback: collapseFraction)
        }
        var instant = Transaction(); instant.disablesAnimations = true
        withTransaction(instant) {
            isMoving = true
            isCollapsing = distance > 0
            translation = max(distance, 0)
            progress = ((dragOrigin ?? 1) - translation / max(travel, 1)).clamped(0, 1)
            collapseFraction = ((collapseOrigin ?? 0) + translation / Self.chromeFadeDistance).clamped(0, 1)
        }
    }

    func finishEntrance(reduceMotion: Bool = false) {
        guard wantsPresented, !isReady else { return }
        isReady = true
        animate(to: 1, reduceMotion: reduceMotion)
    }
    func beginDismissal(reduceMotion: Bool = false, velocity: CGFloat? = nil) {
        setPresented(false, reduceMotion: reduceMotion, velocity: velocity.map { -$0 / max(travel, 1) })
    }
    func cancelGesture(reduceMotion: Bool = false) {
        guard acceptsInput, dragOrigin != nil else { return }
        restore(reduceMotion: reduceMotion)
    }
    func restore(reduceMotion: Bool = false) {
        guard wantsPresented else { return }
        isCollapsing = false
        dragOrigin = nil
        collapseOrigin = nil
        animate(to: 1, reduceMotion: reduceMotion)
    }

    private func animate(to target: CGFloat, reduceMotion: Bool, velocity: CGFloat? = nil) {
        settlement?.cancel()
        let id = UUID(); animationID = id
        let delta = target - meter.read(fallback: progress)
        let duration = reduceMotion ? 0.16 : target == 0
            ? (PlayerMotionTiming.duration * sqrt(Double(abs(delta)))).clamped(0.18, PlayerMotionTiming.duration)
            : PlayerMotionTiming.duration
        let deadline = ContinuousClock.now.advanced(by: .seconds(duration))
        withAnimation(PlayerMotionTiming.presentation(reduceMotion: reduceMotion, duration: duration, delta: delta, velocity: velocity)) {
            isMoving = true
            translation = 0
            progress = target
            collapseFraction = target == 0 ? 1 : 0
        }
        // Settle on the animation's own deadline, not SwiftUI's completion: without a view on
        // screen that completion fires at once, so a close reversed mid-way would already have
        // removed the player and the reopen would restart from nothing.
        settlement = Task { @MainActor [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, self.animationID == id, !Task.isCancelled else { return }
            self.settlement = nil
            self.meter.record(target)
            self.meter.recordCollapse(self.collapseFraction)
            self.isMoving = false
            if target == 0 && !self.wantsPresented { self.isPresented = false; self.isReady = false }
        }
    }
}
