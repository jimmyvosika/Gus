# MCP Client Protocol Design

## Goal

Give GUS the ability to discover and invoke MCP (Model Context Protocol) tools during agent pipeline step execution. Per-project server configs with global fallback. Native tool-use API integration. On-demand server lifecycle with idle timeout.

## Why MCP

MCP is the emerging standard for giving LLMs access to external tools — filesystem, GitHub, databases, Kubernetes, etc. Rather than building bespoke integrations for each service, GUS connects to any MCP server and gets structured tool access for free. Models are specifically trained for native tool-use; a custom format would leave capability on the table.

## Core Services

### MCPTransport (Protocol)

Abstracts the wire format. Two implementations:

- **StdioTransport** — launches a child process, reads/writes newline-delimited JSON over stdin/stdout. Covers the vast majority of MCP servers.
- **SSETransport** — connects to HTTP endpoint, sends via POST, receives via Server-Sent Events. Structurally present from day one so the client talks to a protocol, not directly to stdin/stdout.

Interface:
- `send(_ message: Data) async throws`
- `receive() -> AsyncStream<Data>`
- `close() async`

### MCPClient

One instance per MCP server connection. Owns the transport, handles JSON-RPC 2.0 messaging, manages the tool catalog for that server.

- `initialize()` — MCP handshake (protocol version negotiation, capability exchange)
- `listTools()` — discover available tools with their JSON schemas
- `callTool(name:, arguments:)` — invoke a tool and return the result
- Request/response correlation via JSON-RPC `id` field
- Clean shutdown via MCP `shutdown` notification

### MCPServerManager

Manages lifecycle of all active MCP server connections:

- Launches servers on demand, tracks active connections
- Idle timeout (default 5 min) with automatic shutdown
- Kill all on app quit
- Keyed by server config identifier so the same server isn't launched twice
- One relaunch attempt on server crash; if relaunch fails, mark unhealthy for remainder of task

### MCPConfigLoader

Reads and merges per-project `.gus/mcp.json` + global `~/.config/gus/mcp-servers.json`:

- Project config takes precedence (same key overrides global)
- `${secrets.xyz}` syntax resolves via existing `SecretsStore`
- Reloads per task (no file watching needed)
- Returns `[MCPServerConfig]`

Config format:
```json
{
  "servers": {
    "github": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-github"],
      "env": { "GITHUB_TOKEN": "${secrets.github_token}" },
      "transport": "stdio"
    },
    "database": {
      "command": "mcp-server-postgres",
      "args": ["postgresql://localhost/shopjimmy"],
      "transport": "stdio"
    }
  }
}
```

- `transport` defaults to `"stdio"` if omitted
- SSE servers use `"transport": "sse"` with `"url"` instead of `"command"`/`"args"`

### MCPToolProvider

Bridge between MCP and the agent pipeline:

1. Gets the active project's merged MCP config (project + global)
2. Ensures needed servers are running via MCPServerManager
3. Collects all available tools across all active servers into a unified catalog
4. Converts MCP tool schemas into the format the LLM API expects (OpenAI/Anthropic tool-use format)
5. Injects tool definitions into the step's LLM call

## Pipeline Integration

### Tool-Use Loop

Inside AgentPipeline step execution:

1. Send step prompt + tool definitions to LLM
2. If response contains tool calls -> validate each call's structure (name exists, arguments match schema)
3. If validation fails -> retry at lower temperature (0.3), up to 2 retries
4. If valid -> route each tool call to the correct MCPClient via MCPToolProvider
5. Collect tool results, append to conversation, send back to LLM
6. Repeat until LLM responds with a final answer (no more tool calls)
7. Cap at max 10 tool-call rounds per step to prevent runaway

### Validation

Before executing any tool call:
- Tool name exists in the catalog
- Arguments conform to the tool's JSON schema
- No obvious injection (tool name containing path separators)

### Local Model Reliability

Local models on the Jetson vary wildly in tool-use reliability. Qwen 2.5-coder is decent; Llama 3.3 is inconsistent; Gemma is hit or miss. The validation layer must not trust that every model produces clean tool-use output. Retry at lower temperature is the minimum defense. Audit events include modelID so the future calibration system can score tool-use reliability per model ("Qwen produces valid tool calls 94% of the time, Llama only 71%") for routing decisions.

## Error Handling

Three failure categories:

