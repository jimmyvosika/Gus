import Testing
import Foundation
import SwiftData
@testable import Gus

struct AgentRoleVersioningTests {

    @Test func agentRoleRevertedDiscriminator() {
        let kind = AuditEventKind.agentRoleReverted(slug: "code-surgeon", fromVersion: "v3", toVersion: "v1")
        #expect(kind.discriminator == "agentRoleReverted")
    }

    @Test func diffSummaryDetectsPromptChange() {
        let old = AgentRole(); old.systemPrompt = "You are A"; old.promptHash = AgentRole.computePromptHash(for: "You are A"); old.temperature = 0.5; old.category = "review"
        let new = AgentRole(); new.systemPrompt = "You are B"; new.promptHash = AgentRole.computePromptHash(for: "You are B"); new.temperature = 0.5; new.category = "review"
        let vm = AgentRoleGalleryViewModel.__testMake()
        let changes = vm.diffSummary(old: old, new: new)
        #expect(changes.contains("System prompt changed"))
        #expect(!changes.contains(where: { $0.contains("Temperature") }))
    }

    @Test func diffSummaryDetectsTemperatureChange() {
        let old = AgentRole(); old.systemPrompt = "X"; old.promptHash = AgentRole.computePromptHash(for: "X"); old.temperature = 0.5; old.category = "review"
        let new = AgentRole(); new.systemPrompt = "X"; new.promptHash = AgentRole.computePromptHash(for: "X"); new.temperature = 0.8; new.category = "review"
        let vm = AgentRoleGalleryViewModel.__testMake()
        let changes = vm.diffSummary(old: old, new: new)
        #expect(changes.contains(where: { $0.contains("Temperature") }))
    }

    @Test func diffSummaryNoChanges() {
        let r = AgentRole(); r.systemPrompt = "X"; r.promptHash = AgentRole.computePromptHash(for: "X"); r.temperature = 0.7; r.category = "review"
        let vm = AgentRoleGalleryViewModel.__testMake()
        let changes = vm.diffSummary(old: r, new: r)
        #expect(changes == ["No field changes (metadata only)"])
    }

    @Test func revertActivatesOldVersion() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: AgentRole.self, configurations: config)
        let ctx = ModelContext(container)

        let v1 = AgentRole(); v1.slug = "test-role"; v1.versionTag = "v1"; v1.isActive = false; v1.systemPrompt = "Old"
        v1.promptHash = AgentRole.computePromptHash(for: "Old")
        let v2 = AgentRole(); v2.slug = "test-role"; v2.versionTag = "v2"; v2.isActive = true; v2.systemPrompt = "New"
        v2.promptHash = AgentRole.computePromptHash(for: "New")
        ctx.insert(v1); ctx.insert(v2)
        try ctx.save()

        let vm = AgentRoleGalleryViewModel(modelContext: ctx)
        vm.revertToVersion(v1, auditLedger: nil)

        let versions = vm.versionHistory(for: "test-role")
        let active = versions.filter { $0.isActive }
        #expect(active.count == 1)
        #expect(active.first?.versionTag == "v1")
    }
}
