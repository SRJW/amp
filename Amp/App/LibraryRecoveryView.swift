import SwiftUI

struct LibraryRecoveryView: View {
    let error: String
    let retry: () throws -> Void
    @State private var retryError: String?
    var body: some View {
        ContentUnavailableView {
            Label(L("Library unavailable"), systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(L("amp couldn't open your saved library. Your original database has not been replaced. No library changes are allowed until it can be opened."))
            Text(retryError ?? error).font(.caption)
        } actions: {
            Button(L("Try again")) {
                do { try retry() } catch { retryError = error.localizedDescription }
            }.buttonStyle(.borderedProminent)
        }
    }
}

struct PersistenceWarning: View {
    @State private var health = PersistenceHealth.shared
    @State private var showsDetails = false
    var body: some View {
        if health.hasProblems {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                Button(L("Some data needs attention")) { showsDetails = true }
                Spacer(minLength: 0)
                if health.canRetryWrites { Button(L("Try again")) { health.retryWrites() } }
            }
            .font(.footnote).padding(12)
            .foregroundStyle(.primary).background(.regularMaterial)
            .accessibilityElement(children: .contain)
            .alert(L("Storage needs attention"), isPresented: $showsDetails) {
                Button(L("OK"), role: .cancel) {}
            } message: {
                Text(health.details + "\n\n" + L("Reopen amp to retry reading saved data. Changes to an unreadable file are saved only after a recovery copy is made."))
            }
        }
    }
}
