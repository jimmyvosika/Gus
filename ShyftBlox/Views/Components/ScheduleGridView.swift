import SwiftUI

/// Simple on/off 7-day × 30-minute slot grid for project scheduling.
/// Click to toggle a cell. Click-drag to fill a rectangle.
/// Shift-click to fill from last anchor. Templates for quick setup.
struct ScheduleGridView: View {
    @Binding var slots: Data
    let projectColorHex: String

    // Show 6am (slot 12) through 11pm (slot 45) by default
    private let visibleStart = 12  // 6:00am
    private let visibleEnd = 46    // 11:00pm
    private let cellHeight: CGFloat = 14
    private let headerHeight: CGFloat = 16

    @State private var showFullDay = false

    /// Anchor for shift-click range fill
    @State private var shiftAnchor: (day: Int, slot: Int, on: Bool)?

    /// Drag state
    @State private var dragStartCell: (day: Int, slot: Int)?
    @State private var dragPaintValue: Bool = true
    @State private var preDragSlots: Data = Data()
    @State private var isDragging: Bool = false

    private var slotRange: Range<Int> {
        showFullDay ? 0..<ScheduleService.slotsPerDay : visibleStart..<visibleEnd
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toolbarSection

            // Grid
            HStack(alignment: .top, spacing: 0) {
                // Time labels column (separate — keeps its own tap gestures)
                VStack(spacing: 0) {
                    Text("")
                        .font(.system(size: 9))
                        .frame(height: headerHeight)

                    ForEach(Array(slotRange), id: \.self) { slot in
                        timeLabel(slot: slot)
                    }
                }

                // Day columns with grid-level gesture overlay
                dayColumnsWithGesture
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(.background)
                    .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
            )

            Text("Click to toggle. Drag to select a region.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Day Columns + Gesture Overlay

    private var dayColumnsWithGesture: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { day in
                VStack(spacing: 0) {
                    dayHeader(day: day)

                    ForEach(Array(slotRange), id: \.self) { slot in
                        slotCell(day: day, slot: slot)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .coordinateSpace(name: "grid")
        .overlay {
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("grid"))
                            .onChanged { value in
                                onDragChanged(value: value, gridSize: geo.size)
                            }
                            .onEnded { value in
                                onDragEnded(value: value, gridSize: geo.size)
                            }
                    )
            }
        }
    }

    // MARK: - Gesture Handlers

    private func onDragChanged(value: DragGesture.Value, gridSize: CGSize) {
        let translation = hypot(value.translation.width, value.translation.height)

        // First event — set up anchor
        if dragStartCell == nil {
            guard let startCell = cellAt(value.startLocation, gridSize: gridSize) else { return }
            let isOn = ScheduleService.isSet(in: slots, day: startCell.day, slot: startCell.slot)

            // Check shift for range fill from previous anchor
            if NSEvent.modifierFlags.contains(.shift), let a = shiftAnchor {
                dragPaintValue = a.on
                preDragSlots = slots
                dragStartCell = (a.day, a.slot)
                isDragging = true
                // Immediately fill rectangle from shift anchor to start
                fillRectangle(from: (a.day, a.slot), to: startCell)
                return
            }

            dragPaintValue = !isOn
            preDragSlots = slots
            dragStartCell = startCell

            // Paint the start cell immediately
            ScheduleService.ensureSize(&slots)
            ScheduleService.setBit(in: &slots, day: startCell.day, slot: startCell.slot, value: dragPaintValue)
        }

        // If moved enough, enter drag mode — fill rectangle
        if translation > 3 {
            isDragging = true
            guard let anchor = dragStartCell,
                  let current = cellAt(value.location, gridSize: gridSize) else { return }
            fillRectangle(from: anchor, to: current)
        }
    }

    private func onDragEnded(value: DragGesture.Value, gridSize: CGSize) {
        if let startCell = dragStartCell {
            if isDragging {
                // Final rectangle fill
                if let endCell = cellAt(value.location, gridSize: gridSize) {
                    fillRectangle(from: startCell, to: endCell)
                }
                shiftAnchor = (startCell.day, startCell.slot, dragPaintValue)
            } else {
                // It was a tap — check if it's in the header
                if value.startLocation.y < headerHeight {
                    let columnWidth = gridSize.width / 7.0
                    let day = min(6, max(0, Int(value.startLocation.x / columnWidth)))
                    // Restore pre-drag (undo the single cell paint from onChanged)
                    slots = preDragSlots
                    toggleEntireDay(day: day)
                } else {
                    // Single cell toggle (already applied in onChanged)
                    shiftAnchor = (startCell.day, startCell.slot, dragPaintValue)
                }
            }
        }

        dragStartCell = nil
        isDragging = false
    }

    private func fillRectangle(from anchor: (day: Int, slot: Int), to current: (day: Int, slot: Int)) {
        // Reset to pre-drag snapshot, then paint rectangle
        slots = preDragSlots
        ScheduleService.ensureSize(&slots)

        let minDay = min(anchor.day, current.day)
        let maxDay = max(anchor.day, current.day)
        let minSlot = min(anchor.slot, current.slot)
        let maxSlot = max(anchor.slot, current.slot)

        for d in minDay...maxDay {
            for s in minSlot...maxSlot {
                ScheduleService.setBit(in: &slots, day: d, slot: s, value: dragPaintValue)
            }
        }
    }

    /// Convert a point in grid coordinate space to (day, slot)
    private func cellAt(_ location: CGPoint, gridSize: CGSize) -> (day: Int, slot: Int)? {
        let columnWidth = gridSize.width / 7.0
        let day = Int(location.x / columnWidth)
        let slotOffset = Int((location.y - headerHeight) / cellHeight)
        let slot = slotRange.lowerBound + slotOffset

        guard day >= 0, day < 7, slotRange.contains(slot) else { return nil }
        return (day, slot)
    }

    // MARK: - Toolbar

    private var toolbarSection: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(hex: projectColorHex).opacity(0.8))
                    .frame(width: 12, height: 12)
                Text("Scheduled")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.secondary.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.secondary.opacity(0.15), lineWidth: 0.5))
                    .frame(width: 12, height: 12)
                Text("Off")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                Button("9–5 Weekdays") { applyTemplate(.weekday9to5) }
                Button("Evenings (5pm–10pm)") { applyTemplate(.evenings) }
                Button("Weekends") { applyTemplate(.weekends) }
                Divider()
                Button("Select All") { applyTemplate(.selectAll) }
                Button("Clear All") { applyTemplate(.clearAll) }
            } label: {
                Label("Templates", systemImage: "rectangle.3.group")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 100)

            Button(showFullDay ? "6am–11pm" : "Full Day") {
                showFullDay.toggle()
            }
            .font(.caption)
            .buttonStyle(.borderless)
        }
    }

    // MARK: - Headers

    private func dayHeader(day: Int) -> some View {
        Text(ScheduleService.dayLabels[day])
            .font(.system(size: 9, weight: .medium))
            .frame(height: headerHeight)
            .frame(maxWidth: .infinity)
    }

    private func timeLabel(slot: Int) -> some View {
        Text(ScheduleService.hourLabel(for: slot))
            .font(.system(size: 8, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: cellHeight, alignment: .trailing)
            .contentShape(Rectangle())
            .onTapGesture {
                toggleEntireRow(slot: slot)
            }
            .help("Click to toggle this time across all days")
    }

    // MARK: - Slot Cell (display only — gestures handled by overlay)

    private func slotCell(day: Int, slot: Int) -> some View {
        let isOn = ScheduleService.isSet(in: slots, day: day, slot: slot)
        let isHourBoundary = slot % 2 == 0

        return Rectangle()
            .fill(isOn ? Color(hex: projectColorHex).opacity(0.8) : Color.secondary.opacity(0.06))
            .frame(height: cellHeight)
            .overlay(alignment: .top) {
                if isHourBoundary {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 1)
                    .strokeBorder(
                        isOn ? Color(hex: projectColorHex).opacity(0.4) : Color.secondary.opacity(0.15),
                        lineWidth: 0.5
                    )
            )
            .allowsHitTesting(false) // Gestures handled by grid overlay
    }

    // MARK: - Bulk Operations

    private func toggleEntireDay(day: Int) {
        ScheduleService.ensureSize(&slots)
        let anyOff = slotRange.contains { slot in
            !ScheduleService.isSet(in: slots, day: day, slot: slot)
        }
        for slot in slotRange {
            ScheduleService.setBit(in: &slots, day: day, slot: slot, value: anyOff)
        }
    }

    private func toggleEntireRow(slot: Int) {
        ScheduleService.ensureSize(&slots)
        let anyOff = (0..<7).contains { day in
            !ScheduleService.isSet(in: slots, day: day, slot: slot)
        }
        for day in 0..<7 {
            ScheduleService.setBit(in: &slots, day: day, slot: slot, value: anyOff)
        }
    }

    // MARK: - Templates

    private enum Template {
        case weekday9to5, evenings, weekends, selectAll, clearAll
    }

    private func applyTemplate(_ template: Template) {
        slots = ScheduleService.emptyGrid()
        ScheduleService.ensureSize(&slots)

        switch template {
        case .weekday9to5:
            for day in 0...4 {
                for slot in 18..<34 {
                    ScheduleService.setBit(in: &slots, day: day, slot: slot, value: true)
                }
            }
        case .evenings:
            for day in 0...4 {
                for slot in 34..<44 {
                    ScheduleService.setBit(in: &slots, day: day, slot: slot, value: true)
                }
            }
        case .weekends:
            for day in 5...6 {
                for slot in 16..<44 {
                    ScheduleService.setBit(in: &slots, day: day, slot: slot, value: true)
                }
            }
        case .selectAll:
            for day in 0..<7 {
                for slot in 0..<ScheduleService.slotsPerDay {
                    ScheduleService.setBit(in: &slots, day: day, slot: slot, value: true)
                }
            }
        case .clearAll:
            break
        }
    }
}
