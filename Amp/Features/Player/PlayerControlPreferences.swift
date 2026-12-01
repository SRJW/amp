import Foundation

/// Now Playing control sizing and glass styling, stored as simple user defaults.
enum PlayerControlPreferences {
    static let waveformScaleKey = "player.waveformScale"
    static let buttonScaleKey = "player.buttonScale"
    static let glassWaveformKey = "player.glassWaveform"
    static let glassButtonsKey = "player.glassButtons"
    static let scaleRange: ClosedRange<Double> = 0.7...1.3

    static func clamped(_ value: Double) -> CGFloat {
        CGFloat(min(max(value, scaleRange.lowerBound), scaleRange.upperBound))
    }
}

import SwiftUI

extension View {
    /// Applies Liquid Glass in [shape] only when [active]; otherwise leaves the view untouched.
    @ViewBuilder func glassIf<S: InsettableShape>(_ active: Bool, in shape: S, interactive: Bool = false) -> some View {
        if active {
            if shape is Circle { glassCircle(interactive: interactive) }
            else { glassSurface(cornerRadius: 18, interactive: interactive) }
        } else {
            self
        }
    }
}
