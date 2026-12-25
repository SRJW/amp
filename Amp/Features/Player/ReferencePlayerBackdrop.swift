import SwiftUI
import UIKit

private struct ArtworkSlideFrame: Identifiable {
    let id: String
    let image: UIImage?
    let dominant: Color
    let statusProfile: PlayerArtworkStatusProfile?
    let mesh: PlayerArtworkMesh?
    let topMesh: PlayerArtworkMesh?
    let legacyPalette: PlayerLegacyMeshPalette?
    let coverSignature: UInt64?
    var isFullResolution = true
}

@MainActor
private final class ArtworkSlideFrameCache {
    static let shared = ArtworkSlideFrameCache()
    private var entries: [(id: String, frame: ArtworkSlideFrame)] = []
    private let capacity = 8

    func get(_ id: String) -> ArtworkSlideFrame? {
        entries.first { $0.id == id }?.frame
    }

    func put(_ frame: ArtworkSlideFrame) {
        entries.removeAll { $0.id == frame.id }
        entries.insert((frame.id, frame), at: 0)
        if entries.count > capacity { entries.removeLast(entries.count - capacity) }
    }
}

struct ReferencePlayerBackdrop: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Environment(\.colorScheme) private var scheme
    let song: Song?
    @Binding var artworkDrag: Double
    @Environment(PlayerController.self) private var player
    @Environment(AnimatedArtworkStore.self) private var animatedArtworkStore: AnimatedArtworkStore?
    @AppStorage("player.animatedArtworkEnabled") private var animatedArtworkEnabled = false
    @State private var animatedArtwork: AnimatedArtwork?
    @Environment(\.playerReduceMotion) private var reduceMotion
    @State private var frames: ArtworkSlideQueue<ArtworkSlideFrame>
    @State private var progress = 1.0
    @State private var artworkRevision = 0
    @State private var settlement: Task<Void, Never>?
    @State private var nextCover: ArtworkSlideFrame?
    @State private var previousCover: ArtworkSlideFrame?
    @State private var neighbourOwner: String?
    @State private var lastDragDirection = 1
    @State private var safeAreaTop: CGFloat = 0
    private static let duration = 0.88

    init(song: Song?, artworkDrag: Binding<Double>) {
        self.song = song
        self._artworkDrag = artworkDrag
        var initial = ArtworkSlideQueue<ArtworkSlideFrame>()
        if let url = song?.url {
            let revision = ArtworkLoader.shared.revision(for: url.path)
            let expectedID = "\(url.path)|\(revision)"
            if let cachedFrame = ArtworkSlideFrameCache.shared.get(expectedID) {
                initial.replaceCurrent(cachedFrame)
            } else if let cachedImage = ArtworkLoader.shared.cachedImage(
                for: url,
                maxPixels: 1600,
                fallbackSizes: [800, 600, 500, 320, 150, 144, 120]
            ) {
                let dominantARGB = LyricsPaletteCache.shared.cachedPalette(for: url)?.artworkDominant
                    ?? LyricsPalette.fallback.artworkDominant
                let signature = Self.coverSignature(for: cachedImage)
                let seedString = signature.map(String.init) ?? url.path
                let isFull = max(cachedImage.size.width * cachedImage.scale, cachedImage.size.height * cachedImage.scale) > 500
                let seeded = ArtworkSlideFrame(
                    id: expectedID,
                    image: cachedImage,
                    dominant: Color(argb: dominantARGB),
                    statusProfile: PlayerArtworkStatusProfile(image: cachedImage, dominant: dominantARGB),
                    mesh: PlayerArtworkMesh(image: cachedImage, seedString: seedString, edge: .bottom),
                    topMesh: PlayerArtworkMesh(image: cachedImage, seedString: seedString, edge: .top),
                    legacyPalette: PlayerLegacyMeshPalette(image: cachedImage),
                    coverSignature: signature,
                    isFullResolution: isFull && LyricsPaletteCache.shared.cachedPalette(for: url) != nil
                )
                initial.replaceCurrent(seeded)
            }
        }
        self._frames = State(initialValue: initial)
    }

    private var dragDirection: Int { artworkDrag == 0 ? lastDragDirection : (artworkDrag < 0 ? 1 : -1) }
    private var dragProgress: Double { min(abs(artworkDrag), 1) }
    private var neighbour: ArtworkSlideFrame? {
        guard neighbourOwner == frames.current?.id else { return nil }
        let candidate = dragDirection > 0 ? nextCover : previousCover
        if let candidate, let current = frames.current,
           candidate.coverSignature != nil,
           candidate.coverSignature == current.coverSignature {
            return nil
        }
        return candidate
    }
    private var base: Color { (frames.outgoing ?? frames.current)?.dominant ?? Color(argb: LyricsPalette.fallback.artworkDominant) }
    private var target: Color? { frames.moving ? frames.current?.dominant : neighbour?.dominant }
    private var baseMesh: PlayerArtworkMesh? { (frames.outgoing ?? frames.current)?.mesh }
    private var targetMesh: PlayerArtworkMesh? { frames.moving ? frames.current?.mesh : neighbour?.mesh }
    private var baseLegacyPalette: PlayerLegacyMeshPalette? { (frames.outgoing ?? frames.current)?.legacyPalette }
    private var targetLegacyPalette: PlayerLegacyMeshPalette? { frames.moving ? frames.current?.legacyPalette : neighbour?.legacyPalette }
    private var blend: Double { frames.moving ? progress : dragProgress }
    private var outgoingCover: ArtworkSlideFrame? { frames.moving ? frames.outgoing : frames.current }
    private var incomingCover: ArtworkSlideFrame? { frames.moving ? frames.current : neighbour }
    private var visibleDirection: Int { frames.moving ? frames.direction : dragDirection }
    private var resolvedHasArtwork: Bool {
        let active = blend >= 0.5 ? (incomingCover ?? outgoingCover) : outgoingCover
        return active == nil ? true : (active?.image != nil)
    }

    var body: some View {
        Group {
            if outgoingCover?.image == nil || (incomingCover != nil && incomingCover?.image == nil) {
                GeometryReader { geometry in
                    ZStack(alignment: .top) {
                        wholeSurface(outgoingCover)
                        if let incomingCover { wholeSurface(incomingCover).opacity(blend.clamped(0, 1)) }
                        PlayerAdaptiveStatusBar(current: outgoingCover?.statusProfile ?? emptyProfile,
                                                next: incomingCover.map { $0.statusProfile ?? emptyProfile },
                                                blend: blend, size: geometry.size, safeAreaTop: safeAreaTop,
                                                onSchemeChange: { router.playerStatusBarScheme = $0 })
                    }
                }
            } else {
        PlayerFullBleedBackground(dominant: base, secondaryDominant: target,
                                  mesh: baseMesh, secondaryMesh: targetMesh,
                                  legacyPalette: baseLegacyPalette, secondaryLegacyPalette: targetLegacyPalette,
                                  trackKey: song?.url.path,
                                  blend: blend, appearance: settings.playerBackground,
                                  statusProfile: outgoingCover?.statusProfile, secondaryStatusProfile: incomingCover?.statusProfile,
                                  safeAreaTop: safeAreaTop,
                                  onStatusBarScheme: { router.playerStatusBarScheme = $0 }) {
            GeometryReader { geometry in
                ZStack {
                    // Keep the same two layer slots when a drag becomes a committed skip.
                    // Replacing conditional branches here discards their presentation state.
                    if let outgoingCover { cover(outgoingCover, size: geometry.size, incoming: false, amount: blend, direction: visibleDirection) }
                    if let incomingCover { cover(incomingCover, size: geometry.size, incoming: true, amount: blend, direction: visibleDirection) }
                    let imageSize = (incomingCover ?? outgoingCover)?.image?.size ?? CGSize(width: geometry.size.width, height: geometry.size.width)
                    let coverRect = PlayerArtworkComposition.playerFrame(image: imageSize, viewport: geometry.size)
                    Color.clear
                        .frame(width: coverRect.width, height: coverRect.height)
                        .playerArtworkFrame(expanded: true)
                        .position(x: coverRect.midX, y: coverRect.midY)
                }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }
        }
            }
        }
        .preference(key: PlayerArtworkPresenceKey.self, value: resolvedHasArtwork)
        .onChange(of: resolvedHasArtwork, initial: true) { _, hasArtwork in
            router.playerHasArtwork = hasArtwork
        }
        .onPreferenceChange(PlayerStatusBarSchemeKey.self) { scheme in
            if let scheme { router.playerStatusBarScheme = scheme }
        }
        .background {
            PlayerArtworkSafeAreaProbe { safeAreaTop = $0 }.frame(width: 0, height: 0)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: artworkDrag) { _, value in
            if value != 0 { lastDragDirection = value < 0 ? 1 : -1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { note in
            if note.object as? String == song?.url.path { artworkRevision += 1 }
        }
        .task(id: "\(player.state.currentEntry?.id.uuidString ?? "")|\(song?.url.path ?? "")|\(artworkRevision)") {
            let direction = player.artworkDirection
            guard let url = song?.url else { settle(); frames = ArtworkSlideQueue(); return }
            let expectedID = "\(url.path)|\(ArtworkLoader.shared.revision(for: url.path))"
            let frame: ArtworkSlideFrame
            if let current = frames.current, current.id == expectedID, current.isFullResolution {
                frame = current
            } else {
                // A swipe already displays this decoded cover. Reuse it without waiting for
                // another asynchronous load while the released finger's frame is held still.
                let cached = [nextCover, previousCover].compactMap { $0 }.first { $0.id == expectedID }
                    ?? ArtworkSlideFrameCache.shared.get(expectedID)
                let loaded = cached == nil ? await load(url) : cached
                guard let resolved = loaded, !Task.isCancelled else { return }
                frame = resolved
                ArtworkSlideFrameCache.shared.put(frame)
                let sameTrackOrCover = !frames.moving && (
                    frames.current?.id == expectedID ||
                    (frame.coverSignature != nil && frame.coverSignature == frames.current?.coverSignature) ||
                    (frame.image == nil && frames.current != nil && frames.current?.image == nil)
                )
                if sameTrackOrCover {
                    frames.replaceCurrent(frame)
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { artworkDrag = 0 }
                    progress = 1
                } else {
                    let start = direction == dragDirection ? dragProgress : 0
                    let began = frames.offer(frame, direction: direction)
                    if began { animatePair(from: start) }
                    else if !frames.moving {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { artworkDrag = 0 }
                        progress = 1
                    }
                }
            }
            // Decode only the two adjacent covers, outside the gesture's input callbacks.
            let state = player.state
            let next = PlayOrder.next(after: state.currentIndex, count: state.queue.count, repeatMode: state.repeatMode, userSkip: true)
            let previous = PlayOrder.previous(before: state.currentIndex, count: state.queue.count, repeatMode: state.repeatMode)
            let nextURL = next.flatMap { state.queue.indices.contains($0) ? state.queue[$0].song.url : nil }
            let previousURL = previous.flatMap { state.queue.indices.contains($0) ? state.queue[$0].song.url : nil }
            async let nextFrame = loadOptional(nextURL)
            async let previousFrame = loadOptional(previousURL)
            let (newNext, newPrevious) = await (nextFrame, previousFrame)
            guard !Task.isCancelled else { return }
            nextCover = newNext
            previousCover = newPrevious
            neighbourOwner = frame.id
        }
        .task(id: "\(animatedArtworkEnabled)|\(song?.artist ?? "")|\(song?.album ?? "")") {
            animatedArtwork = nil
            guard animatedArtworkEnabled, let song, let store = animatedArtworkStore else { return }
            let result = await store.artwork(for: song)
            guard !Task.isCancelled else { return }
            animatedArtwork = result
        }
        .onChange(of: reduceMotion) { _, _ in settle() }
        .onDisappear { settle() }
    }

    private var emptyProfile: PlayerArtworkStatusProfile {
        PlayerArtworkStatusProfile(solid: scheme == .light ? .white : .black)
    }

    @ViewBuilder private func wholeSurface(_ frame: ArtworkSlideFrame?) -> some View {
        if let frame, frame.image != nil {
            PlayerFullBleedBackground(dominant: frame.dominant, mesh: frame.mesh,
                                      legacyPalette: frame.legacyPalette, trackKey: song?.url.path,
                                      appearance: settings.playerBackground,
                                      safeAreaTop: safeAreaTop, showsStatusProtection: false) {
                GeometryReader { geometry in
                    cover(frame, size: geometry.size, incoming: false, amount: 1, direction: visibleDirection)
                }
            }
        } else { PlayerMissingArtworkBackdrop() }
    }

    private func loadOptional(_ url: URL?) async -> ArtworkSlideFrame? {
        guard let url else { return nil }
        return await load(url)
    }

    private func load(_ url: URL) async -> ArtworkSlideFrame? {
        let revision = ArtworkLoader.shared.revision(for: url.path)
        async let image = ArtworkLoader.shared.image(for: url, maxPixels: 1600)
        async let colors = LyricsPaletteCache.shared.palette(for: url)
        let (loaded, sampled) = await (image, colors)
        guard !Task.isCancelled, revision == ArtworkLoader.shared.revision(for: url.path) else { return nil }
        let signature = loaded.flatMap(Self.coverSignature(for:))
        let seedString = signature.map(String.init) ?? url.path
        return ArtworkSlideFrame(id: "\(url.path)|\(revision)", image: loaded, dominant: Color(argb: sampled.artworkDominant),
                                 statusProfile: loaded.map { PlayerArtworkStatusProfile(image: $0, dominant: sampled.artworkDominant) },
                                 mesh: loaded.flatMap { PlayerArtworkMesh(image: $0, seedString: seedString, edge: .bottom) },
                                 topMesh: loaded.flatMap { PlayerArtworkMesh(image: $0, seedString: seedString, edge: .top) },
                                 legacyPalette: loaded.flatMap { PlayerLegacyMeshPalette(image: $0) },
                                 coverSignature: signature)
    }

    private static func coverSignature(for image: UIImage) -> UInt64? {
        guard let cgImage = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = 8
        var pixels = [UInt32](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for pixel in pixels {
            let quantized = ((pixel >> 19) & 0x1F) | (((pixel >> 11) & 0x1F) << 5) | (((pixel >> 3) & 0x1F) << 10)
            hash ^= UInt64(quantized)
            hash &*= 0x0000_0100_0000_01b3
        }
        return hash
    }

    private func cover(_ frame: ArtworkSlideFrame, size: CGSize, incoming: Bool, amount: Double, direction: Int) -> some View {
        let isFrosted = settings.playerBackground.gradientStyle == .frostedArtwork
        let topBlur = max(settings.playerBackground.blur * (PlayerArtworkMesh.defaultBlurRadius / 24.0), 0)
        return ArtworkSlideLayer(progress: amount, direction: direction, incoming: incoming,
                          reduceMotion: reduceMotion, size: size, overscan: PlayerArtworkComposition.transitionOverscan) {
            ZStack {
                frame.dominant
                if let image = frame.image {
                    PlayerAdaptiveArtwork(image: image, size: size, safeAreaTop: 0, immersive: true,
                                          upperPalette: frame.statusProfile?.upperPalette,
                                          topMesh: isFrosted ? frame.topMesh : nil,
                                          topMeshBlur: topBlur)
                    let matchesCurrentSong = song.map { frame.id.hasPrefix($0.url.path + "|") } ?? false
                    let streamURL = matchesCurrentSong
                        ? (animatedArtwork?.tallStreamURL ?? animatedArtwork?.squareStreamURL)
                        : nil
                    if let streamURL, (incoming || !frames.moving), !reduceMotion {
                        let aspect = animatedArtwork?.tallStreamURL != nil
                            ? CGSize(width: 3, height: 4)
                            : image.size
                        let rect = PlayerArtworkComposition.playerFrame(image: aspect, viewport: size)
                        AnimatedArtworkVideoView(url: streamURL, isPlaying: player.state.isPlaying)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .white, location: 0),
                                        .init(color: .white, location: 0.88),
                                        .init(color: .clear, location: 1)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                else {
                    frame.dominant
                    Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.white.opacity(0.2))
                }
            }
        }
    }

    private func animatePair(from start: Double = 0) {
        settlement?.cancel()
        let duration = reduceMotion ? 0.18 : max(0.18, Self.duration * (1 - start))
        let animation: Animation = reduceMotion ? .easeInOut(duration: duration)
            : start > 0 ? .timingCurve(0.16, 1, 0.3, 1, duration: duration)
            : .timingCurve(0.42, 0, 0.58, 1, duration: duration)
        var instant = Transaction(animation: nil); instant.disablesAnimations = true
        withTransaction(instant) { progress = start; artworkDrag = 0 }
        settlement = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            withAnimation(animation) { progress = 1 }
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            var instant = Transaction(animation: nil); instant.disablesAnimations = true
            var another = false
            withTransaction(instant) { another = frames.finish() }
            if another { animatePair() }
            else { settlement = nil }
        }
    }

    private func settle() {
        settlement?.cancel(); settlement = nil
        var instant = Transaction(animation: nil); instant.disablesAnimations = true
        withTransaction(instant) { frames.settleImmediately(); progress = 1; artworkDrag = 0 }
    }
}
