import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var compressor = VideoCompressor()
    @State private var isDragOver = false

    var body: some View {
        VStack(spacing: 0) {
            // Drop zone
            dropZone
                .padding()

            Divider()

            // File list
            if compressor.items.isEmpty {
                Spacer()
                Text("No files added")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List {
                    ForEach(compressor.items) { item in
                        VideoItemRow(item: item, onRemove: {
                            compressor.removeItem(item)
                        })
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            // Bottom bar
            HStack {
                if compressor.items.contains(where: { $0.status == .done }) {
                    Button("Clear Completed") {
                        compressor.clearCompleted()
                    }
                }

                Spacer()

                Text("\(compressor.items.count) file(s)")
                    .foregroundStyle(.secondary)

                Button("Compress All") {
                    compressor.compressAll()
                }
                .buttonStyle(.borderedProminent)
                .disabled(compressor.isCompressing || compressor.items.isEmpty)
            }
            .padding()
        }
        .frame(minWidth: 500, minHeight: 400)
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isDragOver ? Color.accentColor : Color.secondary.opacity(0.4),
                    style: StrokeStyle(lineWidth: 2, dash: [8])
                )
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isDragOver ? Color.accentColor.opacity(0.1) : Color.clear)
                )

            VStack(spacing: 8) {
                Image(systemName: "film")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("Drop video files here")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 120)
        .onDrop(of: [.fileURL], isTargeted: $isDragOver) { providers in
            handleDrop(providers)
            return true
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data = data as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }

                let videoExtensions = ["mp4", "mov", "avi", "mkv", "m4v", "webm"]
                guard videoExtensions.contains(url.pathExtension.lowercased()) else { return }

                Task { @MainActor in
                    compressor.addFiles([url])
                }
            }
        }
    }
}

struct VideoItemRow: View {
    let item: VideoItem
    let onRemove: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .fontWeight(.medium)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(item.formattedSize(item.originalSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if item.status == .done, item.compressedSize > 0 {
                        Text("→")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(item.formattedSize(item.compressedSize))
                            .font(.caption)
                            .foregroundStyle(.green)
                        if let reduction = item.sizeReduction {
                            Text("(\(Int(reduction * 100))%)")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                }

                switch item.status {
                case .pending:
                    Text("Pending")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .compressing:
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                    Text("\(Int(item.progress * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .done:
                    EmptyView()
                case .error(let msg):
                    Text("Error: \(msg)")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            Spacer()

            statusIcon

            if item.status == .pending {
                Button(role: .destructive) {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.status {
        case .pending:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
        case .compressing:
            ProgressView()
                .controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
