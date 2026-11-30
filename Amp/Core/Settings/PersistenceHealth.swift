import Foundation
import Observation

@MainActor
@Observable
final class PersistenceHealth {
    static let shared = PersistenceHealth()
    private(set) var problems: [String: String] = [:]
    @ObservationIgnored private var retries: [String: () -> Void] = [:]
    var canRetryWrites: Bool { !retries.isEmpty }
    var hasProblems: Bool { !problems.isEmpty }
    var details: String { problems.keys.sorted().compactMap { problems[$0] }.joined(separator: "\n") }

    func report(_ key: String, _ message: String, retry: (() -> Void)? = nil) {
        problems[key] = message
        retries[key] = retry
        NSLog("amp persistence: %@", message)
    }
    func resolved(_ key: String) {
        if problems[key] != nil { problems.removeValue(forKey: key) }
        if retries[key] != nil { retries.removeValue(forKey: key) }
    }
    func retryWrites() { for retry in Array(retries.values) { retry() } }
}
