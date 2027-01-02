import SwiftUI
import UIKit

/// The mini player's cover as last placed in window coordinates.
struct MiniArt: Equatable {
    var rect: CGRect
    var corner: CGFloat
}

/// The floating mini player pill as last placed in window coordinates.
struct MiniPill: Equatable {
    var rect: CGRect
    var corner: CGFloat
}

/// Closed-form critically damped spring and pill-to-canvas expansion (Apple Music iOS 18/26 style).
enum PlayerDockMotion {
    static let stiffness: Double = 380
    static let closeStiffness: Double = 580
    static let settledPoints: CGFloat = 1.2
    static let leastSettle: CGFloat = 0.09
    static let scrimAlpha: Double = 0.32
    static let flickSpeed: CGFloat = 300
    static let reducedPace: Double = 3.5
    static let cardCorner: CGFloat = 8
    static let controlsSlide: CGFloat = 24
    static let layoutWait: Duration = .milliseconds(16)
    static let layoutQuiet: Duration = .milliseconds(16)

    static func dragSpan(for travel: CGFloat) -> CGFloat {
        max(travel * 0.55, 280)
    }

    static func rect(open: CGRect, mini: CGRect, t: CGFloat, travel: CGFloat) -> CGRect {
        let p = clamp(t, 0, 1)
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        return CGRect(
            x: lerp(mini.minX, open.minX),
            y: lerp(mini.minY, open.minY),
            width: lerp(mini.width, open.width),
            height: lerp(mini.height, open.height)
        )
    }

    static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let u = clamp((x - edge0) / max(edge1 - edge0, 0.0001), 0, 1)
        return u * u * (3 - 2 * u)
    }

    static func fade(_ t: CGFloat) -> CGFloat {
        smoothstep(0.00, 0.06, t)
    }

    static func contentFade(_ t: CGFloat) -> CGFloat {
        smoothstep(0.22, 0.74, t)
    }

    static func miniPillFade(_ t: CGFloat) -> CGFloat {
        1 - smoothstep(0.00, 0.16, t)
    }

    static func featherDissolve(_ t: CGFloat) -> CGFloat {
        smoothstep(0.28, 0.78, t)
    }

    static func pullRelease(offset: CGFloat, travel: CGFloat,
                            releaseVelocity: CGFloat, averageVelocity: CGFloat) -> (closes: Bool, velocity: CGFloat) {
        let speed = abs(releaseVelocity) >= abs(averageVelocity) ? releaseVelocity : averageVelocity
        let span = dragSpan(for: travel)
        let closes = abs(speed) >= flickSpeed ? speed > 0 : offset > span * 0.28
        return (closes, speed)
    }

    static func spring(from: CGFloat, to: CGFloat, velocity: CGFloat,
                       elapsed: TimeInterval, threshold: CGFloat,
                       stiffness: Double = stiffness) -> (value: CGFloat, velocity: CGFloat, settled: Bool) {
        let omega = stiffness.squareRoot()
        let tau = max(elapsed, 0)
        let d = Double(from - to), v = Double(velocity)
        let decay = exp(-omega * tau)
        let x = Double(to) + (d + (v + omega * d) * tau) * decay
        let speed = (v - omega * (v + omega * d) * tau) * decay
        let value = clamp(CGFloat(x), 0, 1)
        return (value, CGFloat(speed), abs(CGFloat(x) - to) <= threshold)
    }

    static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), high)
    }
}

struct DockFrame: Equatable {
    var fraction: CGFloat
    var travel: CGFloat
    var mini: MiniArt?
    var pill: MiniPill?
    var docks: Bool

    var t: CGFloat { docks ? fraction : 1 }
    var stageOffset: CGFloat { 0 }
    var fade: Double { Double(PlayerDockMotion.fade(t)) }
    var contentFade: Double { Double(PlayerDockMotion.contentFade(t)) }
    var featherDissolve: CGFloat { PlayerDockMotion.featherDissolve(t) }
    var controlsOffsetY: CGFloat { PlayerDockMotion.clamp(1 - t, 0, 1) * PlayerDockMotion.controlsSlide }
    var scrim: Double { PlayerDockMotion.scrimAlpha * Double(t) }
    /// Hide the resting cover slot until the flying cover is settled cleanly at `openRect`,
    /// then keep the resting cover opaque underneath while `PlayerDockCover` dissolves away.
    var slotHidden: Bool { docks && t < 0.91 }
    var coverOpacity: Double {
        guard docks else { return 0 }
        return Double(1 - PlayerDockMotion.smoothstep(0.91, 0.99, t))
    }

    func containerRect(screenSize: CGSize) -> CGRect {
        let full = CGRect(origin: .zero, size: screenSize)
        guard docks, let pill, t < 1 else { return full }
        return PlayerDockMotion.rect(open: full, mini: pill.rect, t: t, travel: travel)
    }

    var containerCorner: CGFloat {
        guard docks, let pill, t < 1 else { return 0 }
        return pill.corner * (1 - t)
    }

