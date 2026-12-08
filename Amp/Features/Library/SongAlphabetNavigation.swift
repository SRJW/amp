import Observation
import SwiftUI
import UIKit

/// Direct imperative bridge to UIKit scroll containers so alphabet scrubbing jumps in O(1)
/// without triggering any SwiftUI view-tree diffing, while tracking the visible bottom edge
/// of the header so the alphabet rail never collides with Play/Shuffle or header buttons.
@MainActor
@Observable
final class NativeScrollHandle {
    @ObservationIgnored var scrollToRow: ((Int, UITableView.ScrollPosition, Bool) -> Void)?
    @ObservationIgnored var scrollToGridItem: ((Int, Bool) -> Void)?
    /// Window coordinates, shared by UIKit and the SwiftUI rail geometry.
    var visibleHeaderBottom: CGFloat = SongAlphabetMetrics.topClearance
    @ObservationIgnored private var isScrubbing = false
    @ObservationIgnored private var pendingHeaderBottom: CGFloat?

    func beginScrubbing() {
        isScrubbing = true
    }

    func endScrubbing() {
        isScrubbing = false
        if let pending = pendingHeaderBottom {
            pendingHeaderBottom = nil
            updateHeaderBottom(pending)
        }
    }

    func updateHeaderBottom(_ value: CGFloat) {
        let clamped = max(value, 0)
        // A jump scrolls the header out of view. Keep the rail under the finger
        // until the gesture ends, then apply the most recent clearance.
        if isScrubbing {
            pendingHeaderBottom = clamped
            return
        }
        if abs(visibleHeaderBottom - clamped) > 1.0 {
            visibleHeaderBottom = clamped
        }
    }
}

enum SongAlphabet {
    /// Apple Music order: A–Z first, with `#` (numbers & symbols) at the end.
    static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init) + ["#"]
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func key(_ title: String) -> String {
        for scalar in title.unicodeScalars {
            if scalar.properties.isWhitespace { continue }
            let value = scalar.value
            // Fast path for ASCII letters & digits (avoids ICU Locale/folding allocation on ~95% of titles).
            if value >= 65 && value <= 90 { return String(scalar) }
            if value >= 97 && value <= 122 {
                return String(UnicodeScalar(value - 32)!)
            }
            if value >= 48 && value <= 57 { return "#" }
            // Non-ASCII leading character (e.g., Á, É, Ñ): fold only the first character.
            let folded = String(scalar).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: posixLocale).uppercased()
            if let first = folded.unicodeScalars.first, first.value >= 65 && first.value <= 90 {
                return String(first)
            }
            return "#"
        }
        return "#"
    }

    static func anchors(_ songs: [Song], key: (Song) -> String = \.title) -> [String: Int64] {
        anchors(songs, id: \.id, title: key)
    }

    static func anchors<Item, ID: Hashable>(_ items: [Item], id: (Item) -> ID, title: (Item) -> String) -> [String: ID] {
        var result: [String: ID] = [:]
        result.reserveCapacity(27)
        for item in items {
            let letter = key(title(item))
            if result[letter] == nil { result[letter] = id(item) }
        }
        return result
    }

    /// Maps each populated alphabet letter to its first 0-based row/item index for O(1) UIKit scrolling.
    static func indexAnchors<Item>(_ items: [Item], title: (Item) -> String) -> [String: Int] {
        var result: [String: Int] = [:]
        result.reserveCapacity(27)
        for (index, item) in items.enumerated() {
            let letter = key(title(item))
            if result[letter] == nil { result[letter] = index }
        }
        return result
    }

    /// Empty letters still resolve to the nearest populated group.
    static func target(for letter: String, anchors: [String: Int64]) -> Int64? {
        targetAnchor(for: letter, anchors: anchors)
    }

    static func targetAnchor<ID>(for letter: String, anchors: [String: ID]) -> ID? {
        guard let index = letters.firstIndex(of: letter) else { return nil }
        let resolved = letters[index...].first { anchors[$0] != nil }
            ?? letters[...index].last { anchors[$0] != nil }
        return resolved.flatMap { anchors[$0] }
    }

    /// Numbers and symbols remain last in either alphabetical direction.
    static func visibleLetters<ID>(for anchors: [String: ID], reversed: Bool = false) -> [String] {
        let base = reversed ? Array(letters.dropLast().reversed()) + ["#"] : letters
        return base.filter { anchors[$0] != nil }
    }
}

