import AppKit
import Sparkle

/// Sparkle app updates. Only builds whose Info.plist carries a feed URL and
/// public key (release builds from CI) start the updater, so `swift run` and
/// local bundles never check for or install updates.
@MainActor
final class StarlightUpdater {
    private let controller: SPUStandardUpdaterController?

    init(bundle: Bundle = .main) {
        let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        if let feed, !feed.isEmpty, let key, !key.isEmpty {
            controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        } else {
            controller = nil
        }
    }

    /// "Check for Updates…" for the app menu, or nil when updates are off.
    /// Sparkle's controller validates the item, disabling it during a check.
    func makeMenuItem() -> NSMenuItem? {
        guard let controller else { return nil }
        let item = NSMenuItem(title: "Check for Updates…",
                              action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                              keyEquivalent: "")
        item.target = controller
        return item
    }
}
