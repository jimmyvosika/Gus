import Foundation

struct ProjectConfigManifest: Codable {
    var name: String
    var slug: String
    var description: String
    var techStack: [String]
    var skillPackages: [String]
    var exportedAt: Date
    var gusMinVersion: String
}
