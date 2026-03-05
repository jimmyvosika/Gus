import Foundation

enum TimeFormatting {
    /// Format seconds as "m:ss" countdown
    static func countdown(seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return "\(mins):\(String(format: "%02d", secs))"
    }

    /// Format minutes as "Xh Ym" or "Ym" if under 1 hour
    static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let mins = minutes % 60
        if hours > 0 {
            return "\(hours)h \(mins)m"
        }
        return "\(mins)m"
    }

    /// Format "done / goal" progress
    static func goalProgress(doneMinutes: Int, goalMinutes: Int) -> String {
        "\(duration(minutes: doneMinutes)) / \(duration(minutes: goalMinutes))"
    }

    /// Round minutes up to nearest granularity
    static func roundToGranularity(minutes: Int, granularity: Int) -> Int {
        guard granularity > 0 else { return minutes }
        return ((minutes + granularity - 1) / granularity) * granularity
    }
}
