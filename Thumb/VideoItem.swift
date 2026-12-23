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
    let originalSize: Int64
    var status: CompressionStatus = .waiting
    /// From 0 to 1, or `nil` until ffmpeg reports how far along it is.
    var progress: Double?
    var compressedSize: Int64 = 0

    init(url: URL) {
        self.url = url
        originalSize = Self.fileSize(at: url)
    }

    var fileName: String { url.lastPathComponent }

    var outputURL: URL {
        let name = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent()
            .appendingPathComponent("\(name)_compressed")
            .appendingPathExtension(url.pathExtension)
    }

    nonisolated static func isSupported(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func fileSize(at url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }
}