enum SongAlphabetMetrics {
    static let width: CGFloat = 18
    static let trailingInset: CGFloat = 2
    static let rowHeight: CGFloat = 13.0
    static let maximumHeight: CGFloat = 350
    /// Clears the CategoryHeader (Title + Search + Play/Shuffle buttons) so the rail starts alongside the list rows.
    static let topClearance: CGFloat = 216
    /// RootView already reserves the MiniPlayer + TabBar through its safe-area inset.
    static let bottomPadding: CGFloat = 8
    static let letterSize: CGFloat = 10.5
    static let bubbleSize: CGFloat = 64
    static let bubbleTextSize: CGFloat = 38
    static let bubbleGap: CGFloat = 16
    static let scrollDuration = 0.16
    static let bubbleDuration = 0.12
    static let accessibilityLabel = "Song alphabet index"
}

enum SongAlphabetPreferences {
    static let hapticsKey = "library.alphabet.haptics"
    static let defaultHaptics = true
    static let hapticsTitle = "Alphabet scrolling haptics"
    static let hapticsDescription = "A brief tap when you move to another letter in the alphabet index."
}

struct SongAlphabetIndex: View {
    let songs: [Song]
    var key: (Song) -> String = \.title
    let scrollTo: (Int64) -> Void

    var body: some View {
        AlphabetIndexView(anchors: SongAlphabet.anchors(songs, key: key), scrollTo: scrollTo)
    }
}

