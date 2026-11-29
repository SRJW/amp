import SwiftUI
import UIKit

/// The same system family/design and weight preference used by ThemedRoot, with UIKit metrics.
struct NativeTypography: Equatable {
    var typeface: AppTypeface = .system
    var bold = false
    var sizeCategory: ContentSizeCategory = .large
    var locale = Locale.current

    private var traits: UITraitCollection {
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
        let design: UIFontDescriptor.SystemDesign
        switch typeface {
        case .system: design = .default
        case .rounded: design = .rounded
        case .serif: design = .serif
        case .monospaced: design = .monospaced
        }
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : weight)
        let descriptor = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        return UIFontMetrics(forTextStyle: style).scaledFont(for: UIFont(descriptor: descriptor, size: size), compatibleWith: traits)
    }

    func songHeight(details: Bool) -> CGFloat {
        let text = font(16, weight: .semibold).lineHeight + font(13.5, style: .subheadline).lineHeight
            + (details ? font(11, weight: .medium, style: .caption2).lineHeight + 4 : 2)
        return max(details ? 70 : 62, ceil(text + 16))
    }

    var gridTextHeight: CGFloat {
        ceil(font(15, weight: .medium, style: .subheadline).lineHeight + font(12, style: .caption1).lineHeight + 18)
    }
}
