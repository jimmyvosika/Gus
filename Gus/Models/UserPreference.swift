import Foundation
import SwiftData

@Model
final class UserPreference {
    var id: UUID = UUID()
    var category: String = ""      // e.g., "file_naming", "image_format"
    var key: String = ""           // e.g., "cares_about_image_format"
    var value: String = ""         // e.g., "false"
    var confidence: Double = 0.0   // 0.0–1.0
    var source: String = ""        // e.g., "inferred from 3 'I don't care' answers"
    var projectID: UUID?           // nil = global, set = project-specific
    var lastObservedAt: Date = Date()
    var createdAt: Date = Date()
    var isConfirmedByUser: Bool = false  // true after user reviews and confirms

    init(
        category: String,
        key: String,
        value: String,
        confidence: Double = 0.5,
        source: String = "",
        projectID: UUID? = nil
    ) {
        self.id = UUID()
        self.category = category
        self.key = key
        self.value = value
        self.confidence = confidence
        self.source = source
        self.projectID = projectID
        self.lastObservedAt = Date()
        self.createdAt = Date()
    }
}
