import SwiftUI
import UIKit

/// The same floating search control in global search and section-local pull-down search.
struct GlassSearchField: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    @Binding var text: String
    let prompt: String
    @Binding var focused: Bool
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
                    SelectableSearchTextField(
                        text: $text,
                        prompt: prompt,
                        identifier: identifier,
                        isFocused: focused,
                        onFocusChange: { active in
                            if focused != active { focused = active }
                        },
                        onSubmit: {
                            SearchHistoryStore.shared.remember(text, in: historyScope)
                            focused = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                    )
                    if !text.isEmpty {
                        Button { SearchHistoryStore.shared.remember(text, in: historyScope); text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                            .accessibilityIdentifier("searchClearButton")
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: text.isEmpty)
                .padding(.horizontal, Spacing.md).frame(height: 48)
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

final class FocusableSearchTextField: UITextField {
    var pendingFocus = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, pendingFocus, !isFirstResponder else { return }
        pendingFocus = false
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, !self.isFirstResponder else { return }
            self.becomeFirstResponder()
        }
    }
}

struct SelectableSearchTextField: UIViewRepresentable {
    @Binding var text: String
    let prompt: String
    let identifier: String
    let isFocused: Bool
    let onFocusChange: (Bool) -> Void
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FocusableSearchTextField {
        let field = FocusableSearchTextField(frame: .zero)
        field.delegate = context.coordinator
        field.placeholder = prompt
        field.text = text
        field.textColor = .label
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .search
        field.clearButtonMode = .never
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.accessibilityIdentifier = identifier
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        field.pendingFocus = isFocused
        return field
    }

    static func measuredSize(for proposal: ProposedViewSize, fitting sizeThatFits: (CGSize) -> CGSize) -> CGSize {
        let finiteWidth = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let intrinsic = sizeThatFits(CGSize(width: finiteWidth ?? 10_000, height: .greatestFiniteMagnitude))
        let resolvedWidth = proposal.width ?? max(intrinsic.width, 40)
        return CGSize(width: max(resolvedWidth, 40), height: max(ceil(intrinsic.height), 22))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusableSearchTextField, context: Context) -> CGSize? {
        Self.measuredSize(for: proposal) { uiView.sizeThatFits($0) }
    }

    func updateUIView(_ field: FocusableSearchTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        if field.placeholder != prompt { field.placeholder = prompt }
        if field.accessibilityIdentifier != identifier { field.accessibilityIdentifier = identifier }
        let desired = isFocused
        let prevDesired = context.coordinator.lastRequestedFocus
        context.coordinator.lastRequestedFocus = desired
        guard field.window != nil else {
            field.pendingFocus = desired
            return
        }
        field.pendingFocus = false
        if desired && !field.isFirstResponder {
            DispatchQueue.main.async {
                guard self.isFocused, field.window != nil, !field.isFirstResponder else { return }
                field.becomeFirstResponder()
            }
        } else if !desired && prevDesired && field.isFirstResponder {
            DispatchQueue.main.async {
                guard !self.isFocused, field.isFirstResponder else { return }
                field.resignFirstResponder()
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SelectableSearchTextField
        var lastRequestedFocus: Bool

        init(_ parent: SelectableSearchTextField) {
            self.parent = parent
            self.lastRequestedFocus = parent.isFocused
        }

        @objc func editingChanged(_ sender: UITextField) {
            let next = sender.text ?? ""
            if parent.text != next { parent.text = next }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            lastRequestedFocus = true
            if !parent.isFocused { parent.onFocusChange(true) }
            if let current = textField.text, !current.isEmpty {
                textField.selectedTextRange = textField.textRange(from: textField.beginningOfDocument, to: textField.endOfDocument)
                DispatchQueue.main.async {
                    guard textField.isFirstResponder, let latest = textField.text, !latest.isEmpty else { return }
                    textField.selectedTextRange = textField.textRange(from: textField.beginningOfDocument, to: textField.endOfDocument)
                }
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            lastRequestedFocus = false
            if parent.isFocused { parent.onFocusChange(false) }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return true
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
