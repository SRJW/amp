import SwiftUI
import UIKit

struct NativeNavigationMetrics: Equatable {
    var pillFrame: CGRect = .zero
    var searchFrame: CGRect = .zero
    var buttonFrames: [LibrarySection: CGRect] = [:]
    var barTop: CGFloat? = nil
    var bottomClearance: CGFloat? = nil
}

/// Hosts UIKit's real iOS 26 `UITabBarController` (`3 UITabs` + detached `UISearchTab`)
/// so the bottom navigation pill and floating Search orb use genuine system Liquid Glass
/// without layer-scaling distortion, while passing all outside touches through to SwiftUI.
@available(iOS 26.0, *)
struct NativeNavigationGlass: UIViewControllerRepresentable {
    let section: LibrarySection
    let primaryTint: Color
    let colorScheme: ColorScheme
    let isActive: Bool
    let onSelectSection: (LibrarySection) -> Void
    let onMeasureMetrics: (NativeNavigationMetrics) -> Void

    func makeUIViewController(context: Context) -> NativeGlassHost {
        let host = NativeGlassHost()
        host.configure(
            section: section,
            primaryTint: primaryTint,
            colorScheme: colorScheme,
            isActive: isActive,
            onSelectSection: onSelectSection,
            onMeasureMetrics: onMeasureMetrics
        )
        return host
    }

    func updateUIViewController(_ uiViewController: NativeGlassHost, context: Context) {
        uiViewController.configure(
            section: section,
            primaryTint: primaryTint,
            colorScheme: colorScheme,
            isActive: isActive,
            onSelectSection: onSelectSection,
            onMeasureMetrics: onMeasureMetrics
        )
    }
}

@available(iOS 26.0, *)
private final class GlassNavigationHitView: UIView {
    weak var bar: UITabBar?
    var isInteractive = true

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard isInteractive, let bar, !bar.isHidden, bar.alpha > 0.01 else { return false }
        let barPoint = convert(point, to: bar)
        guard bar.bounds.insetBy(dx: 0, dy: -8).contains(barPoint) else { return false }
        guard let hit = bar.hitTest(barPoint, with: event), hit !== bar else { return false }
        // Reject full-width background containers so the gap between the pill and the Search orb stays pass-through.
        return hit.bounds.width < max(bar.bounds.width - 6, 0)
    }
}

@available(iOS 26.0, *)
final class NativeGlassHost: UIViewController, UITabBarControllerDelegate {
    private let tabs = UITabBarController()
    private var bar: UITabBar { tabs.tabBar }

    private lazy var libraryTab = makeTab(.library)
    private lazy var equalizerTab = makeTab(.equalizer)
    private lazy var settingsTab = makeTab(.settings)
    private lazy var searchTab: UISearchTab = {
        let tab = UISearchTab { _ in Self.makeEmptyController() }
        tab.title = ""
        tab.automaticallyActivatesSearch = false
        tab.accessibilityLabel = L(LibrarySection.search.label)
        tab.accessibilityIdentifier = "appSection.search"
        return tab
    }()

    private var currentSection: LibrarySection = .library
    private var onSelectSection: ((LibrarySection) -> Void)?
    private var onMeasureMetrics: ((NativeNavigationMetrics) -> Void)?
    private var lastMeasured = NativeNavigationMetrics()
    private var isConfigured = false

    private static func makeEmptyController() -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    private func makeTab(_ section: LibrarySection) -> UITab {
        let tab = UITab(title: "", image: UIImage(systemName: section.icon), identifier: section.rawValue) { _ in
            Self.makeEmptyController()
        }
        tab.accessibilityLabel = L(section.label)
        tab.accessibilityIdentifier = "appSection.\(section.rawValue)"
        return tab
    }

    private func tab(for section: LibrarySection) -> UITab {
        switch section {
        case .library: libraryTab
        case .equalizer: equalizerTab
        case .settings: settingsTab
        case .search: searchTab
        }
    }

    private func section(for tab: UITab) -> LibrarySection? {
        if tab === searchTab {
            return .search
        }
        return LibrarySection(rawValue: tab.identifier)
    }

    override func loadView() {
        let hitView = GlassNavigationHitView()
        hitView.backgroundColor = .clear
        view = hitView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupTabsIfNeeded()
    }

    private func setupTabsIfNeeded() {
        guard !isConfigured else { return }
        isConfigured = true

        view.backgroundColor = .clear
        tabs.view.backgroundColor = .clear
        tabs.tabs = [libraryTab, equalizerTab, settingsTab, searchTab]
        tabs.tabBarMinimizeBehavior = .never
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            tabs.prominentTabIdentifier = searchTab.identifier
        }
        #endif
        tabs.delegate = self

        addChild(tabs)
        tabs.view.frame = view.bounds
        tabs.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(tabs.view)
        tabs.didMove(toParent: self)

