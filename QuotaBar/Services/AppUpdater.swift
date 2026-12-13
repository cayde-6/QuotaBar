import Foundation
import Observation
import Sparkle

/// In-app updates through Sparkle. The feed is `appcast.xml` on the latest GitHub release
/// (see `SUFeedURL` in Info.plist), and every update must carry an EdDSA signature that
/// matches `SUPublicEDKey`. That signature, not an Apple Developer ID, is what makes an
/// update trustworthy here, since releases are only ad-hoc signed.
@MainActor
@Observable
final class AppUpdater: NSObject {
    /// False while a check is already running, so the button can't stack them.
    private(set) var canCheckForUpdates = false

    /// Mirrors Sparkle's own persisted setting, stored here so SwiftUI sees changes.
    var automaticallyChecksForUpdates = true {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(
            // A build without a real public key (a local build before the key pair
            // exists) would make Sparkle alert "the updater failed to start" on every
            // launch, so it stays off and the Check button stays disabled.
            startingUpdater: Self.isSigningKeyConfigured,
            updaterDelegate: nil,
            userDriverDelegate: self
        )
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let canCheck = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheckForUpdates = canCheck }
        }
    }

    private static var isSigningKeyConfigured: Bool {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !key.isEmpty && key != "SPARKLE_PUBLIC_KEY_NOT_SET"
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}

// QuotaBar has no Dock icon, so a scheduled update alert would otherwise appear behind
// whatever app is frontmost. Opting in to gentle reminders tells Sparkle this is a
// background app; letting Sparkle show the alert itself keeps the default behavior.
extension AppUpdater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        true
    }
}
