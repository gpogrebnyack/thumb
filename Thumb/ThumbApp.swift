import SwiftUI

@main
struct ThumbApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var updater = Updater()

    var body: some Scene {
        Window("Videos", id: "videos") {
            ContentView(compressor: appDelegate.compressor)
        }
        .defaultSize(width: 560, height: 440)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updater)
            }
            FileCommands(compressor: appDelegate.compressor)
            ToolbarCommands()
            QueueCommands(compressor: appDelegate.compressor)
            // There's no help book, so the default item would only open an error.
            CommandGroup(replacing: .help) {}
        }

        Settings {
            SettingsView(updater: updater)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let compressor = VideoCompressor()

    /// Closing the window while the queue is running leaves it running in the background.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !compressor.isCompressing
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard compressor.isCompressing else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit and stop compressing?")
        alert.informativeText = String(localized: "The video being compressed will have to start over. Finished videos are already saved.")
        alert.addButton(withTitle: String(localized: "Keep Compressing"))
        alert.addButton(withTitle: String(localized: "Quit"))
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        // Don't leave ffmpeg running, or its draft on disk, after the app is gone.
        Task {
            await compressor.stopAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

// MARK: Menu bar

// SwiftUI refreshes the menu bar only when a menu opens, so a shortcut declared
// just here can stay disabled after the queue changes. The Compress and Stop
// buttons in the toolbar repeat their shortcuts for that reason.

private struct FileCommands: Commands {
    let compressor: VideoCompressor
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let hasSelection = !compressor.selection.isEmpty
        CommandGroup(replacing: .newItem) {
            Button("Add Videos…", systemImage: "plus") {
                openWindow(id: "videos")
                compressor.isChoosingVideos = true
            }
            .keyboardShortcut("o")

            Divider()

            Button("Show in Finder", systemImage: "folder") {
                compressor.showInFinder(compressor.selection)
            }
            .disabled(!hasSelection)
        }
    }
}

private struct QueueCommands: Commands {
    let compressor: VideoCompressor

    var body: some Commands {
        let isCompressing = compressor.isCompressing
        let hasWaiting = compressor.hasWaiting
        let hasCompleted = compressor.hasCompleted
        let canRetry = compressor.containsFailed(compressor.selection)
        CommandMenu("Queue") {
            Button("Compress") { compressor.start() }
                .keyboardShortcut(.return)
                .disabled(isCompressing || !hasWaiting)
            Button("Stop") { compressor.stop() }
                .keyboardShortcut(".")
                .disabled(!isCompressing)

            Divider()

            Button("Try Again") { compressor.retry(compressor.selection) }
                .disabled(!canRetry)
            Button("Clear Completed") { compressor.clearCompleted() }
                .disabled(!hasCompleted)
        }
    }
}
