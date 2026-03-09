import Testing
import Foundation
@testable import Gus

struct CalendarServiceTests {
    @Test func defaultFocusKeywords() {
        let service = CalendarService()
        #expect(service.focusKeywords.contains("focus"))
        #expect(service.focusKeywords.contains("deep work"))
    }

    @Test func isFocusBlockDetectsKeywords() {
        let service = CalendarService()
        #expect(service.isFocusTitle("Deep Work Session") == true)
        #expect(service.isFocusTitle("Team standup") == false)
        #expect(service.isFocusTitle("Focus Time") == true)
        #expect(service.isFocusTitle("DO NOT DISTURB") == true)
        #expect(service.isFocusTitle("blocked for writing") == true)
    }

    @Test func bufferDefaultsTo15Minutes() {
        let service = CalendarService()
        #expect(service.bufferMinutes == 15)
    }

    @Test func isBusyWhenCurrentEventExists() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Meeting",
                startDate: now.addingTimeInterval(-300),
                endDate: now.addingTimeInterval(300),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.isBusy == true)
        #expect(service.currentEvent?.title == "Meeting")
    }

    @Test func isNotBusyWhenNoCurrentEvent() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Past Meeting",
                startDate: now.addingTimeInterval(-7200),
                endDate: now.addingTimeInterval(-3600),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.isBusy == false)
        #expect(service.currentEvent == nil)
    }

    @Test func isInPreMeetingBufferWhenNextEventSoon() {
        let service = CalendarService()
        service.bufferMinutes = 15
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Upcoming",
                startDate: now.addingTimeInterval(600), // 10 min from now
                endDate: now.addingTimeInterval(4200),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.isInPreMeetingBuffer == true)
        #expect(service.nextEvent?.title == "Upcoming")
    }

    @Test func isNotInBufferWhenNextEventFarAway() {
        let service = CalendarService()
        service.bufferMinutes = 15
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Later",
                startDate: now.addingTimeInterval(7200), // 2 hours from now
                endDate: now.addingTimeInterval(10800),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.isInPreMeetingBuffer == false)
    }

    @Test func isFocusBlockWhenCurrentEventIsFocus() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Focus Time",
                startDate: now.addingTimeInterval(-300),
                endDate: now.addingTimeInterval(3600),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: true
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.isFocusBlock == true)
    }

    @Test func minutesUntilNextEvent() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Next",
                startDate: now.addingTimeInterval(1800), // 30 min
                endDate: now.addingTimeInterval(5400),
                isAllDay: false, calendarName: "Work",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.minutesUntilNextEvent == 30)
    }

    @Test func allDayEventsIgnoredForBusy() {
        let service = CalendarService()
        let now = Date()
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Birthday",
                startDate: now.addingTimeInterval(-3600),
                endDate: now.addingTimeInterval(3600),
                isAllDay: true, calendarName: "Personal",
                isFocusBlock: false
            )
        ]
        service.refreshComputedState(now: now)
        #expect(service.isBusy == false)
    }

    @Test func freeHoursCalculation() {
        let service = CalendarService()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        // Two 1-hour meetings in a 10-hour day (8am-6pm)
        service.todayEvents = [
            CalendarEvent(
                id: "1", title: "Meeting 1",
                startDate: todayStart.addingTimeInterval(9 * 3600),
                endDate: todayStart.addingTimeInterval(10 * 3600),
                isAllDay: false, calendarName: "Work", isFocusBlock: false
            ),
            CalendarEvent(
                id: "2", title: "Meeting 2",
                startDate: todayStart.addingTimeInterval(14 * 3600),
                endDate: todayStart.addingTimeInterval(15 * 3600),
                isAllDay: false, calendarName: "Work", isFocusBlock: false
            )
        ]
        // freeHours = workday hours - meeting hours (rough calculation)
        let free = service.freeHoursToday(workdayStart: 8, workdayEnd: 18)
        #expect(free == 8) // 10 hour day minus 2 hours of meetings
    }
}
