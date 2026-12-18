import SwiftUI

/// Native sizing and press behaviour, with an explicit foreground for pale accents.
struct PaletteFilledButton: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(PaletteFilledButtonStyle())
    }
}

private struct PaletteFilledButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(palette.onFilledButton)
            .padding(.horizontal, size == .large ? 24 : 16)
            .padding(.vertical, size == .large ? 16 : 10)
            .background(palette.filledButton, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.outline.opacity(0.22), lineWidth: 0.5) }
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Uses the system's native iOS switch while keeping the thumb legible when the app accent is near-white.
struct PaletteToggleStyle: ToggleStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) {
            configuration.label
        }
        .toggleStyle(.switch)
        .tint(palette.switchTint)
    }
}
