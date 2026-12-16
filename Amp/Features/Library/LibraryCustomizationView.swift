import SwiftUI

/// Native Apple Music–style library section organizer: left circular visibility checkmarks,
/// crisp SF Symbol icons, title-aligned separators, and trailing drag handles.
struct LibraryCustomizationView: View {
    @AppStorage(LibraryCustomizationPreferences.orderKey) private var storedOrder = LibraryCustomizationPreferences.defaultOrder
    @AppStorage(LibraryCustomizationPreferences.hiddenKey) private var hiddenSections = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    private static let rowMinHeight: CGFloat = 52

    var body: some View {
        let hidden = LibraryCategory.hidden(hiddenSections)
        NavigationStack {
            List {
                Section {
                    ForEach(LibraryCategory.ordered(storedOrder)) { category in
                        let visible = !hidden.contains(category)
                        Button { toggle(category) } label: {
                            HStack(spacing: 16) {
                                Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22, weight: .regular))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(
                                        visible ? palette.background : palette.onSurfaceVariant.opacity(0.32),
                                        visible ? palette.onSurface : .clear
                                    )
                                    .frame(width: 24, height: 24)

                                Image(systemName: category.icon)
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(palette.onSurface)
                                    .frame(width: 28, alignment: .center)

                                Text(L(category.title))
                                    .font(.body)
                                    .foregroundStyle(palette.onSurface)
                                    .lineLimit(1)
                                    .alignmentGuide(.listRowSeparatorLeading) { dimensions in
                                        dimensions[.leading]
                                    }

                                Spacer(minLength: 8)
                            }
                            .frame(minHeight: Self.rowMinHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .deleteDisabled(true)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 16))
                        .listRowSeparatorTint(palette.outline.opacity(0.28))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("\(visible ? L(LibraryCustomizationText.hide) : L(LibraryCustomizationText.show)) \(L(category.title))")
                        .accessibilityValue(visible ? L(LibraryCustomizationText.visible) : L(LibraryCustomizationText.hidden))
                        .accessibilityIdentifier("libraryCategoryVisible.\(category.rawValue)")
                    }
                    .onMove { source, destination in
                        var order = LibraryCategory.ordered(storedOrder)
                        order.move(fromOffsets: source, toOffset: destination)
                        storedOrder = order.map(\.rawValue).joined(separator: ",")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(L(LibraryCustomizationText.instructions))
                            .font(.footnote)
                            .foregroundStyle(palette.onSurfaceVariant)
                        Button(L("Restore defaults")) {
                            storedOrder = LibraryCustomizationPreferences.defaultOrder
                            hiddenSections = ""
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.primary)
                    }
                    .padding(.top, Spacing.sm)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .tint(palette.primary)
            .environment(\.editMode, .constant(.active))
            .navigationTitle(L(LibraryCustomizationText.action))
            .navigationBarTitleDisplayMode(.large)
            .modifier(AdaptiveNavigationBarGlass(forceVisibleFallback: true))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Label(L("Done"), systemImage: "checkmark")
                    }
                }
            }
        }
    }

    private func toggle(_ category: LibraryCategory) {
        var hidden = LibraryCategory.hidden(hiddenSections)
        if hidden.contains(category) { hidden.remove(category) }
        else { hidden.insert(category) }
        hiddenSections = hidden.map(\.rawValue).sorted().joined(separator: ",")
    }
}
