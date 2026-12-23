import AppKit

/// The list of videos and the queue that compresses them one at a time.
@MainActor
@Observable
final class VideoCompressor {
    private(set) var items: [VideoItem] = []
    private(set) var isCompressing = false
    var selection: Set<VideoItem.ID> = []
    /// Whether the window is showing the panel for choosing files.
    var isChoosingVideos = false

    @ObservationIgnored private var currentJob: (id: VideoItem.ID, task: Task<Void, Error>)?
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var queue: Task<Void, Never>?

    var hasWaiting: Bool { items.contains { $0.status == .waiting } }
    var hasCompleted: Bool { items.contains { $0.status == .done } }

    // MARK: List

    /// Adds videos to the end of the queue and selects them. Videos already
    /// in the list are only selected. If the queue is running, it gets to the
    /// new ones on its own.
    func add(_ urls: [URL]) {
        let urls = urls.filter(VideoItem.isSupported)
        guard !urls.isEmpty else { return }
        for url in urls where !items.contains(where: { $0.url == url }) {
            items.append(VideoItem(url: url))
        }
        selection = Set(items.filter { urls.contains($0.url) }.map(\.id))
    }

    /// Removes videos from the list; stops the one being compressed if it's among them.
    func remove(_ ids: Set<VideoItem.ID>) {
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if let currentJob, ids.contains(currentJob.id) {
            currentJob.task.cancel()
        }
    }

    func clearCompleted() {
        remove(Set(items.filter { $0.status == .done }.map(\.id)))
    }

    func containsFailed(_ ids: Set<VideoItem.ID>) -> Bool {
        items.contains { item in
            guard ids.contains(item.id), case .failed = item.status else { return false }
            return true
        }
    }

    // MARK: Files

    func open(_ ids: Set<VideoItem.ID>) {
        files(for: ids).forEach { NSWorkspace.shared.open($0) }
    }

    func showInFinder(_ ids: Set<VideoItem.ID>) {
        NSWorkspace.shared.activateFileViewerSelecting(files(for: ids))
    }

    /// The compressed file once there is one, the original until then.
    private func files(for ids: Set<VideoItem.ID>) -> [URL] {
        items.filter { ids.contains($0.id) }.map { $0.status == .done ? $0.outputURL : $0.url }
    }

    // MARK: Queue

    func start() {
        guard !isCompressing, hasWaiting else { return }
        isCompressing = true
        isStopping = false
        queue = Task {
            // Looks at the live list on every pass, so videos added or removed
            // while the queue is running are taken into account.
            while !isStopping, let next = items.first(where: { $0.status == .waiting }) {
                await compress(next)
            }
            isCompressing = false
        }
    }

    /// Stops the queue. The interrupted video goes back to waiting.
    func stop() {
        isStopping = true
        currentJob?.task.cancel()
    }

    func stopAndWait() async {
        stop()
        await queue?.value
    }

    /// Puts failed videos back in the queue and makes sure it's running.
    func retry(_ ids: Set<VideoItem.ID>) {
        for item in items where ids.contains(item.id) {
            if case .failed = item.status { item.status = .waiting }
        }
        start()
    }

    private func compress(_ item: VideoItem) async {
        item.status = .compressing
        let input = item.url
        let output = item.outputURL
        let task = Task {
            try await FFmpeg.compress(input, to: output) { item.progress = $0 }
        }
        currentJob = (item.id, task)
        defer {
            currentJob = nil
            item.progress = nil
        }

        do {
            try await task.value
            item.compressedSize = VideoItem.fileSize(at: output)
            item.status = .done
        } catch is CancellationError {
            item.status = .waiting
        } catch {
            item.status = .failed(error.localizedDescription)
        }
    }
}
