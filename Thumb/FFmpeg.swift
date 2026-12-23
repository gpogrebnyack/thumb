import Foundation

/// Runs the Homebrew-installed ffmpeg and ffprobe.
enum FFmpeg {
    enum Failure: LocalizedError {
        case notInstalled
        case failed(reason: String)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                String(localized: "ffmpeg isn’t installed. In Terminal, run “brew install ffmpeg”, then try again.")
            case .failed(let reason):
                reason
            }
        }
    }

    /// Compresses `input` into `output`, reporting progress from 0 to 1.
    /// Cancelling the surrounding task stops ffmpeg and throws `CancellationError`.
    static func compress(
        _ input: URL,
        to output: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let source = await probe(input)
        try Task.checkCancellation()

        // ffmpeg writes to a temporary folder on the same volume, so a stopped or
        // failed run never leaves a broken file next to the original.
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: input,
            create: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let draft = folder.appendingPathComponent(output.lastPathComponent)

        func encode(audioTracks: [Int]?) async throws -> (status: Int32, errorOutput: String) {
            try await run("ffmpeg", arguments: arguments(
                from: input, to: draft, source: source, audioTracks: audioTracks
            )) { line in
                guard source.duration > 0,
                      line.hasPrefix("out_time_us="),
                      let microseconds = Double(line.dropFirst("out_time_us=".count))
                else { return }
                let progress = min(max(microseconds / 1_000_000 / source.duration, 0), 1)
                await onProgress(progress)
            }
        }

        var result = try await encode(audioTracks: source.audioTracks)
        // If ffmpeg can't copy one of the tracks, the first one alone is better
        // than no video at all.
        if let tracks = source.audioTracks, tracks.count > 1, result.status != 0, !Task.isCancelled {
            result = try await encode(audioTracks: [tracks[0]])
        }
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw Failure.failed(reason: reason(from: result.errorOutput))
        }

        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: draft)
        } else {
            try FileManager.default.moveItem(at: draft, to: output)
        }
    }

    private static func arguments(
        from input: URL,
        to draft: URL,
        source: Source,
        audioTracks: [Int]?
    ) -> [String] {
        var arguments = ["-nostdin", "-v", "error", "-i", input.path]
        if let audioTracks {
            arguments += ["-map", "0:V:0"]
            arguments += audioTracks.flatMap { ["-map", "0:\($0)"] }
            if draft.pathExtension.lowercased() == "mkv" {
                arguments += ["-map", "0:s?", "-c:s", "copy"]
            }
        }
        // Left to itself, ffmpeg copies the metadata without the date.
        arguments += ["-map_metadata", "0"]
        if let date = source.captureDate {
            arguments += ["-metadata", "creation_time=\(date)"]
        }
        arguments += ["-c:v", "libx264", "-crf", "28", "-preset", "medium"]
        if VideoItem.isWebM(input) {
            // The result is an MP4. QuickTime can't play WebM's audio in it, and
            // H.264 needs even dimensions, which recordings of a window may lack.
            arguments += ["-c:a", "aac", "-vf", "crop=trunc(iw/2)*2:trunc(ih/2)*2"]
        } else {
            arguments += ["-c:a", "copy"]
        }
        return arguments + ["-y", "-progress", "pipe:1", draft.path]
    }

    // MARK: Source

    private struct Source {
        /// In seconds, or 0 when ffprobe can't tell.
        var duration = 0.0
        /// Indices of the audio tracks to keep, or `nil` if there's no choice to
        /// make. Left to itself, ffmpeg keeps only one.
        var audioTracks: [Int]?
        /// When an Apple device shot the video. Unlike `creation_time`, it
        /// survives an export from Photos.
        var captureDate: String?
    }

    private struct ProbeOutput: Decodable {
        struct Stream: Decodable {
            let index: Int
            let codec_type: String?
            let codec_tag_string: String?
        }
        struct Format: Decodable {
            let duration: String?
            let tags: [String: String]?
        }
        let streams: [Stream]?
        let format: Format?
    }

    private static func probe(_ url: URL) async -> Source {
        var output = ""
        _ = try? await run("ffprobe", arguments: [
            "-v", "error",
            "-show_entries", "format=duration:format_tags:stream=index,codec_type,codec_tag_string",
            "-of", "json",
            url.path,
        ]) { output += $0 }
        guard let probe = try? JSONDecoder().decode(ProbeOutput.self, from: Data(output.utf8)) else {
            return Source()
        }
        let audio = probe.streams?.filter { $0.codec_type == "audio" } ?? []
        // ffmpeg copies the spatial audio of an iPhone video in a way that
        // players can't read. The same sound is in the regular track next to it.
        let tracks = audio.filter { $0.codec_tag_string != "apac" }.map(\.index)
        return Source(
            duration: probe.format?.duration.flatMap(Double.init) ?? 0,
            audioTracks: audio.count > 1 && !tracks.isEmpty ? tracks : nil,
            captureDate: probe.format?.tags?["com.apple.quicktime.creationdate"]
        )
    }

    // MARK: Processes

    /// Homebrew's folder on Apple silicon, then on Intel.
    private static let toolFolders = ["/opt/homebrew/bin", "/usr/local/bin"]

    private static func run(
        _ tool: String,
        arguments: [String],
        onLine: (String) async -> Void
    ) async throws -> (status: Int32, errorOutput: String) {
        guard let path = toolFolders.map({ "\($0)/\(tool)" })
            .first(where: FileManager.default.isExecutableFile(atPath:))
        else { throw Failure.notInstalled }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        let exit = AsyncStream<Int32> { continuation in
            process.terminationHandler = {
                continuation.yield($0.terminationStatus)
                continuation.finish()
            }
        }
        let outputChunks = chunks(from: output.fileHandleForReading)
        let errorChunks = chunks(from: errors.fileHandleForReading)
        try process.run()

        return await withTaskCancellationHandler {
            // Collected separately so that a full error pipe can't block ffmpeg.
            let errorOutput = Task.detached {
                var data = Data()
                for await chunk in errorChunks { data.append(chunk) }
                return String(decoding: data, as: UTF8.self)
            }
            // `for await` over a stream ends early on cancellation; the exit status
            // is still awaited below, in a task that isn't cancelled.
            var buffer = Data()
            for await chunk in outputChunks {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer = Data(buffer[(newline + 1)...])
                    await onLine(line)
                }
            }
            let status = await Task.detached {
                for await status in exit { return status }
                return Int32(-1)
            }.value
            return (status, await errorOutput.value)
        } onCancel: {
            process.terminate()
        }
    }

    private static func chunks(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
        }
    }

    /// The first line of ffmpeg's error output is the closest to the cause.
    /// Drops the "[mov,mp4 @ 0x600…]" prefix, which means nothing to people.
    private static func reason(from errorOutput: String) -> String {
        let line = errorOutput
            .split(whereSeparator: \.isNewline)
            .first
            .map { $0.replacing(#/^(\[[^\]]*\]\s*)+/#, with: "") }
        guard let line, !line.isEmpty else {
            return String(localized: "This video can’t be compressed.")
        }
        return String(localized: "This video can’t be compressed. \(line)")
    }
}
