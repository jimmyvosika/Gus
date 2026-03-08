# macOS Settings Window Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Move scattered settings (API keys, overnight config, WhatsApp) into a proper macOS Settings window with sidebar navigation, accessible via ⌘,.

**Architecture:** Add a SwiftUI `Settings` scene to `ShyftBloxApp`. Create `SettingsView` with `NavigationSplitView` (sidebar + detail). Three panes reuse existing storage (UserDefaults, KeychainHelper). Remove duplicated settings UI from WorkGraphView and AutopilotView.

**Tech Stack:** SwiftUI Settings scene, NavigationSplitView, @AppStorage, KeychainHelper, existing OvernightScheduler bindings

---

### Task 1: Create SettingsView Container

**Files:**
- Create: `ShyftBlox/Views/Settings/SettingsView.swift`

**Step 1: Create the SettingsView with NavigationSplitView**

```swift
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case aiProviders = "AI Providers"
    case whatsApp = "WhatsApp"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: "gear"
        case .aiProviders: "brain.head.profile"
        case .whatsApp: "message.fill"
        }
    }
}

struct SettingsView: View {
    @State private var selectedSection: SettingsSection = .general
    var overnightScheduler: OvernightScheduler?
    var whatsAppService: WhatsAppService?

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selectedSection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            switch selectedSection {
            case .general:
                GeneralSettingsPane(scheduler: overnightScheduler)
            case .aiProviders:
                AIProvidersSettingsPane()
            case .whatsApp:
                WhatsAppSettingsPane(whatsAppService: whatsAppService)
            }
        }
        .navigationSplitViewColumnWidth(min: 420, ideal: 450, max: 500)
        .frame(minHeight: 400)
    }
}
```

**Step 2: Verify file compiles (won't build yet — panes don't exist)**

No build yet — continue to Task 2.

---

### Task 2: Create GeneralSettingsPane

**Files:**
- Create: `ShyftBlox/Views/Settings/GeneralSettingsPane.swift`

**Step 1: Create the GeneralSettingsPane**

This wraps the existing `OvernightSettingsView` content but adapted for the settings pane context (no `EditorSection` wrapper, uses `Form` instead).

```swift
import SwiftUI

struct GeneralSettingsPane: View {
    @Bindable var scheduler: OvernightScheduler?

    var body: some View {
        Form {
            if let scheduler {
                Section("Overnight Execution") {
                    Toggle("Enable Overnight Execution", isOn: Binding(
                        get: { scheduler.isEnabled },
                        set: { scheduler.isEnabled = $0 }
                    ))

                    if scheduler.isEnabled {
                        Picker("Start Hour", selection: Binding(
                            get: { scheduler.startHour },
                            set: { scheduler.startHour = $0 }
                        )) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }

                        Picker("End Hour", selection: Binding(
                            get: { scheduler.endHour },
                            set: { scheduler.endHour = $0 }
                        )) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(formatHour(hour)).tag(hour)
                            }
                        }

                        Stepper("Max Concurrent Sessions: \(scheduler.maxConcurrentSessions)",
                                value: Binding(
                                    get: { scheduler.maxConcurrentSessions },
                                    set: { scheduler.maxConcurrentSessions = $0 }
                                ), in: 1...5)
                    }
                }

                Section {
                    Text("Auto-execute WorkItems marked with ⚡ during the overnight window. Items run in isolated sessions with stricter policy rules.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Overnight scheduler not available.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }

    private func formatHour(_ hour: Int) -> String {
        let period = hour >= 12 ? "PM" : "AM"
        let displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        return "\(displayHour) \(period)"
    }
}
```

**Step 2: Continue to Task 3 (no build yet)**

---

### Task 3: Create AIProvidersSettingsPane

**Files:**
- Create: `ShyftBlox/Views/Settings/AIProvidersSettingsPane.swift`

**Step 1: Create the AIProvidersSettingsPane**

Replicates the API key fields from WorkGraphView's `llmConfigSection`, but in a `Form` layout.

```swift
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
```

**Step 2: Continue to Task 4 (no build yet)**

---

### Task 4: Create WhatsAppSettingsPane

**Files:**
- Create: `ShyftBlox/Views/Settings/WhatsAppSettingsPane.swift`

**Step 1: Create the WhatsAppSettingsPane**

Adapts the existing `WhatsAppSettingsView` content into a `Form` layout. Removes the `DisclosureGroup` wrapper.

