import SwiftUI
import AppKit

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let scanner = Scanner(string: hex)
        var rgbValue: UInt64 = 0
        scanner.scanHexInt64(&rgbValue)

        let r = Double((rgbValue & 0xFF0000) >> 16) / 255.0
        let g = Double((rgbValue & 0x00FF00) >> 8) / 255.0
        let b = Double(rgbValue & 0x0000FF) / 255.0

        self.init(red: r, green: g, blue: b)
    }

    /// Convert Color to hex string (e.g. "#2D7FF9")
    func toHex() -> String? {
        guard let nsColor = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(nsColor.redComponent * 255))
        let g = Int(round(nsColor.greenComponent * 255))
        let b = Int(round(nsColor.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Extract hue (0–1) from a hex color string
    private static func hue(fromHex hex: String) -> CGFloat {
        let c = NSColor(Color(hex: hex)).usingColorSpace(.sRGB) ?? NSColor.gray
        return c.hueComponent
    }

    /// Generate a random color hex that is maximally distant in hue from existing colors
    static func randomDistantHex(excluding existingHexes: [String]) -> String {
        let existingHues = existingHexes.map { hue(fromHex: $0) }
        let candidateCount = 36
        var bestHue: CGFloat = CGFloat.random(in: 0...1)
        var bestMinDist: CGFloat = 0

        for i in 0..<candidateCount {
            let candidateHue = CGFloat(i) / CGFloat(candidateCount)
            if existingHues.isEmpty {
                bestHue = candidateHue
                break
            }
            let minDist = existingHues.map { existing -> CGFloat in
                let diff = abs(candidateHue - existing)
                return min(diff, 1.0 - diff) // wrap-around distance
            }.min() ?? 1.0

            if minDist > bestMinDist {
                bestMinDist = minDist
                bestHue = candidateHue
            }
        }

        let nsColor = NSColor(
            hue: bestHue,
            saturation: CGFloat.random(in: 0.55...0.75),
            brightness: CGFloat.random(in: 0.7...0.85),
            alpha: 1.0
        )
        guard let srgb = nsColor.usingColorSpace(.sRGB) else { return "#2D7FF9" }
        let r = Int(round(srgb.redComponent * 255))
        let g = Int(round(srgb.greenComponent * 255))
        let b = Int(round(srgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
