import Foundation
import Combine

/// Small window preferences, persisted in UserDefaults. Note contents never
/// live here; they stay in plain Markdown files.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings(defaults: .standard)

    private let defaults: UserDefaults

    /// 0 is the fully glassy window; 1 is a solid window background.
    @Published var backgroundOpacity: Double {
        didSet { defaults.set(backgroundOpacity, forKey: "backgroundOpacity") }
    }
    var openTabIDs: [String] {
        get { defaults.stringArray(forKey: "openTabIDs") ?? [] }
        set { defaults.set(newValue, forKey: "openTabIDs") }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        backgroundOpacity = min(max(defaults.double(forKey: "backgroundOpacity"), 0), 1)
    }
}