    func artworkRect(open: CGRect) -> CGRect {
        guard docks, let mini else { return open }
        let u = PlayerDockMotion.clamp(t, 0, 1)
        let px = 1 - pow(1 - u, 1.55)
        let py = 1 - pow(1 - u, 1.32)
        func lerp(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }
        return CGRect(
            x: lerp(mini.rect.minX, open.minX, px),
            y: lerp(mini.rect.minY, open.minY, py),
            width: lerp(mini.rect.width, open.width, px),
            height: lerp(mini.rect.height, open.height, py)
        )
    }

    func artworkCorner(openCorner: CGFloat = 0) -> CGFloat {
        guard docks, let mini else { return openCorner }
        let cornerTarget = openCorner == 0 ? PlayerDockMotion.cardCorner * (1 - t) : openCorner
        let base = mini.corner * (1 - t) + cornerTarget * t
        return openCorner == 0 ? base * (1 - featherDissolve) : base
    }
}

@MainActor
@Observable
final class PlayerDock {
    private(set) var isPresented = false
    private(set) var fraction: CGFloat = 0
    private(set) var coversMiniArt = false
    private(set) var isMoving = false
    var travel: CGFloat = 0

    private var miniArt: MiniArt?
    private var miniPill: MiniPill?
    private var attached = false
    @ObservationIgnored private var lastLayoutChange = ContinuousClock.now
    @ObservationIgnored private var closing = false
    @ObservationIgnored private var held = false
    @ObservationIgnored private var pendingOpenVelocity: CGFloat?
    @ObservationIgnored private var layoutWait: Task<Void, Never>?
    @ObservationIgnored private var slide: Slide?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored var reduceMotionProvider: () -> Bool = { UIAccessibility.isReduceMotionEnabled }

    private struct Slide {
        var from: CGFloat
        var to: CGFloat
        var velocity: CGFloat
        var start: CFTimeInterval?
        var then: (@MainActor () -> Void)?
    }

    var onDismissComplete: (() -> Void)?

    func frame() -> DockFrame {
        let docks = !reduceMotionProvider() && miniArt != nil && travel > 0
        return DockFrame(fraction: fraction, travel: travel, mini: miniArt, pill: miniPill, docks: docks)
    }

    func open(velocity: CGFloat = 0) {
        held = false
        if isPresented {
            if pendingOpenVelocity != nil { return }
            if !closing, slide == nil, fraction == 1 { return }
            if !closing, slide?.to == 1, velocity == 0 { return }
        }
        closing = false
        guard !isPresented else {
            start(to: 1, velocity: velocity)
            return
        }
        setFraction(0)
        pendingOpenVelocity = velocity
        isPresented = true
        refreshFlags()
        layoutWait?.cancel()
        layoutWait = Task { [weak self] in
            try? await Task.sleep(for: PlayerDockMotion.layoutWait)
            guard !Task.isCancelled else { return }
            self?.startPendingOpen()
        }
    }

    func close(velocity: CGFloat = 0) {
        held = false
        guard isPresented, !closing else { return }
        closing = true
        cancelPendingOpen()
        if fraction == 0 || travel <= 0 {
            finishClose()
            return
        }
        start(to: 0, velocity: max(velocity, 0)) { [weak self] in
            self?.finishClose()
        }
    }

    func hold(offset: CGFloat) {
        guard travel > 0, isPresented else { return }
        let span = PlayerDockMotion.dragSpan(for: travel)
        let clampedFraction = min(max(1 - max(offset, 0) / span, 0), 1)
        slide = nil
        stopLink()
        closing = false
        held = true
        cancelPendingOpen()
        setFraction(clampedFraction)
        refreshFlags()
    }

    func holdMiniPull(distance: CGFloat) {
        guard travel > 0 else { return }
        let span = PlayerDockMotion.dragSpan(for: travel)
        let clampedFraction = min(max(distance / span, 0), 1)
        slide = nil
        stopLink()
        closing = false
        held = true
        cancelPendingOpen()
        if !isPresented { isPresented = true }
        setFraction(clampedFraction)
        refreshFlags()
    }

    func abandonHold(settlingOpen: Bool = true) {
        guard held else { return }
        if settlingOpen { open() } else { close() }
    }

    func reportMiniArt(_ art: MiniArt) {
        if miniArt != art { miniArt = art }
    }

    func reportMiniPill(_ pill: MiniPill) {
        if miniPill != pill { miniPill = pill }
    }

    func playerDidAppear() {
        attached = true
        startOnceLayoutSettles()
        refreshFlags()
    }

    func layoutDidChange() {
        lastLayoutChange = ContinuousClock.now
    }

    func playerDidDisappear() {
        attached = false
        refreshFlags()
    }

    // MARK: Private

    private func start(to target: CGFloat, velocity: CGFloat, then: (@MainActor () -> Void)? = nil) {
        let cap = abs(target - fraction) / PlayerDockMotion.leastSettle
        let span = PlayerDockMotion.dragSpan(for: travel)
        let speed = min(max(-velocity / max(span, 1), -cap), cap)
        slide = Slide(from: fraction, to: target, velocity: speed, start: nil, then: then)
        refreshFlags()
        startLink()
    }

