import AVFoundation
import Foundation
import Darwin

/// The app's audio graph (what ExoPlayer + its audio processors were on Android):
///
///     deck A: player node → transition stage ┐
///                                            ├→ mixer → equaliser → main mixer → output
///     deck B: player node → transition stage ┘                      └ tap (visualizer, meter)
///
/// One deck plays at a time; both play during a crossfade. Because both decks run on the same
/// render clock, the incoming track starts on the exact sample its fade-in begins, and the
/// outgoing track keeps playing on its own deck (no hand-over between players as on Android).
/// Consecutive tracks with the same format are queued back to back on one deck: gapless.
@MainActor
final class AudioEngine {
    /// One player node and its transition stage.
    final class Deck {
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        let stage = TransitionStageKernel()
        var stageUnit: AVAudioUnit?
        var format: AVAudioFormat?
        /// Segments scheduled on this deck since its last play(), in order.
        var segments: [Segment] = []
        /// Bumped whenever the deck is stopped, so callbacks of earlier schedules are ignored.
        var generation = 0
        /// The render clock may be unavailable after pausing the node.
        var pausedFrame: AVAudioFramePosition = 0
        var tempoRecoveryTask: Task<Void, Never>?
    }

    struct Segment {
        let entryId: UUID
        let file: AVAudioFile
        /// First frame of the file that plays.
        let fileStartFrame: AVAudioFramePosition
        let frameCount: AVAudioFrameCount
        /// Player sample time at which this segment starts (frames since the deck's play()).
        let deckStartFrame: AVAudioFramePosition
    }

    enum EngineError: Error {
        case notReady
        case unreadable(URL)
    }

    /// An entry played to its end on its own. Main thread.
    var onEntryFinished: ((UUID) -> Void)?
    /// The engine was rebuilt after a route or configuration change.
    var onConfigurationChange: (() -> Void)?

    let eqKernel = EqKernel()
    let tap = AudioTap()

    private let engine = AVAudioEngine()
    private let filePreloader = AudioFilePreloader()
    private let mixer = AVAudioMixerNode()
    private var eqUnit: AVAudioUnit?
    private let decks = [Deck(), Deck()]
    private var activeIndex = 0
    private struct PreviewSchedule {
        let outgoingID: UUID
        let incomingID: UUID
        let outgoingHost: UInt64
        let incomingHost: UInt64
        let clock: TransitionPreviewClock
        let latencyMs: Double
    }
    private var previewSchedule: PreviewSchedule?
    private(set) var isReady = false
    private var configurationObserver: NSObjectProtocol?
    private var pausedAtHostTime: UInt64?

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    var active: Deck { decks[activeIndex] }

    /// What the app hands to iOS after its processing (nil before the graph is built).
    var outputFormat: AVAudioFormat? { isReady ? engine.mainMixerNode.outputFormat(forBus: 0) : nil }
    /// The PCM format the playing file is decoded to, before the app's processing.
    var decodedFormat: AVAudioFormat? { currentSegment(active)?.file.processingFormat }
    var isRunning: Bool { engine.isRunning }
    /// Whether the equaliser and transition stages are in the graph (they are unless bypassed by Bit-Perfect or unavailable).
    var hasProcessing: Bool { eqUnit != nil && !bitPerfectEnabled }
    private(set) var bitPerfectEnabled = false
    private var requestedHardwareRate: Double = 0
    var other: Deck { decks[1 - activeIndex] }

    /// Enables or disables Bit-Perfect / Direct Output mode (bypasses EQ, transition stages, and requests track-native hardware sample rate).
    func setBitPerfect(_ enabled: Bool) {
        guard bitPerfectEnabled != enabled else { return }
        bitPerfectEnabled = enabled
        if !enabled {
            requestedHardwareRate = 0
            try? AVAudioSession.sharedInstance().setPreferredSampleRate(0)
        }
        guard isReady else { return }
        let wasRunning = engine.isRunning
        if wasRunning { engine.pause() }
        if enabled, let currentRate = decodedFormat?.sampleRate, currentRate > 0 {
            applyPreferredHardwareSampleRate(currentRate)
        }
        reconnectGraph()
        if wasRunning { try? engine.start() }
    }

