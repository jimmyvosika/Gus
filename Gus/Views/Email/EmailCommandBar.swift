// Gus/Views/Email/EmailCommandBar.swift
import SwiftUI

struct EmailCommandBar: View {
    @Bindable var viewModel: EmailCommandBarViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Inline response area — only shown when there's something to display
            if let resp = viewModel.response {
                responseArea(resp)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            inputRow

            if !viewModel.commandScopeSummary.isEmpty {
                scopePresentationRow
            }

            if let continuityNote = viewModel.postCommandContinuityNote {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.accentColor.opacity(0.7))
                    Text(continuityNote)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let resultCtx = viewModel.lastCommandResultContext {
                HStack(spacing: 6) {
                    Image(systemName: resultCtx.succeeded ? "checkmark.circle.fill" : "minus.circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(resultCtx.succeeded ? Color.accentColor.opacity(0.7) : Color.secondary)
                    Text(resultCtx.inlineLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        viewModel.clearCommandResultContext()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !viewModel.commandScopeFootnote.isEmpty {
                Text(viewModel.commandScopeFootnote)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.separator, lineWidth: 0.5))
        .overlay(alignment: .bottomTrailing) {
            if let msg = viewModel.toastMessage {
                toastView(message: msg)
                    .padding()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.response != nil)
        .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
        .animation(.easeInOut(duration: 0.15), value: viewModel.commandScopeFootnote)
        .animation(.easeInOut(duration: 0.15), value: viewModel.commandScopeSummary)
        .animation(.easeInOut(duration: 0.2), value: viewModel.postCommandContinuityNote)
        .animation(.easeInOut(duration: 0.2), value: viewModel.lastCommandResultContext)
    }

    // MARK: - Input Row

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            contextChip
            TextField(viewModel.dynamicPlaceholder, text: $viewModel.inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...5)
                .onSubmit { viewModel.submit() }
            // Activity log toggle
            Button {
                withAnimation { viewModel.showLogPanel.toggle() }
            } label: {
                Image(systemName: viewModel.showLogPanel ? "clock.fill" : "clock")
                    .font(.system(size: 14))
                    .foregroundStyle(viewModel.showLogPanel ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help("Activity Log")
            
            // Decision Records inspector (only when cognitive layer is enabled)
            if viewModel.useCognitiveLayer {
                Button {
                    viewModel.showDecisionRecordInspector = true
                } label: {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("Decision Records")
            }
            if viewModel.isProcessing {
                ProgressView().scaleEffect(0.7)
            } else {
                Button(action: viewModel.submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(viewModel.inputText.isEmpty ? Color.secondary.opacity(0.3) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.inputText.isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var contextChip: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .font(.system(size: 10))
            Text(chipLabel)
                .font(.system(size: 11))

            // X button to clear selected email context (single-message only; multi-select clears from the list)
            if viewModel.selectedEmailSender != nil, viewModel.multiSelectMessageCount <= 1 {
                Button {
                    viewModel.selectedEmailSender = nil
                    viewModel.selectedEmailID = nil
                    viewModel.selectedEmailSubject = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: Capsule())
    }

    private var scopePresentationRow: some View {
        HStack(spacing: 6) {
            scopeTargetModeBadge
            Text("·")
                .font(.system(size: 10))
                .foregroundStyle(.quaternary)
            Text(viewModel.commandScopeDetail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    private var scopeTargetModeBadge: some View {
        let mode = viewModel.currentTargetMode
        return HStack(spacing: 4) {
            Image(systemName: mode.iconName)
                .font(.system(size: 9))
                .foregroundStyle(scopeTargetModeAccent)
            Text(viewModel.scopeTruthLabel)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(scopeTargetModeAccent.opacity(0.08), in: Capsule())
        .accessibilityLabel(mode.accessibilityDescription)
    }

    private var scopeTargetModeAccent: Color {
        switch viewModel.currentTargetMode {
        case .activeMessage: return .blue
        case .multiSelection: return .orange
        case .visibleList: return .secondary
        }
    }

    private var chipLabel: String {
        var parts = [viewModel.currentFolderName]
        if viewModel.multiSelectMessageCount > 1 {
            parts.append("\(viewModel.multiSelectMessageCount) selected")
        } else if let sender = viewModel.selectedEmailSender {
            parts.append(sender)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Response Area

    @ViewBuilder
    private func responseArea(_ resp: EmailCommandResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ActionAttributionChips(
                            sourceLabel: viewModel.lastRouteType == .manual ? "User" : "AI",
                            sourceIcon: viewModel.lastRouteType == .manual ? "person.fill" : "sparkles",
                            routeLabel: viewModel.lastRouteType.rawValue.capitalized
                        )
                        Text("\(viewModel.confidenceBandLabel) confidence (\(Int(viewModel.lastConfidence * 100))%)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    if !viewModel.activeAccountDisplayName.isEmpty {
                        Label(viewModel.activeAccountDisplayName, systemImage: "at")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Text(resp.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Clarify: tap-to-answer options
                    if let question = resp.followUpQuestion {
                        let intents = resp.intents
                        if case .clarify(_, let options) = intents.first, !options.isEmpty {
                            clarifyOptions(question: question, options: options)
                        }
                    }

                    // Confirm mode: show action breakdown + confirm button
                    if viewModel.confirmBeforeActing && resp.followUpQuestion == nil {
                        let affectedIDs = EmailCommandBarViewModel.affectedIDs(for: resp.intents)
                        let previewLines = EmailCommandBarViewModel.previewLines(for: resp.intents)
                        let affectedItems = viewModel.visibleEmails.filter { affectedIDs.contains($0.id) }
                        VStack(alignment: .leading, spacing: 6) {
                            if !previewLines.isEmpty {
                                Text("Planned actions")
                                    .font(.system(size: 11, weight: .semibold))
                                ForEach(Array(previewLines.enumerated()), id: \.offset) { _, line in
                                    Label(line.text, systemImage: line.isDestructive ? "exclamationmark.triangle.fill" : "checkmark.circle")
                                        .font(.system(size: 11))
                                        .foregroundStyle(line.isDestructive ? Color.orange : .secondary)
                                }
                            }
                            if !affectedItems.isEmpty {
                                Text("Affected messages")
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.top, 2)
                                ForEach(affectedItems.prefix(5), id: \.id) { item in
                                    Text("• \(item.sender): \(item.subject)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if affectedItems.count > 5 {
                                    Text("+\(affectedItems.count - 5) more")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            if previewLines.contains(where: \.isDestructive) {
                                Text("This includes destructive actions and may not be reversible.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(8)
                        .background(.quaternary.opacity(0.35))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        HStack(spacing: 8) {
                            Button("Do it") { viewModel.confirmAndExecute() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            Button("Adjust") {
                                viewModel.inputText = "Adjust: \(resp.summary)"
                                viewModel.response = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button("Cancel") { viewModel.response = nil }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }

                    // Log link for history queries
                    if let _ = resp.ledgerAnswer, !resp.ledgerRecordIDs.isEmpty {
                        Button("See \(resp.ledgerRecordIDs.count) entry(s) in log →") {
                            viewModel.showLogPanel = true
                        }
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                    }
                }

                Spacer(minLength: 4)

                // Dismiss button — always visible so user can clear the response
                Button {
                    withAnimation { viewModel.response = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    @ViewBuilder
    private func clarifyOptions(question: String, options: [String]) -> some View {
        EmailCommandFlowLayout(spacing: 6) {
            ForEach(options, id: \.self) { option in
                Button(option) {
                    viewModel.inputText = option
                    viewModel.submit()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.system(size: 11.5))
            }
        }
    }

    // MARK: - Toast

    private func toastView(message: String) -> some View {
        let showClarityDetail = viewModel.postActionClarityHint != nil
            && message != "Undone."
            && message != "Activity log cleared."
        let outcome = viewModel.postActionClarityHint?.outcome
        let toastBorder = toastOutcomeBorder(outcome)
        let toastIcon = toastOutcomeIcon(outcome)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: toastIcon.name)
                    .font(.system(size: 14))
                    .foregroundStyle(toastIcon.color)
                    .frame(width: 20, alignment: .top)
                VStack(alignment: .leading, spacing: 4) {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if showClarityDetail, let detail = viewModel.postActionClarityHint?.detail {
                        Text(detail)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .lineLimit(4)
                    }
                }
                Spacer(minLength: 8)
                Button(action: viewModel.dismissToast) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                Button("Activity log") {
                    withAnimation { viewModel.showLogPanel = true }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.system(size: 11))
                if let _ = viewModel.lastTraceDecisionRecordID, viewModel.useCognitiveLayer {
                    Button("Decision trace") {
                        withAnimation { viewModel.showDecisionRecordInspector = true }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .font(.system(size: 11))
                }
                if viewModel.pendingUndoRecordID != nil {
                    Button("Undo") { viewModel.undo() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.system(size: 11))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(toastBorder.color, lineWidth: toastBorder.lineWidth)
        )
        .frame(maxWidth: 400)
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .task(id: message) {
            try? await Task.sleep(for: .seconds(8))
            withAnimation { viewModel.dismissToast() }
        }
    }

    private func toastOutcomeBorder(_ outcome: EmailPostActionClarityHint.Outcome?) -> (color: Color, lineWidth: CGFloat) {
        guard let outcome else { return (Color.secondary.opacity(0.35), 0.5) }
        switch outcome {
        case .success: return (Color.accentColor.opacity(0.55), 1)
        case .noChange: return (Color.secondary.opacity(0.5), 1)
        case .partial, .blocked: return (Color.orange.opacity(0.65), 1)
        }
    }

    private func toastOutcomeIcon(_ outcome: EmailPostActionClarityHint.Outcome?) -> (name: String, color: Color) {
        guard let outcome else { return ("bell.fill", Color.secondary) }
        switch outcome {
        case .success: return ("checkmark.circle.fill", Color.accentColor)
        case .noChange: return ("minus.circle.fill", Color.secondary)
        case .partial: return ("exclamationmark.triangle.fill", Color.orange)
        case .blocked: return ("hand.raised.fill", Color.orange)
        }
    }
}

// Simple flow layout for clarify options
// Renamed to EmailCommandFlowLayout to avoid potential name conflicts
struct EmailCommandFlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 { y += rowH + spacing; x = 0; rowH = 0 }
            rowH = max(rowH, size.height)
            x += size.width + spacing
        }
        return CGSize(width: maxWidth, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowH = max(rowH, size.height)
            x += size.width + spacing
        }
    }
}
