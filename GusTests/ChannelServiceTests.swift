import XCTest
@testable import Gus

final class ChannelServiceTests: XCTestCase {
    var service: ChannelService!
    var tempDir: URL!
    let channelID = UUID()

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        service = ChannelService(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testPostAndReadMessage() {
        let msg = ChannelMessage(
            id: UUID(), channelID: channelID, senderPersonalityID: "systems-architect",
            senderModelID: "qwen3", recipientPersonalityID: nil,
            messageType: .argument, content: "My proposal is...",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        )
        service.post(message: msg)
        let messages = service.recentMessages(channelID: channelID, count: 10)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.content, "My proposal is...")
    }

    func testDMFiltering() {
        let broadcast = ChannelMessage(
            id: UUID(), channelID: channelID, senderPersonalityID: "ux-designer",
            senderModelID: nil, recipientPersonalityID: nil,
            messageType: .argument, content: "Broadcast",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        )
        let dm = ChannelMessage(
            id: UUID(), channelID: channelID, senderPersonalityID: "security-engineer",
            senderModelID: nil, recipientPersonalityID: "ux-designer",
            messageType: .question, content: "Private question",
            metadata: [:], timestamp: Date(), segmentIndex: 0
        )
        service.post(message: broadcast)
        service.post(message: dm)

        let forUX = service.messagesForAgent(channelID: channelID, personalityID: "ux-designer", count: 10)
        XCTAssertEqual(forUX.count, 2) // sees broadcast + DM to them

        let forArch = service.messagesForAgent(channelID: channelID, personalityID: "systems-architect", count: 10)
        XCTAssertEqual(forArch.count, 1) // sees broadcast only
    }

    func testSegmentRollover() {
        service.maxMessagesPerSegment = 5
        for i in 0..<12 {
            let msg = ChannelMessage(
                id: UUID(), channelID: channelID, senderPersonalityID: "test",
                senderModelID: nil, recipientPersonalityID: nil,
                messageType: .observation, content: "Message \(i)",
                metadata: [:], timestamp: Date(), segmentIndex: 0
            )
            service.post(message: msg)
        }
        let all = service.recentMessages(channelID: channelID, count: 20)
        XCTAssertEqual(all.count, 12)

        // Verify multiple segment files exist
        let files = try! FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(channelID.uuidString.prefix(8).lowercased()) }
        XCTAssertGreaterThan(files.count, 1)
    }

    func testMessagesByType() {
        for type: ChannelMessageType in [.argument, .argument, .rebuttal, .vote] {
            let msg = ChannelMessage(
                id: UUID(), channelID: channelID, senderPersonalityID: "test",
                senderModelID: nil, recipientPersonalityID: nil,
                messageType: type, content: "\(type.rawValue)",
                metadata: [:], timestamp: Date(), segmentIndex: 0
            )
            service.post(message: msg)
        }
        let arguments = service.messages(channelID: channelID, ofType: .argument)
        XCTAssertEqual(arguments.count, 2)
    }
}
