import Foundation
import Testing
@testable import Gus

struct MCPConfigLoaderTests {
    // MARK: - Config file parsing

    @Test func parsesConfigFile() throws {
        let json = """
        {
            "servers": {
                "github": {
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": {"GITHUB_TOKEN": "test-token"}
                },
                "database": {
                    "command": "mcp-server-postgres",
                    "args": ["postgresql://localhost/test"]
                }
            }
        }
        """.data(using: .utf8)!

        let configs = try MCPConfigLoader.parseConfigData(json)
        #expect(configs.count == 2)
        let github = configs.first(where: { $0.key == "github" })
        #expect(github?.command == "npx")
        #expect(github?.env["GITHUB_TOKEN"] == "test-token")
    }

    @Test func projectConfigOverridesGlobal() throws {
        let global = """
        {
            "servers": {
                "github": {
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": {"GITHUB_TOKEN": "global-token"}
                },
                "slack": {
                    "command": "mcp-server-slack",
                    "args": []
                }
            }
        }
        """.data(using: .utf8)!

        let project = """
        {
            "servers": {
                "github": {
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": {"GITHUB_TOKEN": "project-token"}
                }
            }
        }
        """.data(using: .utf8)!

        let globalConfigs = try MCPConfigLoader.parseConfigData(global)
        let projectConfigs = try MCPConfigLoader.parseConfigData(project)
        let merged = MCPConfigLoader.merge(global: globalConfigs, project: projectConfigs)

        #expect(merged.count == 2) // github (overridden) + slack (from global)
        let github = merged.first(where: { $0.key == "github" })
        #expect(github?.env["GITHUB_TOKEN"] == "project-token")
    }

    @Test func emptyConfigReturnsEmptyArray() throws {
        let json = """
        {"servers": {}}
        """.data(using: .utf8)!

        let configs = try MCPConfigLoader.parseConfigData(json)
        #expect(configs.isEmpty)
    }

    @Test func resolveSecretsPlaceholders() {
        var env: [String: String] = [
            "GITHUB_TOKEN": "${secrets.github_token}",
            "PLAIN_VALUE": "hello",
        ]
        MCPConfigLoader.resolveSecrets(in: &env, secretsResolver: { key in
            key == "github_token" ? "resolved-token" : nil
        })
        #expect(env["GITHUB_TOKEN"] == "resolved-token")
        #expect(env["PLAIN_VALUE"] == "hello")
    }

    @Test func unresolvedSecretBecomesEmpty() {
        var env: [String: String] = [
            "MISSING": "${secrets.nonexistent}",
        ]
        MCPConfigLoader.resolveSecrets(in: &env, secretsResolver: { _ in nil })
        #expect(env["MISSING"] == "")
    }
}
