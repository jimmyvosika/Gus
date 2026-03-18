import SwiftUI

struct CalendarStripView: View {
    let events: [CalendarEvent]
    let freeHours: Int
    let workdayStart: Int = 8
    let workdayEnd: Int = 18

    private var workdayHours: Int { workdayEnd - workdayStart }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "calendar")
                    .foregroundStyle(.secondary)
                Text("Today: \(events.filter { !$0.isAllDay }.count) meetings, \(freeHours) free hours")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Background (free time)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.1))

                    // Meeting blocks
                    ForEach(events.filter({ !$0.isAllDay })) { event in
                        let (offset, width) = blockPosition(event: event, totalWidth: geo.size.width)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(event.isFocusBlock ? Color.purple.opacity(0.6) : Color.blue.opacity(0.4))
                            .frame(width: max(2, width))
                            .offset(x: offset)
                            .help(event.title)
                    }

                    // Current time indicator
                    let nowOffset = timeOffset(for: Date(), totalWidth: geo.size.width)
                    if nowOffset >= 0 && nowOffset <= geo.size.width {
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 2)
                            .offset(x: nowOffset)
                    }
                }
            }
            .frame(height: 16)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func blockPosition(event: CalendarEvent, totalWidth: CGFloat) -> (offset: CGFloat, width: CGFloat) {
        let dayStart = Calendar.current.startOfDay(for: Date())
            .addingTimeInterval(TimeInterval(workdayStart * 3600))
        let dayEnd = Calendar.current.startOfDay(for: Date())
            .addingTimeInterval(TimeInterval(workdayEnd * 3600))
        let totalSeconds = dayEnd.timeIntervalSince(dayStart)

        let startOffset = max(0, event.startDate.timeIntervalSince(dayStart))
        let endOffset = min(totalSeconds, event.endDate.timeIntervalSince(dayStart))
        let duration = max(0, endOffset - startOffset)

        let x = CGFloat(startOffset / totalSeconds) * totalWidth
        let w = CGFloat(duration / totalSeconds) * totalWidth
        return (x, w)
    }

    private func timeOffset(for date: Date, totalWidth: CGFloat) -> CGFloat {
        let dayStart = Calendar.current.startOfDay(for: date)
            .addingTimeInterval(TimeInterval(workdayStart * 3600))
        let dayEnd = Calendar.current.startOfDay(for: date)
            .addingTimeInterval(TimeInterval(workdayEnd * 3600))
        let totalSeconds = dayEnd.timeIntervalSince(dayStart)
        let elapsed = date.timeIntervalSince(dayStart)
        return CGFloat(elapsed / totalSeconds) * totalWidth
    }
}
