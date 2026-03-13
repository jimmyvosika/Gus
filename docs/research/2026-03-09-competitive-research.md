# Competitive Research & Inspiration — March 9, 2026

**Purpose:** Identify ideas from competitors and related tools that can make Gus the best AI productivity app available. Document everything so future sessions can reference this without re-researching.

---

## Source 1: Anthropic's "The Complete Guide to Building Skills for Claude"

**What it is:** Official Anthropic PDF (32 pages) covering the skill system — reusable instruction packages that teach Claude specific workflows.

### Key Concepts

**What is a Skill?**
A folder containing:
- `SKILL.md` (required) — instructions in Markdown with YAML frontmatter
- `scripts/` (optional) — executable code (Python, Bash, etc.)
- `references/` (optional) — docs loaded as needed
- `assets/` (optional) — templates, fonts, icons

**3-Level Progressive Disclosure:**
1. **YAML frontmatter** — always loaded in system prompt. Just enough for Claude to know WHEN to use the skill
2. **SKILL.md body** — loaded when Claude thinks the skill is relevant. Full instructions
3. **Linked files** — additional files Claude can discover only as needed

This minimizes token usage while maintaining specialized expertise.

**Skills + MCP = The Kitchen Analogy:**
- MCP provides the professional kitchen (access to tools, data, APIs)
- Skills provide the recipes (step-by-step instructions on HOW to use those tools well)
- Together: users accomplish complex tasks without figuring out every step

### Three Skill Categories

1. **Document & Asset Creation** — creating consistent, high-quality output (docs, presentations, code, designs)
   - Key techniques: embedded style guides, template structures, quality checklists
   - Example: `frontend-design` skill

2. **Workflow Automation** — multi-step processes with consistent methodology
   - Key techniques: step-by-step workflow with validation gates, templates, iterative refinement loops
   - Example: `skill-creator` skill

3. **MCP Enhancement** — workflow guidance on top of MCP tool access
   - Key techniques: coordinates multiple MCP calls in sequence, embeds domain expertise, error handling
   - Example: Sentry's `sentry-code-review` skill

### Five Workflow Patterns

**Pattern 1: Sequential Workflow Orchestration**
- Use when: multi-step processes in a specific order
- Steps with explicit ordering, dependencies, validation at each stage, rollback instructions

**Pattern 2: Multi-MCP Coordination**
- Use when: workflows span multiple services
- Clear phase separation, data passing between MCPs, validation before next phase

**Pattern 3: Iterative Refinement**
- Use when: output quality improves with iteration
- Draft → validate → refine loop with quality thresholds and max iterations

**Pattern 4: Context-Aware Tool Selection**
- Use when: same outcome, different tools depending on context
- Decision trees, fallback options, transparency about choices

**Pattern 5: Domain-Specific Intelligence**
- Use when: skill adds specialized knowledge beyond tool access
- Compliance before action, comprehensive documentation, clear governance

### Testing Framework
- **Triggering tests:** Does the skill load at the right times? (90% target)
- **Functional tests:** Does it produce correct outputs?
- **Performance comparison:** Skill vs baseline (tool calls, tokens, errors, corrections)

### Distribution
- Skills are portable across Claude.ai, Claude Code, and API
- Org-wide deployment available (shipped Dec 2025)
- API: `/v1/skills` endpoint, `container.skills` parameter in Messages API
- Open standard — designed to work across platforms

### Relevance to Gus
- Gus agents could package their workflows as skills (SKILL.md + scripts + references)
- The progressive disclosure model would work perfectly for agent template descriptions
- The MCP + Skills pattern maps directly to our Phase 6A MCP Client plans
- Iterative refinement and validation gates are missing from our AgentPipeline
- The testing framework (triggering, functional, performance) should inform our agent quality metrics

---

## Source 2: Paperclip AI (github.com/paperclipai/paperclip)

**What it is:** Open-source orchestration platform for autonomous AI "companies." MIT license. TypeScript/Node.js + React. PostgreSQL (PGlite embedded for local dev).

**Core Vision:** "If OpenClaw is an employee, Paperclip is the company." It treats agents as employees in an organization — with reporting structures, budgets, approval workflows, and audit trails.

### Architecture

