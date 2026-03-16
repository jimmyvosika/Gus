import SwiftUI
import AppKit

struct ArtifactCardView: View {
    let filePath: String
    let artifactType: String
    let fileSize: Int64
    let personalityName: String
    let stepNumber: Int
    var onPreview: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(typeIcon)
                    .font(.system(size: 20))
                Text(fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            Text(directoryPath)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 8) {
                if fileSize > 0 {
                    Text(formattedSize)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if !personalityName.isEmpty {
                    Text("Created by \(personalityName)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if stepNumber > 0 {
                    Text("Step \(stepNumber)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 12) {
                Button("Open File") { openFile() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Reveal in Finder") { revealInFinder() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if onPreview != nil {
                    Button("Preview") { onPreview?(filePath) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.green.opacity(0.3), lineWidth: 1)
        )
    }

    private var fileName: String { (filePath as NSString).lastPathComponent }
    private var directoryPath: String { (filePath as NSString).deletingLastPathComponent }

    private var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    private var typeIcon: String {
        let ext = (filePath as NSString).pathExtension.lowercased()
        if !artifactType.isEmpty {
            switch artifactType.lowercased() {
            case "pdf": return "📄"
            case "image", "jpg", "jpeg", "png", "gif", "svg": return "🖼"
            case "code", "swift", "py", "js", "ts", "html", "css": return "💻"
            case "spreadsheet", "csv", "xlsx": return "📊"
            default: break
            }
        }
        switch ext {
        case "pdf": return "📄"
        case "jpg", "jpeg", "png", "gif", "svg", "webp": return "🖼"
        case "swift", "py", "js", "ts", "rb", "go", "rs": return "💻"
        case "csv", "xlsx", "xls": return "📊"
        case "html", "htm": return "🌐"
        default: return "📁"
        }
    }

    private func openFile() {
        NSWorkspace.shared.open(URL(fileURLWithPath: filePath))
    }

    private func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: filePath)])
    }
}
