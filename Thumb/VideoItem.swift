import Foundation
import UniformTypeIdentifiers

enum CompressionStatus: Equatable {
    case waiting
    case compressing
    case done
    case failed(String)
}

@MainActor
@Observable
final class VideoItem: Identifiable {
    nonisolated static let supportedExtensions = ["mp4", "mov", "avi", "mkv", "m4v", "webm"]
    nonisolated static let supportedTypes = supportedExtensions.compactMap { UTType(filenameExtension: $0) }

    nonisolated let id = UUID()
    let url: URL
    let outputURL: URL
    let originalSize: Int64
    var status: CompressionStatus = .waiting
    /// From 0 to 1, or `nil` until ffmpeg reports how far along it is.
    var progress: Double?
    var compressedSize: Int64 = 0

    init(url: URL) {
        self.url = url
        outputURL = Self.outputURL(for: url)
        originalSize = Self.fileSize(at: url)
    }

    var fileName: String { url.lastPathComponent }

    /// Next to the original, in the same format, except that WebM becomes MP4:
    /// WebM can't hold the H.264 video that Thumb makes.
    private static func outputURL(for url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        var name = url.deletingPathExtension().lastPathComponent
        var format = url.pathExtension
        if isWebM(url) {
            format = "mp4"
            // Keeps Clip.webm from taking the place of the compressed Clip.mp4.
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name).mp4").path) {
                name += "_webm"
            }
        }
        return folder.appendingPathComponent("\(name)_compressed").appendingPathExtension(format)
    }

    nonisolated static func isWebM(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "webm"
    }

    nonisolated static func isSupported(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func fileSize(at url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }
}
