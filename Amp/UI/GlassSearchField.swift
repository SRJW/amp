import SwiftUI
import UIKit

/// The same floating search control in global search and section-local pull-down search.
struct GlassSearchField: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    @Binding var text: String
    let prompt: String
    @FocusState.Binding var focused: Bool
    let close: () -> Void
    var identifier = "librarySearchField"
    var historyScope = "library"
    var morphNamespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassGroup(spacing: Spacing.sm, enabled: settings.glassEnabled) {
            HStack(spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(prompt, text: $text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused).submitLabel(.search).onSubmit {
                            SearchHistoryStore.shared.remember(text, in: historyScope)
                            focused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                        .accessibilityIdentifier(identifier)
                    if !text.isEmpty {
                        Button { SearchHistoryStore.shared.remember(text, in: historyScope); text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                            .accessibilityIdentifier("searchClearButton")
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: text.isEmpty)
                .padding(.horizontal, Spacing.md).frame(minHeight: 48)
                .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                .modifier(SearchFieldMorph(namespace: reduceMotion ? nil : morphNamespace))
                Button { SearchHistoryStore.shared.remember(text, in: historyScope); focused = false; close() } label: {
                    Image(systemName: "xmark").font(.title3).frame(width: 48, height: 48)
                        .contentShape(Circle())
                        .glassCircle(enabled: settings.glassEnabled, interactive: true)
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel("Close search")
                .accessibilityIdentifier("searchCloseButton")
            }
        }
        .onChange(of: focused) { _, active in
            if !active { SearchHistoryStore.shared.remember(text, in: historyScope) }
        }
        .onDisappear { SearchHistoryStore.shared.remember(text, in: historyScope) }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && focused { SearchHistoryStore.shared.remember(text, in: historyScope) }
        }
    }
}

/// Keep the field's frame continuous while the category header makes room for the keyboard.
/// Text and glyphs render at their real size throughout the transition.
enum SearchPresentation {
    static let duration = 0.32
    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.12) : .smooth(duration: duration, extraBounce: 0)
    }
}

struct SearchFieldMorph: ViewModifier {
    var namespace: Namespace.ID?
    @ViewBuilder func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: "categorySearchField", in: namespace, properties: .frame)
        } else {
            content
        }
    }
}
