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
        let duration = await duration(of: input)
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

        let result = try await run("ffmpeg", arguments: [
            "-nostdin", "-v", "error",
            "-i", input.path,
            "-c:v", "libx264",
            "-crf", "28",
            "-preset", "medium",
            "-c:a", "copy",
            "-y",
            "-progress", "pipe:1",
            draft.path,
        ]) { line in
            guard duration > 0,
                  line.hasPrefix("out_time_us="),
                  let microseconds = Double(line.dropFirst("out_time_us=".count))
            else { return }
            let progress = min(max(microseconds / 1_000_000 / duration, 0), 1)
            await onProgress(progress)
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

    /// Duration in seconds, or 0 when ffprobe can't tell.
    private static func duration(of url: URL) async -> Double {
        var output = ""
        _ = try? await run("ffprobe", arguments: [
            "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            url.path,
        ]) { output += $0 }
        return Double(output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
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
