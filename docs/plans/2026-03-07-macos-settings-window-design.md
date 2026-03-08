# macOS Settings Window Design

## Summary

Migrate scattered settings (API keys, overnight config, WhatsApp) from inline views into a proper macOS Settings window accessible via ⌘, from the app menu bar. The app gains Dock presence and a standard "ShyftBlox" app menu.

## Scope

**In scope (global settings only):**
- Overnight execution config (hours, max concurrent, enabled)
- AI provider API keys (Claude, OpenAI, Gemini, Grok)
- WhatsApp integration config (access token, phone number ID, verify token, recipient, enabled)

**Out of scope:**
- Per-project settings (stay in the project window Settings tab)
- Policy rules / trust patterns (stay in Autopilot tab — they're operational, not config)

## Architecture

### SwiftUI Settings Scene

Add a `Settings` scene to `ShyftBloxApp.body`. This makes the app appear in the Dock and adds the standard "ShyftBlox" menu to the menu bar with "Settings…" (⌘,).

```swift
var body: some Scene {
    MenuBarExtra { ... }
    Window("ShyftBlox", id: "main") { ... }
    // ... existing scenes ...

    Settings {
        SettingsView(...)
    }
}
```

### Layout: Sidebar Navigation

`NavigationSplitView` with a left sidebar listing sections and a detail pane on the right.

| Sidebar Item | Icon | Content |
|---|---|---|
| General | `gear` | Overnight execution hours, max concurrent sessions, enabled toggle |
| AI Providers | `brain.head.profile` | API key fields for Claude, OpenAI, Gemini, Grok |
| WhatsApp | `message.fill` | Access token, phone number ID, verify token, recipient number, enabled toggle |

Sidebar width: ~180pt. Detail pane: ~420pt. Window resizes per section.

### SettingsView Structure

```
SettingsView (NavigationSplitView)
├── Sidebar
│   ├── General (gear icon)
│   ├── AI Providers (brain.head.profile icon)
│   └── WhatsApp (message.fill icon)
├── GeneralSettingsPane
│   ├── Overnight Execution toggle
│   ├── Start hour picker (0-23)
│   ├── End hour picker (0-23)
│   └── Max concurrent sessions stepper (1-5)
├── AIProvidersSettingsPane
│   ├── Claude API Key (SecureField + save)
│   ├── OpenAI API Key (SecureField + save)
│   ├── Gemini API Key (SecureField + save)
│   └── Grok API Key (SecureField + save)
└── WhatsAppSettingsPane
    ├── Enabled toggle
    ├── Access Token (SecureField)
    ├── Phone Number ID (TextField)
    ├── Verify Token (TextField)
    └── Recipient Number (TextField)
```

## Data Flow

No storage changes. Settings read/write to existing backing stores:

- **UserDefaults**: `overnight.enabled`, `overnight.startHour`, `overnight.endHour`, `overnight.maxConcurrent`
- **KeychainHelper** (`~/.shyftblox/credentials.json`): All API keys and WhatsApp tokens

The SettingsView creates its own `@State` properties, loads from storage on appear, and saves on change (or via explicit Save buttons for secure fields).

## Cleanup

Remove duplicated settings UI from existing views:

- **WorkGraphView**: Remove LLM Configuration disclosure group (4 API key fields) and overnight settings section. Replace with a "Configure in Settings (⌘,)" text link that opens Settings.
- **AutopilotView**: Remove WhatsApp settings disclosure group. Replace with a "Configure in Settings (⌘,)" text link.
- **WorkGraphViewModel**: Keep API key properties and save methods (SettingsView will use similar pattern, and runtime code still reads keys from KeychainHelper).

## Files

| File | Action |
|---|---|
| `ShyftBloxApp.swift` | Add `Settings { SettingsView(...) }` scene |
| `Views/Settings/SettingsView.swift` | NEW — NavigationSplitView container |
| `Views/Settings/GeneralSettingsPane.swift` | NEW — Overnight config |
| `Views/Settings/AIProvidersSettingsPane.swift` | NEW — API key management |
| `Views/Settings/WhatsAppSettingsPane.swift` | NEW — WhatsApp config |
| `Views/MainWindow/WorkGraphView.swift` | Remove LLM config + overnight settings sections |
| `Views/MainWindow/AutopilotView.swift` | Remove WhatsApp settings section |

## Verification

1. ⌘, opens Settings window from any context
2. Sidebar navigates between 3 panes
3. Saving an API key persists to KeychainHelper and is readable by OvernightScheduler
4. Overnight config changes in Settings are reflected in OvernightScheduler behavior
5. WhatsApp config changes persist and WhatsAppService picks them up
6. Removed sections no longer appear in WorkGraphView / AutopilotView
7. Build succeeds, 294+ tests pass
