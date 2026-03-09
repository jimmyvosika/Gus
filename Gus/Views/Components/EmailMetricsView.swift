import SwiftUI
import SwiftData
import Charts

struct EmailMetricsView: View {
    let modelContext: ModelContext

    @State private var volumeData: [(date: Date, count: Int)] = []
    @State private var typeDistribution: [String: Int] = [:]
    @State private var totalReceived: Int = 0
    @State private var totalRead: Int = 0
    @State private var totalSpam: Int = 0
    @State private var selectedDays: Int = 7

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Email Analytics")
                    .font(.title2)
                    .fontWeight(.semibold)

                // Time range picker
                Picker("Period", selection: $selectedDays) {
                    Text("7 Days").tag(7)
                    Text("14 Days").tag(14)
                    Text("30 Days").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)
                .onChange(of: selectedDays) { refresh() }

                // Summary cards
                HStack(spacing: 16) {
                    MetricCard(title: "Received", value: "\(totalReceived)", icon: "envelope", color: .blue)
                    MetricCard(title: "Read", value: "\(totalRead)", icon: "envelope.open", color: .green)
                    MetricCard(title: "Spam", value: "\(totalSpam)", icon: "xmark.bin", color: .red)
                }

                // Volume chart
                if !volumeData.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Volume Trend")
                            .font(.headline)

                        Chart(volumeData, id: \.date) { item in
                            BarMark(
                                x: .value("Date", item.date, unit: .day),
                                y: .value("Count", item.count)
                            )
                            .foregroundStyle(.blue.gradient)
                        }
                        .frame(height: 200)
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .day)) { _ in
                                AxisGridLine()
                                AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                            }
                        }
                    }
                }

                // Type distribution
                if !typeDistribution.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Email Types")
                            .font(.headline)

                        let sortedTypes = typeDistribution.sorted(by: { $0.value > $1.value })
                        Chart(sortedTypes, id: \.key) { item in
                            SectorMark(
                                angle: .value("Count", item.value),
                                innerRadius: .ratio(0.5)
                            )
                            .foregroundStyle(by: .value("Type", item.key))
                        }
                        .frame(height: 200)
                    }
                }
            }
            .padding()
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        let calendar = Calendar.current
        let endDate = Date()
        let startDate = calendar.date(byAdding: .day, value: -selectedDays, to: endDate)!

        volumeData = EmailMetricsService.volumeTrend(
            days: selectedDays,
            accountID: nil,
            modelContext: modelContext
        )

        typeDistribution = EmailMetricsService.typeDistribution(
            from: startDate,
            to: endDate,
            accountID: nil,
            modelContext: modelContext
        )

        let allMetrics = EmailMetricsService.metrics(
            from: startDate,
            to: endDate,
            accountID: nil,
            modelContext: modelContext
        )
        totalReceived = allMetrics.reduce(0) { $0 + $1.totalReceived }
        totalRead = allMetrics.reduce(0) { $0 + $1.totalRead }
        totalSpam = allMetrics.reduce(0) { $0 + $1.totalSpam }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            Text(value)
                .font(.title)
                .fontWeight(.bold)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(color.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
