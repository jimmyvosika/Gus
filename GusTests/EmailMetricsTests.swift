import XCTest
import SwiftData
@testable import Gus

final class EmailMetricsTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
            EmailDraft.self,
            EmailWritingStyle.self,
            EmailMetrics.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    // MARK: - Metrics Model

    func testMetricsInitDefaults() {
        let accountID = UUID()
        let date = Date()
        let metrics = EmailMetrics(date: date, accountID: accountID)
        XCTAssertEqual(metrics.accountID, accountID)
        XCTAssertEqual(metrics.totalReceived, 0)
        XCTAssertEqual(metrics.totalRead, 0)
        XCTAssertEqual(metrics.totalSpam, 0)
        XCTAssertTrue(metrics.byType.isEmpty)
    }

    func testByTypeRoundTrip() {
        let metrics = EmailMetrics(date: Date(), accountID: UUID())
        metrics.byType = ["personal": 5, "newsletter": 10]
        XCTAssertEqual(metrics.byType["personal"], 5)
        XCTAssertEqual(metrics.byType["newsletter"], 10)
    }

    // MARK: - Compute Daily Metrics

    @MainActor
    func testComputeDailyMetrics() throws {
        let context = try makeContext()
        let accountID = UUID()
        let today = Calendar.current.startOfDay(for: Date())

        // Insert messages for today
        for i in 0..<5 {
            let msg = EmailMessage(providerMessageID: "msg-\(i)", accountID: accountID)
            msg.receivedAt = today.addingTimeInterval(Double(i) * 3600) // Space them out
            msg.isRead = i < 3
            msg.emailTypeRaw = i < 2 ? "personal" : "newsletter"
            msg.isSpam = i == 4
            context.insert(msg)
        }
        try context.save()

        EmailMetricsService.computeDailyMetrics(for: today, accountID: accountID, modelContext: context)

        let descriptor = FetchDescriptor<EmailMetrics>()
        let allMetrics = try context.fetch(descriptor)
        XCTAssertEqual(allMetrics.count, 1)

        let m = allMetrics[0]
        XCTAssertEqual(m.totalReceived, 5)
        XCTAssertEqual(m.totalRead, 3)
        XCTAssertEqual(m.totalSpam, 1)
        XCTAssertEqual(m.byType["personal"], 2)
        XCTAssertEqual(m.byType["newsletter"], 3)
    }

    // MARK: - Date Range Queries

    func testMetricsDateRangeQuery() throws {
        let context = try makeContext()
        let accountID = UUID()
        let calendar = Calendar.current

        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!

        let m1 = EmailMetrics(date: today, accountID: accountID)
        m1.totalReceived = 10
        let m2 = EmailMetrics(date: yesterday, accountID: accountID)
        m2.totalReceived = 5
        let m3 = EmailMetrics(date: twoDaysAgo, accountID: accountID)
        m3.totalReceived = 3

        context.insert(m1)
        context.insert(m2)
        context.insert(m3)
        try context.save()

        // Query last 2 days
        let results = EmailMetricsService.metrics(
            from: yesterday,
            to: today,
            accountID: accountID,
            modelContext: context
        )
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.reduce(0) { $0 + $1.totalReceived }, 15) // 10 + 5
    }

    // MARK: - Type Distribution

    func testTypeDistribution() throws {
        let context = try makeContext()
        let accountID = UUID()
        let today = Calendar.current.startOfDay(for: Date())
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!

        let m1 = EmailMetrics(date: today, accountID: accountID)
        m1.byType = ["personal": 3, "business": 2]
        let m2 = EmailMetrics(date: yesterday, accountID: accountID)
        m2.byType = ["personal": 1, "newsletter": 5]

        context.insert(m1)
        context.insert(m2)
        try context.save()

        let dist = EmailMetricsService.typeDistribution(
            from: yesterday,
            to: today,
            accountID: accountID,
            modelContext: context
        )

        XCTAssertEqual(dist["personal"], 4) // 3 + 1
        XCTAssertEqual(dist["business"], 2)
        XCTAssertEqual(dist["newsletter"], 5)
    }

    // MARK: - Volume Trend

    func testVolumeTrend() throws {
        let context = try makeContext()
        let accountID = UUID()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        for i in 0..<3 {
            let date = calendar.date(byAdding: .day, value: -i, to: today)!
            let m = EmailMetrics(date: date, accountID: accountID)
            m.totalReceived = (3 - i) * 5
            context.insert(m)
        }
        try context.save()

        let trend = EmailMetricsService.volumeTrend(
            days: 7,
            accountID: accountID,
            modelContext: context
        )

        XCTAssertEqual(trend.count, 3)
    }
}
