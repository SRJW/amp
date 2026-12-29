import SwiftUI
import UIKit

/// Hosts UIKit's real iOS 26 `UITabBarController` (`3 UITabs` + detached `UISearchTab`)
/// using amp's original glyphs rendered as template images, so the bottom pill and
/// detached Search orb get authentic system Liquid Glass while preserving amp's icons.
@available(iOS 26.0, *)
struct NativeNavigationGlass: UIViewControllerRepresentable {
    let section: LibrarySection
    let primaryTint: Color
    let colorScheme: ColorScheme
    let isActive: Bool
    let onSelectSection: (LibrarySection) -> Void
    let onMeasureBottomClearance: (CGFloat?) -> Void

    func makeUIViewController(context: Context) -> NativeGlassHost {
        let host = NativeGlassHost()
        host.configure(
            section: section,
            primaryTint: primaryTint,
            colorScheme: colorScheme,
            isActive: isActive,
            onSelectSection: onSelectSection,
            onMeasureBottomClearance: onMeasureBottomClearance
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
            onMeasureBottomClearance: onMeasureBottomClearance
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
        // Reject full-width background wrappers so touches between the pill and Search orb pass through.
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
        tab.image = Self.tabImage(for: .search, displayScale: max(traitCollection.displayScale, 3))
        tab.automaticallyActivatesSearch = false
        tab.accessibilityLabel = L(LibrarySection.search.label)
        tab.accessibilityIdentifier = "appSection.search"
        return tab
    }()

    private var currentSection: LibrarySection = .library
    private var onSelectSection: ((LibrarySection) -> Void)?
    private var onMeasureBottomClearance: ((CGFloat?) -> Void)?
    private var lastBottomClearance: CGFloat?
    private var renderedScale: CGFloat = 0
    private var isConfigured = false

    private static func makeEmptyController() -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    private static func tabImage(for section: LibrarySection, displayScale: CGFloat) -> UIImage? {
        let glyph: AnyView = switch section {
        case .library: AnyView(PlayerLibraryGlyph())
        case .equalizer: AnyView(PlayerEqualizerGlyph())
        case .settings: AnyView(PlayerSettingsGlyph())
        case .search: AnyView(PlayerSearchGlyph())
        }
        let view = glyph
            .foregroundStyle(.black)
            .scaleEffect(0.76)
            .frame(width: 28, height: 26)
        let renderer = ImageRenderer(content: view)
        renderer.scale = max(displayScale, 2)
        renderer.isOpaque = false
        return renderer.uiImage?.withRenderingMode(.alwaysTemplate)
    }

    private func refreshTabImagesIfNeeded() {
        let scale = max(traitCollection.displayScale, 2)
        guard abs(scale - renderedScale) > 0.1 else { return }
        renderedScale = scale
        libraryTab.image = Self.tabImage(for: .library, displayScale: scale)
        equalizerTab.image = Self.tabImage(for: .equalizer, displayScale: scale)
        settingsTab.image = Self.tabImage(for: .settings, displayScale: scale)
        if let searchImage = Self.tabImage(for: .search, displayScale: scale) {
            searchTab.image = searchImage
        }
    }

    private func makeTab(_ section: LibrarySection) -> UITab {
        let image = Self.tabImage(for: section, displayScale: max(traitCollection.displayScale, 3))
        let tab = UITab(title: "", image: image, identifier: section.rawValue) { _ in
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
        refreshTabImagesIfNeeded()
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
        onMeasureBottomClearance: @escaping (CGFloat?) -> Void
    ) {
        setupTabsIfNeeded()
        refreshTabImagesIfNeeded()
        self.currentSection = section
        self.onSelectSection = onSelectSection
        self.onMeasureBottomClearance = onMeasureBottomClearance

        bar.overrideUserInterfaceStyle = (colorScheme == .dark) ? .dark : .light
        bar.tintColor = UIColor(primaryTint)

        let desiredTab = tab(for: section)
        if tabs.selectedTab !== desiredTab {
            tabs.selectedTab = desiredTab
        }

        tabs.isTabBarHidden = !isActive
        tabs.view.isHidden = !isActive
        tabs.view.alpha = isActive ? 1 : 0
        bar.isHidden = !isActive
        bar.isUserInteractionEnabled = isActive
        if let hitView = view as? GlassNavigationHitView {
            hitView.isInteractive = isActive
            hitView.accessibilityElementsHidden = !isActive
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        measureBottomClearanceIfNeeded()
    }

    private func measureBottomClearanceIfNeeded() {
        guard !tabs.isTabBarHidden, !bar.isHidden, bar.bounds.width > 0, bar.bounds.height > 0 else { return }
        let barFrame = bar.convert(bar.bounds, to: view)
        guard barFrame.minY > 0, barFrame.height > 30, barFrame.height < 160 else { return }
        let clearance = max(view.bounds.height - barFrame.minY, 0)
        if let last = lastBottomClearance, abs(last - clearance) <= 0.5 { return }
        lastBottomClearance = clearance
        onMeasureBottomClearance?(clearance)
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