    private func applyPreferredHardwareSampleRate(_ sampleRate: Double) {
        guard bitPerfectEnabled, sampleRate > 0 else { return }
        if abs(requestedHardwareRate - sampleRate) < 1 { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setPreferredSampleRate(sampleRate)
            requestedHardwareRate = sampleRate
        } catch {
            NSLog("amp: setPreferredSampleRate(\(sampleRate)) failed: \(error)")
        }
    }

    private func reconnectGraph() {
        engine.disconnectNodeOutput(mixer)
        if let eqUnit { engine.disconnectNodeOutput(eqUnit) }
        for (index, deck) in decks.enumerated() {
            engine.disconnectNodeOutput(deck.player)
            engine.disconnectNodeOutput(deck.timePitch)
            if let unit = deck.stageUnit { engine.disconnectNodeOutput(unit) }
            let format = deck.format ?? AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
            connect(deck, bus: index, format: format)
        }
        connectOutput()
        engine.prepare()
    }

    /// Builds the graph (the custom audio units are made asynchronously).
    func setUp() async {
        guard !isReady else { return }
        do {
            let eq = try await KernelAudioUnit.make(kernel: eqKernel)
            eqUnit = eq
            for deck in decks {
                deck.stageUnit = try await KernelAudioUnit.make(kernel: deck.stage)
            }
        } catch {
            NSLog("amp: audio units unavailable, playing without DSP: \(error)")
        }
        engine.attach(mixer)
        if let eqUnit { engine.attach(eqUnit) }
        for deck in decks {
            engine.attach(deck.player)
            deck.timePitch.bypass = true
            engine.attach(deck.timePitch)
            if let unit = deck.stageUnit { engine.attach(unit) }
        }
        connectOutput()
        for (index, deck) in decks.enumerated() {
            connect(deck, bus: index, format: AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!)
        }
        engine.prepare()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
        isReady = true
    }

    func rebuildAfterMediaServicesReset() {
        guard isReady else { return }
        stopAll()
        reconnectGraph()
    }

