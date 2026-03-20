import Foundation
import SwiftUI

/// Helper for reading and displaying app version/build information.
/// Brain unification Phase A: Development version visibility.
struct AppVersionHelper {
    /// Read version string from bundle (e.g., "1.6.0")
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }
    
    /// Read build number from bundle (e.g., "16")
    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
    }
    
    /// Combined version string for display (e.g., "1.6.0 (16)")
    static var versionString: String {
        "\(version) (\(build))"
    }
    
    /// Deterministic color for version badge based on version/build.
    /// Uses a stable palette of 6 colors that change when version changes.
    static var badgeColor: (name: String, color: String) {
        // Hash version+build to get consistent color
        let combined = "\(version)-\(build)"
        let hash = combined.hashValue
        let index = abs(hash) % 6
        
        let palette: [(name: String, color: String)] = [
            ("blue", "#3B82F6"),      // Blue
            ("purple", "#8B5CF6"),    // Purple
            ("green", "#10B981"),     // Green
            ("orange", "#F59E0B"),    // Orange
            ("pink", "#EC4899"),     // Pink
            ("teal", "#14B8A6")      // Teal
        ]
        
        return palette[index]
    }
}
