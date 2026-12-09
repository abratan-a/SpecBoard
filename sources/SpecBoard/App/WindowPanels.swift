import Foundation
import Observation

/// A window's panels — the nav panel and the property panel — open or shut, and how wide
/// (`specboard://SpecBoard/Docs/Features/Diagram:Windows` 「ウィンドウごとに持つもの」): each window its own, so that
/// shutting one in one window leaves the others as they are. What is changed last is kept (the same keys for
/// every window), and a new window, and the next launch, start from it.
@Observable
final class WindowPanels {
    static let navigatorOpenKey = "navigator.open"
    static let navigatorWidthKey = "navigator.width"
    static let propertiesOpenKey = "properties.open"
    static let propertiesWidthKey = "properties.width"

    @ObservationIgnored private let defaults: UserDefaults

    var navigatorOpen: Bool {
        didSet { defaults.set(navigatorOpen, forKey: Self.navigatorOpenKey) }
    }
    var navigatorWidth: Double {
        didSet { defaults.set(navigatorWidth, forKey: Self.navigatorWidthKey) }
    }
    var propertiesOpen: Bool {
        didSet { defaults.set(propertiesOpen, forKey: Self.propertiesOpenKey) }
    }
    var propertiesWidth: Double {
        didSet { defaults.set(propertiesWidth, forKey: Self.propertiesWidthKey) }
    }

    /// As they were last changed in any window: open, at the widths they start at, until changed.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        navigatorOpen = defaults.object(forKey: Self.navigatorOpenKey) as? Bool ?? true
        navigatorWidth = defaults.object(forKey: Self.navigatorWidthKey) as? Double ?? PaneSplit.navPanelStart
        propertiesOpen = defaults.object(forKey: Self.propertiesOpenKey) as? Bool ?? true
        propertiesWidth = defaults.object(forKey: Self.propertiesWidthKey) as? Double ?? PaneSplit.propertiesStart
    }
}
