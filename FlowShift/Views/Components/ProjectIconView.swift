import SwiftUI
import AppKit

/// Reusable view that renders a project's icon based on its `iconType`.
/// Supports three modes: colored circle, emoji, or uploaded logo.
struct ProjectIconView: View {
    let iconType: String
    let colorHex: String
    let emoji: String
    let logoData: Data?
    let size: CGFloat

    /// Convenience init from a Project model object
    init(project: Project, size: CGFloat) {
        self.iconType = project.iconType
        self.colorHex = project.colorHex
        self.emoji = project.iconEmoji
        self.logoData = project.logoData
        self.size = size
    }

    /// Explicit init for cases without a Project reference (e.g. notification data)
    init(iconType: String, colorHex: String, emoji: String = "", logoData: Data? = nil, size: CGFloat) {
        self.iconType = iconType
        self.colorHex = colorHex
        self.emoji = emoji
        self.logoData = logoData
        self.size = size
    }

    var body: some View {
        switch iconType {
        case "emoji":
            if !emoji.isEmpty {
                Text(emoji)
                    .font(.system(size: size * 0.85))
                    .frame(width: size, height: size)
            } else {
                circleIcon
            }
        case "logo":
            if let data = logoData, let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
            } else {
                circleIcon
            }
        default:
            circleIcon
        }
    }

    private var circleIcon: some View {
        Circle()
            .fill(Color(hex: colorHex))
            .frame(width: size, height: size)
    }
}
