import SwiftUI

struct FilePreviewView: View {
    let filePath: String?

    var body: some View {
        if let path = filePath {
            VStack(alignment: .leading, spacing: 0) {
                // Header
                HStack {
                    Image(systemName: iconForExtension(path))
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(.headline)
                    Spacer()
                    Button {
                        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(.bar)

                Divider()

                // Content
                ScrollView {
                    if let content = try? String(contentsOfFile: path, encoding: .utf8) {
                        Text(content)
                            .font(.system(.body, design: isCode(path) ? .monospaced : .default))
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ContentUnavailableView("Cannot Preview", systemImage: "doc.questionmark", description: Text("This file type cannot be previewed as text."))
                    }
                }
            }
        } else {
            ContentUnavailableView("No File Selected", systemImage: "doc", description: Text("Click an artifact to preview it here"))
        }
    }

    private func iconForExtension(_ path: String) -> String {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "md", "markdown": return "doc.richtext"
        case "swift", "py", "js", "ts", "rb": return "chevron.left.forwardslash.chevron.right"
        case "json", "yaml", "yml", "toml": return "curlybraces"
        case "png", "jpg", "jpeg", "gif": return "photo"
        case "pdf": return "doc.fill"
        default: return "doc.text"
        }
    }

    private func isCode(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ["swift", "py", "js", "ts", "rb", "json", "yaml", "yml", "toml", "sh", "bash", "zsh", "md"].contains(ext)
    }
}
