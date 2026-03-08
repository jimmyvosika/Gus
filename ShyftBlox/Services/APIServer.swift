import Foundation
import Network
import SwiftData
import os

/// Local HTTP API server for agent integration.
/// Listens on 127.0.0.1:19820 (with fallback ports) and authenticates via Bearer token.
/// Uses its own ModelContext from the shared ModelContainer for Swift 6 concurrency safety.
final class APIServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.shyftblox.api", qos: .userInitiated)
    private let container: ModelContainer
    private let token: String
    private(set) var port: UInt16 = 0
    private(set) var isRunning: Bool = false
    var workbenchManager: WorkbenchManager?
    var workGraphService: WorkGraphService?
    var overnightScheduler: OvernightScheduler?

    private let logger = Logger(subsystem: "com.shyftblox", category: "APIServer")

    init(container: ModelContainer) {
        self.container = container
        self.token = Self.loadOrCreateToken()
    }

    // MARK: - Token Management

    private static let tokenDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".shyftblox")
    private static let tokenFile = tokenDir.appendingPathComponent("api-token")
    private static let portFile = tokenDir.appendingPathComponent("api-port")

    private static func loadOrCreateToken() -> String {
        let fm = FileManager.default

        // Ensure directory exists
        try? fm.createDirectory(at: tokenDir, withIntermediateDirectories: true)

        // Try to read existing token
        if let data = try? Data(contentsOf: tokenFile),
           let existing = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            return existing
        }

        // Generate new 256-bit random token
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let newToken = bytes.map { String(format: "%02x", $0) }.joined()

        // Write with restrictive permissions (0600)
        try? newToken.data(using: .utf8)?.write(to: tokenFile)

        // Set permissions to owner-only read/write
        try? fm.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: tokenFile.path
        )

        return newToken
    }

    private func writePortFile() {
        try? "\(port)".data(using: .utf8)?.write(to: Self.portFile)
    }

    // MARK: - Start / Stop

    func start() {
        let ports: [UInt16] = Array(19820...19829)

        for tryPort in ports {
            do {
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = NWEndpoint.hostPort(
                    host: .ipv4(.loopback),
                    port: NWEndpoint.Port(rawValue: tryPort)!
                )

                let newListener = try NWListener(using: params)
                newListener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        self?.logger.info("API server listening on port \(tryPort)")
                        self?.isRunning = true
                    case .failed(let error):
                        self?.logger.error("API server failed: \(error)")
                        self?.isRunning = false
                    case .cancelled:
                        self?.isRunning = false
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] connection in
                    self?.handleConnection(connection)
                }

                newListener.start(queue: queue)
                self.listener = newListener
                self.port = tryPort
                writePortFile()
                logger.info("API server started on port \(tryPort)")
                return
            } catch {
                logger.warning("Port \(tryPort) unavailable: \(error)")
                continue
            }
        }

        logger.error("API server failed to bind on any port (19820-19829)")
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        try? FileManager.default.removeItem(at: Self.portFile)
        logger.info("API server stopped")
    }

    // MARK: - Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)

        // Read the full HTTP request (up to 64KB)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, let data else {
                connection.cancel()
                return
            }

            let response = self.processHTTPRequest(data)
            let responseData = response.data(using: .utf8) ?? Data()

            connection.send(content: responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    // MARK: - HTTP Parsing

    private struct HTTPRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data?
    }

    private func parseHTTPRequest(_ data: Data) -> HTTPRequest? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }

        let parts = raw.components(separatedBy: "\r\n\r\n")
        let headerSection = parts.first ?? ""
        let bodyString = parts.count > 1 ? parts.dropFirst().joined(separator: "\r\n\r\n") : nil
        let body = bodyString?.data(using: .utf8)

        let lines = headerSection.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }

        let requestParts = requestLine.components(separatedBy: " ")
        guard requestParts.count >= 2 else { return nil }

        let method = requestParts[0]
        let path = requestParts[1]

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let headerParts = line.components(separatedBy: ": ")
            if headerParts.count >= 2 {
                headers[headerParts[0].lowercased()] = headerParts.dropFirst().joined(separator: ": ")
            }
        }

        return HTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func processHTTPRequest(_ data: Data) -> String {
        guard let request = parseHTTPRequest(data) else {
            return httpResponse(status: 400, body: #"{"error":"Bad request"}"#)
        }

        // Skip auth for WhatsApp webhook (uses its own verify_token handshake)
        let isWebhook = request.path.hasPrefix("/v1/whatsapp/webhook")

        if !isWebhook {
            // Authenticate with Bearer token
            let authHeader = request.headers["authorization"] ?? ""
            let providedToken = authHeader.replacingOccurrences(of: "Bearer ", with: "")
            guard providedToken == token else {
                return httpResponse(status: 401, body: #"{"error":"Unauthorized"}"#)
            }
        }

        // Create a ModelContext for this request (thread-safe)
        let context = ModelContext(container)

        // Route the request
        var router = APIRouter(modelContext: context, workbenchManager: workbenchManager, workGraphService: workGraphService)
        router.overnightScheduler = overnightScheduler
        return router.route(method: request.method, path: request.path, body: request.body)
    }

    // MARK: - HTTP Response Formatting

    func httpResponse(status: Int, body: String) -> String {
        let statusText: String = switch status {
        case 200: "OK"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 500: "Internal Server Error"
        default: "Unknown"
        }

        let bodyData = body.data(using: .utf8) ?? Data()
        return """
        HTTP/1.1 \(status) \(statusText)\r
        Content-Type: application/json\r
        Content-Length: \(bodyData.count)\r
        Connection: close\r
        \r
        \(body)
        """
    }
}