1. **Malformed tool call** (bad JSON, invalid tool name): Retry at temperature 0.3, up to 2 retries. If still failing, skip the tool call, include error in context, let LLM proceed. Log `toolCallFailed` audit event.

2. **Tool execution error** (MCP server returned error): Pass error back to LLM as tool result with `isError: true`. Model decides to retry differently or proceed. Normal MCP behavior.

3. **Server crash/timeout** (process died, no response within 30s): Mark server unhealthy in MCPServerManager, attempt one relaunch. If relaunch fails, remove server's tools from catalog for remainder of task. Log `toolCallFailed` audit event.

## Audit Events

```swift
case toolCallExecuted(stepID: UUID, toolName: String, serverKey: String, modelID: String, durationMs: Int)
case toolCallFailed(stepID: UUID, toolName: String, modelID: String, error: String)
```

modelID included on both events so calibration can analyze tool-use reliability per model.

## Security

Tool calls go through the existing PolicyEngine — if the step is approved, its tool calls are approved. BlastRadiusGuard already scores step risk; tool calls that write/delete/modify should factor into risk scoring. Per-tool permissions are a future enhancement.

## Data Types

```swift
struct MCPServerConfig: Codable, Sendable {
    let key: String
    let transport: TransportType       // .stdio or .sse
    let command: String?               // stdio: process to launch
    let args: [String]                 // stdio: process arguments
    let env: [String: String]          // stdio: environment variables (secrets resolved)
    let url: String?                   // sse: HTTP endpoint

    enum TransportType: String, Codable, Sendable {
        case stdio, sse
    }
}

struct MCPTool: Sendable {
    let name: String
    let description: String
    let inputSchema: [String: Any]     // JSON Schema, passed through to LLM
    let serverKey: String              // which server owns this tool
}

struct MCPToolCall: Sendable {
    let name: String
    let arguments: [String: Any]
    let serverKey: String              // resolved by MCPToolProvider
}

struct MCPToolResult: Sendable {
    let content: String
    let isError: Bool
}
```

## Files

### Create
| File | Purpose |
|------|---------|
| `Gus/Services/MCP/MCPTransport.swift` | Protocol + StdioTransport + SSETransport |
| `Gus/Services/MCP/MCPClient.swift` | JSON-RPC client, initialize/listTools/callTool |
| `Gus/Services/MCP/MCPServerManager.swift` | Lifecycle: launch, keep-alive, idle timeout, shutdown |
| `Gus/Services/MCP/MCPConfigLoader.swift` | Parse & merge project + global configs, secrets resolution |
| `Gus/Services/MCP/MCPToolProvider.swift` | Bridge to pipeline: tool catalog, schema conversion, validation |
| `Gus/Models/MCPTypes.swift` | MCPServerConfig, MCPTool, MCPToolCall, MCPToolResult |
| `GusTests/MCPClientTests.swift` | JSON-RPC messaging, tool call validation |
| `GusTests/MCPConfigLoaderTests.swift` | Config parsing, merging, secrets resolution |
| `GusTests/MCPToolProviderTests.swift` | Schema conversion, validation, retry logic |

### Modify
| File | Change |
|------|--------|
| `Gus/Services/AgentPipeline.swift` | Add `toolProvider` property, tool-use loop in step execution |
| `Gus/Models/AuditEventKind.swift` | Add `toolCallExecuted` and `toolCallFailed` cases |
| `Gus/ViewModels/TaskIntakeViewModel.swift` | Wire MCPToolProvider to pipeline |

## Design Decisions

- **Per-project config** — GUS already thinks in projects (budgets, intel, context index). MCP servers follow the same pattern. `.gus/mcp.json` per project, `~/.config/gus/mcp-servers.json` global fallback.
- **Native tool-use API** — Models are trained for it. Custom formats leave capability on the table.
- **On-demand with keep-alive** — Jetson can't afford always-running processes. Cold-launch per task wastes time during Night Shift bursts. 5-min idle timeout balances both.
- **Both transports from day one** — MCPTransport protocol prevents stdio assumptions from baking into the client. SSE implementation is structurally present, doesn't need to be battle-tested.
- **Validation + retry** — Local models vary wildly in tool-use reliability. Validate before executing, retry at lower temperature, clean error path for garbage output.
- **modelID on audit events** — Future calibration system analyzes tool-use reliability per model for routing decisions.
