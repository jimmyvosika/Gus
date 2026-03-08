import SwiftUI

struct AIProvidersSettingsPane: View {
    @State private var claudeAPIKey: String = ""
    @State private var openaiAPIKey: String = ""
    @State private var geminiAPIKey: String = ""
    @State private var grokAPIKey: String = ""

    var body: some View {
        Form {
            Section("Claude (Anthropic)") {
                apiKeyField(
                    placeholder: "sk-ant-...",
                    binding: $claudeAPIKey,
                    keychainKey: .claudeAPIKey
                )
            }

            Section("OpenAI") {
                apiKeyField(
                    placeholder: "sk-...",
                    binding: $openaiAPIKey,
                    keychainKey: .openaiAPIKey
                )
            }

            Section("Gemini (Google)") {
                apiKeyField(
                    placeholder: "AI...",
                    binding: $geminiAPIKey,
                    keychainKey: .geminiAPIKey
                )
            }

            Section("Grok (xAI)") {
                apiKeyField(
                    placeholder: "xai-...",
                    binding: $grokAPIKey,
                    keychainKey: .grokAPIKey
                )
            }

            Section {
                Text("API keys are stored locally in ~/.shyftblox/credentials.json")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("AI Providers")
        .onAppear { loadKeys() }
    }

    private func apiKeyField(placeholder: String, binding: Binding<String>, keychainKey: KeychainHelper.Key) -> some View {
        HStack {
            SecureField(placeholder, text: binding)
                .textFieldStyle(.roundedBorder)
                .onChange(of: binding.wrappedValue) { _, newValue in
                    saveKey(keychainKey, value: newValue)
                }

            if KeychainHelper.load(key: keychainKey) != nil {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Image(systemName: "xmark.circle")
                    .foregroundStyle(.secondary.opacity(0.5))
            }
        }
    }

    private func loadKeys() {
        claudeAPIKey = KeychainHelper.load(key: .claudeAPIKey) ?? ""
        openaiAPIKey = KeychainHelper.load(key: .openaiAPIKey) ?? ""
        geminiAPIKey = KeychainHelper.load(key: .geminiAPIKey) ?? ""
        grokAPIKey = KeychainHelper.load(key: .grokAPIKey) ?? ""
    }

    private func saveKey(_ key: KeychainHelper.Key, value: String) {
        if value.isEmpty {
            KeychainHelper.delete(key: key)
        } else {
            KeychainHelper.save(key: key, value: value)
        }
    }
}
