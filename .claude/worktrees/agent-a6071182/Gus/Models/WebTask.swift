import Foundation
import SwiftData

// MARK: - WebTask Step Definition

enum WebTaskStepType: String, Codable, Sendable {
    case navigate
    case fillUsername
    case fillPassword
    case click
    case waitForSelector
    case waitForText
    case waitSeconds
    case download
    case screenshot
    case extractText
}

struct WebTaskStep: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var type: WebTaskStepType
    var selector: String = ""
    var value: String = ""
    var timeoutSeconds: Int = 10
    var label: String = ""
}

// MARK: - WebTask Status

enum WebTaskStatus: String, Codable, Sendable {
    case pending
    case running
    case success
    case failed
    case needsAuth
}

// MARK: - WebTask Model

@Model
final class WebTask {
    var id: UUID = UUID()
    var name: String = ""
    var url: String = ""
    var credentialService: String = ""
    var stepsData: Data = Data()
    var cronExpression: String = ""
    var downloadPath: String = ""
    var isEnabled: Bool = true
    var lastRunAt: Date?
    var lastRunStatusRaw: String = WebTaskStatus.pending.rawValue
    var lastErrorMessage: String = ""
    var screenshotOnFailure: Bool = true
    var maxRetries: Int = 1
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String = "",
        url: String = "",
        credentialService: String = "",
        stepsData: Data = Data(),
        cronExpression: String = "",
        downloadPath: String = "",
        isEnabled: Bool = true,
        lastRunAt: Date? = nil,
        lastRunStatusRaw: String = WebTaskStatus.pending.rawValue,
        lastErrorMessage: String = "",
        screenshotOnFailure: Bool = true,
        maxRetries: Int = 1,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.credentialService = credentialService
        self.stepsData = stepsData
        self.cronExpression = cronExpression
        self.downloadPath = downloadPath
        self.isEnabled = isEnabled
        self.lastRunAt = lastRunAt
        self.lastRunStatusRaw = lastRunStatusRaw
        self.lastErrorMessage = lastErrorMessage
        self.screenshotOnFailure = screenshotOnFailure
        self.maxRetries = maxRetries
        self.createdAt = createdAt
    }

    var steps: [WebTaskStep] {
        get { (try? JSONDecoder().decode([WebTaskStep].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var lastRunStatus: WebTaskStatus {
        get { WebTaskStatus(rawValue: lastRunStatusRaw) ?? .pending }
        set { lastRunStatusRaw = newValue.rawValue }
    }
}

// MARK: - WebTask Result

struct WebTaskResult: Sendable {
    var success: Bool
    var downloadedFiles: [String] = []
    var extractedData: [String: String] = [:]
    var screenshotPaths: [String] = []
    var errorMessage: String?
    var duration: TimeInterval = 0
}
