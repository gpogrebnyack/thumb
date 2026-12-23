import SwiftUI

struct VideoRow: View {
    let item: VideoItem
    let compressor: VideoCompressor

    var body: some View {
        HStack(spacing: 10) {
            StatusSymbol(status: item.status)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.fileName)
                if item.status == .compressing {
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                        .accessibilityLabel("Compressing \(item.fileName)")
                }
                VideoDetails(item: item)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VideoRowButton(item: item, compressor: compressor)
        }
        .padding(.vertical, 4)
    }
}

private struct StatusSymbol: View {
    let status: CompressionStatus

    var body: some View {
        switch status {
        case .waiting:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Waiting")
        case .compressing:
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .foregroundStyle(.tint)
                .accessibilityLabel("Compressing")
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel("Done")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityLabel("Failed")
        }
    }
}

private struct VideoDetails: View {
    let item: VideoItem

    var body: some View {
        let original = item.originalSize.formatted(.byteCount(style: .file))
        switch item.status {
        case .waiting:
            Text("\(original) · Waiting")
        case .compressing:
            if let progress = item.progress {
                Text("\(original) · \(progress.formatted(.percent.precision(.fractionLength(0))))")
                    .monospacedDigit()
            } else {
                Text(original)
            }
        case .done:
            let compressed = item.compressedSize.formatted(.byteCount(style: .file))
            Text("\(original) → \(compressed) · \(change)")
                .accessibilityLabel("Compressed from \(original) to \(compressed), \(change)")
        case .failed(let message):
            Text(message)
                .lineLimit(3)
                .textSelection(.enabled)
                .help(message)
        }
    }

    private var change: String {
        guard item.originalSize > 0 else { return "" }
        let ratio = Double(item.compressedSize) / Double(item.originalSize) - 1
        let percent = abs(ratio).formatted(.percent.precision(.fractionLength(0)))
        return ratio > 0
            ? String(localized: "\(percent) larger")
            : String(localized: "\(percent) smaller")
    }
}

/// The one action that makes sense for the row right now.
private struct VideoRowButton: View {
    let item: VideoItem
    let compressor: VideoCompressor

    var body: some View {
        Group {
            switch item.status {
            case .waiting:
                Button("Remove from List", systemImage: "xmark.circle.fill") { compressor.remove([item.id]) }
                    .help("Remove from the list")
            case .compressing:
                Button("Stop and Remove from List", systemImage: "xmark.circle.fill") { compressor.remove([item.id]) }
                    .help("Stop compressing this video and remove it from the list")
            case .done:
                Button("Show in Finder", systemImage: "magnifyingglass.circle.fill") { compressor.showInFinder([item.id]) }
                    .help("Show the compressed video in Finder")
            case .failed:
                Button("Try Again", systemImage: "arrow.clockwise.circle.fill") { compressor.retry([item.id]) }
                    .help("Try again")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .imageScale(.large)
        .frame(minWidth: 28, minHeight: 28)
    }
}
