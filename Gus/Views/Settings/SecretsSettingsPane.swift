import SwiftUI
import SwiftData

struct SecretsSettingsPane: View {
    @Environment(\.modelContext) private var modelContext
    @State private var secrets: [SecretEntry] = []
    @State private var newKey: String = ""
    @State private var newValue: String = ""
    @State private var revealedIDs: Set<UUID> = []

    var body: some View {
        Form {
            Section("System Secrets") {
                ForEach(secrets.filter { $0.projectID == nil }) { secret in
                    secretRow(secret)
                }
                addSecretRow
            }

            Section {
                Text("Secrets are stored in ~/.gus/credentials.json")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Secrets")
        .onAppear { loadSecrets() }
    }

    private func secretRow(_ secret: SecretEntry) -> some View {
        HStack {
            Text(secret.key)
                .font(.body.monospaced())
            Spacer()

            if revealedIDs.contains(secret.id) {
                Text(SecretsStore.loadSecretValue(for: secret.id) ?? "")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                Text("••••••••")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Button(action: { toggleReveal(secret.id) }) {
                Image(systemName: revealedIDs.contains(secret.id) ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)

            Button(action: { deleteSecret(secret) }) {
                Image(systemName: "trash")
                    .foregroundStyle(.red.opacity(0.7))
            }
            .buttonStyle(.borderless)
        }
    }

    private var addSecretRow: some View {
        HStack {
            TextField("Key", text: $newKey)
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
            SecureField("Value", text: $newValue)
                .textFieldStyle(.roundedBorder)
            Button("Add") { addSecret() }
                .disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty || newValue.isEmpty)
        }
    }

    private func loadSecrets() {
        let descriptor = FetchDescriptor<SecretEntry>(sortBy: [SortDescriptor(\.key)])
        secrets = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func addSecret() {
        let key = newKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !newValue.isEmpty else { return }

        let entry = SecretEntry(key: key)
        modelContext.insert(entry)
        try? modelContext.save()
        SecretsStore.saveSecretValue(for: entry.id, value: newValue)

        newKey = ""
        newValue = ""
        loadSecrets()
    }

    private func deleteSecret(_ secret: SecretEntry) {
        SecretsStore.deleteSecretValue(for: secret.id)
        modelContext.delete(secret)
        try? modelContext.save()
        loadSecrets()
    }

    private func toggleReveal(_ id: UUID) {
        if revealedIDs.contains(id) {
            revealedIDs.remove(id)
        } else {
            revealedIDs.insert(id)
        }
    }
}
