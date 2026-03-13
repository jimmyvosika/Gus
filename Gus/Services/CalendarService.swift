import Foundation
import EventKit
import Combine
import os

struct CalendarEvent: Identifiable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarName: String
    let isFocusBlock: Bool
}

@Observable
final class CalendarService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "CalendarService")
    private let eventStore = EKEventStore()
    private var timer: AnyCancellable?
    private var storeObserver: Any?

    // MARK: - State

    var todayEvents: [CalendarEvent] = []
    private(set) var currentEvent: CalendarEvent?
    private(set) var nextEvent: CalendarEvent?
    private(set) var minutesUntilNextEvent: Int?
    private(set) var isBusy: Bool = false
    private(set) var isInPreMeetingBuffer: Bool = false
    private(set) var isFocusBlock: Bool = false

    // MARK: - Configuration

    var isEnabled: Bool = true {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "calendar.enabled") }
    }
    var bufferMinutes: Int = 15 {
        didSet { UserDefaults.standard.set(bufferMinutes, forKey: "calendar.bufferMinutes") }
    }
    var focusKeywords: [String] = ["focus", "deep work", "do not disturb", "blocked"] {
        didSet {
            UserDefaults.standard.set(focusKeywords.joined(separator: ","), forKey: "calendar.focusKeywords")
        }
    }
    var selectedCalendarIDs: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(selectedCalendarIDs).joined(separator: ","), forKey: "calendar.selectedCalendarIDs")
        }
    }

    // MARK: - Init

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "calendar.enabled") != nil {
            isEnabled = defaults.bool(forKey: "calendar.enabled")
        }
        let savedBuffer = defaults.integer(forKey: "calendar.bufferMinutes")
        if savedBuffer > 0 { bufferMinutes = savedBuffer }
        if let savedKeywords = defaults.string(forKey: "calendar.focusKeywords"), !savedKeywords.isEmpty {
            focusKeywords = savedKeywords.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        if let savedIDs = defaults.string(forKey: "calendar.selectedCalendarIDs"), !savedIDs.isEmpty {
            selectedCalendarIDs = Set(savedIDs.split(separator: ",").map(String.init))
        }
    }

    // MARK: - Start/Stop

    func startMonitoring() {
        guard isEnabled, timer == nil else { return }
        requestAccess()

        timer = Timer.publish(every: 300, on: .main, in: .common) // every 5 min
            .autoconnect()
            .sink { [weak self] _ in
                self?.fetchTodayEvents()
            }

        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            self?.fetchTodayEvents()
        }
    }

    func stopMonitoring() {
        timer?.cancel()
        timer = nil
        if let observer = storeObserver {
            NotificationCenter.default.removeObserver(observer)
            storeObserver = nil
        }
    }

    // MARK: - Access

    private func requestAccess() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess:
            logger.info("Calendar access already granted")
            Task { @MainActor in fetchTodayEvents() }
        case .notDetermined:
            eventStore.requestFullAccessToEvents { [weak self] granted, error in
                if granted {
                    self?.logger.info("Calendar access granted")
                    Task { @MainActor in self?.fetchTodayEvents() }
                } else {
                    self?.logger.warning("Calendar access denied: \(error?.localizedDescription ?? "unknown")")
                }
            }
        default:
            logger.warning("Calendar access not available (status: \(String(describing: status)))")
        }
    }

    /// All calendars available in the event store.
    var availableCalendars: [(id: String, title: String)] {
        eventStore.calendars(for: .event).map { ($0.calendarIdentifier, $0.title) }
    }

    // MARK: - Fetch

    func fetchTodayEvents() {
        guard isEnabled else { return }
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }

        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let ekEvents = eventStore.events(matching: predicate)

        todayEvents = ekEvents
            .filter { event in
                if selectedCalendarIDs.isEmpty { return true }
                return selectedCalendarIDs.contains(event.calendar.calendarIdentifier)
            }
            .map { event in
                CalendarEvent(
                    id: event.eventIdentifier,
                    title: event.title ?? "",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay,
                    calendarName: event.calendar.title,
                    isFocusBlock: isFocusTitle(event.title ?? "")
                )
            }
            .sorted { $0.startDate < $1.startDate }

        refreshComputedState()
    }

    // MARK: - Computed State

    func refreshComputedState(now: Date = Date()) {
        let nonAllDay = todayEvents.filter { !$0.isAllDay }

        // Current event: happening right now
        currentEvent = nonAllDay.first { $0.startDate <= now && $0.endDate > now }
        isBusy = currentEvent != nil

        // Focus block
        isFocusBlock = currentEvent?.isFocusBlock ?? false

        // Next event: first event that starts after now
        nextEvent = nonAllDay.first { $0.startDate > now }
        if let next = nextEvent {
            minutesUntilNextEvent = Int(next.startDate.timeIntervalSince(now) / 60)
            isInPreMeetingBuffer = (minutesUntilNextEvent ?? Int.max) <= bufferMinutes
        } else {
            minutesUntilNextEvent = nil
            isInPreMeetingBuffer = false
        }
    }

    // MARK: - Focus Detection

    func isFocusTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return focusKeywords.contains { lower.contains($0.lowercased()) }
    }

    // MARK: - Free Hours

    func freeHoursToday(workdayStart: Int = 8, workdayEnd: Int = 18) -> Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let wStart = today.addingTimeInterval(Double(workdayStart) * 3600)
        let wEnd = today.addingTimeInterval(Double(workdayEnd) * 3600)
        let workdaySeconds = Double(workdayEnd - workdayStart) * 3600

        // Clamp events to workday window and merge overlaps
        let intervals = todayEvents
            .filter { !$0.isAllDay }
            .map { (max($0.startDate, wStart), min($0.endDate, wEnd)) }
            .filter { $0.0 < $0.1 }
            .sorted { $0.0 < $1.0 }

        var busySeconds: Double = 0
        var mergeStart: Date?
        var mergeEnd: Date?
        for (s, e) in intervals {
            if let ms = mergeStart, let me = mergeEnd {
                if s <= me {
                    mergeEnd = max(me, e)
                } else {
                    busySeconds += me.timeIntervalSince(ms)
                    mergeStart = s
                    mergeEnd = e
                }
            } else {
                mergeStart = s
                mergeEnd = e
            }
        }
        if let ms = mergeStart, let me = mergeEnd {
            busySeconds += me.timeIntervalSince(ms)
        }
        return max(0, Int((workdaySeconds - busySeconds) / 3600))
    }
}