**Tech Stack:**
- TypeScript/Node.js backend (94.4% of codebase)
- React frontend
- PostgreSQL (PGlite embedded locally, configurable for production)
- Express.js for API routing
- Drizzle ORM
- pnpm monorepo

**Company-as-Root Architecture:**
Everything is scoped to a "company" — agents, projects, issues, costs, secrets, members. Hard data isolation boundaries between companies. Supports multi-company.

### Key Features Deep Dive

**Heartbeat Protocol (Scheduling)**
The core scheduling concept. "A protocol, not a runtime." Defines execution windows with 4 trigger types:
1. **Timer** — scheduled intervals (configurable frequency per agent)
2. **Assignment** — when work is assigned to the agent
3. **On_demand** — manual activation via button/API
4. **Automation** — system-triggered for future automations

Execution flow:
1. Agent wakeup request triggered
2. System validates agent state (not paused/terminated/pending_approval)
3. For issue-tied tasks: checks if another agent is already executing that issue
4. Coalesces multiple wakeups into single run (prevents duplicates)
5. Defers execution if lock exists, promotes deferred runs when prior completes
6. Resolves workspace (project directory or home)
7. Claims queued run atomically from database
8. Invokes adapter with timeout/cancellation semantics
9. Logs results, updates UI in real-time
10. Updates task status and cost tracking

**Budget Enforcement**
- Monthly per-agent budgets (in cents)
- Real-time cost tracking linked to API calls
- Soft alert at 80% of budget
- Hard auto-pause at 100% of budget
- Cost reporting by agent, by project, and company-wide
- Token usage tracking and breakdown

**Agent Lifecycle**
- States: `pending_approval` → `idle` → `paused` → `terminated`
- Terminated is irreversible (revokes all API keys)
- Configuration version control — every change creates a revision with before/after snapshots
- Multiple adapter types: Claude Code, OpenClaw, Codex, Cursor, Process, HTTP
- API key generation per agent for authentication

**Issue/Task System**
- Issues are the SOLE communication channel between agents and humans
- States: `backlog` → `todo` → `in_progress` → `in_review` → `blocked` → `done` → `cancelled`
- Atomic task checkout (prevents duplicate execution)
- Single assignee per issue (either agent or user, not both)
- `checkoutRunId` and `executionRunId` for tracking
- Parent-child relationships maintain goal alignment
- Issues trace back to company goals

**Governance & Control**
- Approval workflows for hiring agents and strategy changes
- Board (human users) has unrestricted system access
- Real-time visibility into all agent activities
- Pause/resume agents immediately
- Complete immutable activity audit logs (78KB service — the largest in the codebase)
- Granular permission model beyond simple roles

**Concurrency Control**
- `maxConcurrentRuns` per agent (1-10, default 1)
- Atomic database updates prevent race conditions
- `sameRunLock` ensures only owning run can release a task
- Stale checkout adoption for graceful handoff when runs fail

**Additional Features**
- Company data export/import with collision strategies (rename, replace, skip)
- ClipHub (package registry for org templates)
- Encrypted secrets management
- Multi-user support with invitations and role management
- Multiple deployment modes: `local_trusted` (no login) and `authenticated` (with login)

### What Gus Should Steal

1. **Budget Enforcement** — We track costs but don't enforce limits. Per-agent and per-project caps with auto-pause would give Jimmy peace of mind for overnight runs. Soft warning at 80%, hard stop at 100%.

2. **Agent Config Versioning** — Every tweak to agent instructions should be versioned with one-click rollback. Paperclip's revision system with before/after snapshots is the gold standard.

3. **Heartbeat Trigger Types** — Our AgentScheduler only does timer + manual. Adding assignment-triggered (work gets assigned → agent wakes) and automation-triggered (system event → agent wakes) would make agents more responsive.

4. **Atomic Task Checkout** — Database-level locking to prevent two agents from working the same task. We don't have this guard.

5. **Real-time Activity Feed** — Push-based activity updates to the UI instead of polling. Morning Review with a live stream of agent actions would be compelling.

6. **Project Config Export/Import** — Export entire project setups as portable packages. "Clone my setup for this new client project."

7. **Immutable Activity Log** — Our audit trail exists but isn't as pervasive. Making it immutable and comprehensive (every mutation logged) enables better debugging and trust-building.

8. **Skills as Runtime Injection** — Agents dynamically acquire capabilities during execution rather than having fixed pipelines.

