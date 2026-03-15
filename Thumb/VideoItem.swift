import Foundation

enum CompressionStatus: Equatable {
    case pending
    case compressing
    case done
    case error(String)
}

@Observable
final class VideoItem: Identifiable, @unchecked Sendable {
    let id = UUID()
    let url: URL
    var status: CompressionStatus = .pending
    var progress: Double = 0
    var duration: Double = 0
    var originalSize: Int64 = 0
    var compressedSize: Int64 = 0
    var outputURL: URL {
        let dir = url.deletingLastPathComponent()
        let name = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        return dir.appendingPathComponent("\(name)_compressed.\(ext)")
    }

    var fileName: String { url.lastPathComponent }

    var sizeReduction: Double? {
        guard originalSize > 0, compressedSize > 0 else { return nil }
        return 1.0 - Double(compressedSize) / Double(originalSize)
    }

    nonisolated(unsafe) static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    func formattedSize(_ bytes: Int64) -> String {
        Self.sizeFormatter.string(fromByteCount: bytes)
    }

    init(url: URL) {
        self.url = url
        self.originalSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }
}