    private func startOnceLayoutSettles() {
        Task { [weak self] in
            while let self, self.pendingOpenVelocity != nil, ContinuousClock.now - self.lastLayoutChange < PlayerDockMotion.layoutQuiet {
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.startPendingOpen()
        }
    }

    private func startPendingOpen() {
        guard let velocity = pendingOpenVelocity, isPresented else { return }
        cancelPendingOpen()
        start(to: 1, velocity: velocity)
    }

    private func cancelPendingOpen() {
        pendingOpenVelocity = nil
        layoutWait?.cancel()
        layoutWait = nil
    }

    private func finishClose() {
        slide = nil
        stopLink()
        setFraction(0)
        isPresented = false
        closing = false
        refreshFlags()
        onDismissComplete?()
    }

    private func setFraction(_ value: CGFloat) {
        if fraction != value { fraction = value }
    }

    private func refreshFlags() {
        let calm = reduceMotionProvider()
        let moving = isPresented && fraction < 1 && !calm && miniArt != nil
        let covers = isPresented && !calm && (attached || fraction > 0)
        if moving != isMoving { isMoving = moving }
        if covers != coversMiniArt { coversMiniArt = covers }
    }

    private func startLink() {
        guard link == nil else { return }
        let clock = FrameClock { [weak self] now in
            self?.step(to: now)
        }
        let link = CADisplayLink(target: clock, selector: #selector(FrameClock.fire(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    private func step(to now: CFTimeInterval) {
        guard var current = slide else { return }
        let start = current.start ?? now
        if current.start == nil {
            current.start = now
            slide = current
        }
        let result = PlayerDockMotion.spring(
            from: current.from,
            to: current.to,
            velocity: current.velocity,
            elapsed: (now - start) * (reduceMotionProvider() ? PlayerDockMotion.reducedPace : 1),
            threshold: PlayerDockMotion.settledPoints / max(travel, 1),
            stiffness: current.to == 0 ? PlayerDockMotion.closeStiffness : PlayerDockMotion.stiffness
        )
        setFraction(result.settled ? current.to : result.value)
        refreshFlags()
        guard result.settled else { return }
        slide = nil
        stopLink()
        current.then?()
    }
}

@MainActor
private final class FrameClock: NSObject {
    private let tick: @MainActor (CFTimeInterval) -> Void
    init(tick: @escaping @MainActor (CFTimeInterval) -> Void) { self.tick = tick }
    @objc func fire(_ link: CADisplayLink) { tick(link.timestamp) }
}

/// Lightweight flying artwork driven directly by PlayerDock's CADisplayLink spring.
struct PlayerDockCover: View {
    let song: Song
    let frame: DockFrame
    let openRect: CGRect
    let screen: CGSize
    @Environment(AppSettings.self) private var settings
    @State private var image: UIImage?
    @State private var imagePath: String?

    private static let cacheSizes = [1200, 800, 600, 500, 340, 320, 180, 150, 144, 120]

    var body: some View {
        let appearance = settings.playerBackground
        let rect = frame.artworkRect(open: openRect)
        let corner = frame.artworkCorner()
        let stops = PlayerCoverFeather.stops(
            cover: openRect,
            slotHeight: PlayerArtworkComposition.artworkHeight(in: screen),
            fadeStart: CGFloat(appearance.fadeStart),
            frosted: appearance.gradientStyle == .frostedArtwork
        )
        let dissolve = frame.featherDissolve
        let shadowAlpha = Double(1 - PlayerDockMotion.smoothstep(0.0, 0.14, frame.t))
        let needsSideFeather = openRect.width < screen.width - 0.5 && dissolve > 0.001
        Group {
            if let image, imagePath == song.url.path {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let cached = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 1200, fallbackSizes: Self.cacheSizes) {
                Image(uiImage: cached).resizable().scaledToFill()
            } else {
                SongArtworkView(song: song, maxPixels: 1200)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .mask {
            ZStack {
                LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                Color.white.opacity(Double(1 - dissolve))
            }
        }
        .mask {
            if needsSideFeather {
                let side = PlayerArtworkComposition.sideFeather
                ZStack {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: side),
                        .init(color: .white, location: 1 - side),
                        .init(color: .clear, location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                    Color.white.opacity(Double(1 - dissolve))
                }
            } else {
                Color.white
            }
        }
        .shadow(color: .black.opacity(0.14 * shadowAlpha), radius: 5 * shadowAlpha, y: 2 * shadowAlpha)
        .opacity(frame.coverOpacity)
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: song.url.path, initial: true) { _, path in
            image = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 1200, fallbackSizes: Self.cacheSizes)
            imagePath = path
        }
        .task(id: song.url.path) {
            let path = song.url.path
            if let current = image, imagePath == path, max(current.size.width, current.size.height) >= 600 {
                return
            }
            if let hiRes = await ArtworkLoader.shared.image(for: song.url, maxPixels: 1200), !Task.isCancelled {
                image = hiRes
                imagePath = path
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { note in
            guard note.object as? String == song.url.path else { return }
            if let updated = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 1200, fallbackSizes: Self.cacheSizes) {
                image = updated
                imagePath = song.url.path
            }
        }
    }
}