        if let hitView = view as? GlassNavigationHitView {
            hitView.bar = bar
        }
    }

    func configure(
        section: LibrarySection,
        primaryTint: Color,
        colorScheme: ColorScheme,
        isActive: Bool,
        onSelectSection: @escaping (LibrarySection) -> Void,
        onMeasureMetrics: @escaping (NativeNavigationMetrics) -> Void
    ) {
        setupTabsIfNeeded()
        self.currentSection = section
        self.onSelectSection = onSelectSection
        self.onMeasureMetrics = onMeasureMetrics

        bar.overrideUserInterfaceStyle = (colorScheme == .dark) ? .dark : .light
        bar.tintColor = UIColor(primaryTint)

        let desiredTab = tab(for: section)
        if tabs.selectedTab !== desiredTab {
            tabs.selectedTab = desiredTab
        }

        tabs.view.alpha = isActive ? 1 : 0
        bar.isUserInteractionEnabled = isActive
        if let hitView = view as? GlassNavigationHitView {
            hitView.isInteractive = isActive
            hitView.accessibilityElementsHidden = !isActive
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        measureBarMetricsIfNeeded()
    }

    private func measureBarMetricsIfNeeded() {
        guard bar.bounds.width > 0, bar.bounds.height > 0 else { return }
        let barFrame = bar.convert(bar.bounds, to: view)
        guard barFrame.height > 0, barFrame.minY > 0 else { return }

        var identified: [LibrarySection: CGRect] = [:]
        var controls: [CGRect] = []

        func collect(from root: UIView) {
            for subview in root.subviews where !subview.isHidden && subview.alpha > 0.01 {
                if let id = subview.accessibilityIdentifier, id.hasPrefix("appSection.") {
                    let key = String(id.dropFirst("appSection.".count))
                    if let section = LibrarySection(rawValue: key) {
                        identified[section] = subview.convert(subview.bounds, to: view)
                    }
                }
                if subview is UIControl {
                    let rect = subview.convert(subview.bounds, to: view)
                    if rect.width >= 32, rect.width <= 140, rect.height >= 32, rect.height <= 90 {
                        controls.append(rect)
                    }
                }
                collect(from: subview)
            }
        }
        collect(from: bar)

        var buttonFrames = identified
        if buttonFrames.count < LibrarySection.allCases.count {
            let sorted = controls.sorted { $0.midX < $1.midX }
            var deduplicated: [CGRect] = []
            for rect in sorted {
                if let last = deduplicated.last, abs(last.midX - rect.midX) < 12 {
                    if rect.width * rect.height > last.width * last.height {
                        deduplicated[deduplicated.count - 1] = rect
                    }
                } else {
                    deduplicated.append(rect)
                }
            }
            if deduplicated.count == LibrarySection.allCases.count {
                for (section, rect) in zip(LibrarySection.allCases, deduplicated) {
                    buttonFrames[section] = buttonFrames[section] ?? rect
                }
            }
        }

        var platterRects: [CGRect] = []
        for subview in bar.subviews {
            guard !subview.isHidden, subview.alpha > 0.01 else { continue }
            let rect = subview.convert(subview.bounds, to: view)
            if rect.width > 40, rect.width < barFrame.width - 8, rect.height >= 40, rect.height <= 88 {
                platterRects.append(rect)
            }
        }
        platterRects.sort { $0.minX < $1.minX }

        let pillFrame: CGRect = platterRects.first ?? .zero
        let resolvedSearchPlatter: CGRect? = platterRects.count > 1 ? platterRects.last : nil
        let searchFrame: CGRect = resolvedSearchPlatter ?? buttonFrames[.search] ?? .zero
        let visibleTopCandidates: [CGFloat] = [pillFrame, searchFrame].compactMap { $0.isEmpty ? nil : $0.minY }
        let visibleTop: CGFloat = visibleTopCandidates.min() ?? barFrame.minY

        let measured = NativeNavigationMetrics(
            pillFrame: pillFrame,
            searchFrame: searchFrame,
            buttonFrames: buttonFrames,
            barTop: visibleTop,
            bottomClearance: max(view.bounds.height - visibleTop, 0)
        )
        if metricsDifferSignificantly(measured, lastMeasured) {
            lastMeasured = measured
            onMeasureMetrics?(measured)
        }
    }

    private func metricsDifferSignificantly(_ a: NativeNavigationMetrics, _ b: NativeNavigationMetrics) -> Bool {
        func differ(_ r1: CGRect, _ r2: CGRect) -> Bool {
            abs(r1.minX - r2.minX) > 0.5 || abs(r1.minY - r2.minY) > 0.5
                || abs(r1.width - r2.width) > 0.5 || abs(r1.height - r2.height) > 0.5
        }
        if differ(a.pillFrame, b.pillFrame) || differ(a.searchFrame, b.searchFrame) { return true }
        if abs((a.barTop ?? 0) - (b.barTop ?? 0)) > 0.5 || (a.barTop == nil) != (b.barTop == nil) { return true }
        if abs((a.bottomClearance ?? 0) - (b.bottomClearance ?? 0)) > 0.5 || (a.bottomClearance == nil) != (b.bottomClearance == nil) { return true }
        if a.buttonFrames.count != b.buttonFrames.count { return true }
        for (key, rect) in a.buttonFrames {
            guard let other = b.buttonFrames[key], !differ(rect, other) else { return true }
        }
        return false
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if let target = section(for: tab), target == currentSection {
            DispatchQueue.main.async { [weak self] in
                self?.onSelectSection?(target)
            }
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) {
        guard let target = section(for: tab), target != currentSection else { return }
        currentSection = target
        DispatchQueue.main.async { [weak self] in
            self?.onSelectSection?(target)
        }
    }
}
