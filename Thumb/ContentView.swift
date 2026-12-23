import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var compressor: VideoCompressor
    @State private var isDropTargeted = false

    var body: some View {
        VideoList(compressor: compressor)
            .frame(minWidth: 500, minHeight: 280)
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(.tint, lineWidth: 3)
                        .padding(4)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], delegate: VideoDropDelegate(isTargeted: $isDropTargeted) {
                compressor.add($0)
            })
            .fileImporter(
                isPresented: $compressor.isChoosingVideos,
                allowedContentTypes: VideoItem.supportedTypes,
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result { compressor.add(urls) }
            }
            .navigationSubtitle(subtitle)
            .toolbar { QueueToolbar(compressor: compressor) }
    }

    private var subtitle: Text {
        let waiting = compressor.items.count { $0.status == .waiting }
        if compressor.isCompressing {
            return waiting > 0 ? Text("Compressing, \(waiting) waiting") : Text("Compressing")
        }
        let count = compressor.items.count
        return count > 0 ? Text("^[\(count) video](inflect: true)") : Text(verbatim: "")
    }
}

private struct QueueToolbar: ToolbarContent {
    let compressor: VideoCompressor

    var body: some ToolbarContent {
        // Spacers keep the text buttons from sharing a background with the icon.
        if compressor.hasCompleted {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear") { compressor.clearCompleted() }
                    .help("Remove compressed videos from the list. The files stay where they are.")
            }
            if #available(macOS 26, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Add Videos", systemImage: "plus") { compressor.isChoosingVideos = true }
                .help("Add videos to the queue")
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            if compressor.isCompressing {
                Button("Stop") { compressor.stop() }
                    .keyboardShortcut(".")
                    .help("Stop compressing")
            } else {
                Button("Compress") { compressor.start() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
                    .disabled(!compressor.hasWaiting)
                    .help("Compress all waiting videos")
            }
        }
    }
}

private struct VideoList: View {
    @Bindable var compressor: VideoCompressor
    @FocusState private var isListFocused: Bool

    var body: some View {
        if compressor.items.isEmpty {
            ContentUnavailableView {
                Label("No Videos", systemImage: "film")
            } description: {
                Text("Drag videos here to compress them. Each compressed copy is saved next to the original.")
            } actions: {
                Button("Add Videos…") { compressor.isChoosingVideos = true }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(compressor.items, selection: $compressor.selection) { item in
                VideoRow(item: item, compressor: compressor)
            }
            .listStyle(.inset)
            // The first videos replace the empty state; let the keyboard act on them.
            .focused($isListFocused)
            .onAppear { isListFocused = true }
            .onDeleteCommand { compressor.remove(compressor.selection) }
            .contextMenu(forSelectionType: VideoItem.ID.self) { ids in
                VideoContextMenu(ids: ids, compressor: compressor)
            } primaryAction: { ids in
                compressor.open(ids)
            }
        }
    }
}

private struct VideoContextMenu: View {
    let ids: Set<VideoItem.ID>
    let compressor: VideoCompressor

    var body: some View {
        if !ids.isEmpty {
            Button("Open") { compressor.open(ids) }
            Button("Show in Finder") { compressor.showInFinder(ids) }
            if compressor.containsFailed(ids) {
                Button("Try Again") { compressor.retry(ids) }
            }
            Divider()
            Button("Remove from List") { compressor.remove(ids) }
        }
    }
}

/// Accepts a drag only if it contains videos, so the window doesn't light up
/// for files it would ignore.
private struct VideoDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: ([URL]) -> Void

    private var draggedVideos: [URL] {
        let urls = NSPasteboard(name: .drag).readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        return (urls ?? []).filter(VideoItem.isSupported)
    }

    func validateDrop(info: DropInfo) -> Bool { !draggedVideos.isEmpty }
    func dropEntered(info: DropInfo) { isTargeted = true }
    func dropExited(info: DropInfo) { isTargeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let videos = draggedVideos
        onDrop(videos)
        return !videos.isEmpty
    }
}
