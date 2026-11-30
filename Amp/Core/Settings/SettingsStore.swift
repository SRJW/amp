import Foundation
import Observation

/// A Codable value saved as JSON in the app's support folder (Android's proto DataStore).
/// Writes are debounced, so dragging a slider saves once when it settles.
@MainActor
final class JSONStore<Value: Codable & Equatable> {
    private let url: URL
    private var pending: Task<Void, Never>?
    private let debounce: Duration

    private var needsRecoveryCopy = false
    private var latest: Value?

    init(name: String, debounce: Duration = .milliseconds(400), folder: URL = LibraryPaths.supportFolder) {
        url = folder.appendingPathComponent(name)
        self.debounce = debounce
    }

    func load() -> Value? {
        do {
            let data = try Data(contentsOf: url)
            let value = try JSONDecoder().decode(Value.self, from: data)
            needsRecoveryCopy = false
            PersistenceHealth.shared.resolved(url.path)
            return value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil // First launch is different from an unreadable or malformed file.
        } catch {
            needsRecoveryCopy = true
            PersistenceHealth.shared.report(url.path,
                L("Couldn't read %@. Default values are in use; the original file will be preserved before saving.", url.lastPathComponent))
            return nil
        }
    }

    func save(_ value: Value) {
        latest = value
        pending?.cancel()
        let url = self.url
        pending = Task { [weak self, debounce] in
            do { try await Task.sleep(for: debounce) } catch { return }
            guard let self, !Task.isCancelled else { return }
            if self.needsRecoveryCopy {
                self.writeLatest()
                return
            }
            guard let snapshot = self.latest else { return }
            let errorMessage: String? = await Task.detached(priority: .utility) {
                do {
                    let data = try JSONEncoder().encode(snapshot)
                    try data.write(to: url, options: .atomic)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            guard !Task.isCancelled else { return }
            if errorMessage == nil {
                PersistenceHealth.shared.resolved(url.path)
            } else {
                PersistenceHealth.shared.report(url.path, L("Couldn't save %@. Some changes are not yet saved.", url.lastPathComponent),
                    retry: { [weak self] in _ = self?.writeLatest() })
            }
        }
    }

    /// Writes at once; callers and tests can distinguish applied UI state from durable state.
    @discardableResult
    func saveNow(_ value: Value) -> Bool {
        latest = value
        pending?.cancel()
        return writeLatest()
    }

    @discardableResult
    private func writeLatest() -> Bool {
        guard let latest else { return false }
        do {
            let data = try JSONEncoder().encode(latest)
            if needsRecoveryCopy {
                // Never overwrite the only copy of an unreadable/invalid file. Failure to copy
                // blocks this write, including permission errors and unavailable protected data.
                let backup = url.appendingPathExtension("recovery-\(UUID().uuidString)")
                try FileManager.default.copyItem(at: url, to: backup)
                needsRecoveryCopy = false
            }
            try data.write(to: url, options: .atomic)
            PersistenceHealth.shared.resolved(url.path)
            return true
        } catch {
            PersistenceHealth.shared.report(url.path, L("Couldn't save %@. Some changes are not yet saved.", url.lastPathComponent),
                retry: { [weak self] in _ = self?.writeLatest() })
            return false
        }
    }
}

/// Transition settings at every level: global master switch and default, per album, per playlist,
/// per pair (Android's TransitionSettingsRepository). Each change touches only its own entry.
@MainActor
@Observable
final class TransitionSettingsStore {
    struct Stored: Codable, Equatable {
        var global = GlobalTransitionSettings()
        var collections: [String: TransitionChoice] = [:]
        var pairs: [String: TransitionChoice] = [:]
        /// Optional so existing transition files decode without resetting saved edits.
        var disabledCollections: [String]? = nil

        var configuration: TransitionConfig {
            TransitionConfig(
                global: global,
                collections: Dictionary(collections.compactMap { key, value in CollectionRef.fromKey(key).map { ($0, value) } },
                                        uniquingKeysWith: { first, _ in first }),
                pairs: Dictionary(pairs.compactMap { key, value in TransitionPairKey.fromKey(key).map { ($0, value) } },
                                  uniquingKeysWith: { first, _ in first }),
                disabledCollections: Set((disabledCollections ?? []).compactMap { CollectionRef.fromKey($0) })
            )
        }
    }

    private(set) var config = TransitionConfig()
    @ObservationIgnored private let store = JSONStore<Stored>(name: "transitions.json")
    @ObservationIgnored var onChange: (() -> Void)?

    init() {
        if let stored = store.load() {
            config = stored.configuration
        }
    }

    func resolve(outgoing: QueueOrigin?, incoming: QueueOrigin?) -> ResolvedTransition {
        TransitionResolver.resolve(config, outgoing: outgoing, incoming: incoming)
    }

    func setGlobal(_ settings: GlobalTransitionSettings) {
        var clean = settings
        clean.defaultChoice = Self.sanitized(settings.defaultChoice)
        if clean.defaultChoice == .inherit { clean.defaultChoice = .off }
        config.global = clean
        changed()
    }

    /// Only [collection] changes; every other album and playlist keeps its own setting.
    func setCollection(_ collection: CollectionRef, _ choice: TransitionChoice) {
        let clean = Self.sanitized(choice)
        config.collections[collection] = clean == .inherit ? nil : clean
        changed()
    }

    /// Only this exact pair changes.
    func setPair(_ pair: TransitionPairKey, _ choice: TransitionChoice) {
        let clean = Self.sanitized(choice)
        config.pairs[pair] = clean == .inherit ? nil : clean
        changed()
    }

    func setCollectionEnabled(_ collection: CollectionRef, _ enabled: Bool) {
        config = config.withCollectionEnabled(collection, enabled)
        changed()
    }

    private static func sanitized(_ choice: TransitionChoice) -> TransitionChoice {
        if case .custom(let spec) = choice { return .custom(spec.sanitized()) }
        return choice
    }

    func persistNow() {
        store.saveNow(snapshot())
    }

    private func snapshot() -> Stored {
        Stored(
            global: config.global,
            collections: Dictionary(uniqueKeysWithValues: config.collections.map { ($0.key.key, $0.value) }),
            pairs: Dictionary(uniqueKeysWithValues: config.pairs.map { ($0.key.key, $0.value) }),
            disabledCollections: config.disabledCollections.map(\.key).sorted()
        )
    }

    private func changed() {
        store.save(snapshot())
        onChange?()
    }
}