```swift
import SwiftUI

struct WhatsAppSettingsPane: View {
    @State private var accessToken: String = ""
    @State private var phoneNumberID: String = ""
    @State private var verifyToken: String = ""
    @State private var recipientNumber: String = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var saveIndicator: String? = nil
    @State private var testStatus: String? = nil
    @State private var isLoaded: Bool = false
    let whatsAppService: WhatsAppService?

    var body: some View {
        Form {
            Section("Credentials") {
                SecureField("Access Token", text: $accessToken)
                    .textFieldStyle(.roundedBorder)
                TextField("Phone Number ID", text: $phoneNumberID)
                    .textFieldStyle(.roundedBorder)
                SecureField("Verify Token", text: $verifyToken)
                    .textFieldStyle(.roundedBorder)
                TextField("Recipient Number", text: $recipientNumber)
                    .textFieldStyle(.roundedBorder)
            }
            .onChange(of: accessToken) { debounceSave() }
            .onChange(of: phoneNumberID) { debounceSave() }
            .onChange(of: verifyToken) { debounceSave() }
            .onChange(of: recipientNumber) { debounceSave() }

            Section("Status") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(KeychainHelper.isConfigured ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(KeychainHelper.isConfigured ? "Configured" : "Not configured")
                        .font(.callout)

                    Spacer()

                    if let indicator = saveIndicator {
                        Text(indicator)
                            .font(.caption)
                            .foregroundStyle(indicator.contains("✓") ? .green : .red)
                    }
                }

                if let lastSent = whatsAppService?.lastSentAt {
                    Text("Last sent: \(lastSent.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = whatsAppService?.lastError {
                    Text("Error: \(error)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section {
                HStack {
                    Button("Send Test Message") {
                        sendTest()
                    }
                    .disabled(whatsAppService == nil || !KeychainHelper.isConfigured)

                    if let status = testStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(status.contains("Sent") ? .green : .red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("WhatsApp")
        .onAppear { loadCredentials() }
    }

    private func loadCredentials() {
        accessToken = KeychainHelper.load(key: .accessToken) ?? ""
        phoneNumberID = KeychainHelper.load(key: .phoneNumberID) ?? ""
        verifyToken = KeychainHelper.load(key: .verifyToken) ?? ""
        recipientNumber = KeychainHelper.load(key: .recipientNumber) ?? ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            isLoaded = true
        }
    }

    private func debounceSave() {
        guard isLoaded else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            saveCredentials()
        }
    }

    private func saveCredentials() {
        var allSaved = true
        if !accessToken.isEmpty {
            allSaved = KeychainHelper.save(key: .accessToken, value: accessToken) && allSaved
        }
        if !phoneNumberID.isEmpty {
            allSaved = KeychainHelper.save(key: .phoneNumberID, value: phoneNumberID) && allSaved
        }
        if !verifyToken.isEmpty {
            allSaved = KeychainHelper.save(key: .verifyToken, value: verifyToken) && allSaved
        }
        if !recipientNumber.isEmpty {
            allSaved = KeychainHelper.save(key: .recipientNumber, value: recipientNumber) && allSaved
        }
        whatsAppService?.refreshConfiguration()
        saveIndicator = allSaved ? "✓ Saved" : "✗ Save failed"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            saveIndicator = nil
        }
    }

    private func sendTest() {
        guard let service = whatsAppService else { return }
        testStatus = "Sending..."
        Task {
            await service.sendTemplate(name: "hello_world", languageCode: "en_US")
            await MainActor.run {
                testStatus = service.lastError == nil ? "Sent!" : "Failed: \(service.lastError ?? "")"
            }
        }
    }
}
```

**Step 2: Continue to Task 5**

---

### Task 5: Wire Settings Scene into ShyftBloxApp

**Files:**
- Modify: `ShyftBlox/ShyftBloxApp.swift`

**Step 1: Add Settings scene**

After the last `Window("Nudge", ...)` scene closing brace and before the closing of `var body: some Scene`, add:

```swift
        Settings {
            SettingsView(
                overnightScheduler: menuBarViewModel?.overnightScheduler,
                whatsAppService: menuBarViewModel?.whatsAppService
            )
        }
```

**Step 2: Run xcodegen and build**

```bash
xcodegen generate && xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' build
```

Expected: BUILD SUCCEEDED. The app now has a Settings scene.

**Step 3: Run tests**

```bash
xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' test
```

Expected: 294+ tests pass.

**Step 4: Commit**

```bash
git add ShyftBlox/Views/Settings/ ShyftBlox/ShyftBloxApp.swift
git commit -m "feat: add macOS Settings window with sidebar navigation

Three panes: General (overnight config), AI Providers (API keys),
WhatsApp (integration credentials). Accessible via ⌘,."
```

---

