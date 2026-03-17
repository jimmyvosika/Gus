import Foundation
import os

private let logger = Logger(subsystem: "com.gus.mcp", category: "ConfigLoader")

/// Loads and merges MCP server configurations from per-project and global config files.
enum MCPConfigLoader {
    /// Global config file path.
    static let globalConfigPath = NSString("~/.config/gus/mcp-servers.json").expandingTildeInPath

    /// Per-project config file name (relative to project root).
    static let projectConfigName = ".gus/mcp.json"

    /// Regex for `${secrets.key_name}` placeholders.
    private static let secretsPattern = try! NSRegularExpression(
        pattern: #"\$\{secrets\.([^}]+)\}"#,
        options: []
    )

    // MARK: - Public API

    /// Load merged configs for a project. Project configs override global configs with the same key.
    static func loadConfigs(
        projectPath: String?,
        secretsResolver: ((String) -> String?)? = nil
    ) -> [MCPServerConfig] {
        var globalConfigs: [MCPServerConfig] = []
        var projectConfigs: [MCPServerConfig] = []

        // Load global
        if let data = try? Data(contentsOf: URL(fileURLWithPath: globalConfigPath)) {
            globalConfigs = (try? parseConfigData(data)) ?? []
            logger.info("Loaded \(globalConfigs.count) global MCP server configs")
        }

        // Load project
        if let projectPath, !projectPath.isEmpty {
            let projectConfigPath = (projectPath as NSString).appendingPathComponent(projectConfigName)
            if let data = try? Data(contentsOf: URL(fileURLWithPath: projectConfigPath)) {
                projectConfigs = (try? parseConfigData(data)) ?? []
                logger.info("Loaded \(projectConfigs.count) project MCP server configs from \(projectConfigPath)")
            }
        }

        var merged = merge(global: globalConfigs, project: projectConfigs)

        // Resolve secrets in env vars
        if let resolver = secretsResolver {
            for i in merged.indices {
                var env = merged[i].env
                resolveSecrets(in: &env, secretsResolver: resolver)
                merged[i] = MCPServerConfig(
                    key: merged[i].key,
                    transport: merged[i].transport,
                    command: merged[i].command,
                    args: merged[i].args,
                    env: env,
                    url: merged[i].url
                )
            }
        }

        return merged
    }

    // MARK: - Parsing

    /// Parse a config file's data into server configs.
    static func parseConfigData(_ data: Data) throws -> [MCPServerConfig] {
        let configFile = try JSONDecoder().decode(MCPConfigFile.self, from: data)
        return configFile.servers.map { (key, entry) in
            entry.toConfig(key: key)
        }
    }

    // MARK: - Merging

    /// Merge global and project configs. Project configs with the same key override global.
    static func merge(global: [MCPServerConfig], project: [MCPServerConfig]) -> [MCPServerConfig] {
        var configsByKey: [String: MCPServerConfig] = [:]

        for config in global {
            configsByKey[config.key] = config
        }
        for config in project {
            configsByKey[config.key] = config // override
        }

        return Array(configsByKey.values)
    }

    // MARK: - Secrets Resolution

    /// Resolve `${secrets.key}` placeholders in environment variables.
    static func resolveSecrets(in env: inout [String: String], secretsResolver: (String) -> String?) {
        for (envKey, envValue) in env {
            let mutableString = NSMutableString(string: envValue)
            let range = NSRange(location: 0, length: mutableString.length)
            let matches = secretsPattern.matches(in: envValue, range: range)

            // Replace in reverse order to preserve offsets
            for match in matches.reversed() {
                let keyRange = Range(match.range(at: 1), in: envValue)!
                let secretKey = String(envValue[keyRange])
                let resolved = secretsResolver(secretKey) ?? ""
                mutableString.replaceCharacters(in: match.range, with: resolved)
            }

            env[envKey] = mutableString as String
        }
    }
}
