import Observation
import SwiftUI
import UIKit

struct NativeNavigationLayout: Equatable {
    var centresX: [CGFloat]
    var centreYFromBottom: CGFloat
    var barHorizontalInset: CGFloat? = nil
    var platterCentreYFromBottom: CGFloat? = nil
    var platterHeight: CGFloat? = nil
}

/// Scroll changes only this small object, observed by the chrome rather than the library tree.
@MainActor
@Observable
final class LibraryChromeState {
    private(set) var fraction: CGFloat = 0
    /// Snapped 0/1 visual state (animated smoothly by spring) matching iOS 27 .onScrollDown minimize behavior.
    private(set) var compactLevel: CGFloat = 0
    /// Real UIKit iOS 26 tab bar bottom clearance for MiniPlayer spacing.
    var nativeBarBottomClearance: CGFloat? = nil
    /// Real UIKit iOS 26 tab glyph centres so Now Playing matches Library pixel-for-pixel.
    var nativeNavigationLayout: NativeNavigationLayout? = nil
    /// Scroll-responsive iOS 27 bottom dock collapse/expand.
    @ObservationIgnored var tracksScroll = true
    @ObservationIgnored private var directionalTravel: CGFloat = 0
    static let collapseDistance: CGFloat = 120
    static let snapThreshold: CGFloat = 26

    func consume(_ delta: CGFloat, atTop: Bool = false) {
        guard delta.isFinite else { return }
        if atTop && delta <= 0 {
            directionalTravel = 0
            if fraction > 0 || compactLevel > 0 {
                expand(reduceMotion: UIAccessibility.isReduceMotionEnabled)
            }
            return
        }
        guard delta != 0 else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            fraction = (fraction + delta / Self.collapseDistance).clamped(0, 1)
        }
        // Reset accumulator cleanly on direction reversal so small jitters do not flicker.
        if (delta > 0 && directionalTravel < 0) || (delta < 0 && directionalTravel > 0) {
            directionalTravel = 0
        }
        directionalTravel += delta
        if directionalTravel >= Self.snapThreshold && compactLevel < 1 {
            directionalTravel = 0
            moveCompact(to: 1, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        } else if directionalTravel <= -Self.snapThreshold && compactLevel > 0 {
            directionalTravel = 0
            moveCompact(to: 0, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        }
    }

    func settle(reduceMotion: Bool = false) {
        directionalTravel = 0
        move(to: fraction > 0.5 ? 1 : 0, reduceMotion: reduceMotion)
    }

    func expand(reduceMotion: Bool = false) {
        directionalTravel = 0
        move(to: 0, reduceMotion: reduceMotion)
        moveCompact(to: 0, reduceMotion: reduceMotion)
    }

    private func move(to target: CGFloat, reduceMotion: Bool) {
        guard fraction != target else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) { fraction = target }
    }

    private func moveCompact(to target: CGFloat, reduceMotion: Bool) {
        guard compactLevel != target else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) { compactLevel = target }
    }
}

extension View {
    /// Attach to the outer vertical scroll view, never a horizontal album shelf.
    func tracksLibraryScrolling(usesUIKit: Bool = false) -> some View {
        modifier(LibraryScrollTracking(usesUIKit: usesUIKit))
    }
}

/// Only tab roots consume reselects. Nested shelves keep their independent scroll positions.
struct LibraryRootScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(AppRouter.self) private var router
    @Environment(\.artworkSection) private var section
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let top = "library-root-top"

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 1).id(top)
                    content
                }
            }
            .tracksLibraryScrolling()
            .onChange(of: section.flatMap { router.scrollToTopRequests[$0] } ?? 0) { _, _ in
                guard section == router.section, router.paths[router.section]?.isEmpty ?? true else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(top, anchor: .top) }
            }
        }
    }
}

private struct LibraryScrollTracking: ViewModifier {
    var usesUIKit = false
    @Environment(LibraryChromeState.self) private var chrome: LibraryChromeState?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.artworkSection) private var section
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var userScrolling = false
    @State private var lastDrag: CGFloat = 0

    private var active: Bool {
        guard let router else { return false }
        return visible && section == router.section && !router.showsNowPlaying && !router.showsSearch
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if let chrome, chrome.tracksScroll {
            trackedBody(content, chrome: chrome)
        } else {
            content
        }
    }

    @ViewBuilder
    private func trackedBody(_ content: Content, chrome: LibraryChromeState) -> some View {
        Group {
            if usesUIKit {
                content.overlay {
                    ToolScrollTrackingProbe(active: { active }, consume: { chrome.consume($0, atTop: $1) },
                                            settle: { chrome.settle(reduceMotion: reduceMotion) })
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            } else if #available(iOS 18.0, *) {
                content
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        let end = max(geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height, 0)
                        // Rubber-banding at either end must not open/close the chrome.
                        return (geometry.contentOffset.y + geometry.contentInsets.top).clamped(0, end)
                    } action: { old, new in
                        if active && userScrolling { chrome.consume(new - old, atTop: new <= 4) }
                    }
                    .onScrollPhaseChange { _, phase in
                        userScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                        if active && phase == .idle { chrome.settle(reduceMotion: reduceMotion) }
                    }
            } else {
                content.simultaneousGesture(DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard active, abs(value.translation.height) > abs(value.translation.width) else { return }
                        chrome.consume(lastDrag - value.translation.height)
                        lastDrag = value.translation.height
                    }
                    .onEnded { _ in
                        lastDrag = 0
                        if active { chrome.settle(reduceMotion: reduceMotion) }
                    })
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; userScrolling = false; lastDrag = 0 }
    }
}
