import SwiftUI

struct PhaseTransitionView: View {
    let content: String

    var body: some View {
        HStack(spacing: 8) {
            line
            HStack(spacing: 4) {
                Text(phaseIcon)
                    .font(.system(size: 12))
                Text(content)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            line
        }
        .padding(.vertical, 12)
    }

    private var line: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.2))
            .frame(height: 1)
    }

    private var phaseIcon: String {
        let lower = content.lowercased()
        if lower.contains("investigat") { return "🔍" }
        if lower.contains("decompos") || lower.contains("planning") { return "🧩" }
        if lower.contains("execut") { return "⚡" }
        if lower.contains("deliver") { return "📦" }
        if lower.contains("start") { return "🚀" }
        if lower.contains("complet") { return "✅" }
        return "▸"
    }
}
