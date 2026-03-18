import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SkillsSettingsPane: View {
    let skillPackageService: SkillPackageService
    let modelContext: ModelContext

    @State private var installedPackages: [SkillPackageManifest] = []

    // Import state
    @State private var showImportPicker = false
    @State private var showImportPreview = false
    @State private var importURL: URL? = nil
    @State private var importResult: ImportResult? = nil
    @State private var collisionStrategy: CollisionStrategy = .skip
    @State private var isImporting = false
    @State private var importError: String? = nil
    @State private var isDropTargeted = false

    // Export state
    @State private var showExportSheet = false
    @State private var exportableRoles: [AgentRole] = []
    @State private var selectedExportSlugs: Set<String> = []
    @State private var exportName: String = ""
    @State private var exportDescription: String = ""
    @State private var exportIncludePrompts: Bool = true
    @State private var isExporting: Bool = false
    @State private var exportedURL: URL? = nil
    @State private var exportError: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                Text("Skills")
                    .font(.title2.bold())
                Spacer()
                Button {
                    loadExportableRoles()
                    exportedURL = nil
                    exportError = nil
                    showExportSheet = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)

                Button {
                    showImportPicker = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }
            .padding()

            Divider()

            if installedPackages.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No skill packages installed")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("Import a .zip or folder containing a skill.json manifest.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(installedPackages) { package in
                        packageRow(package)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            // Drag-and-drop zone
            HStack {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text("Drag a skill package (.zip or folder) here to import")
                    .font(.caption)
                    .foregroundStyle(isDropTargeted ? .primary : .secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(isDropTargeted ? Color.accentColor.opacity(0.1) : Color.clear)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
                return true
            }
        }
        .task { await loadPackages() }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.zip, .folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                importURL = url
                importResult = nil
                importError = nil
                showImportPreview = true
            }
        }
        .sheet(isPresented: $showImportPreview) {
            importPreviewSheet
        }
        .sheet(isPresented: $showExportSheet) {
            exportSheet
        }
    }

    // MARK: - Package Row

    @ViewBuilder
    private func packageRow(_ package: SkillPackageManifest) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(package.name).font(.headline)
                HStack(spacing: 8) {
                    Text("v\(package.version)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Text("\(package.roles.count) roles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let scope = package.projectScope {
                        Text(scope)
                            .font(.caption2)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.blue.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                Text(package.description)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button(role: .destructive) {
                Task {
                    try? await skillPackageService.deletePackage(named: package.name)
                    await loadPackages()
                }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Import Preview Sheet

    @ViewBuilder
    private var importPreviewSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Import Skill Package").font(.title3.bold())
                Spacer()
                Button("Cancel") {
                    showImportPreview = false
                    importResult = nil
                }
            }
            .padding()
            Divider()

            VStack(alignment: .leading, spacing: 16) {
                if let url = importURL {
                    Text("From: \(url.lastPathComponent)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }

                Text("If imported roles already exist:").font(.subheadline.bold())

                Picker("Collision strategy", selection: $collisionStrategy) {
                    ForEach(CollisionStrategy.allCases) { strategy in
                        Text(strategy.label).tag(strategy)
                    }
                }
                .pickerStyle(.radioGroup)

                if let result = importResult {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Import complete").font(.headline)
                        Text("✓ \(result.rolesImported) roles imported")
                        if result.rolesSkipped > 0 { Text("⊘ \(result.rolesSkipped) skipped") }
                        if result.rolesReplaced > 0 { Text("↺ \(result.rolesReplaced) replaced") }
                        if result.testPromptsImported > 0 { Text("✓ \(result.testPromptsImported) test prompts") }
                        ForEach(result.warnings, id: \.self) { w in
                            Text("⚠ \(w)").foregroundStyle(.orange)
                        }
                    }
                    .font(.subheadline)
                }
                if let err = importError {
                    Text("Error: \(err)").foregroundStyle(.red).font(.subheadline)
                }
            }
            .padding()

            Spacer()

            HStack {
                Spacer()
                if importResult == nil {
                    Button("Import") { performImport() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isImporting || importURL == nil)
                } else {
                    Button("Done") {
                        showImportPreview = false
                        importResult = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .frame(width: 420, height: 380)
    }

    // MARK: - Export Sheet

    @ViewBuilder
    private var exportSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Export Skill Package").font(.title3.bold())
                Spacer()
                Button("Cancel") {
                    showExportSheet = false
                    exportedURL = nil
                    exportError = nil
                }
            }
            .padding()
            Divider()

            if let url = exportedURL {
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                    Text("Exported!").font(.headline)
                    Text(url.path)
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack {
                        Button("Show in Finder") {
                            NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
                        }
                        Button("Done") { showExportSheet = false; exportedURL = nil }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Package Name", text: $exportName)
                            .textFieldStyle(.roundedBorder)
                        TextField("Description", text: $exportDescription)
                            .textFieldStyle(.roundedBorder)
                        Toggle("Include calibration test prompts", isOn: $exportIncludePrompts)

                        Divider()

                        Text("Select Roles (\(selectedExportSlugs.count) selected)")
                            .font(.subheadline.bold())

                        ForEach(exportableRoles, id: \.id) { role in
                            HStack {
                                Toggle("", isOn: Binding(
                                    get: { selectedExportSlugs.contains(role.slug) },
                                    set: { if $0 { selectedExportSlugs.insert(role.slug) } else { selectedExportSlugs.remove(role.slug) } }
                                ))
                                .labelsHidden()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(role.name).font(.subheadline)
                                    Text(role.slug).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let scope = role.projectScope {
                                    Text(scope).font(.caption2).foregroundStyle(.blue)
                                }
                            }
                        }

                        if let err = exportError {
                            Text("Error: \(err)").foregroundStyle(.red).font(.caption)
                        }
                    }
                    .padding()
                }
                Divider()
                HStack {
                    Spacer()
                    Button("Export") { performExport() }
                        .buttonStyle(.borderedProminent)
                        .disabled(exportName.isEmpty || selectedExportSlugs.isEmpty || isExporting)
                }
                .padding()
            }
        }
        .frame(width: 440, height: 520)
    }

    // MARK: - Actions

    private func loadPackages() async {
        installedPackages = await skillPackageService.installedPackages()
    }

    private func loadExportableRoles() {
        let descriptor = FetchDescriptor<AgentRole>(
            predicate: #Predicate<AgentRole> { $0.isActive == true },
            sortBy: [SortDescriptor(\.name)]
        )
        exportableRoles = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func performImport() {
        guard let url = importURL else { return }
        isImporting = true
        importError = nil
        Task {
            do {
                let result = try await skillPackageService.importSkillPackage(from: url, collisionStrategy: collisionStrategy)
                importResult = result
                await loadPackages()
            } catch {
                importError = error.localizedDescription
            }
            isImporting = false
        }
    }

    private func performExport() {
        isExporting = true
        exportError = nil
        Task {
            do {
                let url = try await skillPackageService.exportSkillPackage(
                    roleSlugs: Array(selectedExportSlugs),
                    name: exportName,
                    description: exportDescription,
                    includeTestPrompts: exportIncludePrompts
                )
                exportedURL = url
                await loadPackages()
            } catch {
                exportError = error.localizedDescription
            }
            isExporting = false
        }
    }

    private func handleDrop(providers: [NSItemProvider]) {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                DispatchQueue.main.async {
                    self.importURL = url
                    self.importResult = nil
                    self.importError = nil
                    self.showImportPreview = true
                }
            }
        }
    }
}
