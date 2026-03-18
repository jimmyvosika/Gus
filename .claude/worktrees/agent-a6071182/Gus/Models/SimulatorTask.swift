import Foundation
import SwiftData

// MARK: - SimulatorTask Step Definition

enum SimulatorTaskStepType: String, Codable, Sendable, CaseIterable {
    case launchApp
    case tapElement
    case fillField
    case typeText
    case swipe
    case waitForElement
    case assertText
    case screenshot
    case pressButton      // home, lock, volumeUp, volumeDown
    case navigateBack
    case scrollTo
    case waitSeconds
}

enum SelectorType: String, Codable, Sendable {
    case accessibilityId
    case xpath
    case classChain
    case predicate
}

struct SimulatorTaskStep: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var type: SimulatorTaskStepType
    var selector: String = ""
    var selectorType: SelectorType = .accessibilityId
    var value: String = ""
    var timeoutSeconds: Int = 30
    var label: String = ""
}

// MARK: - SimulatorTask Status

enum SimulatorTaskStatus: String, Codable, Sendable {
    case pending
    case running
    case success
    case failed
}

// MARK: - SimulatorTask Model

@Model
final class SimulatorTask {
    var id: UUID = UUID()
    var name: String = ""
    var bundleId: String = ""
    var simulatorDeviceName: String = ""
    var simulatorUDID: String = ""
    var stepsData: Data = Data()
    var credentialService: String = ""
    var screenshotOnFailure: Bool = true
    var maxRetries: Int = 1
    var lastRunAt: Date?
    var lastRunStatusRaw: String = SimulatorTaskStatus.pending.rawValue
    var lastErrorMessage: String = ""
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String = "",
        bundleId: String = "",
        simulatorDeviceName: String = "",
        simulatorUDID: String = "",
        stepsData: Data = Data(),
        credentialService: String = "",
        screenshotOnFailure: Bool = true,
        maxRetries: Int = 1,
        lastRunAt: Date? = nil,
        lastRunStatusRaw: String = SimulatorTaskStatus.pending.rawValue,
        lastErrorMessage: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.bundleId = bundleId
        self.simulatorDeviceName = simulatorDeviceName
        self.simulatorUDID = simulatorUDID
        self.stepsData = stepsData
        self.credentialService = credentialService
        self.screenshotOnFailure = screenshotOnFailure
        self.maxRetries = maxRetries
        self.lastRunAt = lastRunAt
        self.lastRunStatusRaw = lastRunStatusRaw
        self.lastErrorMessage = lastErrorMessage
        self.createdAt = createdAt
    }

    var steps: [SimulatorTaskStep] {
        get { (try? JSONDecoder().decode([SimulatorTaskStep].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var lastRunStatus: SimulatorTaskStatus {
        get { SimulatorTaskStatus(rawValue: lastRunStatusRaw) ?? .pending }
        set { lastRunStatusRaw = newValue.rawValue }
    }
}

// MARK: - SimulatorTask Result

struct SimulatorTaskResult: Sendable {
    var success: Bool
    var screenshotPaths: [String] = []
    var assertions: [AssertionResult] = []
    var errorMessage: String?
    var duration: TimeInterval = 0
}

struct AssertionResult: Sendable, Codable {
    let selector: String
    let expected: String
    let actual: String
    var passed: Bool { expected == actual }
}
