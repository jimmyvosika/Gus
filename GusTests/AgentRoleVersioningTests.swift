import Testing
import Foundation
@testable import Gus

struct AgentRoleVersioningTests {

    @Test func agentRoleRevertedDiscriminator() {
        let kind = AuditEventKind.agentRoleReverted(slug: "code-surgeon", fromVersion: "v3", toVersion: "v1")
        #expect(kind.discriminator == "agentRoleReverted")
    }
}
