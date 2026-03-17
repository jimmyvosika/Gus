import Foundation

// MARK: - Staffing Plan (stored on ProjectTask)

struct StaffingPlan: Codable, Sendable {
    let assignments: [PhaseAssignment]
    let reasoning: String
    let createdRoleSlugs: [String]
}

struct PhaseAssignment: Codable, Sendable {
    let phase: String
    let roleSlug: String
    let reasoning: String
}

// MARK: - Role Needs (LLM output from need identification)

struct RoleNeeds: Codable, Sendable {
    let existingRoles: [ExistingRoleMatch]
    let newRolesNeeded: [RoleNeed]
    let reasoning: String
}

struct ExistingRoleMatch: Codable, Sendable {
    let slug: String
    let phase: String
    let reasoning: String
}

struct RoleNeed: Codable, Sendable {
    let title: String
    let domain: String
    let description: String
    let suggestedPhases: [String]
    let suggestedTemperature: Double
    let priority: Int
}
