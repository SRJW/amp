import SwiftUI

/// Sheet opened from `+` buttons to add music either over Wi-Fi from a computer
/// or from Files on this iPhone.
struct AddMusicSheet: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Sheet header: centered title + circular close button
            ZStack {
                Text(L("Add Music"))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(palette.onSurface)

                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.onSurface)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                            .glassCircle(enabled: settings.glassEnabled, interactive: true)
                    }
                    .buttonStyle(FloatingControlPressStyle())
                    .accessibilityLabel(L("Close"))
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.lg)

            // Options card
            VStack(spacing: 0) {
                optionRow(
                    title: L("On a computer"),
                    subtitle: L("Over Wi-Fi, from a web browser"),
                    icon: "laptopcomputer",
                    gradient: [
                        Color(red: 0.22, green: 0.84, blue: 0.96),
                        Color(red: 0.04, green: 0.44, blue: 1.00)
                    ]
                ) {
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(160))
                        router.open(.wifiTransfer)
                    }
                }

                Rectangle()
                    .fill(palette.outline.opacity(colorScheme == .dark ? 0.28 : 0.22))
                    .frame(height: 0.5)
                    .padding(.leading, 72)

                optionRow(
                    title: L("On this iPhone"),
                    subtitle: L("Songs or folders in the Files app"),
                    icon: "folder.fill",
                    gradient: [
                        Color(red: 1.00, green: 0.66, blue: 0.22),
                        Color(red: 0.98, green: 0.30, blue: 0.22)
                    ]
                ) {
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        router.showsImporter = true
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(colorScheme == .dark ? palette.surface.opacity(0.92) : palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(palette.outline.opacity(colorScheme == .dark ? 0.22 : 0.16), lineWidth: 0.5)
            )
            .padding(.horizontal, Spacing.gutter)

            Text(L("In other apps, select songs, tap Share, then amp."))
                .font(.footnote)
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.md)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            (colorScheme == .dark ? palette.background : Color(uiColor: .systemGroupedBackground))
                .ignoresSafeArea()
        )
        .presentationDetents([.height(315)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
    }

    private func optionRow(
        title: String,
        subtitle: String,
        icon: String,
        gradient: [Color],
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: gradient,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: gradient.last?.opacity(0.28) ?? .clear, radius: 6, y: 3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.onSurface)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.onSurfaceVariant.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}
