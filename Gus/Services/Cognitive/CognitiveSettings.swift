import Foundation

/// Centralized observable settings for the cognitive layer.
/// Replaces scattered UserDefaults reads with a single source of truth.
@Observable
@MainActor
final class CognitiveSettings {
    static let shared = CognitiveSettings()
    
    /// Use cognitive layer for email command processing (feature flag)
    var useCognitiveLayerForEmail: Bool {
        get {
            UserDefaults.standard.bool(forKey: "email.useCognitiveLayer")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "email.useCognitiveLayer")
        }
    }
    
    private init() {
        // Singleton - use shared instance
    }
}
