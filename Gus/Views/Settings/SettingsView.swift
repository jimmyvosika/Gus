import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case aiProviders = "AI Providers"
    case whatsApp = "WhatsApp"
    case email = "Email"
    case secrets = "Secrets"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: "gear"
        case .aiProviders: "brain.head.profile"
        case .whatsApp: "message.fill"
        case .email: "envelope.fill"
        case .secrets: "key.fill"
        }
    }
}

struct SettingsView: View {
    @AppStorage("settings.selectedSection") private var selectedSectionRaw: String = SettingsSection.general.rawValue
    var agentScheduler: AgentScheduler?
    var whatsAppService: WhatsAppService?
    var oauthService: OAuthService?
    var idleDetectionService: IdleDetectionService?
    var calendarService: CalendarService?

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
                    GeneralSettingsPane(
                        scheduler: agentScheduler,
                        idleDetectionService: idleDetectionService,
                        calendarService: calendarService
                    )
                case .aiProviders:
                    AIProvidersSettingsPane()
                case .whatsApp:
                    WhatsAppSettingsPane(whatsAppService: whatsAppService)
                case .email:
                    EmailSettingsPane(oauthService: oauthService)
                case .secrets:
                    SecretsSettingsPane()
                }
            }
            .navigationSplitViewColumnWidth(min: 420, ideal: 450, max: 500)
        }
        .frame(minHeight: 400)
    }
}
