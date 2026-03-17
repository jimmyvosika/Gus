import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "ServerManager")

/// Manages lifecycle of MCP server connections.
/// Launches on demand, keeps alive with idle timeout, shuts down on app quit.
final class MCPServerManager: @unchecked Sendable {
    /// Default idle timeout before shutting down an unused server (seconds).
    static let defaultIdleTimeout: TimeInterval = 300 // 5 minutes

    private let lock = NSLock()
    private var activeServers: [String: ManagedServer] = [:]
    private let idleTimeout: TimeInterval

    struct ManagedServer {
        let client: MCPClient
        let config: MCPServerConfig
        var lastUsed: Date
        var isHealthy: Bool
        var idleTimer: Task<Void, Never>?
    }

    init(idleTimeout: TimeInterval = MCPServerManager.defaultIdleTimeout) {
        self.idleTimeout = idleTimeout
    }

    // MARK: - Public API

    /// Get or launch an MCP client for the given config.
    /// If already running and healthy, returns the existing client.
    func client(for config: MCPServerConfig) async throws -> MCPClient {
        // Check for existing healthy client
        let existing: MCPClient? = lock.withLock {
            if var server = activeServers[config.key], server.isHealthy {
                server.lastUsed = Date()
                activeServers[config.key] = server
                resetIdleTimer(for: config.key)
                return server.client
            }
            return nil
        }

        if let existing { return existing }

        // Launch new server
        let transport = try createTransport(for: config)
        let client = MCPClient(serverKey: config.key, transport: transport)

        // Start stdio transport if applicable
        if let stdioTransport = transport as? StdioTransport {
            try stdioTransport.start()
        }

        // MCP handshake
        try await client.initialize()
        try await client.discoverTools()

        let managedServer = ManagedServer(
            client: client,
            config: config,
            lastUsed: Date(),
            isHealthy: true,
            idleTimer: nil
        )

        lock.withLock {
            activeServers[config.key] = managedServer
        }
        resetIdleTimer(for: config.key)

        logger.info("MCP server launched: \(config.key) (\(client.tools.count) tools)")
        return client
    }

    /// Mark a server as unhealthy and attempt one relaunch.
    func reportUnhealthy(serverKey: String) async -> MCPClient? {
        let config: MCPServerConfig? = lock.withLock {
            activeServers[serverKey]?.isHealthy = false
            return activeServers[serverKey]?.config
        }

        guard let config else { return nil }

        // Shut down the old one
        await shutdown(serverKey: serverKey)

        // Try one relaunch
        do {
            logger.info("Attempting relaunch of MCP server: \(serverKey)")
            return try await client(for: config)
        } catch {
            logger.error("Relaunch failed for MCP server \(serverKey): \(error.localizedDescription)")
            return nil
        }
    }

    /// All currently active and healthy tools across all servers.
    func allTools() -> [MCPTool] {
        lock.withLock {
            activeServers.values
                .filter(\.isHealthy)
                .flatMap(\.client.tools)
        }
    }

    /// Shut down a specific server.
    func shutdown(serverKey: String) async {
        let server: ManagedServer? = lock.withLock {
            activeServers.removeValue(forKey: serverKey)
        }
        if let server {
            server.idleTimer?.cancel()
            await server.client.shutdown()
            logger.info("MCP server shut down: \(serverKey)")
        }
    }

    /// Shut down all servers. Called on app quit.
    func shutdownAll() async {
        let servers: [ManagedServer] = lock.withLock {
            let all = Array(activeServers.values)
            activeServers.removeAll()
            return all
        }

        for server in servers {
            server.idleTimer?.cancel()
            await server.client.shutdown()
        }
        logger.info("All MCP servers shut down (\(servers.count) total)")
    }

    // MARK: - Private

    private func createTransport(for config: MCPServerConfig) throws -> MCPTransport {
        switch config.transport {
        case .stdio:
            guard let command = config.command else {
                throw MCPClientError.initializationFailed("Stdio config missing 'command'")
            }
            return StdioTransport(command: command, args: config.args, env: config.env)
        case .sse:
            guard let url = config.url else {
                throw MCPClientError.initializationFailed("SSE config missing 'url'")
            }
            return SSETransport(url: url)
        }
    }

    private func resetIdleTimer(for key: String) {
        lock.withLock {
            activeServers[key]?.idleTimer?.cancel()
            activeServers[key]?.idleTimer = Task { [weak self, idleTimeout] in
                try? await Task.sleep(for: .seconds(idleTimeout))
                guard !Task.isCancelled else { return }
                await self?.shutdown(serverKey: key)
                logger.info("MCP server idle-timed out: \(key)")
            }
        }
    }
}
