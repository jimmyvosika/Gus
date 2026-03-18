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
    // Disk-scanned segment count cache for pagination
    private var segmentCountCache: [UUID: Int] = [:]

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
            segmentCountCache.removeValue(forKey: cid)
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
        let totalSegments = segmentCount(for: channelID)
        guard totalSegments > 0 else { return [] }

        var messages: [ChannelMessage] = []
        var segIndex = totalSegments - 1

        while messages.count < count && segIndex >= 0 {
            let segmentMessages = loadSegment(channelID: channelID, index: segIndex)
            messages = segmentMessages + messages
            segIndex -= 1
        }

        return Array(messages.suffix(count))
    }

    func messages(channelID: UUID, before: Date, limit: Int) -> [ChannelMessage] {
        let totalSegments = segmentCount(for: channelID)
        guard totalSegments > 0 else { return [] }

        var collected: [ChannelMessage] = []
        for segIndex in stride(from: totalSegments - 1, through: 0, by: -1) {
            let segmentMessages = loadSegment(channelID: channelID, index: segIndex)
            let older = segmentMessages.filter { $0.timestamp < before }
            collected.insert(contentsOf: older, at: 0)
            if collected.count >= limit { break }
        }
        return Array(collected.suffix(limit))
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

    // MARK: - Segment Count

    private func segmentCount(for channelID: UUID) -> Int {
        if let cached = segmentCountCache[channelID] { return cached }
        let dir = storageDirectory
        let prefix = "channel-\(channelID.uuidString.prefix(8).lowercased())-seg-"
        var count = 0
        while FileManager.default.fileExists(
            atPath: dir.appending(path: "\(prefix)\(String(format: "%03d", count)).jsonl").path
        ) {
            count += 1
        }
        segmentCountCache[channelID] = count
        return count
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