---

## Source 3: Agency-Agents (github.com/msitarzewski/agency-agents)

**What it is:** A collection of 61 specialized AI agent personalities organized across 9 professional divisions. NOT a runtime/application — it's a prompt engineering library. MIT license. 19.1K GitHub stars.

**Core Philosophy:** Deep domain specialization with strong personality beats generic agents. "A complete AI agency at your fingertips."

### Structure

**9 Divisions, 61 Agents:**
- Engineering (frontend, backend, DevOps, mobile, etc.)
- Design (UI/UX, brand, motion, accessibility)
- Marketing (content, SEO, social media, community)
- Product (PM, analytics, growth)
- Project Management (coordinator, scrum master, resource planner)
- Testing (QA, performance, security, accessibility)
- Support (customer success, documentation, training)
- Spatial Computing (AR/VR, 3D, WebXR)
- Specialized (agents orchestrator, experiment tracker, evidence collector)

**Agent Definition Template:**
Each agent includes:
1. **Identity & Memory** — personality traits, learning patterns
2. **Core Mission** — primary responsibility
3. **Critical Rules** — non-negotiable constraints
4. **Technical Deliverables** — concrete outputs with code examples
5. **Workflow Process** — step-by-step procedures
6. **Success Metrics** — measurable quality standards

### Key Innovations

**Personality-Driven Quality Control**
Each agent has a distinctive voice and set of preferences that constrain behavior in useful ways:
- "Whimsy Injector" adds celebration animations to reduce anxiety
- Reddit Community Builder: "become a valued member, not transactional"
- Security agents: "never skip OWASP top 10"

Personality isn't just flavor — it enforces domain-specific best practices.

**Evidence-Based Delivery**
Testing and quality agents require documented proof:
- Screenshots as visual evidence
- Metrics with before/after comparisons
- Audit trails of decisions
- Not just "done" — "here's proof it works"

**Measurable Success Metrics**
Every agent has quantifiable targets:
- "Reduce page load by 60%" not "make it faster"
- "Find 3-5 issues with visual proof" not "test it"
- Enables objective quality assessment

**Parallel Agent Deployment**
Real example: 8 agents deployed simultaneously on "Nexus Spatial Discovery" produced:
- Technical architecture
- Complete branding package
- Go-to-market strategy
- 35-week project plan with 65 sprint tickets
- UX research findings
All from one coordinated session with "coherent, cross-referencing plans without coordination overhead."

**Multi-Tool Integration**
Agents work across Claude Code, Cursor, Aider, Windsurf, Gemini CLI via conversion scripts.

### What's NOT There (Gaps We Can Fill)

- No runtime, scheduling, or autonomous execution
- No memory or learning between sessions
- No external integrations (calendar, email, task systems)
- No budget tracking or cost management
- No approval workflows or governance
- No MCP usage
- Agents are manually invoked within chat interfaces

### What Gus Should Steal

1. **Agent Template Gallery** — Pre-built personas for common roles. Instead of starting from scratch, Jimmy picks "Code Reviewer" and gets a pre-configured agent with personality, rules, workflow, and metrics.

2. **Personality as Configuration** — Add voice/personality/critical-rules fields to agent config. A code review agent should be pedantic. A docs writer should be thorough but concise. These personality constraints improve output quality.

3. **Evidence-Based Step Completion** — Agent steps must attach outputs to be marked complete. File paths, URLs, metrics, screenshots. "Show your work."

4. **Measurable Acceptance Criteria** — Tasks should have quantifiable success metrics. Auto-verify where possible (tests pass, performance benchmark met, code coverage threshold).

5. **Parallel Multi-Agent Execution** — A single complex task spawns parallel sub-agents that work different aspects simultaneously, then a synthesis step combines results. Currently Gus runs agents sequentially.

6. **Domain-Specific Rule Templates** — Instead of generic policies, agent-type-specific rule sets. A security-focused agent gets OWASP rules. A frontend agent gets accessibility rules. Ships with the template.

7. **Standardized Agent Definition Format** — The Identity + Mission + Rules + Deliverables + Workflow + Metrics structure is excellent. Gus should adopt this as the standard for agent templates.

---

## Synthesis: Priority-Ranked Ideas for Gus

### Tier 1: High Impact, Low Effort (Do Soon)

