# Design: Dashboard Redesign + Color Picker + Schedule Grid

**Date:** 2026-03-05

## 1. Main Window Redesign

Collapse 4 tabs (Today, Week, Projects, History) into 2 tabs: **Dashboard** + **History**.

### Dashboard Tab
- **Projects section** (top-left): project list with color dots, names, weekly goals, Edit buttons, Add Project button. Clicking Edit opens the project window (tasks + settings).
- **This Week's Progress** (top-right): progress bars per project showing done/goal, plus total row.
- **7-Day Plan** (bottom, full width): visual calendar blocks from the existing TodayView.
- **Remove "Up Next"** queue entirely.

Layout: `HSplitView` or side-by-side `HStack` for top half, full-width 7-day plan below.

### History Tab
Unchanged — keeps the existing HistoryView.

### Files affected
- `MainWindowView.swift` — reduce to 2 tabs, create `DashboardView`
- `TodayView.swift` — extract 7-day plan section into reusable component
- `WeekView.swift` — inline into dashboard (or extract progress section)
- `ProjectsView.swift` — inline into dashboard
- New: `DashboardView.swift`

## 2. Color Picker

Add native macOS `ColorPicker` well alongside existing swatches and hex field.

### Changes
- `ColorPickerSection` in `EditorComponents.swift`:
  - Add `ColorPicker("", selection: $swiftUIColor)` well next to hex field
  - Bidirectional sync: hex string ↔ SwiftUI Color
  - Keep all 8 swatch circles
  - Layout: swatches row, then `HStack { ColorPicker well, hex TextField, preview circle }`

### No model changes needed
`colorHex: String` storage stays the same.

## 3. Schedule Grid

Replace Daytime/Evening/Weekend toggle buttons with a visual 30-minute slot grid.

### Data Model
- Add to `ProjectRules`:
  - `allowedSlots: Data` — 42 bytes (7 days x 48 bits). Bit 1 = allowed.
  - `preferredSlots: Data` — 42 bytes. Bit 1 = preferred (must also be allowed).
- Keep existing `dayMask`, `bucketMask`, `preferBucketMask` for backward compat.

### Slot Indexing
- Day 0 = Monday, Day 6 = Sunday
- Slot 0 = 00:00-00:30, Slot 47 = 23:30-00:00
- Absolute index = day * 48 + slot (0-335)
- Byte = absoluteIndex / 8, Bit = absoluteIndex % 8

### ScheduleService (replaces BucketService)
- `isEligible(allowedSlots:, at:)` — checks current day+time slot bit
- `preferenceMultiplier(allowedSlots:, preferredSlots:, at:)` — returns 0.0 / 0.90 / 1.25
- `slotIndex(for:)` — returns (day, slot) for any Date
- `convertFromBuckets(dayMask:, bucketMask:, preferBucketMask:)` — migration helper

### ScheduleGridView
- 7 columns (Mon-Sun) x visible rows (6am-11pm default, collapsible overnight)
- Three states per cell: blocked (dim) → allowed (project color, medium) → preferred (project color, full)
- Click to cycle, drag to paint
- Replaces the Allowed Days, Allowed Time Slots, and Preferred Time Slots sections in ProjectSettingsView

### Migration
- On `loadProject()`: if `allowedSlots` is nil/empty but `bucketMask` has values, auto-convert and save
- Daytime (9-5) → slots 18-33, Evening → slots 0-17 + 34-47, Weekend → all Sat/Sun slots
- Old fields kept as fallback

### Integration
- `PlannerService` updated to use `ScheduleService` instead of `BucketService`
- `BucketService` kept but deprecated (existing tests still pass)
