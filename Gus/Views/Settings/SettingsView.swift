import SwiftUI
import SwiftData

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case aiProviders = "AI Providers"
    case localModels = "Local Models"
    case personalities = "Personalities"
    case agentRoles = "Agent Roles"
    case whatsApp = "WhatsApp"
    case email = "Email"
    case credentials = "Credentials"
    case secrets = "Secrets"
    case costDashboard = "Cost Dashboard"
    case safety = "Safety"
    case budgets = "Budgets"
    case calibration = "Calibration"
    case skills = "Skills"
    case autopilot = "Autopilot"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: "gear"
        case .aiProviders: "brain.head.profile"
        case .localModels: "desktopcomputer"
        case .personalities: "person.3"
        case .agentRoles: "theatermask.and.paintbrush"
        case .whatsApp: "message.fill"
        case .email: "envelope.fill"
        case .credentials: "person.badge.key"
        case .secrets: "key.fill"
        case .costDashboard: "chart.line.uptrend.xyaxis"
        case .safety: "shield.fill"
        case .budgets: "dollarsign.arrow.circlepath"
        case .calibration: "chart.bar.xaxis"
        case .skills: "puzzlepiece.extension"
        case .autopilot: "shield.checkered"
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
    var ollamaService: OllamaService?
    var bitNetService: BitNetService?
    var sanityChecker: ModelSanityChecker?
    var personalityRegistry: PersonalityRegistry?
    var calibrationEngine: PersonalityCalibrationEngine?
    var deadManSwitch: DeadManSwitch?
    var tokenBudgetMonitor: TokenBudgetMonitor?
    var budgetEnforcementService: BudgetEnforcementService?
    var roleCalibrationEngine: RoleCalibrationEngine?
    var skillPackageService: SkillPackageService?
    var policyEngine: PolicyEngine?
    var modelContext: ModelContext?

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
                case .localModels:
                    if let ollamaService {
                        LocalModelsSettingsPane(
                            viewModel: LocalModelsViewModel(
                                ollamaService: ollamaService,
                                bitNetService: bitNetService,
                                sanityChecker: sanityChecker
                            )
                        )
                    } else {
                        Text("Local model service unavailable")
                            .foregroundStyle(.secondary)
                    }
                case .personalities:
                    PersonalitiesSettingsPane(registry: personalityRegistry, calibrationEngine: calibrationEngine)
                case .agentRoles:
                    if let ctx = modelContext {
                        AgentRoleGalleryView(viewModel: AgentRoleGalleryViewModel(modelContext: ctx))
                    } else {
                        Text("Agent roles unavailable")
                            .foregroundStyle(.secondary)
                    }
                case .whatsApp:
                    WhatsAppSettingsPane(whatsAppService: whatsAppService)
                case .email:
                    EmailSettingsPane(oauthService: oauthService)
                case .credentials:
                    CredentialManagerPane(vault: CredentialVault())
                case .secrets:
                    SecretsSettingsPane()
                case .costDashboard:
                    CostDashboardPane()
                case .safety:
                    SafetySettingsPane(deadManSwitch: deadManSwitch, tokenBudgetMonitor: tokenBudgetMonitor)
                case .budgets:
                    BudgetsSettingsPane(
                        budgetEnforcementService: budgetEnforcementService,
                        personalityRegistry: personalityRegistry
                    )
                case .calibration:
                    if let ctx = modelContext {
                        CalibrationSettingsPane(
                            roleCalibrationEngine: roleCalibrationEngine,
                            ollamaService: ollamaService
                        )
                        .modelContext(ctx)
                    }
                case .skills:
                    if let sps = skillPackageService, let ctx = modelContext {
                        SkillsSettingsPane(skillPackageService: sps, modelContext: ctx)
                    } else {
                        Text("Skills unavailable").foregroundStyle(.secondary)
                    }
                case .autopilot:
                    if let ctx = modelContext, let pe = policyEngine {
                        AutopilotView(
                            viewModel: AutopilotViewModel(
                                modelContext: ctx,
                                policyEngine: pe
                            )
                        )
                    } else {
                        Text("Autopilot unavailable").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 420, ideal: 450, max: 500)
        }
        .frame(minHeight: 400)
    }
}
