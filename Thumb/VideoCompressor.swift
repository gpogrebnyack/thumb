import Foundation

@Observable
final class VideoCompressor {
    private let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
    private let ffprobePath = "/opt/homebrew/bin/ffprobe"

    var isCompressing = false
    var items: [VideoItem] = []

    func addFiles(_ urls: [URL]) {
        let newItems = urls
            .filter { url in !items.contains(where: { $0.url == url }) }
            .map { VideoItem(url: $0) }
        items.append(contentsOf: newItems)
    }

    func removeItem(_ item: VideoItem) {
        items.removeAll { $0.id == item.id }
    }

    func clearCompleted() {
        items.removeAll { $0.status == .done }
    }

    func compressAll() {
        guard !isCompressing else { return }
        isCompressing = true

        Task {
            for item in items where item.status == .pending {
                await compress(item)
            }
            await MainActor.run {
                self.isCompressing = false
            }
        }
    }

    private func compress(_ item: VideoItem) async {
        await MainActor.run {
            item.status = .compressing
            item.progress = 0
        }

        let duration = await getDuration(for: item.url)
        await MainActor.run {
            item.duration = duration
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-i", item.url.path,
            "-c:v", "libx264",
            "-crf", "28",
            "-preset", "medium",
            "-c:a", "copy",
            "-y",
            "-progress", "pipe:1",
            item.outputURL.path
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            await MainActor.run {
                item.status = .error(error.localizedDescription)
            }
            return
        }

        let handle = pipe.fileHandleForReading

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            nonisolated(unsafe) var buffer = ""
            handle.readabilityHandler = { fileHandle in
                let data = fileHandle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                guard let output = String(data: data, encoding: .utf8) else { return }
                buffer += output

                while let range = buffer.range(of: "\n") {
                    let line = String(buffer[buffer.startIndex..<range.lowerBound])
                    buffer = String(buffer[range.upperBound...])

                    if line.hasPrefix("out_time_us="), let us = Int(line.dropFirst("out_time_us=".count)) {
                        let seconds = Double(us) / 1_000_000
                        if duration > 0 {
                            let p = min(seconds / duration, 1.0)
                            Task { @MainActor in
                                item.progress = p
                            }
                        }
                    }
                    if line == "progress=end" {
                        handle.readabilityHandler = nil
                    }
                }
            }

            process.terminationHandler = { proc in
                handle.readabilityHandler = nil
                Task { @MainActor in
                    if proc.terminationStatus == 0 {
                        item.compressedSize = (try? FileManager.default.attributesOfItem(atPath: item.outputURL.path)[.size] as? Int64) ?? 0
                        item.status = .done
                        item.progress = 1.0
                    } else {
                        item.status = .error("ffmpeg exited with code \(proc.terminationStatus)")
                    }
                }
                continuation.resume()
            }
        }
    }

    private func getDuration(for url: URL) async -> Double {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffprobePath)
        process.arguments = [
            "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            url.path
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return 0
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let value = Double(str) else {
            return 0
        }
        return value
    }
}
