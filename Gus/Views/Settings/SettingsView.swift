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
    @AppStorage("settings.selectedSection") private var selectedSectionRaw: String = SettingsSection.general.rawValue
    var overnightScheduler: OvernightScheduler?
    var whatsAppService: WhatsAppService?

    private var selectedSection: Binding<SettingsSection> {
        Binding(
            get: { SettingsSection(rawValue: selectedSectionRaw) ?? .general },
            set: { selectedSectionRaw = $0.rawValue }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: selectedSection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            Group {
                switch selectedSection.wrappedValue {
                case .general:
                    GeneralSettingsPane(scheduler: overnightScheduler)
                case .aiProviders:
                    AIProvidersSettingsPane()
                case .whatsApp:
                    WhatsAppSettingsPane(whatsAppService: whatsAppService)
                }
            }
            .navigationSplitViewColumnWidth(min: 420, ideal: 450, max: 500)
        }
        .frame(minHeight: 400)
    }
}