    private func connectOutput() {
        let sessionRate = AVAudioSession.sharedInstance().sampleRate
        let nodeRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let outputRate = bitPerfectEnabled && sessionRate > 0 ? sessionRate : (nodeRate > 0 ? nodeRate : (sessionRate > 0 ? sessionRate : 48_000))
        let format = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 2)!
        if let eqUnit, !bitPerfectEnabled {
            engine.connect(mixer, to: eqUnit, format: format)
            engine.connect(eqUnit, to: engine.mainMixerNode, format: format)
        } else {
            engine.connect(mixer, to: engine.mainMixerNode, format: format)
            if bitPerfectEnabled {
                mixer.outputVolume = 1.0
                engine.mainMixerNode.outputVolume = 1.0
            }
        }
        engine.mainMixerNode.removeTap(onBus: 0)
        let tap = self.tap
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            tap.write(buffer, time: Date().timeIntervalSince1970)
        }
    }

    private func connect(_ deck: Deck, bus: Int, format: AVAudioFormat) {
        deck.timePitch.reset()
        if let unit = deck.stageUnit, !bitPerfectEnabled {
            engine.connect(deck.player, to: deck.timePitch, format: format)
            engine.connect(deck.timePitch, to: unit, format: format)
            engine.connect(unit, to: mixer, fromBus: 0, toBus: bus, format: format)
        } else {
            engine.connect(deck.player, to: mixer, fromBus: 0, toBus: bus, format: format)
            if bitPerfectEnabled { deck.player.volume = 1.0 }
        }
        deck.format = format
    }

    private func startEngineIfNeeded() throws {
        if !engine.isRunning { try engine.start() }
    }

    var volume: Float {
        get { mixer.outputVolume }
        set { mixer.outputVolume = bitPerfectEnabled ? 1.0 : newValue.clamped(0, 1) }
    }

    func warmFiles(_ urls: [URL]) async { await filePreloader.warm(urls) }

    private func openFile(_ url: URL) throws -> AVAudioFile {
        if let ready = filePreloader.take(url) { return ready }
        return try DecodedAudioSource.open(url, allowDecoding: false)
    }

    // MARK: Playing

    /// Stops both decks and starts [url] (entry [entryId]) at [positionMs] on the active deck.
    func play(entryId: UUID, url: URL, positionMs: Int64, startPlaying: Bool, handoffSpec: TransitionSpec? = nil) throws {
        guard isReady else { throw EngineError.notReady }
        guard let file = try? openFile(url) else { throw EngineError.unreadable(url) }
        previewSchedule = nil
        if bitPerfectEnabled {
            let trackRate = file.processingFormat.sampleRate
            let previousOutputRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
            applyPreferredHardwareSampleRate(trackRate)
            let updatedSessionRate = AVAudioSession.sharedInstance().sampleRate
            if updatedSessionRate > 0 && abs(updatedSessionRate - previousOutputRate) > 1 {
                if engine.isRunning { engine.pause() }
                connectOutput()
                engine.prepare()
            }
        }
        if !bitPerfectEnabled, startPlaying, active.player.isPlaying, let outgoing = currentSegment(active), outgoing.entryId != entryId,
           decks.allSatisfy({ $0.stageUnit != nil }) {
            // Prepare the idle deck while the old one is still sounding. A short render-clock
            // handoff avoids stopping audio while a new format/decoder is scheduled.
            var handoff = handoffSpec ?? TransitionSpec()
            if handoffSpec == nil { handoff.curve = .linear }
            let outgoingLength = Int64(Double(outgoing.file.length) / outgoing.file.processingFormat.sampleRate * 1000)
            let incomingLength = Int64(Double(file.length) / file.processingFormat.sampleRate * 1000)
            let duration = PlaybackPreferences.handoffDuration(requested: handoffSpec?.durationMs ?? 20,
                outgoingRemaining: outgoingLength - position(of: active, in: outgoing),
                incomingRemaining: incomingLength - positionMs)
            try startCrossfade(file: file, entryId: entryId, incomingStartMs: positionMs,
                               spec: handoff, durationMs: duration, startHostTime: nil)
            return
        }
        stop(other)
        stop(active)
        other.stage.cancel()
        active.stage.cancel()
        // Preserve the old format in its deck. Alternating between differently encoded
        // tracks while paused can then reuse both connections instead of rebuilding one
        // deck on every swipe. The playing handoff above already uses the idle deck.
        if active.format?.sampleRate != file.processingFormat.sampleRate || active.format?.channelCount != file.processingFormat.channelCount {
            activeIndex = 1 - activeIndex
        }
        let deck = active
        ensureFormat(deck, file.processingFormat)
        let start = AVAudioFramePosition(Double(positionMs) / 1000 * file.processingFormat.sampleRate)
        schedule(deck, entryId: entryId, file: file, from: start)
        if startPlaying {
            try startEngineIfNeeded()
            deck.player.play()
        }
    }

    /// Queues [url] right after what the active deck is playing, for a gapless boundary. False when
    /// the format differs (the boundary then needs a fresh start, a few milliseconds of gap).
    @discardableResult
    func queueGapless(entryId: UUID, url: URL) -> Bool {
        let deck = active
        guard deck.segments.count == 1, deck.segments[0].entryId != entryId,
              let file = try? openFile(url),
              file.processingFormat.sampleRate == deck.format?.sampleRate,
              file.processingFormat.channelCount == deck.format?.channelCount
        else { return false }
        schedule(deck, entryId: entryId, file: file, from: 0)
        return true
    }

    /// Drops anything queued after the current segment of the active deck (the queue changed).
    /// Only possible by restarting at the current position.
    func dropQueuedAfterCurrent(currentEntry: UUID) {
        guard active.segments.count > 1, let segment = currentSegment(active), segment.entryId == currentEntry else { return }
        let positionMs = position(of: active, in: segment)
        let wasPlaying = active.player.isPlaying
        let url = segment.file.url
        try? play(entryId: segment.entryId, url: url, positionMs: positionMs, startPlaying: wasPlaying)
    }

    func pause() {
        guard isReady else { return }
        pausedAtHostTime = mach_absolute_time()
        for deck in decks where deck.player.isPlaying {
            deck.pausedFrame = playedFrames(deck)
            deck.player.pause()
        }
        // Stop rendering the DSP graph while retaining the scheduled segments.
        engine.pause()
    }

    /// Resumes the active deck (and an outgoing crossfade deck that is still sounding).
    func resume() throws {
        guard isReady else { throw EngineError.notReady }
        if let pausedAt = pausedAtHostTime {
            pausedAtHostTime = nil
            let now = mach_absolute_time()
            if now > pausedAt {
                let delta = now - pausedAt
                for deck in decks where deck.stage.isEngaged && !deck.stage.hasStarted {
                    deck.stage.shiftStartHostTime(by: delta)
                }
            }
        }
        try startEngineIfNeeded()
        if active.segments.isEmpty == false { active.player.play() }
        if other.stage.isEngaged, !other.stage.isSilent, !other.segments.isEmpty { other.player.play() }
    }

    func stopAll() {
        guard isReady else { return }
        pausedAtHostTime = nil
        previewSchedule = nil
        stop(other)
        stop(active)
        engine.pause()
    }

    var isPlaying: Bool { active.player.isPlaying }

    /// Seeks within the active deck's current entry.
    func seek(entryId: UUID, url: URL, toMs positionMs: Int64) throws {
        let wasPlaying = active.player.isPlaying
        stop(other)
        try play(entryId: entryId, url: url, positionMs: positionMs, startPlaying: wasPlaying)
    }

    // MARK: Crossfades

    /// Starts [url] on the other deck at host time [startHostTime], fading in, while the active deck
    /// fades out from the same moment. The other deck becomes the active one.
    func crossfade(to entryId: UUID, url: URL, incomingStartMs: Int64, spec: TransitionSpec, durationMs: Int,
                   startHostTime: UInt64) throws {
        guard let file = try? openFile(url) else { throw EngineError.unreadable(url) }
        try startCrossfade(file: file, entryId: entryId, incomingStartMs: incomingStartMs,
                           spec: spec, durationMs: durationMs, startHostTime: startHostTime)
    }

    private func startCrossfade(file: AVAudioFile, entryId: UUID, incomingStartMs: Int64, spec: TransitionSpec,
                                durationMs: Int, startHostTime: UInt64?) throws {
        let outgoing = active
        let incoming = other
        stop(incoming)
        ensureFormat(incoming, file.processingFormat)
        let start = AVAudioFramePosition(Double(incomingStartMs) / 1000 * file.processingFormat.sampleRate)
        schedule(incoming, entryId: entryId, file: file, from: start)
        // Nothing may follow the outgoing track on its own deck any more.
        outgoing.segments = Array(outgoing.segments.prefix(1))
        let targetRate: Float = !bitPerfectEnabled ? (spec.incomingTempoRatio ?? 1.0).clamped(0.90, 1.10) : 1.0
        let needsTempoSync = !bitPerfectEnabled && abs(targetRate - 1.0) >= 0.004
        incoming.tempoRecoveryTask?.cancel()
        incoming.tempoRecoveryTask = nil
        incoming.timePitch.bypass = !needsTempoSync
        incoming.timePitch.rate = needsTempoSync ? targetRate : 1.0

        let resolvedHost: UInt64
        if let scheduledHost = startHostTime {
            let minFuture = mach_absolute_time() + TransitionStageKernel.hostTicks(forSeconds: 0.04)
            resolvedHost = max(scheduledHost, minFuture)
            outgoing.stage.arm(TransitionAutomation(role: .outgoing, spec: spec, durationMs: durationMs), startHostTime: resolvedHost)
            incoming.stage.arm(TransitionAutomation(role: .incoming, spec: spec, durationMs: durationMs), startHostTime: resolvedHost)
            try startEngineIfNeeded()
            incoming.player.play(at: AVAudioTime(hostTime: resolvedHost))
        } else {
            // Manual track changes start immediately on the next render cycle so AVAudioPlayerNode
            // never stalls at 0:00 from a missed hostTime deadline.
            resolvedHost = mach_absolute_time()
            outgoing.stage.arm(TransitionAutomation(role: .outgoing, spec: spec, durationMs: durationMs), startHostTime: resolvedHost)
            incoming.stage.arm(TransitionAutomation(role: .incoming, spec: spec, durationMs: durationMs), startHostTime: resolvedHost)
            try startEngineIfNeeded()
            incoming.player.play()
        }
        activeIndex = 1 - activeIndex

        if needsTempoSync {
            let mixSeconds = Double(durationMs) / 1000.0 + 0.15
            let generation = incoming.generation
            incoming.tempoRecoveryTask = Task { @MainActor [weak incoming] in
                try? await Task.sleep(for: .seconds(mixSeconds))
                guard !Task.isCancelled, let incoming, incoming.generation == generation else { return }
                let steps = 60
                let startRate = incoming.timePitch.rate
                for step in 1...steps {
                    try? await Task.sleep(for: .seconds(0.1))
                    guard !Task.isCancelled, incoming.generation == generation else { return }
                    let t = Float(step) / Float(steps)
                    incoming.timePitch.rate = startRate + (1.0 - startRate) * t
                }
                incoming.timePitch.rate = 1.0
                incoming.timePitch.bypass = true
            }
        }
    }

    /// Auditions a bounded pair on a separate engine, with the same DSP stages as normal playback.
    /// Both nodes are scheduled on the render clock; no UI timer starts the incoming track.
    func previewTransition(outgoing: URL, incoming: URL, timing: PairTransitionTiming) throws {
        guard isReady, decks.allSatisfy({ $0.stageUnit != nil }), hasProcessing else { throw EngineError.notReady }
        let outFile = try DecodedAudioSource.open(outgoing, allowDecoding: false)
        let inFile = try DecodedAudioSource.open(incoming, allowDecoding: false)
        func frame(_ ms: Int64, _ file: AVAudioFile) -> AVAudioFramePosition {
            AVAudioFramePosition((Double(ms) * file.processingFormat.sampleRate / 1000).rounded())
        }
        guard frame(timing.outgoingRange.upperBound, outFile) <= outFile.length + 1,
              frame(timing.incomingRange.upperBound, inFile) <= inFile.length + 1 else { throw EngineError.unreadable(outgoing) }
        stopAll()
        let out = decks[0], inc = decks[1]
        ensureFormat(out, outFile.processingFormat)
        ensureFormat(inc, inFile.processingFormat)
        let outgoingID = UUID(), incomingID = UUID()
        schedule(out, entryId: outgoingID, file: outFile, from: frame(timing.outgoingRange.lowerBound, outFile),
                 to: frame(timing.outgoingRange.upperBound, outFile))
        schedule(inc, entryId: incomingID, file: inFile, from: frame(timing.incomingRange.lowerBound, inFile),
                 to: frame(timing.incomingRange.upperBound, inFile))
        let host = mach_absolute_time() + TransitionStageKernel.hostTicks(forSeconds: 0.12)
        let incomingHost = host + TransitionStageKernel.hostTicks(forSeconds: Double(timing.leadMs) / 1000)
        if timing.hasOverlap {
            var outgoingAutomation = timing.automation(.outgoing)
            outgoingAutomation.leadInMs = Int(timing.leadMs)
            out.stage.arm(outgoingAutomation, startHostTime: host)
            inc.stage.arm(timing.automation(.incoming), startHostTime: incomingHost)
        } else {
            out.stage.cancel()
            inc.stage.cancel()
        }
        activeIndex = 1
        try startEngineIfNeeded()
        out.player.play(at: AVAudioTime(hostTime: host))
        inc.player.play(at: AVAudioTime(hostTime: incomingHost))
        previewSchedule = PreviewSchedule(outgoingID: outgoingID, incomingID: incomingID,
                                          outgoingHost: host, incomingHost: incomingHost,
                                          clock: TransitionPreviewClock(timing: timing), latencyMs: outputLatency * 1000)
    }

    /// Actual rendered sample time, adjusted for the current output route's latency.
    /// Nil before the scheduled audio starts, after Stop, or if the render clock is unavailable.
    func previewPositionMs() -> Double? {
        guard let preview = previewSchedule, engine.isRunning else { return nil }
        func elapsed(_ deck: Deck, id: UUID, host: UInt64) -> Double? {
            guard deck.segments.first?.entryId == id, deck.player.isPlaying,
                  let render = deck.player.lastRenderTime,
                  let sample = deck.player.playerTime(forNodeTime: render), sample.isSampleTimeValid else { return nil }
            return TransitionPreviewClock.elapsed(sampleTime: sample.sampleTime, sampleRate: sample.sampleRate,
                                                  renderHost: render.isHostTimeValid ? render.hostTime : nil, scheduledHost: host)
        }
        return preview.clock.position(outgoingElapsedMs: elapsed(decks[0], id: preview.outgoingID, host: preview.outgoingHost),
                                      incomingElapsedMs: elapsed(decks[1], id: preview.incomingID, host: preview.incomingHost),
                                      latencyMs: preview.latencyMs)
    }

    /// The outgoing deck of a crossfade, once its fade is over (or it ended), is stopped.
    func releaseFinishedOutgoing() {
        let deck = other
        guard !deck.segments.isEmpty, deck.stage.isSilent || !deck.stage.isEngaged else { return }
        stop(deck)
        deck.stage.cancel()
    }

    /// True while the outgoing deck of a crossfade is still sounding.
    var isCrossfading: Bool { other.player.isPlaying && other.stage.isEngaged && !other.stage.isSilent }

    /// Abandons a running crossfade: the outgoing deck stops, the incoming one plays unshaped.
    func cancelCrossfade() {
        guard isReady else { return }
        stop(other)
        other.stage.cancel()
        active.stage.cancel()
    }

    // MARK: Position

    /// True when [entryId] is already queued to follow on the active deck (a gapless boundary).
    func hasQueued(_ entryId: UUID) -> Bool {
        active.segments.dropFirst().contains { $0.entryId == entryId }
    }

    /// The entry the active deck is playing now, and its position in ms.
    func currentPosition() -> (entryId: UUID, positionMs: Int64)? {
        guard let segment = currentSegment(active) else { return nil }
        return (segment.entryId, position(of: active, in: segment))
    }

    /// Exact position of a specific entry across active or outgoing decks (avoids 0:00 snaps during crossfade lead-in).
    func position(forEntry entryId: UUID) -> Int64? {
        for deck in [active, other] {
            if let segment = deck.segments.last(where: { $0.entryId == entryId }) {
                return position(of: deck, in: segment)
            }
        }
        return nil
    }

    /// Rendering advances by audio buffers. Only the display interpolates between them;
    /// scheduling, seeking, loops and Now Playing continue to use the real render position.
    func displayPosition() -> (entryId: UUID, positionMs: Int64)? {
        guard active.player.isPlaying, let render = active.player.lastRenderTime,
              render.isHostTimeValid, let sample = active.player.playerTime(forNodeTime: render) else { return currentPosition() }
        // Read sample and host time from one snapshot: mixing successive render buffers jitters.
        let played = max(sample.sampleTime, 0)
        guard let segment = active.segments.last(where: { $0.deckStartFrame <= played }) ?? active.segments.first else { return nil }
        let frames = segment.fileStartFrame + min(max(played - segment.deckStartFrame, 0), AVAudioFramePosition(segment.frameCount))
        let position = Int64(Double(frames) / segment.file.processingFormat.sampleRate * 1000)
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        let renderedAt = AVAudioTime.seconds(forHostTime: render.hostTime)
        let duration = Int64(Double(segment.file.length) / segment.file.processingFormat.sampleRate * 1000)
        return (segment.entryId, PlaybackVisualPosition.interpolated(position, elapsed: now - renderedAt, duration: duration))
    }

    private func currentSegment(_ deck: Deck) -> Segment? {
        guard !deck.segments.isEmpty else { return nil }
        let played = playedFrames(deck)
        return deck.segments.last { $0.deckStartFrame <= played } ?? deck.segments.first
    }

    private func playedFrames(_ deck: Deck) -> AVAudioFramePosition {
        guard deck.player.isPlaying else { return deck.pausedFrame }
        guard let nodeTime = deck.player.lastRenderTime, let playerTime = deck.player.playerTime(forNodeTime: nodeTime) else { return deck.pausedFrame }
        return max(playerTime.sampleTime, 0)
    }

    private func position(of deck: Deck, in segment: Segment) -> Int64 {
        let frames = segment.fileStartFrame + min(max(playedFrames(deck) - segment.deckStartFrame, 0), AVAudioFramePosition(segment.frameCount))
        return Int64(Double(frames) / segment.file.processingFormat.sampleRate * 1000)
    }

    /// Seconds between audio leaving the engine and being heard (for the visualizer).
    var outputLatency: TimeInterval {
        let session = AVAudioSession.sharedInstance()
        return session.outputLatency + session.ioBufferDuration
    }

    var outputPCMBitDepth: Int? {
        guard isReady else { return nil }
        let bits = Int(engine.outputNode.outputFormat(forBus: 0).streamDescription.pointee.mBitsPerChannel)
        return bits > 0 ? bits : nil
    }

    var outputSampleRate: Double { isReady ? engine.outputNode.outputFormat(forBus: 0).sampleRate : 0 }

    // MARK: Internals

    private func ensureFormat(_ deck: Deck, _ format: AVAudioFormat) {
        if deck.format?.sampleRate != format.sampleRate || deck.format?.channelCount != format.channelCount {
            let bus = deck === decks[0] ? 0 : 1
            connect(deck, bus: bus, format: format)
        }
    }

    private func schedule(_ deck: Deck, entryId: UUID, file: AVAudioFile, from startFrame: AVAudioFramePosition,
                          to endFrame: AVAudioFramePosition? = nil) {
        let start = startFrame.clamped(0, max(file.length - 1, 0))
        let count = AVAudioFrameCount(max(min(endFrame ?? file.length, file.length) - start, 1))
        let deckStart = deck.segments.last.map { $0.deckStartFrame + AVAudioFramePosition($0.frameCount) } ?? 0
        deck.segments.append(Segment(entryId: entryId, file: file, fileStartFrame: start, frameCount: count, deckStartFrame: deckStart))
        let generation = deck.generation
        deck.player.scheduleSegment(file, startingFrame: start, frameCount: count, at: nil, completionCallbackType: .dataPlayedBack) { [weak self, weak deck] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let deck, deck.generation == generation else { return }
                    self.segmentFinished(deck, entryId: entryId)
                }
            }
        }
    }

    private func segmentFinished(_ deck: Deck, entryId: UUID) {
        if deck === other {
            // The outgoing side of a crossfade ran out: it is done.
            stop(deck)
            deck.stage.cancel()
            return
        }
        onEntryFinished?(entryId)
        if deck.segments.count > 1, deck.segments.first?.entryId == entryId {
            deck.segments.removeFirst()
        }
    }

    private func stop(_ deck: Deck) {
        deck.generation += 1
        deck.tempoRecoveryTask?.cancel()
        deck.tempoRecoveryTask = nil
        deck.timePitch.rate = 1.0
        deck.timePitch.bypass = true
        deck.player.stop()
        deck.segments.removeAll()
        deck.pausedFrame = 0
    }

    private func handleConfigurationChange() {
        // The output changed (e.g. headphones, a new sample rate): rebuild the output side and let
        // the controller restart playback at its position.
        connectOutput()
        engine.prepare()
        onConfigurationChange?()
    }
}
