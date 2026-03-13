import SwiftUI

/// Settings pane for managing local AI models via Ollama.
///
/// Shows Ollama status, a curated model catalog grouped by tier,
/// and controls for downloading/removing models.
struct LocalModelsSettingsPane: View {
    @State var viewModel: LocalModelsViewModel
    @State private var expandedModels: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // MARK: - Ollama Status
                ollamaStatusSection

                if viewModel.ollamaRunning {
                    // MARK: - Installed Models
                    if !viewModel.installedModels.isEmpty {
                        installedModelsSection
                    }

                    // MARK: - Model Catalog
                    catalogSection
                } else {
                    ollamaInstallGuide
                }

                Divider()
                    .padding(.vertical, 8)

                // MARK: - BitNet
                bitnetStatusSection

                if let service = viewModel.bitNetService,
                   case .installed = service.installState {
                    if !service.installedModels.isEmpty {
                        bitnetInstalledSection
                    }
                    bitnetCatalogSection
                }

                // MARK: - Error
                if let error = viewModel.errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding()
        }
        .onAppear {
            Task {
                await viewModel.checkOllamaStatus()
                await viewModel.checkBitNetStatus()
            }
        }
    }

    // MARK: - Ollama Status

    private var ollamaStatusSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Local Models")
                    .font(.title2.bold())
                Text("Download and manage AI models that run locally via Ollama")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.ollamaRunning ? .green : .red)
                    .frame(width: 8, height: 8)
                Text(viewModel.ollamaRunning ? "Ollama Running" : "Ollama Not Running")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())

            Button {
                Task { await viewModel.checkOllamaStatus() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.isCheckingStatus)
        }
    }

    // MARK: - Install Guide

    private var ollamaInstallGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "desktopcomputer")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ollama is required for local models")
                        .font(.headline)
                    Text("Install Ollama to download and run AI models on your Mac")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Label("1. Visit ollama.com and download the macOS app", systemImage: "1.circle")
                Label("2. Install and launch Ollama", systemImage: "2.circle")
                Label("3. Return here and click Refresh to connect", systemImage: "3.circle")
            }
            .font(.callout)

            Link(destination: URL(string: "https://ollama.com/download")!) {
                Label("Download Ollama", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Installed Models

    private var installedModelsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Installed (\(viewModel.installedModels.count))")
                .font(.headline)

            ForEach(viewModel.installedModels) { model in
                installedModelRow(model)
            }
        }
    }

    private func installedModelRow(_ model: OllamaService.InstalledModel) -> some View {
        let checker = viewModel.sanityChecker
        let report = checker?.report(for: model.name)
        let isRunningCheck = checker?.isCheckRunning(model.name) ?? false
        let isExpanded = expandedModels.contains(model.name)

        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                        .font(.callout.bold())
                    Text(model.displaySize)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                // Sanity status badge
                if isRunningCheck {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Testing…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    sanityBadge(for: report, modelName: model.name)
                }

                // Test / Re-test button
                if !isRunningCheck {
                    Button {
                        Task { await viewModel.runSanityCheck(modelID: model.name) }
                    } label: {
                        Text(report == nil ? "Test" : "Re-test")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Force Enable (quarantined only)
                if let report, report.isQuarantined, !report.forceEnabled {
                    Button {
                        viewModel.forceEnableModel(modelID: model.name)
                    } label: {
                        Text("Force Enable")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(role: .destructive) {
                    Task { await viewModel.remove(modelID: model.name) }
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Expandable detail row
            if isExpanded, let report {
                sanityDetailView(report)
                    .padding(.top, 8)
            }
        }
        .padding(8)
        .background(Color(.controlBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func sanityBadge(for report: ModelSanityReport?, modelName: String) -> some View {
        if let report {
            Button {
                if expandedModels.contains(modelName) {
                    expandedModels.remove(modelName)
                } else {
                    expandedModels.insert(modelName)
                }
            } label: {
                HStack(spacing: 3) {
                    if report.isQuarantined && !report.forceEnabled {
                        Text("⚠ Quarantined \(report.score)/\(report.total)")
                            .foregroundStyle(.orange)
                    } else {
                        Text("✓ Passed \(report.score)/\(report.total)")
                            .foregroundStyle(Color(red: 0.64, green: 0.9, blue: 0.21).opacity(0.85))
                    }
                    Text(expandedModels.contains(modelName) ? "▾" : "▸")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            .buttonStyle(.plain)
        } else {
            Text("○ Untested")
                .font(.caption)
                .foregroundStyle(.secondary.opacity(0.6))
        }
    }

    private func sanityDetailView(_ report: ModelSanityReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(report.results, id: \.questionId) { result in
                HStack(spacing: 6) {
                    Text(result.passed ? "✓" : "✗")
                        .foregroundColor(result.passed
                            ? .secondary.opacity(0.55)
                            : Color.orange.opacity(0.85))
                    Text(result.category + ":")
                        .foregroundColor(.secondary.opacity(0.35))
                    if result.passed {
                        Text(result.expectedSummary)
                            .foregroundColor(.secondary.opacity(0.55))
                    } else {
                        Text(result.actualResponse.prefix(60) + (result.actualResponse.count > 60 ? "…" : ""))
                            .foregroundColor(Color.orange.opacity(0.85))
                        Text("— expected: \(result.expectedSummary)")
                            .foregroundColor(.secondary.opacity(0.35))
                    }
                }
                .font(.system(.caption2, design: .monospaced))
                .lineLimit(1)
            }

            if report.quickPassOnly {
                Text("Quick pass — skipped 7 remaining questions")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.25))
                    .padding(.top, 4)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.controlBackgroundColor).opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Catalog

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Model Catalog")
                .font(.headline)

            ForEach(ModelCatalogEntry.catalogByTier, id: \.tier) { group in
                tierSection(tier: group.tier, models: group.models)
            }
        }
    }

    private func tierSection(tier: ModelCatalogEntry.Tier, models: [ModelCatalogEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: tier.icon)
                    .foregroundStyle(.orange)
                Text(tier.rawValue)
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
            }

            ForEach(models) { model in
                modelCard(model)
            }
        }
    }

    private func modelCard(_ model: ModelCatalogEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(model.name)
                        .font(.callout.bold())
                    Text(String(format: "%.1f GB", model.sizeGB))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(.controlBackgroundColor), in: Capsule())
                }

                Text(model.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Best for: \(model.bestFor)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if viewModel.isDownloading(model.id) {
                VStack(spacing: 4) {
                    ProgressView(value: viewModel.downloadProgress[model.id] ?? 0)
                        .frame(width: 80)
                    Text(viewModel.downloadStatus[model.id] ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if viewModel.isInstalled(model.id) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Installed")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            } else {
                Button {
                    Task { await viewModel.install(modelID: model.id) }
                } label: {
                    Label("Install", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color(.controlBackgroundColor).opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - BitNet Status

    @ViewBuilder
    private var bitnetStatusSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("BitNet (1-bit LLMs)")
                    .font(.headline)
                Spacer()

                if let service = viewModel.bitNetService {
                    switch service.installState {
                    case .notInstalled:
                        Label("Not Installed", systemImage: "circle")
                            .foregroundStyle(.secondary)
                    case .installing(let stage, _):
                        VStack(alignment: .trailing, spacing: 4) {
                            ProgressView(
                                value: Double(stage.step),
                                total: Double(BitNetService.InstallStage.totalSteps)
                            )
                            .frame(width: 120)
                            Text("Step \(stage.step) of \(BitNetService.InstallStage.totalSteps): \(stage.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    case .installed:
                        Label("Installed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .failed(let message):
                        Label("Failed", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                            .help(message)
                    }
                }
            }

            if let service = viewModel.bitNetService {
                switch service.installState {
                case .notInstalled:
                    bitnetInstallGuide
                case .failed:
                    HStack {
                        Button("Retry Installation") {
                            Task { await viewModel.installBitNet() }
                        }
                        Button("Clean & Retry") {
                            Task {
                                try? service.uninstall()
                                await viewModel.installBitNet()
                            }
                        }
                        .foregroundStyle(.red)
                    }
                default:
                    EmptyView()
                }
            }
        }
    }

    @ViewBuilder
    private var bitnetInstallGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BitNet runs large AI models efficiently on your CPU using 1-bit quantization.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text("GUS will open Terminal to install any missing tools (Homebrew, CMake, conda), then continue automatically.")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Button("Install BitNet") {
                Task { await viewModel.installBitNet() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - BitNet Models

    @ViewBuilder
    private var bitnetInstalledSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BitNet Models Installed (\(viewModel.bitNetService?.installedModels.count ?? 0))")
                .font(.subheadline)
                .fontWeight(.medium)

            if let models = viewModel.bitNetService?.installedModels {
                ForEach(models) { model in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(model.name)
                                .fontWeight(.medium)
                            Text(model.displaySize)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", role: .destructive) {
                            Task { await viewModel.removeBitNetModel(modelID: model.id) }
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    @ViewBuilder
    private var bitnetCatalogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BitNet Model Catalog")
                .font(.subheadline)
                .fontWeight(.medium)

            ForEach(BitNetCatalogEntry.catalog) { entry in
                bitnetModelCard(entry)
            }
        }
    }

    @ViewBuilder
    private func bitnetModelCard(_ entry: BitNetCatalogEntry) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.name)
                        .fontWeight(.medium)
                    Text("\(entry.parameterCount) · \(String(format: "%.1f GB", entry.sizeGB))")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                    Text(entry.quantization)
                        .font(.caption2)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.blue.opacity(0.15), in: Capsule())
                }
                Text(entry.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Best for: \(entry.bestFor)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            if viewModel.isBitNetModelDownloading(entry.id) {
                VStack {
                    ProgressView(value: viewModel.bitnetDownloadProgress[entry.id] ?? 0)
                        .frame(width: 80)
                    Text(viewModel.bitnetDownloadStatus[entry.id] ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if viewModel.isBitNetModelInstalled(entry.id) {
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
            } else {
                Button("Install") {
                    Task { await viewModel.installBitNetModel(modelID: entry.id) }
                }
                .font(.caption)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    }
}
