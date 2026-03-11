import SwiftUI

struct CredentialManagerPane: View {
    let vault: CredentialVault

    @State private var credentials: [CredentialEntry] = []
    @State private var showAddSheet = false
    @State private var editingCredential: CredentialEntry?
    @State private var errorMessage: String?

    // Add/Edit form state
    @State private var formService = ""
    @State private var formAccount = ""
    @State private var formPassword = ""
    @State private var formURL = ""
    @State private var formLabel = ""
    @State private var formNotes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Credentials")
                    .font(.title2.bold())
                Spacer()
                Button {
                    clearForm()
                    showAddSheet = true
                } label: {
                    Label("Add Credential", systemImage: "plus")
                }
            }

            if credentials.isEmpty {
                ContentUnavailableView(
                    "No Credentials",
                    systemImage: "key",
                    description: Text("Add website credentials for GUS to use during automated tasks.")
                )
            } else {
                Table(credentials) {
                    TableColumn("Service") { cred in
                        Text(cred.service).fontWeight(.medium)
                    }
                    TableColumn("Account") { cred in
                        Text(cred.account)
                    }
                    TableColumn("URL") { cred in
                        Text(cred.url ?? "—").foregroundStyle(.secondary)
                    }
                    TableColumn("Last Used") { cred in
                        if let date = cred.lastUsedAt {
                            Text(date, style: .relative)
                        } else {
                            Text("Never").foregroundStyle(.tertiary)
                        }
                    }
                    TableColumn("") { cred in
                        HStack(spacing: 8) {
                            Button("Edit") {
                                loadForm(from: cred)
                                editingCredential = cred
                                showAddSheet = true
                            }
                            .buttonStyle(.borderless)

                            Button("Delete") {
                                deleteCredential(cred)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                    .width(120)
                }
            }

            if let error = errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
        .padding()
        .onAppear { credentials = vault.list() }
        .sheet(isPresented: $showAddSheet) {
            credentialForm
        }
    }

    @ViewBuilder
    private var credentialForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editingCredential == nil ? "Add Credential" : "Edit Credential")
                .font(.headline)

            TextField("Service (e.g., ups.com)", text: $formService)
                .textFieldStyle(.roundedBorder)
                .disabled(editingCredential != nil)

            TextField("Account / Username", text: $formAccount)
                .textFieldStyle(.roundedBorder)

            SecureField("Password", text: $formPassword)
                .textFieldStyle(.roundedBorder)

            TextField("URL (optional)", text: $formURL)
                .textFieldStyle(.roundedBorder)

            TextField("Label (optional)", text: $formLabel)
                .textFieldStyle(.roundedBorder)

            TextField("Notes (optional)", text: $formNotes)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel") {
                    clearForm()
                    showAddSheet = false
                }
                Button(editingCredential == nil ? "Save" : "Update") {
                    saveCredential()
                }
                .buttonStyle(.borderedProminent)
                .disabled(formService.isEmpty || formAccount.isEmpty || formPassword.isEmpty)
            }
        }
        .padding()
        .frame(width: 400)
    }

    private func saveCredential() {
        do {
            try vault.store(
                service: formService,
                account: formAccount,
                password: formPassword,
                url: formURL.isEmpty ? nil : formURL,
                label: formLabel.isEmpty ? nil : formLabel,
                notes: formNotes.isEmpty ? nil : formNotes
            )
            credentials = vault.list()
            showAddSheet = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCredential(_ cred: CredentialEntry) {
        do {
            try vault.delete(service: cred.service)
            credentials = vault.list()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearForm() {
        formService = ""; formAccount = ""; formPassword = ""
        formURL = ""; formLabel = ""; formNotes = ""
        editingCredential = nil
    }

    private func loadForm(from cred: CredentialEntry) {
        formService = cred.service
        formAccount = cred.account
        formPassword = ""
        formURL = cred.url ?? ""
        formLabel = cred.label ?? ""
        formNotes = cred.notes ?? ""
    }
}
