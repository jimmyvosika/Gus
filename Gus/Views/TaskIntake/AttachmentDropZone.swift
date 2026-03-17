import SwiftUI
import UniformTypeIdentifiers
import AppKit

/// Drop zone + file picker for attaching files to a new task.
struct AttachmentDropZone: View {
    @Bindable var viewModel: TaskIntakeViewModel
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Attached files
            if !viewModel.attachedFiles.isEmpty {
                attachedFilesList
            }

            // Drop zone (hidden when at max)
            if viewModel.canAddMoreFiles {
                dropZone
            }
        }
    }

    // MARK: - Drop Zone

    private var dropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: "paperclip")
                .font(.title3)
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)

            HStack(spacing: 4) {
                Text("Drop files here or")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Browse") {
                    openFilePicker()
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 60)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                    style: StrokeStyle(lineWidth: 1, dash: [6, 3])
                )
        )
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isTargeted ? Color.accentColor.opacity(0.05) : Color.clear)
        )
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            handleDrop(providers: providers)
            return true
        }
    }

    // MARK: - Attached Files

    private var attachedFilesList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(viewModel.attachedFiles.enumerated()), id: \.offset) { index, url in
                    fileChip(url: url, index: index)
                }
            }
        }
    }

    private func fileChip(url: URL, index: Int) -> some View {
        HStack(spacing: 5) {
            Image(systemName: iconForFile(url))
                .font(.caption2)
                .foregroundStyle(.blue)

            Text(url.lastPathComponent)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(fileSizeString(url))
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Button {
                viewModel.removeFile(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.blue.opacity(0.08), in: Capsule())
    }

    // MARK: - File Handling

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            .plainText, .sourceCode, .json, .xml, .yaml, .html, .css,
            .pdf, .rtf,
            .png, .jpeg, .gif, .svg, .tiff, .heic,
            .commaSeparatedText, .tabSeparatedText,
            .data
        ]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose files to attach to this task"
        guard panel.runModal() == .OK else { return }
        viewModel.addFiles(panel.urls)
    }

    private func handleDrop(providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    guard let urlData = data as? Data,
                          let url = URL(dataRepresentation: urlData, relativeTo: nil) else { return }
                    DispatchQueue.main.async {
                        viewModel.addFiles([url])
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func iconForFile(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "tiff":
            return "photo"
        case "pdf":
            return "doc.fill"
        case "swift", "ts", "js", "py", "rb", "go", "rs", "java", "kt", "cs":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt", "rtf":
            return "doc.text"
        case "json", "xml", "yaml", "yml", "toml":
            return "curlybraces"
        default:
            return "doc"
        }
    }

    private func fileSizeString(_ url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else { return "" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}
