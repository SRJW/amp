import SwiftUI
import UIKit

/// Hosts UIKit's real iOS 26 `UITabBarController` (`3 UITabs` + detached `UISearchTab`)
/// using native SF Symbol icons + titles under the 3 primary tabs and a detached
/// circular Search orb on the right, giving authentic system Liquid Glass.
@available(iOS 26.0, *)
struct NativeNavigationGlass: UIViewControllerRepresentable {
    let section: LibrarySection
    let primaryTint: Color
    let colorScheme: ColorScheme
    let isActive: Bool
    let onSelectSection: (LibrarySection) -> Void
    let onMeasureBottomClearance: (CGFloat?) -> Void
    let onMeasureLayout: (NativeNavigationLayout?) -> Void

    func makeUIViewController(context: Context) -> NativeGlassHost {
        let host = NativeGlassHost()
        host.configure(
            section: section,
            primaryTint: primaryTint,
            colorScheme: colorScheme,
            isActive: isActive,
            onSelectSection: onSelectSection,
            onMeasureBottomClearance: onMeasureBottomClearance,
            onMeasureLayout: onMeasureLayout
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
            onMeasureBottomClearance: onMeasureBottomClearance,
            onMeasureLayout: onMeasureLayout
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
private final class ObservedTabBarController: UITabBarController {
    var onDidLayoutSubviews: (() -> Void)?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onDidLayoutSubviews?()
    }
}

@available(iOS 26.0, *)
final class NativeGlassHost: UIViewController, UITabBarControllerDelegate {
    private let tabs = ObservedTabBarController()
    private var bar: UITabBar { tabs.tabBar }

    private lazy var homeTab = makeTab(.home)
    private lazy var libraryTab = makeTab(.library)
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

    private var currentSection: LibrarySection = .home
    private var onSelectSection: ((LibrarySection) -> Void)?
    private var onMeasureBottomClearance: ((CGFloat?) -> Void)?
    private var onMeasureLayout: ((NativeNavigationLayout?) -> Void)?
    private var lastBottomClearance: CGFloat?
    private var lastLayout: NativeNavigationLayout?
    private var renderedScale: CGFloat = 0
    private var isConfigured = false

    private static func makeEmptyController() -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    private static func tabImage(for section: LibrarySection, displayScale: CGFloat) -> UIImage? {
        if section == .search {
            let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            if let symbol = UIImage(systemName: section.selectedIcon, withConfiguration: config) {
                return symbol.withRenderingMode(.alwaysTemplate)
            }
            let fallback = PlayerSearchGlyph()
                .foregroundStyle(.black)
                .scaleEffect(0.86)
                .frame(width: 31, height: 29)
            let renderer = ImageRenderer(content: fallback)
            renderer.scale = max(displayScale, 2)
            renderer.isOpaque = false
            return renderer.uiImage?.withRenderingMode(.alwaysTemplate)
        }
        let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        return UIImage(systemName: section.selectedIcon, withConfiguration: config)?
            .withRenderingMode(.alwaysTemplate)
    }

    private func refreshTabImagesIfNeeded() {
        let scale = max(traitCollection.displayScale, 2)
        if abs(scale - renderedScale) > 0.1 {
            renderedScale = scale
            homeTab.image = Self.tabImage(for: .home, displayScale: scale)
            libraryTab.image = Self.tabImage(for: .library, displayScale: scale)
            settingsTab.image = Self.tabImage(for: .settings, displayScale: scale)
            if let searchImage = Self.tabImage(for: .search, displayScale: scale) {
                searchTab.image = searchImage
            }
        }
        let homeTitle = L(LibrarySection.home.label)
        if homeTab.title != homeTitle { homeTab.title = homeTitle }
        let libraryTitle = L(LibrarySection.library.label)
        if libraryTab.title != libraryTitle { libraryTab.title = libraryTitle }
        let settingsTitle = L(LibrarySection.settings.label)
        if settingsTab.title != settingsTitle { settingsTab.title = settingsTitle }
    }

    private func makeTab(_ section: LibrarySection) -> UITab {
        let image = Self.tabImage(for: section, displayScale: max(traitCollection.displayScale, 3))
        let tab = UITab(title: L(section.label), image: image, identifier: section.rawValue) { _ in
            Self.makeEmptyController()
        }
        tab.accessibilityLabel = L(section.label)
        tab.accessibilityIdentifier = "appSection.\(section.rawValue)"
        return tab
    }

    private func tab(for section: LibrarySection) -> UITab {
        switch section {
        case .home: homeTab
        case .library: libraryTab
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
        tabs.tabs = [homeTab, libraryTab, settingsTab, searchTab]
        tabs.tabBarMinimizeBehavior = .never
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            tabs.prominentTabIdentifier = searchTab.identifier
        }
        #endif
        tabs.delegate = self
        tabs.onDidLayoutSubviews = { [weak self] in
            self?.measureBottomClearanceIfNeeded()
        }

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
        onMeasureBottomClearance: @escaping (CGFloat?) -> Void,
        onMeasureLayout: @escaping (NativeNavigationLayout?) -> Void
    ) {
        setupTabsIfNeeded()
        refreshTabImagesIfNeeded()
        self.currentSection = section
        self.onSelectSection = onSelectSection
        self.onMeasureBottomClearance = onMeasureBottomClearance
        self.onMeasureLayout = onMeasureLayout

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
        if lastLayout == nil, !tabs.isTabBarHidden, !bar.isHidden {
            DispatchQueue.main.async { [weak self] in
                self?.measureBottomClearanceIfNeeded()
            }
        }
    }

    private func measureBottomClearanceIfNeeded() {
        guard !tabs.isTabBarHidden, !bar.isHidden, bar.bounds.width > 0, bar.bounds.height > 0 else { return }
        let barFrame = bar.convert(bar.bounds, to: view)
        guard barFrame.minY > 0, barFrame.height > 30, barFrame.height < 160 else { return }
        let platterBounds = measurePlatterBounds(barFrame: barFrame)
        let clearanceSourceMinY = platterBounds?.minY ?? barFrame.minY
        let clearance = max(view.bounds.height - clearanceSourceMinY, 0)
        if lastBottomClearance.map({ abs($0 - clearance) > 0.5 }) ?? true {
            lastBottomClearance = clearance
            onMeasureBottomClearance?(clearance)
        }
        measureGlyphCentresIfNeeded(barFrame: barFrame, platterBounds: platterBounds)
    }

    private func measureGlyphCentresIfNeeded(barFrame: CGRect, platterBounds: CGRect?) {
        var rawPoints: [CGPoint] = []
        collectTemplateImageCentres(in: bar, into: &rawPoints, barFrame: barFrame, templateOnly: true)
        var clusters = clusterGlyphPoints(rawPoints)
        if clusters.count != 4 {
            var anyImagePoints: [CGPoint] = []
            collectTemplateImageCentres(in: bar, into: &anyImagePoints, barFrame: barFrame, templateOnly: false)
            clusters = clusterGlyphPoints(anyImagePoints)
        }
        guard clusters.count == 4,
              clusters[0].x > 12,
              clusters[3].x < view.bounds.width - 12,
              clusters[1].x - clusters[0].x > 24,
              clusters[2].x - clusters[1].x > 24,
              clusters[3].x - clusters[2].x > 24 else { return }
        let sortedYs = clusters.map(\.y).sorted()
        let medianY = (sortedYs[1] + sortedYs[2]) / 2
        let centreYFromBottom = max(view.bounds.height - medianY, 24)
        let barHorizontalInset: CGFloat? = platterBounds.flatMap { bounds in
            let trailing = view.bounds.width - bounds.maxX
            let inset = min(bounds.minX, trailing)
            return (inset >= 12 && inset <= 36) ? inset : nil
        }
        let platterCentreYFromBottom = platterBounds.map { max(view.bounds.height - $0.midY, 24) }
        let platterHeight = platterBounds.map(\.height)
        let layout = NativeNavigationLayout(
            centresX: clusters.map(\.x),
            centreYFromBottom: centreYFromBottom,
            barHorizontalInset: barHorizontalInset,
            platterCentreYFromBottom: platterCentreYFromBottom,
            platterHeight: platterHeight
        )
        if let last = lastLayout, last == layout {
            return
        }
        lastLayout = layout
        onMeasureLayout?(layout)
    }

    private func clusterGlyphPoints(_ points: [CGPoint]) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let sorted = points.sorted { $0.x < $1.x }
        var groups: [[CGPoint]] = []
        for pt in sorted {
            if let lastGroup = groups.last, let anchor = lastGroup.first, abs(pt.x - anchor.x) < 18 {
                groups[groups.count - 1].append(pt)
            } else {
                groups.append([pt])
            }
        }
        return groups.map { group in
            let count = CGFloat(group.count)
            let meanX = group.reduce(0) { $0 + $1.x } / count
            let meanY = group.reduce(0) { $0 + $1.y } / count
            return CGPoint(x: meanX, y: meanY)
        }
    }

    private func measurePlatterBounds(barFrame: CGRect) -> CGRect? {
        var minLeading: CGFloat = .greatestFiniteMagnitude
        var maxTrailing: CGFloat = 0
        var minTop: CGFloat = .greatestFiniteMagnitude
        var maxBottom: CGFloat = 0
        collectTabPlatterEdges(
            in: bar,
            barFrame: barFrame,
            minLeading: &minLeading,
            maxTrailing: &maxTrailing,
            minTop: &minTop,
            maxBottom: &maxBottom
        )
        guard minLeading < maxTrailing, minTop < maxBottom else { return nil }
        return CGRect(x: minLeading, y: minTop, width: maxTrailing - minLeading, height: maxBottom - minTop)
    }

    private func collectTabPlatterEdges(
        in root: UIView,
        barFrame: CGRect,
        minLeading: inout CGFloat,
        maxTrailing: inout CGFloat,
        minTop: inout CGFloat,
        maxBottom: inout CGFloat
    ) {
        if root !== bar, !root.isHidden, root.alpha > 0.01 {
            let rect = root.convert(root.bounds, to: view)
            if rect.height >= 42, rect.height <= 78,
               rect.width >= 44, rect.width < barFrame.width - 12,
               rect.minY >= barFrame.minY - 4, rect.maxY <= barFrame.maxY + 4,
               rect.minX >= 10, rect.maxX <= view.bounds.width - 10 {
                minLeading = min(minLeading, rect.minX)
                maxTrailing = max(maxTrailing, rect.maxX)
                minTop = min(minTop, rect.minY)
                maxBottom = max(maxBottom, rect.maxY)
            }
        }
        for child in root.subviews {
            collectTabPlatterEdges(
                in: child,
                barFrame: barFrame,
                minLeading: &minLeading,
                maxTrailing: &maxTrailing,
                minTop: &minTop,
                maxBottom: &maxBottom
            )
        }
    }

    private func collectTemplateImageCentres(in root: UIView, into result: inout [CGPoint], barFrame: CGRect, templateOnly: Bool) {
        if let imageView = root as? UIImageView,
           !imageView.isHidden,
           imageView.alpha > 0.01,
           let image = imageView.image,
           (!templateOnly || image.renderingMode == .alwaysTemplate || image.isSymbolImage),
           imageView.bounds.width >= 12, imageView.bounds.width <= 64,
           imageView.bounds.height >= 12, imageView.bounds.height <= 64 {
            let center = imageView.convert(CGPoint(x: imageView.bounds.midX, y: imageView.bounds.midY), to: view)
            if center.y >= barFrame.minY && center.y <= barFrame.maxY {
                result.append(center)
            }
        }
        for child in root.subviews {
            collectTemplateImageCentres(in: child, into: &result, barFrame: barFrame, templateOnly: templateOnly)
        }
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
