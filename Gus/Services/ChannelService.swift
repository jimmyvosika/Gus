import Foundation
import os

@Observable
final class ChannelService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "ChannelService")
    private let storageDirectory: URL
    var maxMessagesPerSegment: Int = 1000

    // In-memory cache: channelID -> current segment messages
    private var currentSegments: [UUID: [ChannelMessage]] = [:]
    private var segmentCounts: [UUID: Int] = [:]

    init(storageDirectory: URL? = nil) {
        let dir = storageDirectory ?? Self.defaultDirectory
        self.storageDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "GUS/channels")
    }

    // MARK: - Post

    func post(message: ChannelMessage) {
        let cid = message.channelID
        var messages = currentSegments[cid] ?? loadCurrentSegment(channelID: cid)

        // Check rollover
        if messages.count >= maxMessagesPerSegment {
            let segIdx = segmentCounts[cid] ?? 0
            segmentCounts[cid] = segIdx + 1
            messages = []
        }

        let msg = ChannelMessage(
            id: message.id, channelID: message.channelID,
            senderPersonalityID: message.senderPersonalityID, senderModelID: message.senderModelID,
            recipientPersonalityID: message.recipientPersonalityID, messageType: message.messageType,
            content: message.content, metadata: message.metadata, timestamp: message.timestamp,
            segmentIndex: segmentCounts[cid] ?? 0
        )
        messages.append(msg)
        currentSegments[cid] = messages
        appendToFile(message: msg)
    }

    // MARK: - Read

    func recentMessages(channelID: UUID, count: Int) -> [ChannelMessage] {
        let all = allMessages(channelID: channelID)
        return Array(all.suffix(count))
    }

    func messagesForAgent(channelID: UUID, personalityID: String, count: Int) -> [ChannelMessage] {
        let all = allMessages(channelID: channelID)
        let filtered = all.filter { msg in
            msg.isBroadcast || msg.recipientPersonalityID == personalityID || msg.senderPersonalityID == personalityID
        }
        return Array(filtered.suffix(count))
    }

    func messages(channelID: UUID, ofType type: ChannelMessageType) -> [ChannelMessage] {
        allMessages(channelID: channelID).filter { $0.messageType == type }
    }

    // MARK: - File I/O

    private func segmentFilename(channelID: UUID, index: Int) -> String {
        let short = channelID.uuidString.prefix(8).lowercased()
        return "channel-\(short)-seg-\(String(format: "%03d", index)).jsonl"
    }

    private func appendToFile(message: ChannelMessage) {
        let segIdx = segmentCounts[message.channelID] ?? 0
        let filename = segmentFilename(channelID: message.channelID, index: segIdx)
        let fileURL = storageDirectory.appending(path: filename)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(message),
              let line = String(data: data, encoding: .utf8) else { return }
        let lineData = (line + "\n").data(using: .utf8)!
        if FileManager.default.fileExists(atPath: fileURL.path) {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(lineData)
                handle.closeFile()
            }
        } else {
            try? lineData.write(to: fileURL)
        }
    }

    private func loadCurrentSegment(channelID: UUID) -> [ChannelMessage] {
        let segIdx = segmentCounts[channelID] ?? 0
        return loadSegment(channelID: channelID, index: segIdx)
    }

    private func loadSegment(channelID: UUID, index: Int) -> [ChannelMessage] {
        let filename = segmentFilename(channelID: channelID, index: index)
        let fileURL = storageDirectory.appending(path: filename)
        guard let data = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: "\n").compactMap { line in
            try? decoder.decode(ChannelMessage.self, from: Data(line.utf8))
        }
    }

    private func allMessages(channelID: UUID) -> [ChannelMessage] {
        let maxSeg = segmentCounts[channelID] ?? 0
        var all: [ChannelMessage] = []
        for i in 0...maxSeg {
            all.append(contentsOf: loadSegment(channelID: channelID, index: i))
        }
        return all.sorted { $0.timestamp < $1.timestamp }
    }
}
