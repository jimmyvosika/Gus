import Foundation

/// Centralized observable settings for the cognitive layer.
/// Replaces scattered UserDefaults reads with a single source of truth.
@Observable
@MainActor
final class CognitiveSettings {
    static let shared = CognitiveSettings()
    
    /// Use cognitive layer for email command processing (feature flag)
    var useCognitiveLayerForEmail: Bool {
        didSet {
            UserDefaults.standard.set(useCognitiveLayerForEmail, forKey: Self.emailCognitiveKey)
            NotificationCenter.default.post(
                name: .emailCognitiveLayerSettingDidChange,
                object: nil,
                userInfo: ["enabled": useCognitiveLayerForEmail]
            )
        }
    }
    
    private static let emailCognitiveKey = "email.useCognitiveLayer"
    
    private init() {
        self.useCognitiveLayerForEmail = UserDefaults.standard.bool(forKey: Self.emailCognitiveKey)
    }
}

extension Notification.Name {
    static let emailCognitiveLayerSettingDidChange = Notification.Name("com.gus.cognitive.emailSettingDidChange")
}