### Task 6: Remove Duplicated Settings from WorkGraphView

**Files:**
- Modify: `ShyftBlox/Views/MainWindow/WorkGraphView.swift`

**Step 1: Remove the `llmConfigSection` call and the overnight settings call from the body**

In the `body` or main ScrollView content area, find and remove:
- The line calling `llmConfigSection`
- The block `if let scheduler = viewModel.overnightScheduler { OvernightSettingsView(scheduler: scheduler) }`

Replace both with a single "Configure in Settings" link:

```swift
// Settings link (replaces llmConfigSection and OvernightSettingsView)
HStack {
    Spacer()
    Button {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    } label: {
        Label("Configure AI & Overnight in Settings (⌘,)", systemImage: "gear")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
    .buttonStyle(.plain)
    Spacer()
}
```

**Step 2: Remove the `llmConfigSection` computed property**

Delete the entire `private var llmConfigSection: some View { ... }` computed property (~25 lines).

**Step 3: Remove the `apiKeyRow` helper function**

Delete the entire `private func apiKeyRow(...)` function (~23 lines).

**Step 4: Build and test**

```bash
xcodegen generate && xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' build
xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' test
```

Expected: BUILD SUCCEEDED, 294+ tests pass.

**Step 5: Commit**

```bash
git add ShyftBlox/Views/MainWindow/WorkGraphView.swift
git commit -m "refactor: remove duplicated LLM config and overnight settings from WorkGraphView

Settings are now in the macOS Settings window (⌘,)."
```

---

### Task 7: Remove Duplicated Settings from AutopilotView

**Files:**
- Modify: `ShyftBlox/Views/MainWindow/AutopilotView.swift`

**Step 1: Remove WhatsAppSettingsView from AutopilotView body**

In the `ScrollView` VStack, find and remove:
```swift
WhatsAppSettingsView(whatsAppService: whatsAppService)
```

Replace with a settings link:
```swift
// WhatsApp settings link
HStack {
    Spacer()
    Button {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    } label: {
        Label("Configure WhatsApp in Settings (⌘,)", systemImage: "gear")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
    .buttonStyle(.plain)
    Spacer()
}
```

**Step 2: Remove the `whatsAppService` property if no longer used**

Check if `whatsAppService` is used anywhere else in AutopilotView besides the removed `WhatsAppSettingsView` line. If not, remove the property declaration:
```swift
var whatsAppService: WhatsAppService? = nil
```
And update any callers of `AutopilotView(viewModel:whatsAppService:)` to drop the parameter.

**Step 3: Build and test**

```bash
xcodegen generate && xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' build
xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' test
```

Expected: BUILD SUCCEEDED, 294+ tests pass.

**Step 4: Commit**

```bash
git add ShyftBlox/Views/MainWindow/AutopilotView.swift
git commit -m "refactor: remove duplicated WhatsApp settings from AutopilotView

WhatsApp config is now in the macOS Settings window (⌘,)."
```

---

### Task 8: Delete Old Standalone Settings Views

**Files:**
- Delete: `ShyftBlox/Views/MainWindow/WhatsAppSettingsView.swift`
- Delete: `ShyftBlox/Views/Components/OvernightSettingsView.swift`

**Step 1: Check for other references**

Search for `WhatsAppSettingsView` and `OvernightSettingsView` in the codebase. If they're only referenced from the lines we already removed, delete both files.

**Step 2: Delete the files**

```bash
rm ShyftBlox/Views/MainWindow/WhatsAppSettingsView.swift
rm ShyftBlox/Views/Components/OvernightSettingsView.swift
```

**Step 3: Build and test**

```bash
xcodegen generate && xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' build
xcodebuild -project ShyftBlox.xcodeproj -scheme ShyftBlox -destination 'platform=macOS' test
```

Expected: BUILD SUCCEEDED, 294+ tests pass. If build fails due to lingering references, fix them.

**Step 4: Commit**

```bash
git add -A
git commit -m "cleanup: delete old WhatsAppSettingsView and OvernightSettingsView

These are now replaced by panes in the Settings window."
```

---

## Verification Checklist

1. ⌘, opens Settings window with sidebar (General, AI Providers, WhatsApp)
2. General pane: overnight toggle, hour pickers, concurrent stepper all persist via UserDefaults
3. AI Providers pane: 4 SecureFields save to KeychainHelper, green checkmark shows when configured
4. WhatsApp pane: credentials save, test message works, status indicator shows
5. WorkGraphView no longer shows LLM config or overnight settings sections
6. AutopilotView no longer shows WhatsApp settings section
7. Build succeeds, 294+ tests pass
