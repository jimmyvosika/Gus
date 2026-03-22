import AppKit
import SwiftUI
import SwiftData

struct CalibrationSettingsPane: View {
    var roleCalibrationEngine: RoleCalibrationEngine?
    var ollamaService: OllamaService?
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CalibrationMatrix.compositeMean, order: .reverse) private var matrixEntries: [CalibrationMatrix]
    @Query(sort: \CalibrationRun.startedAt, order: .reverse) private var recentRuns: [CalibrationRun]

    @Query(
        filter: #Predicate<AuditEvent> { $0.kindRaw.contains("alibration") || $0.kindRaw.contains("atrixRebuilt") },
        sort: \AuditEvent.timestamp,
        order: .reverse
    ) private var calibrationEvents: [AuditEvent]

    @State private var selectedMode: CalibrationMode = .standard
    @State private var isRunning: Bool = false
    @State private var runProgress: Double = 0
    @State private var calibrationTask: Task<Void, Never>? = nil
    @State private var selectedCellID: PersistentIdentifier? = nil
    @State private var judgeBackend: String = ""
    @State private var lastJudgeError: String? = nil
    @State private var claudeKeyIsConfigured: Bool = false
    @State private var currentPromptPreview: String = ""
    @State private var detailPair: PairInfo? = nil
    /// Ordered array of selected model IDs (insertion order used for FIFO eviction in Quick mode).
    @State private var selectedModelIDs: [String] = []
    @State private var showCancelSheet = false
    @State private var showClearSheet = false
    @State private var clearConfirmText = ""
    @State private var krogiExportMessage: String?

    private var selectedCell: CalibrationMatrix? {
        guard let id = selectedCellID else { return nil }
        return matrixEntries.first { $0.persistentModelID == id }
    }

    /// Progress fraction (0–1) for the active run, driven by the SwiftData @Query
    /// so it always reflects persisted progress — including on resume after relaunch.
    private var activeRunProgress: Double {
        guard let run = recentRuns.first(where: { $0.status == "running" || $0.status == "paused" }),
              run.totalPairs > 0 else { return 0 }
        return Double(run.completedPairs) / Double(run.totalPairs)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                statusSection
                if !matrixEntries.isEmpty {
                    heatmapSection
                    modelProfileSection
                }
                staleAlertsSection
                manualRunSection
                if !calibrationEvents.isEmpty {
                    recentActivitySection
                }
            }
            .padding()
        }
        .navigationTitle("Calibration")
        .sheet(item: $detailPair) { pair in
            CalibrationPairDetailSheet(
                runID: pair.runID,
                modelID: pair.model,
                roleSlug: pair.roleSlug,
                pairScore: pair.score,
                responseID: pair.responseID
            )
        }
        .confirmationDialog(
            "Stop calibration?",
            isPresented: $showCancelSheet,
            titleVisibility: .visible
        ) {
            Button("Pause — save progress, resume later") {
                Task { await roleCalibrationEngine?.pauseCalibration() }
                isRunning = false
                calibrationTask = nil
            }
            Button("Stop — keep data in history", role: .destructive) {
                calibrationTask?.cancel()
                calibrationTask = nil
                Task { await roleCalibrationEngine?.cancelCalibration() }
            }
            Button("Continue calibrating", role: .cancel) { }
        } message: {
            if let activeRun = recentRuns.first(where: { $0.status == "running" }) {
                Text("Progress (\(activeRun.completedPairs) / \(activeRun.totalPairs) pairs) is saved in both cases.")
            } else {
                Text("Your progress will be saved.")
            }
        }
        .sheet(isPresented: $showClearSheet) {
            ClearAllRunsConfirmSheet(confirmText: $clearConfirmText) {
                clearAllCalibrationData()
                showClearSheet = false
            } onCancel: {
                showClearSheet = false
            }
        }
        .task {
            // Poll engine state: key status + running progress
            while !Task.isCancelled {
                claudeKeyIsConfigured = await roleCalibrationEngine?.isClaudeKeyConfigured ?? false
                if let p = await roleCalibrationEngine?.progress {
                    judgeBackend = p.judgeBackend
                    currentPromptPreview = p.currentPrompt
                } else {
                    currentPromptPreview = ""
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: - Status Section

    private var statusSection: some View {
        GroupBox("Calibration Status") {
            VStack(alignment: .leading, spacing: 8) {
                // Judge backend status
                judgeStatusRow

                if let lastRun = recentRuns.first(where: { $0.status == "completed" }) {
                    Divider()
                    LabeledContent("Last run") {
                        Text(lastRun.completedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Mode") {
                        Text(lastRun.mode.capitalized)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Pairs completed") {
                        Text("\(lastRun.completedPairs) / \(lastRun.totalPairs)")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Matrix entries") {
                        Text("\(matrixEntries.count)")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No calibration runs yet.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var judgeStatusRow: some View {
        HStack(spacing: 6) {
            if claudeKeyIsConfigured {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text("Judge: Claude API (claude-haiku)").font(.caption)
            } else if let err = lastJudgeError {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Judge error").font(.caption.weight(.medium)).foregroundStyle(.red)
                    Text(err).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                }
            } else {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Claude API key — scoring disabled").font(.caption.weight(.medium)).foregroundStyle(.orange)
                    Text("Add key 'claude-api-key' in Settings \u{2192} Secrets to enable judge scoring.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    // MARK: - Score Heatmap

    private var heatmapSection: some View {
        GroupBox("Score Matrix") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Roles × Models — composite score (0–100)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                let roles = Array(Set(matrixEntries.map { $0.roleSlug })).sorted()
                let models = Array(Set(matrixEntries.map { $0.modelID })).sorted()

                if roles.isEmpty || models.isEmpty {
                    Text("Run calibration to populate the matrix.")
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal) {
                        Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
                            // Header row
                            GridRow {
                                Text("").frame(width: 140)
                                ForEach(models, id: \.self) { model in
                                    Text(model.components(separatedBy: ":").first ?? model)
                                        .font(.caption2)
                                        .frame(width: 70)
                                        .lineLimit(1)
                                }
                            }
                            ForEach(roles, id: \.self) { role in
                                GridRow {
                                    Text(role)
                                        .font(.caption2)
                                        .frame(width: 140, alignment: .leading)
                                        .lineLimit(1)
                                    ForEach(models, id: \.self) { model in
                                        if let entry = matrixEntries.first(where: { $0.roleSlug == role && $0.modelID == model }) {
                                            heatmapCell(entry: entry)
                                        } else {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color.gray.opacity(0.15))
                                                .frame(width: 70, height: 28)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if let cell = selectedCell {
                    cellDetail(cell)
                }
            }
        }
    }

    private func heatmapCell(entry: CalibrationMatrix) -> some View {
        let score = entry.effectiveScore
        let color: Color = score >= 70 ? .green : score >= 40 ? .yellow : .red

        return Button {
            selectedCellID = (selectedCellID == entry.persistentModelID) ? nil : entry.persistentModelID
        } label: {
            VStack(spacing: 2) {
                Text("\(Int(score))")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
            }
            .frame(width: 70, height: 28)
            .background(color.opacity(0.75))
            .cornerRadius(4)
        }
        .buttonStyle(.plain)
    }

    private func cellDetail(_ entry: CalibrationMatrix) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("\(entry.roleSlug) × \(entry.modelID)")
                .font(.headline)
            HStack(spacing: 16) {
                scoreRow("Adherence", entry.adherenceMean)
                scoreRow("Priority", entry.priorityMean)
                scoreRow("Accuracy", entry.accuracyMean)
                scoreRow("Tone", entry.toneMean)
                scoreRow("Format", entry.complianceMean)
            }
            if let lower = entry.compositeCILower, let upper = entry.compositeCIUpper {
                Text("95% CI: \(Int(lower))–\(Int(upper))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let passRate = entry.constraintPassRate {
                Text("Constraint pass rate: \(Int(passRate))%")
                    .font(.caption)
                    .foregroundStyle(passRate >= 80 ? Color.primary : Color.red)
            }
        }
        .padding(.top, 8)
    }

    private func scoreRow(_ label: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.1f", $0) } ?? "—").font(.caption)
        }
    }

    // MARK: - Model Profile Cards

    private var modelProfileSection: some View {
        GroupBox("Model Profiles") {
            let models = Array(Set(matrixEntries.map { $0.modelID })).sorted()
            ForEach(models, id: \.self) { model in
                modelCard(model: model)
                if model != models.last {
                    Divider()
                }
            }
        }
    }

    private func modelCard(model: String) -> some View {
        let entries = matrixEntries.filter { $0.modelID == model }
        let sorted = entries.sorted { $0.effectiveScore > $1.effectiveScore }
        let top3 = sorted.prefix(3)
        let weakest = sorted.last
        let avgScore = entries.map { $0.effectiveScore }.reduce(0, +) / Double(max(1, entries.count))
        let latencyValues = entries.compactMap { $0.avgResponseTimeMs }
        let avgLatency = latencyValues.isEmpty ? 0 : latencyValues.reduce(0, +) / latencyValues.count

        return VStack(alignment: .leading, spacing: 6) {
            Text(model).font(.headline)
            Text("Avg score: \(Int(avgScore)) · Avg latency: \(avgLatency)ms")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(top3, id: \.id) { e in
                    Label {
                        Text("\(e.roleSlug) (\(Int(e.effectiveScore)))")
                            .font(.caption2)
                    } icon: {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption2)
                    }
                }
            }
            if let weak = weakest, weak.id != top3.first?.id {
                Label {
                    Text("Weakest: \(weak.roleSlug) (\(Int(weak.effectiveScore)))")
                        .font(.caption2).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption2)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Stale Alerts

    private var staleAlertsSection: some View {
        let stale = matrixEntries.filter { entry in
            let days = Calendar.current.dateComponents([.day], from: entry.lastCalibrated, to: Date()).day ?? 0
            return days >= 30
        }

        return Group {
            if !stale.isEmpty {
                GroupBox("Stale Entries (\(stale.count))") {
                    ForEach(stale, id: \.id) { entry in
                        let days = Calendar.current.dateComponents([.day], from: entry.lastCalibrated, to: Date()).day ?? 0
                        HStack {
                            Text("\(entry.roleSlug) × \(entry.modelID)")
                                .font(.caption)
                            Spacer()
                            Text("\(days) days ago")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Manual Run

    private func loadModelSelection() {
        let key = "calibration.\(selectedMode.rawValue).selectedModels"
        let installed = ollamaService?.installedModels.map { $0.name } ?? []
        // Restore saved selection, filtering out models no longer installed
        let saved = (UserDefaults.standard.array(forKey: key) as? [String] ?? [])
            .filter { installed.contains($0) }

        if saved.isEmpty {
            // Default: Quick → first 2 installed; others → all installed
            selectedModelIDs = selectedMode == .quick ? Array(installed.prefix(2)) : installed
        } else {
            selectedModelIDs = selectedMode == .quick ? Array(saved.prefix(2)) : saved
        }
    }

    private func saveModelSelection() {
        let key = "calibration.\(selectedMode.rawValue).selectedModels"
        UserDefaults.standard.set(selectedModelIDs, forKey: key)
    }

    private func toggleModel(_ modelID: String) {
        if let idx = selectedModelIDs.firstIndex(of: modelID) {
            selectedModelIDs.remove(at: idx)
        } else {
            if selectedMode == .quick && selectedModelIDs.count >= 2 {
                selectedModelIDs.removeFirst()   // FIFO: drop the oldest-selected model
            }
            selectedModelIDs.append(modelID)
        }
        saveModelSelection()
    }

    private var modelSelectionSection: some View {
        let installed = ollamaService?.installedModels ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Models")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(selectedMode == .quick
                     ? "\(selectedModelIDs.count) selected · max 2"
                     : "\(selectedModelIDs.count) selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if installed.isEmpty {
                Text("No models installed — install models in Local Models settings first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(installed, id: \.name) { model in
                    let isSelected = selectedModelIDs.contains(model.name)
                    let isDisabled = selectedMode == .quick
                        && !isSelected
                        && selectedModelIDs.count >= 2

                    HStack(spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        Text(model.name)
                            .font(.subheadline)
                        Spacer()
                        Text(model.displaySize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .opacity(isDisabled ? 0.4 : 1.0)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !isDisabled else { return }
                        toggleModel(model.name)
                    }
                }
            }
        }
    }

    private var manualRunSection: some View {
        GroupBox("Run Calibration") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Mode", selection: $selectedMode) {
                    Text("Quick").tag(CalibrationMode.quick)
                    Text("Standard").tag(CalibrationMode.standard)
                    Text("Full").tag(CalibrationMode.full)
                }
                .pickerStyle(.segmented)
                .onChange(of: selectedMode) { loadModelSelection() }

                Text(modeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                modelSelectionSection

                if isRunning {
                    ProgressView("Calibrating…", value: activeRunProgress, total: 1.0)
                    if let run = recentRuns.first(where: { $0.status == "running" || $0.status == "paused" }) {
                        Text("\(run.completedPairs) / \(run.totalPairs) pairs")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                if !isRunning, let stuck = recentRuns.first(where: { $0.status == "paused" }),
                   let resumeMode = CalibrationMode(rawValue: stuck.mode) {
                    Button("Resume") {
                        lastJudgeError = nil
                        calibrationTask = Task {
                            isRunning = true
                            do {
                                try await roleCalibrationEngine?.runCalibrationThrowing(
                                    mode: resumeMode,
                                    selectedModels: selectedModelIDs.isEmpty ? nil : selectedModelIDs
                                )
                            } catch is CancellationError {
                                // user cancelled
                            } catch CalibrationError.noClaudeAPIKey {
                                lastJudgeError = "No Claude API key set. Add 'claude-api-key' in Settings → Secrets."
                            } catch CalibrationError.judgeFailed(let msg) {
                                lastJudgeError = "Claude API error: \(msg)"
                            } catch {
                                lastJudgeError = error.localizedDescription
                            }
                            isRunning = false
                            calibrationTask = nil
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(roleCalibrationEngine == nil)
                }

                HStack {
                    Button("Run Calibration Now") {
                        lastJudgeError = nil
                        calibrationTask = Task {
                            isRunning = true
                            do {
                                try await roleCalibrationEngine?.runCalibrationThrowing(
                                    mode: selectedMode,
                                    selectedModels: selectedModelIDs
                                )
                            } catch is CancellationError {
                                // user cancelled
                            } catch CalibrationError.noClaudeAPIKey {
                                lastJudgeError = "No Claude API key set. Add 'claude-api-key' in Settings → Secrets."
                            } catch CalibrationError.judgeFailed(let msg) {
                                lastJudgeError = "Claude API error: \(msg)"
                            } catch {
                                lastJudgeError = error.localizedDescription
                            }
                            isRunning = false
                            calibrationTask = nil
                        }
                    }
                    .disabled(isRunning || roleCalibrationEngine == nil || selectedModelIDs.isEmpty)

                    Spacer()

                    if isRunning {
                        Button("Pause") {
                            Task { await roleCalibrationEngine?.pauseCalibration() }
                            isRunning = false
                            calibrationTask = nil
                        }
                        .foregroundStyle(.orange)
                        Button("Stop", role: .cancel) {
                            showCancelSheet = true
                        }
                    }

                    Button("Clear All Runs", role: .destructive) {
                        clearConfirmText = ""
                        showClearSheet = true
                    }
                    .disabled(isRunning)
                    .font(.caption)
                    .foregroundStyle(.red)
                }

                if let err = lastJudgeError {
                    Label(err, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if roleCalibrationEngine == nil {
                    Text("Calibration engine not connected. Check Ollama is running.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Krogi / remote calibration")
                        .font(.subheadline.weight(.medium))
                    Button("Export Krogi calibration bundle…") {
                        krogiExportMessage = nil
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        panel.prompt = "Export here"
                        panel.message = "Choose a folder. Gus will write JSON + KROGI_IMPORT.md for Krogi import."
                        if panel.runModal() == .OK, let url = panel.url {
                            do {
                                try KrogiCalibrationExportBuilder.writeBundle(to: url)
                                krogiExportMessage = "Exported to \(url.path)"
                            } catch {
                                krogiExportMessage = "Export failed: \(error.localizedDescription)"
                            }
                        }
                    }
                    if let msg = krogiExportMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(msg.contains("failed") ? Color.red : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onAppear { loadModelSelection() }
    }

    private var modeDescription: String {
        switch selectedMode {
        case .quick: "2 sampled roles · 1 run per pair · select up to 2 models"
        case .standard: "30 prompts (no negative constraints) · 3 runs per pair · recommended"
        case .full: "All 35 prompts · all roles · 5 runs per pair · most accurate"
        case .projectScoped: "Project-scoped prompts only"
        }
    }

    // MARK: - Recent Activity

    private var recentActivitySection: some View {
        GroupBox("Recent Activity") {
            VStack(alignment: .leading, spacing: 4) {
                // Live "currently running" row — appears above the log while a run is active
                if let activeRun = recentRuns.first(where: { $0.status == "running" }) {
                    let wasResumed = activeRun.completedPairs > 0
                    HStack(alignment: .top, spacing: 8) {
                        ProgressView().controlSize(.mini).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(wasResumed ? "Resuming \(activeRun.mode) calibration…" : "Running \(activeRun.mode) calibration…")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Button("Stop") {
                                    showCancelSheet = true
                                }
                                .font(.caption)
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                            }
                            if activeRun.totalPairs > 0 {
                                let lastPairEvent = calibrationEvents.first(where: { $0.kindRaw == "calibrationPairCompleted" })
                                if let last = lastPairEvent, let info = pairInfo(from: last) {
                                    Text("Last: \(info.model) · \(info.roleSlug) · \(Int(info.score))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                // Show the prompt currently being evaluated
                                if !currentPromptPreview.isEmpty {
                                    Text("› \(currentPromptPreview)…")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .italic()
                                }
                                ProgressView(value: Double(activeRun.completedPairs), total: Double(activeRun.totalPairs))
                                    .tint(.accentColor)
                                HStack {
                                    Text("\(activeRun.completedPairs) / \(activeRun.totalPairs) pairs")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Spacer()
                                    if !judgeBackend.isEmpty {
                                        Label(judgeBackend, systemImage: judgeBackend.contains("Claude") ? "checkmark.seal" : "exclamationmark.triangle")
                                            .font(.caption2)
                                            .foregroundStyle(judgeBackend.contains("Claude") ? Color.green : Color.orange)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Divider()
                }

                ForEach(eventsGroupedByRun, id: \.runBoundary) { group in
                    // Run boundary header
                    HStack {
                        Text(group.runLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                        Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
                    }
                    .padding(.vertical, 2)

                    ForEach(group.events.prefix(20), id: \.id) { event in
                    HStack(spacing: 8) {
                        Image(systemName: eventIcon(event.kindRaw))
                            .font(.caption2)
                            .foregroundStyle(eventColor(event.kindRaw))
                            .frame(width: 14)
                        if event.kindRaw == "calibrationPairCompleted", let info = pairInfo(from: event) {
                            Button {
                                detailPair = info
                            } label: {
                                HStack {
                                    Text("\(info.model) · \(info.roleSlug)")
                                        .font(.caption)
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("\(Int(info.score))")
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(scoreColor(info.score))
                                        .frame(minWidth: 28, alignment: .trailing)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(eventLabel(event))
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                        }
                        Text(event.timestamp.formatted(.relative(presentation: .named)))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 1)
                    } // end ForEach events
                } // end ForEach groups
            }
        }
    }

    // Groups calibration events by run (separated at each calibrationStarted boundary).
    private struct RunGroup: Identifiable {
        let id = UUID()
        var runBoundary: Date
        var runLabel: String
        var events: [AuditEvent]
    }

    private var eventsGroupedByRun: [RunGroup] {
        var groups: [RunGroup] = []
        var current: RunGroup? = nil
        for event in calibrationEvents {
            if event.kindRaw == "calibrationStarted" {
                if let c = current { groups.append(c) }
                current = RunGroup(
                    runBoundary: event.timestamp,
                    runLabel: event.timestamp.formatted(date: .abbreviated, time: .shortened),
                    events: [event]
                )
            } else {
                if current == nil {
                    current = RunGroup(runBoundary: event.timestamp, runLabel: "Previous run", events: [])
                }
                current?.events.append(event)
            }
        }
        if let c = current { groups.append(c) }
        return groups
    }

    // Decodes roleSlug + compositeScore from the JSON payload of a calibrationPairCompleted event.
    private struct PairInfo: Identifiable {
        let id = UUID()
        let runID: UUID
        let model: String
        let roleSlug: String
        let score: Double
        let responseID: UUID?  // Bug 3: pinpoints which specific response to show in detail sheet
    }

    private func pairInfo(from event: AuditEvent) -> PairInfo? {
        guard let data = event.payloadData,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inner = json["calibrationPairCompleted"] as? [String: Any],
              let roleSlug = inner["roleSlug"] as? String,
              let score = inner["compositeScore"] as? Double
        else { return nil }
        let model = (inner["modelID"] as? String) ?? event.modelID ?? "?"
        let runIDString = (inner["runID"] as? String) ?? ""
        let runID = UUID(uuidString: runIDString) ?? UUID()
        let responseID = (inner["responseID"] as? String).flatMap { UUID(uuidString: $0) }
        return PairInfo(runID: runID, model: model, roleSlug: roleSlug, score: score, responseID: responseID)
    }

    private func scoreColor(_ score: Double) -> Color {
        score >= 70 ? .green : score >= 40 ? .orange : .red
    }

    private func eventIcon(_ kind: String) -> String {
        switch kind {
        case "calibrationStarted":       "play.circle"
        case "calibrationPairCompleted": "checkmark.circle"
        case "calibrationCompleted":     "checkmark.circle.fill"
        case "calibrationFailed":        "xmark.circle"
        case "matrixRebuilt":            "arrow.triangle.2.circlepath"
        default: "circle"
        }
    }

    private func eventColor(_ kind: String) -> Color {
        switch kind {
        case "calibrationCompleted": .green
        case "calibrationFailed":    .red
        case "matrixRebuilt":        .blue
        default: .secondary
        }
    }

    private func clearAllCalibrationData() {
        // Wipe calibration-specific SwiftData records
        let runs = (try? modelContext.fetch(FetchDescriptor<CalibrationRun>())) ?? []
        let evals = (try? modelContext.fetch(FetchDescriptor<CalibrationEvaluation>())) ?? []
        let matrices = (try? modelContext.fetch(FetchDescriptor<CalibrationMatrix>())) ?? []
        for r in runs { modelContext.delete(r) }
        for e in evals { modelContext.delete(e) }
        for m in matrices { modelContext.delete(m) }

        // Also wipe calibration AuditEvents — these drive the Recent Activity section
        // and are separate from CalibrationRun records.
        let allEvents = (try? modelContext.fetch(FetchDescriptor<AuditEvent>())) ?? []
        let calibrationKinds: Set<String> = [
            "calibrationStarted", "calibrationPairCompleted",
            "calibrationCompleted", "calibrationFailed", "matrixRebuilt"
        ]
        for event in allEvents where calibrationKinds.contains(event.kindRaw) {
            modelContext.delete(event)
        }

        try? modelContext.save()
    }

    private func eventLabel(_ event: AuditEvent) -> String {
        switch event.kindRaw {
        case "calibrationStarted":
            return "Calibration started"
        case "calibrationPairCompleted":
            if let info = pairInfo(from: event) {
                return "\(info.model) · \(info.roleSlug) · \(Int(info.score))"
            }
            return "Pair scored · \(event.modelID ?? "?")"
        case "calibrationCompleted":
            return "Calibration complete"
        case "calibrationFailed":
            return "Calibration failed"
        case "matrixRebuilt":
            return "Matrix rebuilt"
        default:
            return event.kindRaw
        }
    }
}

private struct ClearAllRunsConfirmSheet: View {
    @Binding var confirmText: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Delete all calibration data?")
                    .font(.headline)
                Text("This permanently deletes every calibration run, all scored responses, and the score matrix. A full calibration takes 4+ days to regenerate. This cannot be undone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Type **delete** to confirm:")
                    .font(.subheadline)
                TextField("delete", text: $confirmText)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
            }
            HStack {
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                Button("Delete Everything", role: .destructive) { onConfirm() }
                    .disabled(confirmText.lowercased() != "delete")
                    .buttonStyle(.borderedProminent)
                    .tint(confirmText.lowercased() == "delete" ? .red : .gray)
            }
        }
        .padding(28)
        .frame(width: 400)
    }
}
