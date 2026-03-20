import SwiftUI
import SwiftData

struct OtherTabView: View {
    let workbenchVM: WorkbenchViewModel
    let historyVM: HistoryViewModel
    var browserAutomationService: BrowserAutomationService?
    var simulatorAutomationService: SimulatorAutomationService?
    var councilOrchestrator: CouncilOrchestrator?
    var personalityRegistry: PersonalityRegistry?

    @State private var selectedSubTab: String = "workbench"

    private let subTabs: [(id: String, label: String, icon: String)] = [
        ("workbench", "Workbench", "terminal"),
        ("history", "History", "clock"),
        ("webtasks", "Web Tasks", "globe"),
        ("simulator", "Simulator", "iphone"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Sub-tab bar — visually distinct from the main tab bar
            SubTabBar(tabs: subTabs, selectedTab: $selectedSubTab)

            // Content
            Group {
                switch selectedSubTab {
                case "workbench":
                    WorkbenchView(viewModel: workbenchVM)
                case "history":
                    HistoryView(viewModel: historyVM)
                case "webtasks":
                    WebTasksView(automationService: browserAutomationService)
                case "simulator":
                    SimulatorTasksView(automationService: simulatorAutomationService)
                default:
                    WorkbenchView(viewModel: workbenchVM)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Reusable Sub-Tab Bar

struct SubTabBar: View {
    let tabs: [(id: String, label: String, icon: String)]
    @Binding var selectedTab: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.id) { tab in
                let isSelected = selectedTab == tab.id
                Button {
                    selectedTab = tab.id
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 11))
                        Text(tab.label)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}
