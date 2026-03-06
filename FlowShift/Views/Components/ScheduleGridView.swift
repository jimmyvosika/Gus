import SwiftUI

/// Three states for each slot in the schedule grid
enum SlotState {
    case blocked
    case allowed
    case preferred
}

/// Visual 7-day × 30-minute slot grid for project scheduling.
/// Click to cycle: blocked → allowed → preferred → blocked.
/// Drag to paint multiple slots with the same state.
struct ScheduleGridView: View {
    @Binding var allowedSlots: Data
    @Binding var preferredSlots: Data
    let projectColorHex: String

    // Show 6am (slot 12) through 11pm (slot 45) by default
    private let visibleStart = 12  // 6:00am
    private let visibleEnd = 46    // 11:00pm

    @State private var showFullDay = false
    @State private var paintState: SlotState? = nil

    private var slotRange: Range<Int> {
        showFullDay ? 0..<ScheduleService.slotsPerDay : visibleStart..<visibleEnd
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Legend
            HStack(spacing: 16) {
                legendItem(color: .clear, borderColor: .secondary.opacity(0.3), label: "Blocked")
                legendItem(color: Color(hex: projectColorHex).opacity(0.35), borderColor: .clear, label: "Allowed")
                legendItem(color: Color(hex: projectColorHex), borderColor: .clear, label: "Preferred")
                Spacer()
                Button(showFullDay ? "Show 6am–11pm" : "Show Full Day") {
                    showFullDay.toggle()
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }

            // Grid
            HStack(alignment: .top, spacing: 0) {
                // Time labels column
                VStack(spacing: 0) {
                    // Header spacer for day labels
                    Text("")
                        .font(.system(size: 9))
                        .frame(height: 16)

                    ForEach(Array(slotRange), id: \.self) { slot in
                        Text(ScheduleService.hourLabel(for: slot))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 14, alignment: .trailing)
                    }
                }

                // Day columns
                ForEach(0..<7, id: \.self) { day in
                    VStack(spacing: 0) {
                        // Day header
                        Text(ScheduleService.dayLabels[day])
                            .font(.system(size: 9, weight: .medium))
                            .frame(height: 16)

                        // Slot cells
                        ForEach(Array(slotRange), id: \.self) { slot in
                            slotCell(day: day, slot: slot)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(.background)
                    .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
            )
        }
    }

    // MARK: - Slot Cell

    private func slotCell(day: Int, slot: Int) -> some View {
        let state = slotState(day: day, slot: slot)
        let isHourBoundary = slot % 2 == 0

        return Rectangle()
            .fill(cellColor(for: state))
            .frame(height: 14)
            .overlay(alignment: .top) {
                if isHourBoundary {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 1)
                    .strokeBorder(cellBorderColor(for: state), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                cycleSlot(day: day, slot: slot)
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { _ in
                        if paintState == nil {
                            // First cell in drag: determine what state to paint
                            let current = slotState(day: day, slot: slot)
                            paintState = nextState(from: current)
                        }
                        if let target = paintState {
                            setSlotState(day: day, slot: slot, to: target)
                        }
                    }
                    .onEnded { _ in
                        paintState = nil
                    }
            )
    }

    // MARK: - Appearance

    private func cellColor(for state: SlotState) -> Color {
        switch state {
        case .blocked: Color.secondary.opacity(0.06)
        case .allowed: Color(hex: projectColorHex).opacity(0.35)
        case .preferred: Color(hex: projectColorHex).opacity(0.85)
        }
    }

    private func cellBorderColor(for state: SlotState) -> Color {
        switch state {
        case .blocked: Color.secondary.opacity(0.15)
        case .allowed: Color(hex: projectColorHex).opacity(0.3)
        case .preferred: Color(hex: projectColorHex).opacity(0.5)
        }
    }

    private func legendItem(color: Color, borderColor: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(borderColor, lineWidth: 1))
                .frame(width: 14, height: 14)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - State Management

    private func slotState(day: Int, slot: Int) -> SlotState {
        let isAllowed = ScheduleService.isSet(in: allowedSlots, day: day, slot: slot)
        let isPreferred = ScheduleService.isSet(in: preferredSlots, day: day, slot: slot)
        if isPreferred && isAllowed { return .preferred }
        if isAllowed { return .allowed }
        return .blocked
    }

    private func nextState(from current: SlotState) -> SlotState {
        switch current {
        case .blocked: .allowed
        case .allowed: .preferred
        case .preferred: .blocked
        }
    }

    private func cycleSlot(day: Int, slot: Int) {
        let current = slotState(day: day, slot: slot)
        setSlotState(day: day, slot: slot, to: nextState(from: current))
    }

    private func setSlotState(day: Int, slot: Int, to state: SlotState) {
        ScheduleService.ensureSize(&allowedSlots)
        ScheduleService.ensureSize(&preferredSlots)

        switch state {
        case .blocked:
            ScheduleService.setBit(in: &allowedSlots, day: day, slot: slot, value: false)
            ScheduleService.setBit(in: &preferredSlots, day: day, slot: slot, value: false)
        case .allowed:
            ScheduleService.setBit(in: &allowedSlots, day: day, slot: slot, value: true)
            ScheduleService.setBit(in: &preferredSlots, day: day, slot: slot, value: false)
        case .preferred:
            ScheduleService.setBit(in: &allowedSlots, day: day, slot: slot, value: true)
            ScheduleService.setBit(in: &preferredSlots, day: day, slot: slot, value: true)
        }
    }
}
