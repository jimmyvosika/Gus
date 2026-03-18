import SwiftUI

struct AgentRoleGalleryView: View {
    @Bindable var viewModel: AgentRoleGalleryViewModel
    @State private var selectedRole: AgentRole?
    @State private var editingRole: AgentRole?
    @State private var showDuplicateAlert = false
    @State private var duplicateSlug = ""
    @State private var duplicateSourceRole: AgentRole?

    var body: some View {
        VStack(spacing: 0) {
            // Scope filter
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    scopeButton(label: "All", scope: nil)
                    scopeButton(label: "General", scope: "__general__")
                    ForEach(viewModel.availableScopes, id: \.self) { scope in
                        scopeButton(label: scope.capitalized, scope: scope)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }

            Divider()

            // Category filter tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterButton(label: "All", category: nil)
                    ForEach(RoleCategory.allCases, id: \.self) { cat in
                        filterButton(label: cat.label, category: cat)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }

            Divider()

            // Search
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search roles...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            Divider()

            // Role list
            List(viewModel.filteredRoles) { role in
                AgentRoleCardView(role: role)
                    .onTapGesture {
                        selectedRole = role
                    }
            }
            .listStyle(.inset)
        }
        .sheet(item: $selectedRole) { role in
            AgentRoleDetailSheet(
                role: role,
                versionHistory: viewModel.versionHistory(for: role.slug),
                onEdit: {
                    selectedRole = nil
                    editingRole = role
                },
                onDuplicate: {
                    selectedRole = nil
                    duplicateSourceRole = role
                    duplicateSlug = "\(role.slug)-custom"
                    showDuplicateAlert = true
                },
                onToggleActive: {
                    viewModel.toggleActive(role)
                    selectedRole = nil
                },
                onReset: viewModel.versionHistory(for: role.slug).contains(where: { $0.isBuiltin && $0.versionTag == "v1" }) && !(role.isBuiltin && role.versionTag == "v1") ? {
                    viewModel.resetToBuiltin(role)
                    selectedRole = nil
                } : nil,
                onRevert: { versionToRestore in
                    viewModel.revertToVersion(versionToRestore, auditLedger: nil)
                    selectedRole = nil
                }
            )
        }
        .sheet(item: $editingRole) { role in
            AgentRoleEditorSheet(role: role) { prompt, temp, priorities, constraints in
                viewModel.createNewVersion(
                    of: role,
                    systemPrompt: prompt,
                    temperature: temp,
                    priorities: priorities,
                    negativeConstraints: constraints
                )
            }
        }
        .alert("Duplicate Role", isPresented: $showDuplicateAlert) {
            TextField("New slug", text: $duplicateSlug)
            Button("Duplicate") {
                if let source = duplicateSourceRole {
                    viewModel.duplicateRole(source, newSlug: duplicateSlug)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a unique slug for the duplicated role.")
        }
    }

    @ViewBuilder
    private func filterButton(label: String, category: RoleCategory?) -> some View {
        Button {
            viewModel.selectedCategory = category
        } label: {
            Text(label)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(viewModel.selectedCategory == category ? Color.accentColor.opacity(0.2) : Color.clear)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func scopeButton(label: String, scope: String?) -> some View {
        Button {
            viewModel.selectedScope = scope
        } label: {
            Text(label)
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(viewModel.selectedScope == scope ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
