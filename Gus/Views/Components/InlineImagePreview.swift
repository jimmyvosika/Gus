import SwiftUI
import AppKit

struct InlineImagePreview: View {
    let filePath: String
    var onTap: (() -> Void)?

    var body: some View {
        if let nsImage = NSImage(contentsOfFile: filePath) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 300, maxHeight: 200)
                .cornerRadius(8)
                .onTapGesture { onTap?() }
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                )
        }
    }
}
