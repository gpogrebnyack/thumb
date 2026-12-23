import Sparkle
import SwiftUI

/// Over-the-air updates through Sparkle. The feed address and the public key are
/// in `Info.plist`; `scripts/release.sh` publishes signed builds.
@MainActor
@Observable
final class Updater {
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private let feed = FeedOverride()
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: feed,
            userDriverDelegate: nil
        )
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
        }
    }

    /// Stored by Sparkle in its own defaults.
    var checksAutomatically: Bool {
        get {
            access(keyPath: \.checksAutomatically)
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            withMutation(keyPath: \.checksAutomatically) {
                controller.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    func checkForUpdates() {
        controller.updater.checkForUpdates()
    }
}

/// Lets a release be tested before it's published:
/// `defaults write com.thumb.videocompressor updateFeedURL <address>`.
/// This is safe, because Sparkle still refuses archives not signed with our key.
private final class FeedOverride: NSObject, SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: "updateFeedURL")
    }
}

struct CheckForUpdatesButton: View {
    let updater: Updater

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}

struct SettingsView: View {
    @Bindable var updater: Updater

    var body: some View {
        Form {
            Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}
