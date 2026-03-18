import SwiftUI

struct AIProvidersSettingsPane: View {
    @State private var claudeAPIKey: String = ""
    @State private var openaiAPIKey: String = ""
    @State private var geminiAPIKey: String = ""
    @State private var grokAPIKey: String = ""

    // Model overrides — empty means "use built-in default"
    @AppStorage("llm.model.claude") private var claudeModel: String = ""
    @AppStorage("llm.model.openai") private var openaiModel: String = ""
    @AppStorage("llm.model.gemini") private var geminiModel: String = ""
    @AppStorage("llm.model.grok") private var grokModel: String = ""

    var body: some View {
        Form {
            Section("Claude (Anthropic)") {
                apiKeyField(
                    placeholder: "sk-ant-...",
                    binding: $claudeAPIKey,
                    keychainKey: .claudeAPIKey
                )
                modelField(
                    binding: $claudeModel,
                    provider: .claude
                )
            }

            Section("OpenAI") {
                apiKeyField(
                    placeholder: "sk-...",
                    binding: $openaiAPIKey,
                    keychainKey: .openaiAPIKey
                )
                modelField(
                    binding: $openaiModel,
                    provider: .openai
                )
            }

            Section("Gemini (Google)") {
                apiKeyField(
                    placeholder: "AI...",
                    binding: $geminiAPIKey,
                    keychainKey: .geminiAPIKey
                )
                modelField(
                    binding: $geminiModel,
                    provider: .gemini
                )
            }

            Section("Grok (xAI)") {
                apiKeyField(
                    placeholder: "xai-...",
                    binding: $grokAPIKey,
                    keychainKey: .grokAPIKey
                )
                modelField(
                    binding: $grokModel,
                    provider: .grok
                )
            }

            Section {
                Text("API keys are stored locally in ~/.gus/credentials.json")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Model names can be changed if a provider deprecates a model. Leave blank to use the built-in default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("AI Providers")
        .onAppear { loadKeys() }
    }

    // MARK: - Fields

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

    private func modelField(binding: Binding<String>, provider: LLMProvider) -> some View {
        HStack {
            Text("Model")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .leading)
            TextField(provider.builtInModel, text: binding)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
        }
    }

    // MARK: - Keys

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
