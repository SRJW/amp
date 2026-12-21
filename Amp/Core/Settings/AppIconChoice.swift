import Foundation

/// Selectable Home Screen app icons bundled via `Assets.xcassets`.
enum AppIconChoice: String, CaseIterable, Identifiable, Hashable, Sendable {
    case prism
    case hifiRetro
    case hifiSpaceBlack
    case hifiTitanium
    case hifiMidnight
    case hifiCrimson
    case hifiAlpine
    case g3Bondi
    case g3Tangerine
    case g3Grape
    case g3Strawberry
    case g3Graphite

    enum Group: String, CaseIterable, Identifiable, Sendable {
        case original
        case hifiMetal
        case imacG3

        var id: String { rawValue }

        var titleKey: String {
            switch self {
            case .original: "Default"
            case .hifiMetal: "Hi-Fi Metal"
            case .imacG3: "iMac G3"
            }
        }
    }

    var id: String { rawValue }

    /// Name passed to `UIApplication.shared.setAlternateIconName(_:)`; `nil` restores the primary icon.
    var alternateIconName: String? {
        switch self {
        case .prism: nil
        case .hifiRetro: "AppIconHiFiRetro"
        case .hifiSpaceBlack: "AppIconHiFiSpaceBlack"
        case .hifiTitanium: "AppIconHiFiTitanium"
        case .hifiMidnight: "AppIconHiFiMidnight"
        case .hifiCrimson: "AppIconHiFiCrimson"
        case .hifiAlpine: "AppIconHiFiAlpine"
        case .g3Bondi: "AppIconG3Bondi"
        case .g3Tangerine: "AppIconG3Tangerine"
        case .g3Grape: "AppIconG3Grape"
        case .g3Strawberry: "AppIconG3Strawberry"
        case .g3Graphite: "AppIconG3Graphite"
        }
    }

    /// Image asset name used to preview this icon inside Settings.
    var previewImageName: String {
        switch self {
        case .prism: "AmpLogo"
        case .hifiRetro: "AppIconHiFiRetroPreview"
        case .hifiSpaceBlack: "AppIconHiFiSpaceBlackPreview"
        case .hifiTitanium: "AppIconHiFiTitaniumPreview"
        case .hifiMidnight: "AppIconHiFiMidnightPreview"
        case .hifiCrimson: "AppIconHiFiCrimsonPreview"
        case .hifiAlpine: "AppIconHiFiAlpinePreview"
        case .g3Bondi: "AppIconG3BondiPreview"
        case .g3Tangerine: "AppIconG3TangerinePreview"
        case .g3Grape: "AppIconG3GrapePreview"
        case .g3Strawberry: "AppIconG3StrawberryPreview"
        case .g3Graphite: "AppIconG3GraphitePreview"
        }
    }

    var group: Group {
        switch self {
        case .prism:
            .original
        case .hifiRetro, .hifiSpaceBlack, .hifiTitanium, .hifiMidnight, .hifiCrimson, .hifiAlpine:
            .hifiMetal
        case .g3Bondi, .g3Tangerine, .g3Grape, .g3Strawberry, .g3Graphite:
            .imacG3
        }
    }

    var title: String {
        switch self {
        case .prism: "Prism"
        case .hifiRetro: "Hi-Fi Retro"
        case .hifiSpaceBlack: "Space Black"
        case .hifiTitanium: "Titanium"
        case .hifiMidnight: "Midnight Blue"
        case .hifiCrimson: "Crimson Red"
        case .hifiAlpine: "Alpine Green"
        case .g3Bondi: "Bondi Blue"
        case .g3Tangerine: "Tangerine"
        case .g3Grape: "Grape"
        case .g3Strawberry: "Strawberry"
        case .g3Graphite: "Graphite SE"
        }
    }

    var subtitleKey: String {
        switch self {
        case .prism: "Adaptive light & dark glass"
        case .hifiRetro: "Brushed aluminum & LED"
        case .hifiSpaceBlack: "Brushed dark metal & LED"
        case .hifiTitanium: "Natural titanium finish & LED"
        case .hifiMidnight: "Anodized deep blue & LED"
        case .hifiCrimson: "Anodized crimson metal & LED"
        case .hifiAlpine: "Anodized alpine green & LED"
        case .g3Bondi: "iMac G3 translucent teal & Ice-Gray"
        case .g3Tangerine: "iMac G3 candy orange & Ice-Gray"
        case .g3Grape: "iMac G3 translucent violet & Ice-Gray"
        case .g3Strawberry: "iMac G3 coral red & Ice-Gray"
        case .g3Graphite: "iMac G3 smoky gray & Ice-Gray"
        }
    }

    static func matching(alternateIconName: String?) -> AppIconChoice {
        guard let alternateIconName else { return .prism }
        return allCases.first { $0.alternateIconName == alternateIconName } ?? .prism
    }
}
