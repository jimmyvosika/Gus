# GUS Updated Roadmap — March 2026

**Date:** 2026-03-09 (updated with competitive research insights)
**Source:** Brainstorm synthesis from Claude, ChatGPT, Grok, Gemini + existing roadmap + competitive research (Paperclip AI, Agency-Agents, Anthropic Skills Guide)
**Lens:** What makes Jimmy's life easiest as a solo dev managing multiple projects with AI agents
**Research:** See `docs/research/2026-03-09-competitive-research.md` for full notes

---

## Completed

| Phase | What | Status |
|-------|------|--------|
| Autopilot Phase 1 | PolicyEngine, APIServer, APIRouter, shyftblox-ctl, 3 models, 33 tests | Done |
| Autopilot Phase 2 | Analytics dashboard, trust patterns, rule templates, conflict detection, overnight settings, audit detail | Done |
| Autonomous Agents | AgentScheduler, AgentPipeline, TaskChat, AgentSteps, TaskScorer, QuestionRouter, SecretsStore | Done |
| WhatsApp | Outbound notifications, inbound message parsing, webhook routes | Done |
| Email Integration | OAuth, sync engine, AI classification, filter rules, inbox UI, compose/reply, metrics | Done |
| Pre-Planning | Output format preferences, prompt integration | Done |

---

## Phase 3: Morning Command Center

**Why Jimmy wants this:** Right now overnight work finishes and results are scattered. Jimmy opens his laptop and has to hunt through task chats, check statuses, and figure out what needs attention. This phase makes mornings effortless — one screen shows everything that happened, what needs approval, and what's next.

### 3A. Morning Review as Actionable Inbox (Consensus: 4/4)

The first thing Jimmy sees when he opens GUS in the morning. Not a dashboard — an **inbox** he can blast through in 5 minutes.

**Sections:**
- **Needs Your Attention** — tasks awaiting review, questions from agents, failed steps needing decisions. Each item has inline action buttons (approve, reject, reply, retry).
- **Completed Overnight** — tasks that finished successfully. One-tap to mark reviewed. Expandable for details.
- **In Progress** — what's still running, ETA, resource usage.
- **Today's Plan** — auto-generated from task priorities, calendar, and deadlines. Drag to reorder.

**Key behaviors:**
- Badge count in menu bar: "3 items need attention"
- Items disappear from inbox as Jimmy acts on them
- "Mark All Reviewed" for completed items when everything looks fine
- Triage mode: swipe/keyboard shortcuts for rapid processing

**Files:** `MorningReviewView.swift`, `MorningReviewViewModel.swift`

### 3B. Calendar-Aware Scheduling via EventKit (Consensus: 4/4)

GUS reads Jimmy's calendar and schedules work around it. No more agents compiling during client calls or pinging questions during focus blocks.

**Behaviors:**
- Read-only EventKit integration (no writing to calendar)
- During meetings: pause heavyweight tasks, suppress non-urgent notifications
- Between meetings: resume work, batch notifications
- Focus blocks (detected by calendar event title keywords): zero interruptions, all agents defer questions
- Morning review includes "Your calendar today" showing when GUS will and won't be active

