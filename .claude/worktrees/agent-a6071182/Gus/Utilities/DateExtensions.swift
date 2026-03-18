import Foundation

extension Date {
    /// Start of the week containing this date
    func startOfWeek(using calendar: Calendar = .current) -> Date {
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: self)
        return calendar.date(from: components) ?? self
    }

    /// End of the week (Sunday 23:59:59) containing this date
    func endOfWeek(using calendar: Calendar = .current) -> Date {
        let start = startOfWeek(using: calendar)
        var components = DateComponents()
        components.day = 7
        components.second = -1
        return calendar.date(byAdding: components, to: start) ?? self
    }
}
