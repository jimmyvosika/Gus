# GUS Updated Roadmap — March 11, 2026

**Date:** 2026-03-11 (integrates Autonomous Execution Directive + competitive research + execution quality work)
**Sources:** Previous roadmap (2026-03-09), Autonomous Execution Directive (Blitzy + Claude Code + Jimmy's vision), competitive research (Paperclip AI, Agency-Agents, Anthropic Skills Guide), execution quality plan completed today
**Lens:** What makes GUS a genuine autonomous project builder, not just a copilot
**Key docs:**
- `docs/plans/2026-03-11-gus-autonomous-execution-directive.md` — the full directive
- `docs/research/2026-03-09-competitive-research.md` — competitive research notes
- `docs/superpowers/plans/2026-03-11-execution-quality-master-plan.md` — today's 13-task plan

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
| Execution Quality v1 | Gemini token fix, Ollama health check, StepVerifier decoupling, deliverable check, isDev messages, dev toggle, clipboard copy, per-model stats, expandable input, preference learning, Q&A brief, text selection | Done (2026-03-11) |

---

## Phase 3: Morning Command Center + Project Intelligence

**What changed:** The Directive's gus-intel.json system and Blitzy's "ingestion" phase merge naturally with Phase 3. Morning Review becomes more powerful when GUS has persistent project understanding. We add project intelligence here because it's foundational — every later phase depends on GUS knowing its projects deeply.

**Why Jimmy wants this:** One screen shows everything that happened overnight. GUS knows every project without re-discovering it. The intel file means agents start with full context, not a blank slate.

### 3A. Morning Review as Actionable Inbox *(unchanged)*

The first thing Jimmy sees. Not a dashboard — an inbox he blasts through in 5 minutes.

**Sections:**
- **Needs Your Attention** — tasks awaiting review, questions from agents, failed steps
- **Completed Overnight** — successful tasks, one-tap to mark reviewed
- **In Progress** — what's running, ETA, resource usage
- **Today's Plan** — auto-generated from priorities, calendar, deadlines
- **Unblocked Today** — tasks that became ready overnight (from Waiting-On)

**Key behaviors:**
- Badge count in menu bar: "3 items need attention"
- Items disappear as Jimmy acts on them
- "Mark All Reviewed" for completed items
- Evidence from completed steps shown inline (from 4G)

**Files:** `MorningReviewView.swift`, `MorningReviewViewModel.swift`

### 3B. Calendar-Aware Scheduling via EventKit *(unchanged)*

Read-only EventKit. Pause heavyweight tasks during meetings. Resume between meetings. Focus blocks = zero interruptions.

**Files:** `CalendarService.swift`, modify `AgentScheduler.swift`

### 3C. True Idle Detection via IOHIDSystem *(unchanged)*

Detect when Jimmy is actually away. Idle > 5 min → run moderate/heavyweight tasks. User returns → gracefully pause.

**Files:** `IdleDetectionService.swift`, modify `AgentScheduler.swift`

### 3D. Project Intelligence File — gus-intel.json *(NEW — from Directive)*

Every project gets a persistent, structured intelligence file. This replaces the "re-discover the codebase every session" pattern with "read the cheat card."

**What it contains:**
- `techStack` — languages, frameworks, databases, versions
- `architecture` — pattern, entry points, key modules with file counts
- `dependencies` — internal packages, critical external deps
- `buildCommands` — frontend, backend, test, lint commands
- `conventions` — naming, testing, commit style
- `recentChanges` — dated summaries with affected files
- `knownIssues` — location, priority, description
- `fileIndex` — totals by type, hottest files, last modified timestamps

**Three update modes:**
1. **Full scan** — project init, major refactors, weekly. Tree-sitter AST parse + local embeddings. Minutes.
2. **Incremental scan** — before every task. `git diff --name-only` since last scan. Seconds.
3. **Post-task update** — after every completed task. What changed, what was added, new issues.

**How agents use it:**
1. Read intel file → instant project context (no re-discovery)
2. Check staleness → incremental scan if needed
3. Identify affected files → read ONLY those files
4. Prepare context package → focused bundle for local model or Claude Code

**Files:** `ProjectIntelService.swift`, `gus-intel.json` template, modify `AgentPipeline.swift` Phase 1

### 3E. Apple Reminders Sync *(unchanged, moved to optional)*

One GUS list per project in Apple Reminders. Two-way sync. 60-second polling.

**Files:** `RemindersSyncService.swift`

---

## Phase 4: Smarter Agents + Execution Pipeline

**What changed:** The Directive's 6-phase task pipeline and Blitzy's verification patterns merge with the existing Smarter Agents phase. The pipeline IS the agent — intelligence gathering, planning, approval gates, implementation, verification, and handoff. Progressive autonomy now maps to the Directive's 4 risk tiers. Budget enforcement and evidence-based completion become part of the pipeline's verification phase.

### 4A. 6-Phase Task Execution Pipeline *(NEW — from Directive, replaces simple agent flow)*

Formalize the agent pipeline into Blitzy-inspired phases with clear gates between them.

**Phase 0 — Task Intake:**
- Classify complexity: Simple (< 3 files) / Medium (3-10 files) / Complex (10+ files) / Massive (migration)
- Classify risk: Low (docs, tests) / Medium (feature code) / High (infrastructure, deploy, DB)
- Route to execution path (local-only, hybrid, full delegation)

**Phase 1 — Intelligence Gathering (always local, always free):**
- Read gus-intel.json for target project
- Run incremental scan if stale
- Build dependency graph for affected area
- Check knownIssues for relevance
- Output: structured context package

**Phase 2 — Planning (local model first):**
- Detailed plan: every file to create/modify/delete, approach, tests, docs
- Self-review: second pass critiques for gaps and risks
- Output: Agent Action Plan (AAP) with file impact map

**Phase 3 — Approval Gate (risk-tier dependent):**
- High risk → present AAP to Jimmy for approval
- Medium risk → present AAP, auto-proceed after timeout if no objection
- Low risk → auto-approve, log decision

**Phase 4 — Implementation:**
- Simple/Medium → local model: plan → code → test → verify loop
- Complex → local plans + Claude Code implements via headless mode with context package
- Massive → decompose into subtasks, execute in waves, verify each wave

**Phase 5 — Verification (always, no exceptions):**
- Compile check, lint check, full test suite, new test coverage
- Diff review by reviewer agent (different prompt/temperature)
- Architecture consistency check against gus-intel.json
- If any fail → iterate up to 3 cycles, then flag for human

**Phase 6 — Handoff:**
- Update gus-intel.json
- Summary: what changed, what was tested, what needs human attention
- Cost report: tokens used, API dollars spent
- Commit if approved by risk tier

**Files:** Major refactor of `AgentPipeline.swift`, new `TaskClassifier.swift`, new `ContextPackageBuilder.swift`

### 4B. Progressive Autonomy — Observe → Suggest → Act *(mostly unchanged)*

Mapped to the Directive's risk tiers:
- **Tier 1 (Critical):** Always require approval → Observe level
- **Tier 2 (Important):** Present plan, wait for approval → Observe/Suggest
- **Tier 3 (Standard):** Auto-approve, log → Suggest/Act
- **Tier 4 (Routine):** Execute silently → Act

Graduation logic and demotion rules unchanged from previous roadmap.

**Files:** Modify `TrustPattern.swift`, `PolicyEngine.swift`

### 4C. LLM Confidence Scoring *(unchanged)*

Structured output field on all LLM calls. Below threshold → ask human. Above → proceed (if autonomy allows). Log for calibration analysis.

**Files:** Modify `AgentPipeline.swift`, `LLMExtractionService.swift`

### 4D. Waiting-On State Machine *(unchanged)*

States: waitingOnHuman, waitingOnExternal, waitingOnTask, waitingOnSchedule. Auto-detect from chat, auto-unblock from email/calendar/task completion.

**Files:** New `WaitingState` enum, modify `ProjectTask.swift`

### 4E. Agent Budget Enforcement *(unchanged — from Paperclip)*

Per-agent and per-project monthly budget caps. Soft warning at 80%, hard pause at 100%. Cost dashboard. Monthly reset.

**Files:** Modify `AgentScheduler.swift`, new budget fields

### 4F. Evidence-Based Step Completion *(unchanged — from Agency-Agents)*

Steps require attached evidence (file paths, metrics, text snippets) to be marked complete. Acceptance criteria on ProjectTask.

**Files:** Modify `AgentStep.swift`, `AgentPipeline.swift`

### 4G. Enhanced Circuit Breakers *(unchanged)*

Anomaly detection (3x token usage average), cost trending, blast radius scoring, dead man's switch (48hr).

**Files:** Modify `AgentScheduler.swift`, new `AnomalyDetector.swift`

---

## Phase 5: Local Intelligence + Delegation

**What changed:** RAG gets superseded by the more comprehensive gus-intel.json approach (moved to Phase 3D). This phase focuses on making the intelligence actionable: context packages for Claude Code delegation, routing decisions, and cross-project learning. The Directive's "When to Use What" decision tree lives here.

### 5A. Claude Code Headless Integration *(NEW — from Directive)*

When a task exceeds local model capability, delegate to Claude Code via `claude -p` subprocess.

**The context package GUS hands off:**
```
TASK: [what to do]
PROJECT CONTEXT: [from gus-intel.json — stack, architecture, conventions]
FILES YOU NEED: [specific files with line numbers]
WHAT NEEDS TO CHANGE: [approach for each file]
CONSTRAINTS: [don't break X, follow pattern Y]
VERIFICATION: [test commands to run after]
```

**Implementation:**
- `claude -p` subprocess spawning with `--allowedTools`, `--output-format stream-json`
- Session chaining with `--resume <session_id>` across pipeline phases
- Budget control via `--max-turns`
- Parse structured JSON output back into GUS pipeline
- Secret scanning: regex-scan all outbound payloads, replace with [REDACTED]

**Files:** New `ClaudeCodeDelegator.swift`, `ContextPackageBuilder.swift`, modify `AgentPipeline.swift`

### 5B. Routing Decision Tree *(NEW — from Directive)*

Automated decision: handle locally or delegate to cloud?

**Decision factors:**
- Task complexity classification (from 4A Phase 0)
- Local model's historical success rate for this task type (progressive confidence)
- Estimated token cost for cloud delegation
- Current budget utilization
- Whether the change requires multi-file architectural reasoning

**Progressive confidence tracking:**
- Track success rate per (project, task-type) pair
- Local success 95%+ → auto-route to local for that type
- Local keeps failing → auto-escalate to Claude Code
- Self-tuning system that optimizes routing over time

**Files:** New `TaskRouter.swift`, modify `AgentPipeline.swift`

### 5C. Event-Sourced Audit Ledger *(unchanged)*

Every action → immutable event. TaskCreated, StepCompleted, PolicyDecision, CostIncurred, AutonomyChanged. Timeline with filters. Enables "what would have happened if..." replay.

**Files:** `AuditEvent.swift`, `AuditLedger.swift`

### 5D. Agent Config Versioning *(unchanged — from Paperclip)*

Numbered revisions on every config change. Diff view. One-click rollback. Keep last 50 per agent.

**Files:** New `AgentConfigRevision.swift`

### 5E. Parallel Multi-Agent Tasks *(unchanged — from Agency-Agents)*

Complex tasks spawn parallel sub-agents. Work concurrently, synthesis step merges results. Per-subtask budgets.

**Files:** Modify `ProjectTask.swift`, `AgentPipeline.swift`

### 5F. Iterative Refinement Loop *(unchanged — from Skills Guide)*

"Refine until quality threshold met" with max iterations and budget awareness.

**Files:** Modify `AgentPipeline.swift`, `AgentStep.swift`

---

## Phase 6: Visual Decision Points + Connectivity

**What changed:** The Directive's visual decision system is a major new capability that transforms how GUS communicates with Jimmy. It's paired with connectivity because both are about GUS's interface with the outside world — visual UI for human interaction, MCP for tool integration.

### 6A. Visual Decision Points *(NEW — from Directive)*

When GUS needs a human decision, render an interactive HTML page instead of terminal text.

**Architecture:**
1. GUS needs input → generate HTML from template
2. Spin up local HTTP + WebSocket server on available port
3. Open in browser (or render in GUS's UI panel)
4. Human clicks selection
5. WebSocket delivers choice back to GUS
6. GUS continues, server shuts down

**Template library:**
- **Option Picker** — A/B/C choices with descriptions and pros/cons
- **Layout Previewer** — side-by-side mockups of UI approaches
- **Architecture Diagram** — interactive component relationships
- **Diff Viewer** — before/after of proposed code changes
- **File Impact Map** — visual create/modify/delete breakdown
- **Agent Action Plan** — interactive AAP with file drill-down, execution route assignment, inline editing

**Key patterns (from Superpowers source):**
- WebSocket reconnection with event queuing
- Selection state management (single + multi-select)
- Fixed indicator bar at bottom
- Server-push reload for updates
- Zero dependencies (pure HTML/CSS/JS, no build step)
- Auto-detect light/dark mode

**Files:** New `VisualDecisionServer.swift`, `DecisionTemplateRenderer.swift`, HTML template files in `Resources/DecisionTemplates/`

### 6B. Live Progress Dashboard *(NEW — from Directive)*

While GUS executes in background, a live page shows progress accessible via local URL.

**Features:**
- Subtask status: queued → in progress → verifying → done / failed
- Real-time token usage and cost
- Test results as they complete
- Mid-task redirection capability
- Push notifications (webhook) for approval gates or failures

**Files:** New `ProgressDashboardServer.swift`, HTML template, WebSocket event stream

### 6C. MCP Client Protocol *(unchanged)*

One protocol → thousands of tool servers. Skills layer on top (MCP = kitchen, skills = recipes).

**Files:** `MCPClient.swift`, `MCPToolProvider.swift`

### 6D. Team Member Model *(unchanged)*

Name, email, role, projects, notification prefs, availability hours, skills.

**Files:** `TeamMember.swift`

### 6E. Skills as Workflow Packages *(unchanged — from Skills Guide)*

SKILL.md + scripts + references. Export/import. Runtime reference.

**Files:** `SkillPackage.swift`, `SkillImportExportService.swift`

### 6F. Project Config Export/Import *(unchanged — from Paperclip)*

Portable project setup packages. Clone setups for new projects.

**Files:** `ProjectExportService.swift`, `ProjectImportService.swift`

---

## Phase 7: Night Shift + Cross-Project Intelligence

**What changed:** This was "Architecture Hardening" — a maintenance phase. That's still needed but the Directive introduces two major capabilities that should come before distribution: Night Shift (autonomous overnight execution) and cross-project intelligence. Architecture hardening becomes a sub-phase.

### 7A. Night Shift Mode *(NEW — from Directive)*

Queue tasks before bed. GUS works through them autonomously. Full pipeline per task including verification.

**Morning delivery:**
- Summary of completed work with evidence
- Items needing human attention
- Cost breakdown for the night's work
- Any items that failed after 3 retry cycles

**Implementation:**
- Task queue with priority ordering and dependency awareness
- Sequential or parallel execution (respects resource limits)
- Automatic escalation for failures (notification, not just logging)
- Integration with Morning Review (3A) — night shift results feed directly into the inbox

**Files:** New `NightShiftScheduler.swift`, modify `AgentScheduler.swift`, modify `MorningReviewViewModel.swift`

### 7B. Cross-Project Intelligence *(NEW — from Directive)*

Patterns learned in one project inform others across the portfolio.

**Capabilities:**
- Security fix discovered in ShopJimmy → check across all projects
- Performance pattern from TrueFood → suggest in other RN projects
- Convention consistency checking across portfolio
- Shared knowledge graph (Neo4j or local store) for cross-project patterns

**Files:** New `CrossProjectIntelService.swift`, modify `ProjectIntelService.swift`

### 7C. Migration/Modernization Mode *(NEW — from Directive)*

For large transformations (Blitzy-scale):
1. Deep AST ingestion → map every function, class, import, dependency
2. Generate transformation spec
3. Dependency-ordered execution (leaf nodes first, work inward)
4. Wave-based parallel execution with per-wave verification
5. Semantic equivalence checking (new version matches old behavior)
6. Honest incompleteness reporting ("87% autonomous, 13% needs human")

**Files:** New `MigrationOrchestrator.swift`, `TransformationSpec.swift`

### 7D. Architecture Hardening *(moved from Phase 7, now a sub-phase)*

- **Swift 6 Actors** — replace `@unchecked Sendable` with proper actor isolation
- **Unified Message Bus** — pub/sub replaces direct service-to-service calls
- **OS-Level Sandbox** — agent CLI executions sandboxed per-project directory

**Files:** Various refactors across services

---

## Phase 8: Distribution

### 8A. BYOK Free Tier *(unchanged)*

Bring your own API keys. GUS is free. Revenue from optional premium features.

### 8B. GUS-to-GUS Coordination *(unchanged)*

Multiple GUS instances coordinate on shared projects. Requires audit ledger + team model.

### 8C. Agent Template Gallery + Community *(evolved from 4F)*

Pre-built agent personas with personality, instructions, rules, and success metrics. Initially bundled (5-10), later community-contributed. Three-level progressive disclosure.

**Initial templates:** Code Reviewer, Docs Writer, Email Triager, DevOps Monitor, Research Assistant, Project Coordinator, QA Tester

---

## Safety Rules (Non-Negotiable — from Directive)

### NEVER Without Human Approval
- Deploy to production
- Run production database migrations
- Delete directories (ask if > 5 file deletes)
- Push to main/master on team repos
- Install system-level packages
- Modify infrastructure files (Terraform, K8s, CI/CD)
- Send external API requests to non-allowlisted services

### ALWAYS Do
- Run full test suite before AND after every change
- Log every file read, write, and command executed
- Update gus-intel.json after every task
- Generate human-readable summary per completed task
- Report cost (tokens, API dollars) per task
- Flag uncertainty rather than guessing

### Exfiltration Protection
- Never send .env, SSH keys, API keys, passwords to cloud APIs
- Regex-scan all outbound payloads for secret patterns
- Replace detected secrets with [REDACTED]
- Log every access to sensitive files

### Resource Protection
- Block writes if disk > 95% full
- Hard-stop at budget limit per task
- Monitor memory during local inference (back off < 2GB free)
- Max 3 parallel agents on Jetson simultaneously

---

## Priority Rationale

The ordering reflects the Directive's philosophy: **persistent intelligence first, then smarter execution, then richer interaction, then scale.**

1. **Phase 3 (Morning Command Center + Project Intelligence)** — Two foundational pillars: Jimmy's daily experience (Morning Review) and GUS's project understanding (gus-intel.json). Everything after this is better because GUS knows its projects.

2. **Phase 4 (Smarter Agents + Execution Pipeline)** — The 6-phase pipeline IS the Blitzy-inspired "System 2 thinking." Progressive autonomy + budget enforcement + evidence-based completion = agents Jimmy can trust to run unsupervised.

3. **Phase 5 (Local Intelligence + Delegation)** — The routing decision: when to handle locally (free) vs. delegate to Claude Code (paid). Progressive confidence tracking makes this self-optimizing. Audit ledger builds trust for higher autonomy.

4. **Phase 6 (Visual Decision Points + Connectivity)** — Transform how GUS communicates. Interactive HTML pages for decisions instead of terminal text. MCP unlocks thousands of tools. Skills make workflows portable.

5. **Phase 7 (Night Shift + Cross-Project Intelligence)** — GUS works while Jimmy sleeps. Patterns flow between projects. Migration mode handles Blitzy-scale transformations. Architecture hardening prevents the growing codebase from becoming fragile.

6. **Phase 8 (Distribution)** — Share GUS with the world. BYOK model. Multi-instance coordination.

---

## What Moved, What's New, What's Deferred

### Moved
| Item | From | To | Why |
|------|------|----|-----|
| Project Context RAG (5A) | Phase 5 | Superseded by 3D | gus-intel.json is more comprehensive than RAG alone |
| Agent Template Gallery (4F) | Phase 4 | Phase 8C | Not needed until distribution; initial templates can be hardcoded |
| Architecture Hardening | Phase 7 (full phase) | Phase 7D (sub-phase) | Still needed but Night Shift and cross-project are higher priority |

### New (from Directive)
| Item | Phase | Source |
|------|-------|--------|
| gus-intel.json Project Intelligence | 3D | Directive Part 3 / Blitzy Phase 1-2 |
| 6-Phase Task Execution Pipeline | 4A | Directive Part 4 / Blitzy's pipeline |
| Claude Code Headless Integration | 5A | Directive Part 2.3 / Claude Code docs |
| Routing Decision Tree | 5B | Directive Part 5 |
| Visual Decision Points | 6A | Directive Part 9 / Superpowers |
| Live Progress Dashboard | 6B | Directive Part 9.5 |
| Night Shift Mode | 7A | Directive Part 6.3 |
| Cross-Project Intelligence | 7B | Directive Part 6.5 |
| Migration/Modernization Mode | 7C | Directive Part 6.4 / Blitzy case studies |

### Deferred (unchanged from previous roadmap)
| Idea | Why Deferred |
|------|-------------|
| Flow State Guardian | Calendar-aware scheduling covers most of this |
| Proactive Always-On Monitoring | Agents already have error recovery |
| Natural Language Policy Builder | Current rule editor works |
| Multi-Modal Input (screenshots) | Nice-to-have, not daily need |
| Voice Command via Siri | Low consensus, niche |
| 61 agent templates | Start with 5-10, expand based on usage |
| Atomic task checkout / DB locking | Revisit when agent count grows |
| GUS-to-GUS marketplace | Post-distribution (Phase 8) |