**Smart scheduling rules:**
- 30-min buffer before meetings (don't start heavy tasks that might interrupt)
- Meeting ends → check for queued notifications, deliver in batch
- All-day events with "OOO" / "vacation" → pause all agent work

**Files:** `CalendarService.swift`, modify `AgentScheduler.swift`

### 3C. True Idle Detection via IOHIDSystem (Consensus: 4/4)

Instead of just checking if it's nighttime, GUS detects when Jimmy is actually away from the computer. This means heavyweight tasks can run during lunch, coffee breaks, or any time Jimmy steps away.

**How it works:**
- `IOHIDSystem` → idle time in seconds (no accessibility permissions needed)
- Idle > 5 min → GUS enters "active idle" mode, runs moderate/heavyweight tasks
- User returns (mouse/keyboard) → gracefully pause heavyweight tasks, continue lightweight
- Configurable threshold (default 5 min, adjustable in settings)

**Integration with scheduler:**
- Daytime + user idle → same as overnight window for scheduling purposes
- Daytime + user active → lightweight only (existing behavior)
- This replaces the rigid overnight-window model with smart, adaptive scheduling

**Files:** `IdleDetectionService.swift`, modify `AgentScheduler.swift`

### 3D. Apple Reminders Sync (Consensus: 3/4)

Jimmy can see his GUS tasks on his iPhone and Apple Watch. Two-way sync means he can add tasks from his phone and they show up in GUS.

**Scope (keep it simple):**
- One GUS list in Apple Reminders per project
- Sync task title, due date, completion status
- New reminder in a GUS list → creates ProjectTask
- Complete task in GUS → completes reminder
- 60-second polling cycle via EventKit Reminders API

**Files:** `RemindersSyncService.swift`, modify Settings for enable/disable per project

---

## Phase 4: Smarter Agents

**Why Jimmy wants this:** The agents work, but they ask too many questions and don't learn from Jimmy's patterns. This phase makes them smarter so Jimmy gets interrupted less and trusts them more.

### 4A. Progressive Autonomy — Observe → Suggest → Act (Consensus: 4/4)

New agents start cautious and earn trust over time, per-tool and per-project. Instead of a binary "allowed/denied" policy, agents graduate through autonomy levels.

**Levels:**
1. **Observe** — Agent describes what it would do, waits for approval every time
2. **Suggest** — Agent proposes action, auto-executes after 5-min timeout if no objection
3. **Act** — Agent executes immediately, logs for audit

**Graduation logic:**
- Track consecutive successful executions per (tool, project) pair
- 5 consecutive approvals at Observe → promote to Suggest
- 10 consecutive no-objections at Suggest → promote to Act
- Any rejection or failure → demote one level
- Jimmy can manually promote/demote in Autopilot settings

**Integration:** Extends existing TrustPattern system. The `confidenceScore` and `occurrenceCount` already track this — add `autonomyLevel` field and graduation thresholds.

**Files:** Modify `TrustPattern.swift`, `PolicyEngine.swift`, `AutopilotViewModel.swift`

### 4B. LLM Confidence Scoring (Consensus: 4/4)

When an agent is deciding whether to ask Jimmy or proceed, it should consider how confident it is. Low confidence → ask. High confidence → proceed (if autonomy level allows).

**Implementation:**
- Add structured output field to all LLM calls: `"confidence": 0.0-1.0`
- Threshold (configurable, default 0.7): below → ask human, above → proceed
- Log confidence scores in audit trail for calibration analysis
- Over time, analytics show if the model is well-calibrated (are 0.9-confidence actions actually 90% correct?)

**Files:** Modify `AgentPipeline.swift`, `EmailClassifier.swift`, `LLMExtractionService.swift`

### 4C. Waiting-On State Machine (Consensus: 4/4)

Tasks often block on external dependencies — waiting for a client reply, a vendor shipment, a third-party API approval. GUS should track these automatically and re-activate tasks when the block clears.

**States:**
- `waitingOnHuman(name)` — waiting for Jimmy or a team member
- `waitingOnExternal(description)` — waiting for client, vendor, etc.
- `waitingOnTask(taskID)` — waiting for another GUS task to complete
- `waitingOnSchedule(date)` — waiting for a specific date/time

**Behaviors:**
- AI detects "waiting on" patterns in task chat and auto-suggests state
- Email integration: if a reply arrives from the waited-on contact → auto-unblock
- Calendar integration: if the waited-on date arrives → auto-unblock
- Task dependency: if blocked task completes → auto-unblock
- Morning review shows "Unblocked Today" section for tasks that became ready overnight

**Files:** New `WaitingState` enum, modify `ProjectTask.swift`, `AgentPipeline.swift`

### 4D. Enhanced Circuit Breakers (Consensus: 3/4)

The autonomous agents design already has circuit breakers, but the brainstorm adds sophistication that helps Jimmy sleep better at night.

**Additions:**
- **Anomaly detection:** If an agent's token usage is 3x its rolling average → pause and flag
- **Cost trending:** Show projected daily/weekly cost based on current run rate
- **Blast radius scoring:** Before executing, estimate how much damage a failure could cause. High blast radius = require human approval regardless of autonomy level.
- **Dead man's switch:** If GUS hasn't heard from Jimmy in 48 hours → pause all agents, send escalation to configured backup contact

**Files:** Modify `AgentScheduler.swift`, new `AnomalyDetector.swift`

### 4E. Agent Budget Enforcement *(NEW — from Paperclip research)*

GUS already tracks agent costs but doesn't enforce limits. Add hard budget caps so Jimmy can sleep at night knowing a runaway agent won't burn through API credits.

**Implementation:**
- Per-agent monthly budget cap (in cents) — configurable in Settings
- Per-project monthly budget cap
- Soft warning at 80% of budget (notification + yellow badge)
- Hard auto-pause at 100% (agent stops, red badge, requires manual resume)
- Cost dashboard showing burn rate, projected monthly spend, and budget utilization
- Budget resets on 1st of each month

**Files:** Modify `AgentScheduler.swift`, `ProjectTask.swift`, Settings UI, new budget tracking fields

### 4F. Agent Template Gallery *(NEW — from Agency-Agents research)*

Instead of configuring agents from scratch, Jimmy picks from pre-built personas that come with personality, instructions, critical rules, and success metrics.

**Initial templates (5-10):**
- **Code Reviewer** — pedantic, evidence-based, cites line numbers
- **Docs Writer** — thorough but concise, maintains style consistency
- **Email Triager** — classification-focused, learns sender patterns
- **DevOps Monitor** — alert-driven, escalates based on severity
- **Research Assistant** — citation-heavy, summarizes before recommending
- **Project Coordinator** — cross-functional synthesis, timeline-aware
- **QA Tester** — evidence-based delivery, requires screenshots/metrics as proof

**Template structure (from Skills Guide progressive disclosure):**
1. **Summary** (always visible) — name, icon, one-liner
2. **Full Instructions** (loaded when selected) — personality, workflow, critical rules
3. **Reference Docs** (on demand) — domain-specific guides, examples

**Files:** New `AgentTemplate.swift` model, `AgentTemplateGalleryView.swift`, bundled JSON/Markdown templates

### 4G. Evidence-Based Step Completion *(NEW — from Agency-Agents research)*

Agent steps must attach outputs to be marked complete. Not just "done" — show your work.

**Implementation:**
- Add `evidence` field to `AgentStep` model (optional Data, JSON-encoded)
- Evidence types: file paths, URLs, metrics, text snippets, screenshots
- Pipeline requires non-nil evidence for step completion (configurable per autonomy level)
- Morning Review shows evidence inline for completed overnight steps
- Acceptance criteria on `ProjectTask` (optional string) — agents verify before marking done

**Files:** Modify `AgentStep.swift`, `AgentPipeline.swift`, `ProjectTask.swift`, Morning Review views

---

## Phase 5: Local Intelligence

**Why Jimmy wants this:** Agents currently treat every project as a blank slate. This phase gives them memory and context, so they make better decisions without asking as many questions.

### 5A. Local Project Context Index — RAG (Consensus: 4/4)

Each project gets a local vector index of its codebase, docs, and past conversations. When an agent works on a project, it searches this index first instead of asking Jimmy "where is the config file?"

**Implementation:**
- On project open: index codebase files (code, markdown, configs) using sentence-level embeddings
- Store in local SQLite FTS5 or a lightweight vector store (no external service)
- Agent pipeline: before asking a question, search context index. If answer found → use it, cite source.
- Incremental updates: watch for file changes via FSEvents, re-index changed files
- Keep it local: no data leaves the machine

**Files:** `ProjectContextIndex.swift`, `EmbeddingService.swift`, modify `AgentPipeline.swift`

### 5B. Event-Sourced Audit Ledger (Consensus: 4/4)

Every action GUS takes becomes an immutable event. This isn't just for compliance — it lets Jimmy rewind and understand what happened, debug agent behavior, and build trust.

**Events:** TaskCreated, TaskAssigned, StepStarted, StepCompleted, StepFailed, PolicyDecision, QuestionAsked, QuestionAnswered, CostIncurred, AutonomyChanged

**Benefits for Jimmy:**
- "What did GUS do overnight?" → event timeline with filters
- "Why did this task fail?" → complete event history for that task
- "How much did that cost?" → sum CostIncurred events by task/project/day
- Future: replay events to test policy changes ("what would have happened if...")

**Files:** `AuditEvent.swift` model, `AuditLedger.swift` service, modify audit-producing services

### 5C. Agent Config Versioning *(NEW — from Paperclip research)*

Every change to agent instructions, policies, or settings creates a numbered revision with one-click rollback. Prevents the "I tweaked the prompt and now it's worse but I can't remember what it was before" problem.

**Implementation:**
- New `AgentConfigRevision` SwiftData model: revisionNumber, timestamp, before/after snapshots (JSON)
- Auto-create revision on any agent config change (name, instructions, personality, policies)
- Revision history UI in agent settings with diff view
- One-click rollback to any previous revision
- Keep last 50 revisions per agent

**Files:** New `AgentConfigRevision.swift`, modify agent settings views, `AgentScheduler.swift`

### 5D. Parallel Multi-Agent Tasks *(NEW — from Agency-Agents research)*

A single complex task can spawn parallel sub-agents that work different aspects simultaneously, then a synthesis step combines results.

**Example:** "Plan the Q2 product launch" spawns:
- Research Agent → competitive analysis
- Marketing Agent → messaging and positioning
- Project Coordinator → timeline and milestones
- All work in parallel, then a synthesis step merges into one coherent plan

**Implementation:**
- New `parallelSubtasks` relationship on `ProjectTask`
- AgentPipeline detects tasks marked for parallel execution
- Spawns concurrent agent runs for each subtask
- Waits for all to complete, then runs synthesis step
- Budget is per-subtask (each has its own limit)

**Files:** Modify `ProjectTask.swift`, `AgentPipeline.swift`, `AgentScheduler.swift`

### 5E. Iterative Refinement Loop *(NEW — from Skills Guide research)*

Agent pipeline supports "refine until quality threshold met" with configurable max iterations.

**Implementation:**
- New step type: `refinement` with quality threshold (0.0-1.0) and max iterations (default 3)
- After each iteration, agent self-evaluates quality score
- If below threshold and iterations remaining → refine and retry
- Logs each iteration for debugging
- Budget-aware: stops if cost would exceed remaining budget

**Files:** Modify `AgentPipeline.swift`, `AgentStep.swift`

---

## Phase 6: Connectivity & Integration

**Why Jimmy wants this:** GUS is powerful but isolated. This phase connects it to the tools Jimmy already uses.

### 6A. MCP Client Protocol (Consensus: 3/4)

Model Context Protocol is becoming the standard for AI tool integration. One protocol implementation unlocks access to thousands of tool servers — GitHub, Jira, Notion, databases, file systems, and more.

**Scope (start small):**
- MCP client that can connect to local MCP servers
- Configuration in Settings: add server URL, auth, tool whitelist
- Agent pipeline discovers available tools from connected MCP servers
- Policy engine gates MCP tool calls same as any other tool
- **Skills layer on top** *(from Skills Guide research)*: MCP gives tools (the kitchen), skills give workflows (the recipes). Agents know not just WHAT tools exist but HOW to use them optimally. Multi-MCP coordination for workflows spanning multiple services.

**Why not build custom integrations?** One protocol vs. dozens of one-off APIs. Community maintains the servers.

**Files:** `MCPClient.swift`, `MCPToolProvider.swift`, modify `AgentPipeline.swift`, Settings

### 6B. Team Member Model (Consensus: 4/4)

Jimmy works with contractors, clients, and collaborators. GUS should know who they are, what they're responsible for, and how to reach them.

**Model:**
- Name, email, phone, role, projects they're on
- Notification preferences (WhatsApp vs email vs Slack)
- Availability hours (don't notify at 3am)
- Skills/capabilities (for task routing suggestions)

**Integration:**
- QuestionRouter uses team member preferences for escalation
- Waiting-On state machine references team members
- Morning review shows "Waiting on [person]" with last contact date
- Agent can CC team members on task completions

**Files:** `TeamMember.swift` model, modify `QuestionRouter.swift`, Settings UI

### 6C. Skills as Workflow Packages *(NEW — from Skills Guide research)*

Package agent workflows as shareable skill folders (SKILL.md + scripts + references). Jimmy can export his best workflows and import community ones.

**Implementation:**
- Skill folder format: `skill-name/SKILL.md` with YAML frontmatter + instructions + bundled scripts
- Export any agent template as a skill package (zip)
- Import skill packages via Settings or drag-and-drop
- Skills store in `~/Library/Application Support/Gus/Skills/`
- Agent pipeline can reference skills at runtime for domain-specific workflows

**Files:** New `SkillPackage.swift`, `SkillImportExportService.swift`, Settings UI

### 6D. Project Config Export/Import *(NEW — from Paperclip research)*

Export entire project setups as portable packages. "Clone my setup for this new client project."

**Implementation:**
- Export: agents, policies, templates, workflows, settings → JSON + markdown bundle
- Import with collision strategies: rename, replace, skip
- Useful for: starting new projects from proven setups, sharing configurations
- Includes: agent templates used, policy rules, notification preferences, budget settings

**Files:** New `ProjectExportService.swift`, `ProjectImportService.swift`, Settings UI

---

## Phase 7: Architecture Hardening

**Why:** These aren't visible features but they prevent bugs, improve performance, and make everything else more reliable. Do these when the feature set stabilizes.

### 7A. Swift 6 Actor-Based Concurrency Isolation (Consensus: 4/4)

Replace `@unchecked Sendable` workarounds with proper actor isolation. Prevents data races that become harder to debug as concurrency increases.

### 7B. Unified Message Bus (Consensus: 4/4)

Replace direct service-to-service calls with a publish/subscribe bus. Decouples services, makes it easy to add new reactions to events (e.g., "when any task completes, update the morning review badge").

### 7C. OS-Level Sandbox Enforcement (Consensus: 4/4)

Agent CLI executions currently have full filesystem access. Sandbox them per-project so a misbehaving agent can't touch files outside its project directory.

---

## Phase 8: Distribution (Future)

### 8A. Direct Distribution with BYOK Free Tier (Consensus: 4/4)

Users bring their own API keys. GUS is free to use, revenue comes from optional premium features or hosted infrastructure.

### 8B. GUS-to-GUS Cross-Instance Coordination (Consensus: 4/4)

Multiple GUS instances (different machines, team members) coordinate on shared projects. Requires the event-sourced ledger and team model first.

---

## Priority Rationale

The ordering is deliberate — each phase builds on the last:

1. **Morning Command Center** (Phase 3) is highest priority because it's the most visible daily improvement. Jimmy opens his laptop and everything is organized. Calendar and idle detection make the existing agents smarter without changing them.

2. **Smarter Agents** (Phase 4) reduces interruptions. Progressive autonomy means less "approve this?" questions. Confidence scoring means agents ask only when they genuinely don't know. Waiting-on tracking means Jimmy stops manually checking "did the client reply yet?"

3. **Local Intelligence** (Phase 5) makes agents self-sufficient. RAG means they stop asking "where is X?" The audit ledger builds trust for increasing autonomy.

4. **Connectivity** (Phase 6) multiplies GUS's reach without Jimmy building custom integrations.

5. **Architecture** (Phase 7) is maintenance — do it when you need stability, not when you need features.

6. **Distribution** (Phase 8) is for when GUS is good enough to share.

---

## Ideas Evaluated But Deferred

These had good consensus but don't make Jimmy's daily life easier enough to prioritize now:

| Idea | Consensus | Why Deferred |
|------|-----------|-------------|
| Flow State Guardian | 1/4 | Calendar-aware scheduling covers most of this |
| Proactive Always-On Monitoring | 4/4 | Useful but not urgent — agents already have error recovery |
| Natural Language Policy Builder | 2/4 | Current rule editor works, not a bottleneck |
| Multi-Modal Input (screenshots) | 3/4 | Nice-to-have, not a daily need |
| Markdown Knowledge Wiki | 3/4 | RAG index serves similar purpose |
| Plugin/Extension Architecture | 3/4 | MCP protocol covers tool extensibility |
| Voice Command via Siri Shortcuts | 2/4 | Low consensus, niche use case |
| Deterministic Pre-Execution Policy Engine | 4/4 | Already have PolicyEngine, this is a refinement |
| Multi-company data isolation (Paperclip) | — | Gus is single-user. Not needed until GUS-to-GUS coordination (Phase 8B) |
| Agent termination as irreversible state (Paperclip) | — | Overkill for solo dev. Simple delete is fine |
| ClipHub marketplace (Paperclip) | — | Community marketplace makes sense post-distribution (Phase 8A) |
| 61 agent templates (Agency-Agents) | — | Start with 5-10 in 4F, expand based on actual usage |
| Multi-tool conversion scripts (Agency-Agents) | — | Gus agents run in Gus. No Cursor/Aider format conversion needed |
| Heartbeat expansion: assignment + automation triggers (Paperclip) | — | Good idea, fold into AgentScheduler when Phase 4 work begins |
| Atomic task checkout / database locking (Paperclip) | — | More important as agent count grows. Revisit in Phase 5 |
