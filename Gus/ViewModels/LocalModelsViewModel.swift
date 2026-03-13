import Foundation
import os

/// ViewModel for the Local Models settings pane.
///
/// Manages Ollama status checking, model catalog display,
/// installation with progress tracking, and removal.
@Observable
final class LocalModelsViewModel: @unchecked Sendable {
    // MARK: - State

    var ollamaRunning = false
    var isCheckingStatus = false
    var catalog: [ModelCatalogEntry] = ModelCatalogEntry.catalog
    var installedModels: [OllamaService.InstalledModel] = []

    /// Currently downloading model ID → progress (0.0...1.0)
    var downloadProgress: [String: Double] = [:]
    /// Currently downloading model ID → status message
    var downloadStatus: [String: String] = [:]
    /// Any error message to display
    var errorMessage: String?

    // BitNet state
    var bitnetDownloadProgress: [String: Double] = [:]
    var bitnetDownloadStatus: [String: String] = [:]

    // MARK: - Dependencies

    let ollamaService: OllamaService
    var bitNetService: BitNetService?
    var sanityChecker: ModelSanityChecker?
    private let logger = Logger(subsystem: "com.gus", category: "LocalModelsVM")

    init(ollamaService: OllamaService, bitNetService: BitNetService? = nil, sanityChecker: ModelSanityChecker? = nil) {
        self.ollamaService = ollamaService
        self.bitNetService = bitNetService
        self.sanityChecker = sanityChecker
    }

    // MARK: - Status

    @MainActor
    func checkOllamaStatus() async {
        isCheckingStatus = true
        errorMessage = nil
        await ollamaService.checkStatus()
        ollamaRunning = ollamaService.isRunning
        installedModels = ollamaService.installedModels
        isCheckingStatus = false
    }

    // MARK: - Install

    /// Start downloading/installing a model.
    @MainActor
    func install(modelID: String) async {
        guard downloadProgress[modelID] == nil else { return } // Already downloading
        downloadProgress[modelID] = 0.0
        downloadStatus[modelID] = "Starting download..."
        errorMessage = nil

        do {
            try await ollamaService.pull(model: modelID) { [weak self] progress, status in
                Task { @MainActor [weak self] in
                    self?.downloadProgress[modelID] = progress
                    self?.downloadStatus[modelID] = status
                }
            }

            // Download complete
            downloadProgress.removeValue(forKey: modelID)
            downloadStatus.removeValue(forKey: modelID)
            installedModels = ollamaService.installedModels
            logger.info("Successfully installed model: \(modelID)")

            // Auto-run sanity check on newly installed model
            if let checker = sanityChecker {
                _ = await checker.runCheck(modelId: modelID)
            }
        } catch {
            downloadProgress.removeValue(forKey: modelID)
            downloadStatus.removeValue(forKey: modelID)
            errorMessage = "Failed to install \(modelID): \(error.localizedDescription)"
            logger.error("Failed to install model \(modelID): \(error.localizedDescription)")
        }
    }

    // MARK: - Remove

    /// Remove an installed model.
    @MainActor
    func remove(modelID: String) async {
        errorMessage = nil
        do {
            try await ollamaService.delete(model: modelID)
            installedModels = ollamaService.installedModels
            logger.info("Removed model: \(modelID)")
        } catch {
            errorMessage = "Failed to remove \(modelID): \(error.localizedDescription)"
            logger.error("Failed to remove model \(modelID): \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    /// Check if a catalog model is currently installed.
    func isInstalled(_ modelID: String) -> Bool {
        installedModels.contains { $0.name == modelID || $0.name.hasPrefix(modelID + ":") }
    }

    /// Check if a model is currently being downloaded.
    func isDownloading(_ modelID: String) -> Bool {
        downloadProgress[modelID] != nil
    }

    /// Get the installed size for a model, or nil if not installed.
    func installedSize(for modelID: String) -> String? {
        installedModels.first { $0.name == modelID || $0.name.hasPrefix(modelID + ":") }?.displaySize
    }

    // MARK: - Sanity Check

    /// Manually trigger a sanity check for a specific model.
    @MainActor
    func runSanityCheck(modelID: String) async {
        guard let checker = sanityChecker else { return }
        _ = await checker.runCheck(modelId: modelID)
    }

    /// Force-enable a quarantined model so it can be used despite low score.
    @MainActor
    func forceEnableModel(modelID: String) {
        sanityChecker?.forceEnable(modelID)
    }

    // MARK: - BitNet

    @MainActor
    func checkBitNetStatus() async {
        bitNetService?.checkInstallState()
    }

    @MainActor
    func installBitNet() async {
        guard let service = bitNetService else { return }
        errorMessage = nil
        do {
            try await service.install()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    func installBitNetModel(modelID: String) async {
        guard let service = bitNetService else { return }
        guard bitnetDownloadProgress[modelID] == nil else { return }
        bitnetDownloadProgress[modelID] = 0.0
        bitnetDownloadStatus[modelID] = "Starting download..."
        errorMessage = nil

        do {
            try await service.pull(modelID: modelID) { [weak self] progress, status in
                Task { @MainActor [weak self] in
                    self?.bitnetDownloadProgress[modelID] = progress
                    self?.bitnetDownloadStatus[modelID] = status
                }
            }
            bitnetDownloadProgress.removeValue(forKey: modelID)
            bitnetDownloadStatus.removeValue(forKey: modelID)
        } catch {
            bitnetDownloadProgress.removeValue(forKey: modelID)
            bitnetDownloadStatus.removeValue(forKey: modelID)
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    func removeBitNetModel(modelID: String) async {
        guard let service = bitNetService else { return }
        errorMessage = nil
        do {
            try service.delete(modelID: modelID)
        } catch {
            errorMessage = "Failed to remove \(modelID): \(error.localizedDescription)"
        }
    }

    func isBitNetModelInstalled(_ modelID: String) -> Bool {
        bitNetService?.isModelInstalled(modelID) ?? false
    }

    func isBitNetModelDownloading(_ modelID: String) -> Bool {
        bitnetDownloadProgress[modelID] != nil
    }
}