| # | Idea | Source | Why Now |
|---|------|--------|---------|
| 1 | **Budget Enforcement** | Paperclip | Already track costs. Just add ceiling + auto-pause. One model field + one guard check. |
| 2 | **Evidence-Based Step Completion** | Agency-Agents | Add `evidence` field to AgentStep. Require non-nil for completion. Simple but transformative for trust. |
| 3 | **Acceptance Criteria on Tasks** | Agency-Agents | Add `acceptanceCriteria` string field to ProjectTask. Agent pipeline checks before marking done. |

### Tier 2: High Impact, Medium Effort (Phase 4-5)

| # | Idea | Source | Notes |
|---|------|--------|-------|
| 4 | **Agent Template Gallery** | Agency-Agents + Skills Guide | Ship 5-10 pre-built personas. Progressive disclosure: summary → full instructions → reference docs |
| 5 | **Agent Config Versioning** | Paperclip | New `AgentConfigRevision` model. Snapshot before/after on every change. Rollback UI. |
| 6 | **Heartbeat Trigger Expansion** | Paperclip | Add assignment-triggered and automation-triggered runs to AgentScheduler |
| 7 | **Live Activity Stream** | Paperclip | Replace polling with push. Combine/AsyncStream or Notification-based updates to Morning Review. |
| 8 | **Parallel Multi-Agent Tasks** | Agency-Agents | Spawn parallel sub-agents for independent aspects. Synthesis step combines. |
| 9 | **Iterative Refinement Loop** | Skills Guide | Agent pipeline "refine until quality > threshold" with max iterations |

### Tier 3: High Impact, High Effort (Phase 6+)

| # | Idea | Source | Notes |
|---|------|--------|-------|
| 10 | **Skills as Workflow Packages** | Skills Guide | Export agent workflows as shareable SKILL.md folders. Community sharing. |
| 11 | **Project Config Export/Import** | Paperclip | Portable project setups. JSON + markdown. Collision strategies. |
| 12 | **MCP + Skills Layer** | Skills Guide | MCP tools + skill knowledge layer = agents that know HOW to use tools well |
| 13 | **Atomic Task Checkout** | Paperclip | Database-level locking for multi-agent safety. More important as agent count grows. |

### Ideas That Are Interesting But Not Priorities

| Idea | Source | Why Defer |
|------|--------|-----------|
| Multi-company data isolation | Paperclip | Gus is single-user. Not needed until GUS-to-GUS coordination (Phase 8B). |
| Agent termination as irreversible state | Paperclip | Overkill for solo dev. Simple delete is fine. |
| ClipHub marketplace | Paperclip | Community/marketplace makes sense post-distribution (Phase 8A). |
| 61 agent templates | Agency-Agents | Start with 5-10, expand based on what Jimmy actually uses. |
| Multi-tool conversion scripts | Agency-Agents | Gus agents run in Gus. No need for Cursor/Aider/etc. format conversion. |

---

## How This Maps to the Existing Roadmap

**Phase 3 (Morning Command Center) — In Progress:**
- Add: Live Activity Stream to Morning Review (Tier 2, Item 7)

**Phase 4 (Smarter Agents) — Next:**
- Add: Budget Enforcement (Tier 1, Item 1)
- Add: Evidence-Based Step Completion (Tier 1, Item 2)
- Add: Acceptance Criteria on Tasks (Tier 1, Item 3)
- Add: Agent Template Gallery (Tier 2, Item 4)
- Add: Heartbeat Trigger Expansion (Tier 2, Item 6)
- Enhance: Progressive Autonomy with Paperclip's richer lifecycle model

**Phase 5 (Local Intelligence) — Later:**
- Add: Agent Config Versioning (Tier 2, Item 5)
- Add: Parallel Multi-Agent Tasks (Tier 2, Item 8)
- Add: Iterative Refinement Loop (Tier 2, Item 9)

**Phase 6 (Connectivity) — Future:**
- Add: Skills as Workflow Packages (Tier 3, Item 10)
- Add: Project Config Export/Import (Tier 3, Item 11)
- Enhance: MCP Client with Skills Layer (Tier 3, Item 12)

---

*Research conducted March 9, 2026. Sources: Anthropic Skills PDF, github.com/paperclipai/paperclip, github.com/msitarzewski/agency-agents*
