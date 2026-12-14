import SwiftUI
import UIKit

/// The mini player's cover as last placed in window coordinates.
struct MiniArt: Equatable {
    var rect: CGRect
    var corner: CGFloat
}

/// Closed-form critically damped spring and cubic flight geometry ported from BitChord's PlayerDock.
enum PlayerDockMotion {
    static let stiffness: Double = 195
    static let settledPoints: CGFloat = 0.5
    static let leastSettle: CGFloat = 0.15
    static let fadeLead: CGFloat = 0.15
    static let scrimAlpha: Double = 0.32
    static let flickSpeed: CGFloat = 400
    static let reducedPace: Double = 3.5
    static let cardCorner: CGFloat = 8
    static let layoutWait: Duration = .milliseconds(180)
    static let layoutQuiet: Duration = .milliseconds(48)

    static func rect(open: CGRect, mini: CGRect, t: CGFloat, travel: CGFloat) -> CGRect {
        let ride = travel > 0 ? clamp((mini.minY - open.minY) / travel, 0, 1) : 0
        let from = open.offsetBy(dx: 0, dy: (1 - t) * travel * ride)
        func lerp(_ a: CGFloat, _ b: CGFloat, by share: CGFloat) -> CGFloat { a * (1 - share) + b * share }
        let grown = 1 - (1 - t) * (1 - t)
        return CGRect(
            x: lerp(mini.minX, from.minX, by: grown),
            y: flightY(open: open, mini: mini, t: t, travel: travel) ?? lerp(mini.minY, from.minY, by: t),
            width: lerp(mini.width, from.width, by: grown),
            height: lerp(mini.height, from.height, by: grown)
        )
    }

    private static func flightY(open: CGRect, mini: CGRect, t: CGFloat, travel: CGFloat) -> CGFloat? {
        guard travel > 0, t > 0 else { return nil }
        let ride = (mini.minY - open.minY) / travel
        guard ride >= 1.0 / 3 else { return nil }
        let left = 1 - t
        return open.minY + travel * (left + (3 * ride - 2) * left * left + (1 - 2 * ride) * left * left * left)
    }

    static func fade(_ t: CGFloat) -> CGFloat {
        clamp((t - fadeLead) / (1 - fadeLead), 0, 1)
    }

    static func pullRelease(offset: CGFloat, travel: CGFloat,
                            releaseVelocity: CGFloat, averageVelocity: CGFloat) -> (closes: Bool, velocity: CGFloat) {
        let speed = abs(releaseVelocity) >= abs(averageVelocity) ? releaseVelocity : averageVelocity
        let closes = abs(speed) >= flickSpeed ? speed > 0 : offset > travel * 0.25
        return (closes, speed)
    }

    static func spring(from: CGFloat, to: CGFloat, velocity: CGFloat,
                       elapsed: TimeInterval, threshold: CGFloat) -> (value: CGFloat, velocity: CGFloat, settled: Bool) {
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
    var docks: Bool

    var t: CGFloat { docks ? fraction : 1 }
    var stageOffset: CGFloat { docks && fraction == 0 ? 0 : (1 - fraction) * travel }
    var fade: Double { max(Double(PlayerDockMotion.fade(t)), 1.0 / 255) }
    var scrim: Double { PlayerDockMotion.scrimAlpha * Double(fraction) }

    func artworkRect(open: CGRect) -> CGRect {
        guard docks, let mini else { return open.offsetBy(dx: 0, dy: stageOffset) }
        return PlayerDockMotion.rect(open: open, mini: mini.rect, t: t, travel: travel)
    }

    func artworkCorner(openCorner: CGFloat = 0) -> CGFloat {
        guard docks, let mini else { return openCorner }
        let cornerTarget = openCorner == 0 ? PlayerDockMotion.cardCorner * (1 - t) : openCorner
        return mini.corner * (1 - t) + cornerTarget * t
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
        return DockFrame(fraction: fraction, travel: travel, mini: miniArt, docks: docks)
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
        let clampedFraction = min(max(1 - max(offset, 0) / travel, 0), 1)
        slide = nil
        stopLink()
        closing = false
        held = true
        cancelPendingOpen()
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
        let speed = min(max(-velocity / max(travel, 1), -cap), cap)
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
        let covers = isPresented && attached && !calm && fraction > 0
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
            threshold: PlayerDockMotion.settledPoints / max(travel, 1)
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

    private static let cacheSizes = [800, 600, 500, 320, 150, 144, 120]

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
        let dissolve = frame.t
        Group {
            if let image, imagePath == song.url.path {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let cached = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 800, fallbackSizes: Self.cacheSizes) {
                Image(uiImage: cached).resizable().scaledToFill()
            } else {
                SongArtworkView(song: song, maxPixels: 800)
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
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: song.url.path, initial: true) { _, path in
            image = ArtworkLoader.shared.cachedImage(for: song.url, maxPixels: 800, fallbackSizes: Self.cacheSizes)
            imagePath = path
        }
    }
}
