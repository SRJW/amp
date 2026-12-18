import Foundation

/// Selectable Home Screen app icons bundled via `Assets.xcassets`.
enum AppIconChoice: String, CaseIterable, Identifiable, Hashable, Sendable {
    case prism
    case diffraction
    case holoSticker
    case neonNights
    case solarwave
    case g1Chip
    case ruby
    case leather
    case leaf
    case oledMidnight
    case chromeLiquid
    case neonSpectrum
    case hifiRetro
    case pixelArcade
    case blueprint

    enum Group: String, CaseIterable, Identifiable, Sendable {
        case original
        case github
        case editions

        var id: String { rawValue }

        var titleKey: String {
            switch self {
            case .original: "Default"
            case .github: "Signature collection"
            case .editions: "Studio & retro"
            }
        }
    }

    var id: String { rawValue }

    /// Name passed to `UIApplication.shared.setAlternateIconName(_:)`; `nil` restores the primary icon.
    var alternateIconName: String? {
        switch self {
        case .prism: nil
        case .diffraction: "AppIconDiffraction"
        case .holoSticker: "AppIconHoloSticker"
        case .neonNights: "AppIconNeonNights"
        case .solarwave: "AppIconSolarwave"
        case .g1Chip: "AppIconG1Chip"
        case .ruby: "AppIconRuby"
        case .leather: "AppIconLeather"
        case .leaf: "AppIconLeaf"
        case .oledMidnight: "AppIconOledMidnight"
        case .chromeLiquid: "AppIconChromeLiquid"
        case .neonSpectrum: "AppIconNeonSpectrum"
        case .hifiRetro: "AppIconHiFiRetro"
        case .pixelArcade: "AppIconPixelArcade"
        case .blueprint: "AppIconBlueprint"
        }
    }

    /// Image asset name used to preview this icon inside Settings.
    var previewImageName: String {
        switch self {
        case .prism: "AmpLogo"
        case .diffraction: "AppIconDiffractionPreview"
        case .holoSticker: "AppIconHoloStickerPreview"
        case .neonNights: "AppIconNeonNightsPreview"
        case .solarwave: "AppIconSolarwavePreview"
        case .g1Chip: "AppIconG1ChipPreview"
        case .ruby: "AppIconRubyPreview"
        case .leather: "AppIconLeatherPreview"
        case .leaf: "AppIconLeafPreview"
        case .oledMidnight: "AppIconOledMidnightPreview"
        case .chromeLiquid: "AppIconChromeLiquidPreview"
        case .neonSpectrum: "AppIconNeonSpectrumPreview"
        case .hifiRetro: "AppIconHiFiRetroPreview"
        case .pixelArcade: "AppIconPixelArcadePreview"
        case .blueprint: "AppIconBlueprintPreview"
        }
    }

    var group: Group {
        switch self {
        case .prism:
            .original
        case .diffraction, .holoSticker, .neonNights, .solarwave, .g1Chip, .ruby, .leather, .leaf:
            .github
        case .oledMidnight, .chromeLiquid, .neonSpectrum, .hifiRetro, .pixelArcade, .blueprint:
            .editions
        }
    }

    var title: String {
        switch self {
        case .prism: "Prism"
        case .diffraction: "Diffraction"
        case .holoSticker: "Holo Sticker"
        case .neonNights: "Neon Nights"
        case .solarwave: "Solarwave"
        case .g1Chip: "G1 Chip"
        case .ruby: "Ruby"
        case .leather: "Leather"
        case .leaf: "Leaf"
        case .oledMidnight: "OLED Midnight"
        case .chromeLiquid: "Chrome Liquid"
        case .neonSpectrum: "Neon Spectrum"
        case .hifiRetro: "Hi-Fi Retro"
        case .pixelArcade: "Pixel Arcade"
        case .blueprint: "Blueprint"
        }
    }

    var subtitleKey: String {
        switch self {
        case .prism: "Adaptive light & dark glass"
        case .diffraction: "Prismatic glass dispersion"
        case .holoSticker: "Iridescent die-cut vinyl"
        case .neonNights: "80s synthwave glow"
        case .solarwave: "Violet & amber sunset"
        case .g1Chip: "Silicon & gold traces"
        case .ruby: "Faceted crimson gemstone"
        case .leather: "Stitched espresso hide"
        case .leaf: "Backlit emerald glass"
        case .oledMidnight: "Pure black minimalism"
        case .chromeLiquid: "Sculpted liquid metal"
        case .neonSpectrum: "Cyan & magenta equalizer"
        case .hifiRetro: "Brushed aluminum & LED"
        case .pixelArcade: "8-bit rainbow pixel art"
        case .blueprint: "Acoustic engineering draft"
        }
    }

    static func matching(alternateIconName: String?) -> AppIconChoice {
        guard let alternateIconName else { return .prism }
        return allCases.first { $0.alternateIconName == alternateIconName } ?? .prism
    }
}
