import SwiftUI

struct CouncilChannelView: View {
    @Bindable var viewModel: CouncilChannelViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            messageList
            Divider()
            inputBar
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            Label(viewModel.phase.label, systemImage: viewModel.phase.icon)
                .font(.headline)
            if viewModel.phase == .debating {
                Text("Round \(viewModel.roundNumber)/3")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(viewModel.costCents)c")
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())

            HStack(spacing: -6) {
                ForEach(viewModel.assignedPersonalities, id: \.id) { p in
                    Image(systemName: p.category.icon)
                        .font(.caption2)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.quaternary))
                        .help(p.name)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(viewModel.messages) { msg in
                        councilMessageRow(msg)
                            .id(msg.id)
                    }
                }
                .padding()
            }
            .onChange(of: viewModel.messages.count) { _, _ in
                if let last = viewModel.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private func councilMessageRow(_ msg: ChannelMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(colorFor(msg.senderPersonalityID))
                    .frame(width: 8, height: 8)
                Text(msg.senderDisplayName)
                    .font(.caption)
                    .fontWeight(.semibold)
                if let recipient = msg.recipientPersonalityID {
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                    Text(recipient)
                        .font(.caption)
                        .fontWeight(.semibold)
                }
                Text(msg.messageType.rawValue.uppercased())
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                Spacer()
                Text(msg.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text(msg.content)
                .font(.callout)
                .textSelection(.enabled)
        }
        .padding(8)
        .background(backgroundFor(msg), in: RoundedRectangle(cornerRadius: 8))
    }

    private func colorFor(_ personalityID: String?) -> Color {
        guard let id = personalityID else { return .purple }
        let colors: [Color] = [.blue, .green, .orange, .red, .teal, .pink, .indigo, .mint]
        return colors[abs(id.hashValue) % colors.count]
    }

    private func backgroundFor(_ msg: ChannelMessage) -> some ShapeStyle {
        switch msg.messageType {
        case .vote, .consensus:
            return AnyShapeStyle(Color.accentColor.opacity(0.1))
        case .humanDirective:
            return AnyShapeStyle(Color.purple.opacity(0.1))
        default:
            return AnyShapeStyle(Color.primary.opacity(0.03))
        }
    }

    // MARK: - Input

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Message the team...", text: $viewModel.humanInput, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .onSubmit { viewModel.sendHumanDirective() }
            if !viewModel.humanInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Send") { viewModel.sendHumanDirective() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(8)
    }
}