struct AlphabetIndexView<ID: Hashable>: View {
    let anchors: [String: ID]
    var reversed: Bool = false
    var scrollHandle: NativeScrollHandle? = nil
    var topClearance: CGFloat = 0
    let scrollTo: (ID) -> Void
    @AppStorage(SongAlphabetPreferences.hapticsKey) private var hapticsEnabled = SongAlphabetPreferences.defaultHaptics
    @State private var active: String?
    @GestureState private var scrubbing = false
    @State private var touchY: CGFloat = 0
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let displayed = SongAlphabet.visibleLetters(for: anchors, reversed: reversed)
        Group {
            if displayed.count > 1 {
                GeometryReader { outer in
                    let headerTop = scrollHandle.map {
                        max($0.visibleHeaderBottom - outer.frame(in: .global).minY, 0)
                    } ?? topClearance
                    let maxArea = max(outer.size.height - SongAlphabetMetrics.bottomPadding, 0)
                    let naturalHeight = CGFloat(displayed.count) * SongAlphabetMetrics.rowHeight
                    let railHeight = min(naturalHeight, maxArea, SongAlphabetMetrics.maximumHeight)
                    // Keep the rail centered in the visible list (like Apple Music's index),
                    // only nudging down if the un-scrolled header would touch its top edge,
                    // and never letting it drop behind the MiniPlayer.
                    let centeredTop = max((maxArea - railHeight) / 2, 0)
                    let maxTop = max(maxArea - railHeight, 0)
                    let resolvedTop = min(max(centeredTop, headerTop), maxTop)
                    index(letters: displayed, anchors: anchors, railHeight: railHeight)
                        .frame(width: SongAlphabetMetrics.width, height: railHeight)
                        .animation(reduceMotion ? nil : .easeOut(duration: SongAlphabetMetrics.bubbleDuration), value: scrubbing)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(SongAlphabetMetrics.accessibilityLabel)
                        .accessibilityIdentifier("songAlphabetIndex")
                        .accessibilityValue(active ?? displayed.first ?? "")
                        .accessibilityAdjustableAction { direction in
                            let current = displayed.firstIndex(of: active ?? "") ?? 0
                            let index = min(max(current + (direction == .increment ? 1 : -1), 0), displayed.count - 1)
                            active = displayed[index]
                            if let id = anchors[displayed[index]] { scrollTo(id) }
                        }
                        .padding(.top, resolvedTop)
                        .padding(.trailing, SongAlphabetMetrics.trailingInset)
                        .frame(width: SongAlphabetMetrics.width + SongAlphabetMetrics.trailingInset,
                               height: outer.size.height,
                               alignment: .topLeading)
                }
                .frame(width: SongAlphabetMetrics.width + SongAlphabetMetrics.trailingInset)
            }
        }
        .sensoryFeedback(.selection, trigger: active, condition: shouldPlaySelection)
        .onChange(of: scrubbing) { _, dragging in
            if !dragging { scrollHandle?.endScrubbing() }
        }
        .onDisappear { scrollHandle?.endScrubbing() }
    }

    private func index(letters: [String], anchors: [String: ID], railHeight: CGFloat) -> some View {
        let rowHeight = railHeight / CGFloat(max(letters.count, 1))
        return VStack(spacing: 0) {
            ForEach(letters, id: \.self) { letter in
                let isActive = scrubbing && active == letter
                Text(letter)
                    .font(.system(size: SongAlphabetMetrics.letterSize, weight: isActive ? .heavy : .bold))
                    .fixedSize()
                    .foregroundStyle(isActive
                        ? (colorScheme == .dark ? Color.white : palette.onSurface)
                        : palette.primary)
                    .frame(width: SongAlphabetMetrics.width, height: rowHeight)
                    .scaleEffect(isActive && !reduceMotion ? 1.15 : 1.0)
            }
        }
        .contentShape(Rectangle().inset(by: -6))
        .highPriorityGesture(DragGesture(minimumDistance: 0)
            .updating($scrubbing) { _, dragging, _ in dragging = true }
            .onChanged { value in move(to: value.location.y, height: railHeight, letters: letters, anchors: anchors) }
            .onEnded { value in
                move(to: value.location.y, height: railHeight, letters: letters, anchors: anchors)
                scrollHandle?.endScrubbing()
            })
        .overlay(alignment: .topLeading) {
            if scrubbing, let active { bubble(active, railHeight: railHeight) }
        }
    }

    private func bubble(_ letter: String, railHeight: CGFloat) -> some View {
        let fill = colorScheme == .dark ? Color(white: 0.24).opacity(0.94) : palette.surface.opacity(0.96)
        let stroke = colorScheme == .dark ? Color.white.opacity(0.12) : palette.outline.opacity(0.30)
        return Text(letter)
            .font(.system(size: SongAlphabetMetrics.bubbleTextSize, weight: .bold))
            .foregroundStyle(colorScheme == .dark ? Color.white : palette.onSurface)
            .frame(width: SongAlphabetMetrics.bubbleSize, height: SongAlphabetMetrics.bubbleSize)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.28), radius: 10, y: 4)
            .position(x: -SongAlphabetMetrics.bubbleSize / 2 - SongAlphabetMetrics.bubbleGap, y: touchY)
            .transition(.opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func move(to y: CGFloat, height: CGFloat, letters: [String], anchors: [String: ID]) {
        guard !letters.isEmpty else { return }
        let rowHeight = height / CGFloat(letters.count)
        let index = min(max(Int(y / max(rowHeight, 1)), 0), letters.count - 1)
        touchY = min(max(y, 8), max(height - 8, 8))
        scrollHandle?.beginScrubbing()
        let letter = letters[index]
        if active != letter, let id = anchors[letter] ?? SongAlphabet.targetAnchor(for: letter, anchors: anchors) {
            active = letter
            scrollTo(id)
        }
    }

    private func shouldPlaySelection(_ previous: String?, _ next: String?) -> Bool {
        hapticsEnabled && scrubbing && previous != nil && next != nil && previous != next
    }
}
