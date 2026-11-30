import SwiftUI
import UIKit

/// Strongly-typed header wrapper for UIKit table/collection hosting controllers,
/// preserving SwiftUI view identity without AnyView type erasure.
struct NativeHostedHeader<Content: View>: View {
    let content: Content
    var palette: AppPalette = .light
    var typography = NativeTypography()

    var body: some View {
        content
            .environment(\.palette, palette)
            .environment(\.locale, typography.locale)
            .environment(\.sizeCategory, typography.sizeCategory)
            .fontDesign(typography.typeface.design)
            .fontWeight(typography.bold ? .bold : nil)
            .environment(\.legibilityWeight, typography.bold ? .bold : nil)
    }
}

/// The same system family/design and weight preference used by ThemedRoot, with cached UIKit metrics.
struct NativeTypography: Equatable {
    var typeface: AppTypeface = .system
    var bold = false
    var sizeCategory: ContentSizeCategory = .large
    var locale = Locale.current

    private struct FontKey: Hashable {
        let typeface: AppTypeface
        let bold: Bool
        let sizeCategory: ContentSizeCategory
        let sizeTenths: Int
        let weightRaw: CGFloat
        let style: UIFont.TextStyle
    }

    private static let cacheLock = NSLock()
    private static var fontCache: [FontKey: UIFont] = [:]

    private static func traits(for sizeCategory: ContentSizeCategory) -> UITraitCollection {
        let category: UIContentSizeCategory
        switch sizeCategory {
        case .extraSmall: category = .extraSmall
        case .small: category = .small
        case .medium: category = .medium
        case .extraLarge: category = .extraLarge
        case .extraExtraLarge: category = .extraExtraLarge
        case .extraExtraExtraLarge: category = .extraExtraExtraLarge
        case .accessibilityMedium: category = .accessibilityMedium
        case .accessibilityLarge: category = .accessibilityLarge
        case .accessibilityExtraLarge: category = .accessibilityExtraLarge
        case .accessibilityExtraExtraLarge: category = .accessibilityExtraExtraLarge
        case .accessibilityExtraExtraExtraLarge: category = .accessibilityExtraExtraExtraLarge
        default: category = .large
        }
        return UITraitCollection(preferredContentSizeCategory: category)
    }

    func font(_ size: CGFloat, weight: UIFont.Weight = .regular, style: UIFont.TextStyle = .body) -> UIFont {
        let effectiveWeight = bold ? .bold : weight
        let key = FontKey(
            typeface: typeface,
            bold: bold,
            sizeCategory: sizeCategory,
            sizeTenths: Int((size * 10).rounded()),
            weightRaw: effectiveWeight.rawValue,
            style: style
        )
        Self.cacheLock.lock()
        if let cached = Self.fontCache[key] {
            Self.cacheLock.unlock()
            return cached
        }
        Self.cacheLock.unlock()

        let design: UIFontDescriptor.SystemDesign
        switch typeface {
        case .system: design = .default
        case .rounded: design = .rounded
        case .serif: design = .serif
        case .monospaced: design = .monospaced
        }
        let base = UIFont.systemFont(ofSize: size, weight: effectiveWeight)
        let descriptor = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        let resolved = UIFontMetrics(forTextStyle: style).scaledFont(
            for: UIFont(descriptor: descriptor, size: size),
            compatibleWith: Self.traits(for: sizeCategory)
        )

        Self.cacheLock.lock()
        if Self.fontCache.count > 256 { Self.fontCache.removeAll(keepingCapacity: true) }
        Self.fontCache[key] = resolved
        Self.cacheLock.unlock()
        return resolved
    }

    func songHeight(details: Bool) -> CGFloat {
        let text = font(16, weight: .semibold).lineHeight + font(13.5, style: .subheadline).lineHeight
            + (details ? font(11, weight: .medium, style: .caption2).lineHeight + 4 : 2)
        return max(details ? 70 : 62, ceil(text + 16))
    }

    var gridTextHeight: CGFloat {
        ceil(font(15, weight: .medium, style: .subheadline).lineHeight + font(12, style: .caption1).lineHeight + 12)
    }
}
