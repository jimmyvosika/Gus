# GUS: Comprehensive System Overview & Brainstorming Prompt

---

## What Is GUS?

GUS (formerly FlowShift/ShyftBlox) is a **macOS menu bar application** that acts as an autonomous AI project manager. It sits in your menu bar, manages multiple projects simultaneously, breaks work into tasks, decides what the AI can handle autonomously vs. what needs human involvement, prioritizes intelligently, executes work overnight while you sleep, and communicates with you and your team through multiple channels (WhatsApp, Slack, in-app, email).

Think of GUS as a **tireless AI chief of staff** — it understands every project you're working on, knows what's blocked and what's ready, figures out the optimal order to tackle things, handles the autonomous work itself, and surfaces only the decisions that genuinely need a human brain.

**Tech stack:** Swift 6, SwiftUI, SwiftData, macOS 15+, XcodeGen. Native macOS app — not Electron, not a web wrapper. Runs locally with full access to the filesystem, terminal, and local development tools.

**Current state:** 25 SwiftData models, 35+ services, 13 ViewModels, 39 views, 389 passing tests. The core autonomous execution engine is functional, the OpenClaw remote agent integration is complete (12 phases), and the overnight batch system works. Active development areas include multi-user support, deeper communication integrations, and smarter task intelligence.

---

## The Vision

GUS is being built for **knowledge workers who juggle many projects** — developers, agency owners, freelancers, managers. The core promise:

1. **You tell GUS what needs to happen.** Add tasks to projects. GUS figures out the rest.
2. **GUS investigates each task** — what does it actually involve? What skills are needed? Is this autonomous AI work or does it need a human? Which humans? What are the dependencies?
3. **GUS prioritizes intelligently** — across all your projects, considering urgency, deadlines, dependencies, who's available, what can run in parallel, and what makes the best use of your (limited) human attention.
4. **GUS executes autonomously** — lightweight tasks run in the background while you work. Heavy research and execution happens overnight while you sleep. You wake up to completed work.
5. **GUS communicates proactively** — if it needs something from you, it asks via WhatsApp/Slack/app. If it needs something from a team member, it reaches out to them directly. If it finishes work, it notifies you.
6. **GUS learns your preferences** — which tools it can use without asking, which operations need approval, what your risk tolerance is. It builds trust over time.

**The end state:** You manage projects at the strategic level — setting goals, reviewing work, making decisions — while GUS handles the operational complexity: scheduling, prioritizing, executing, coordinating, and communicating.

---

## How GUS Works — Architecture Deep Dive

### The Data Model (25 SwiftData Models)

**Core Project Management:**
- **Project** — A project with name, weekly time goal, color/emoji, scheduling rules, local folder path, and launch actions (shell commands that run when you start a focus block)
- **ProjectTask** — A task within a project. Has an owner (human, AI, or waiting-on-human), progress state (fresh → investigating → inProgress → awaitingReview → done), estimated minutes, urgency flag, snooze date, recurrence schedule, and dependency links to other tasks
- **ProjectRules** — Fine-grained scheduling constraints per project. Uses a 42-byte bitmask representing 7 days × 48 half-hour slots, allowing rules like "only work on this project weekdays 9am-5pm" or "prefer evenings for this project"
- **Session** — Time tracking records for focus blocks (start/end, active/paused seconds)

**AI Agent Execution:**
- **AgentStep** — An individual step in an AI pipeline. Contains: instruction, resource weight (lightweight/moderate/heavyweight), provider, token usage, output/artifact paths, retry budget, dependency on other steps, execution type (local API or OpenClaw remote), and status tracking
- **WorkOrder** — Authorization to send work to OpenClaw (the remote agent gateway). Contains: objective, constraints, acceptance criteria, data classification, sandbox policy, cost limits, and progress tracking
- **StepReceipt** — Completion record linking a work order to its step with outcome, evidence, tokens used, and cost
- **TaskMessage** — Two-way chat messages between AI and human within a task context. Supports questions, status updates, artifacts, and reply deadlines
- **PipelineAuditEvent** — Comprehensive audit trail with 13 event types tracking every significant pipeline decision

**Overnight & Batch Execution:**
- **OvernightBatch** — Record of an overnight execution run with item counts, session IDs, error summaries
- **TonightQueueEntry** — Manually curated items for overnight execution (shell commands or agent prompts)
- **WorkbenchSession** — Process/tmux session records with stdout capture, exit codes, artifact paths, PID tracking

**Scheduling & Planning:**
- **Week** — Weekly planning with skip blocks, project reordering per day, and overrides
- **WeeklyOverride** — Per-project adjusted goals and carryover for a specific week
- **PlanQueueItem** — Items in the planning queue (project + suggested minutes + time bucket + status)

**Meeting Intelligence:**
- **MeetingTranscript** — Imported meeting transcripts (txt/vtt/srt) with extraction status
- **WorkItem** — Action items extracted from meetings with assignee, auto-execute flag, command template, and dependencies

**Policy & Security:**
- **PolicyRule** — Rules for auto-approval/denial/escalation with scope (global/project/session/time), agent type, tool/command/path pattern matching, risk level, and priority
- **PolicyAuditEntry** — Full audit log of every policy decision with arguments, risk level, decision made, user overrides
- **TrustPattern** — Learning system that tracks how many times a user approves a particular operation. After 3 approvals of the same pattern, it auto-graduates to auto-approve

**Configuration:**
- **TokenUsageRecord** — Per-LLM-call tracking with provider, model, input/output tokens, estimated cost
- **SecretEntry** — Reference to secrets stored in macOS Keychain (values never in the database)
- **OpenClawConfig** — OpenClaw gateway configuration (WebSocket URL, auth token, feature toggles, connection status)

### The Pipeline: How AI Work Gets Done

When a task is queued for AI execution, it flows through a **4-phase pipeline**:

```
┌──────────────┐    ┌──────────────┐    ┌──────────────┐    ┌──────────────┐
│ INVESTIGATING │───▶│ DECOMPOSING  │───▶│  EXECUTING   │───▶│  DELIVERING  │
│              │    │              │    │              │    │              │
│ "What does   │    │ "Break into  │    │ "Run each    │    │ "Summarize,  │
│  this task   │    │  concrete    │    │  step with   │    │  notify,     │
│  actually    │    │  steps"      │    │  retries &   │    │  mark done"  │
│  involve?"   │    │              │    │  guards"     │    │              │
└──────────────┘    └──────────────┘    └──────────────┘    └──────────────┘
```

**Phase 1 — Investigating:** The LLM reads the task, understands context, and may ask clarifying questions. If questions arise, they're routed through the QuestionRouter to the appropriate channel (in-app popup, WhatsApp, Slack, email).

**Phase 2 — Decomposing:** The LLM breaks the task into 2-6 executable steps, each with a title, instruction, resource weight, estimated time, and dependencies. Data classification is assigned from the parent task.

**Phase 3 — Executing:** Steps run sequentially (respecting dependency order) with multiple safety layers:
- **DataClassificationEnforcer** checks every tool call against the sandbox policy
- **CostGuard** enforces per-step and per-pipeline spending limits
- **CircuitBreaker** halts execution if too many failures cascade
- **RetryPolicy** handles transient failures with exponential backoff
- **ProviderRateLimiter** prevents API throttling across providers
- Steps can route to local API execution (Gemini/OpenAI/Grok/Claude) or to **OpenClaw** for remote agent sessions

**Phase 4 — Delivering:** Results are collected, a completion summary is generated, the human is notified (WhatsApp if configured), artifacts are stored, and the task is marked done.

### The Scheduler: Deciding What to Work On

GUS uses a **scoring algorithm** (TaskScorer) to rank all eligible tasks:

```
score = 0
  + 50 points if urgent
  + min(30, age_in_days)           // older tasks get priority
  + project.priorityBoost          // user-set project importance
  + quick_win_bonus                // small tasks get a bonus (max 20 pts)
  + resource_weight_modifier       // heavyweight gets +15 at night, -10 during day
                                   // lightweight gets +10 during day
  + 5 if already in-progress       // momentum bonus
```

**Time-of-day intelligence:** The scheduler understands that heavyweight work (long research, complex coding) should happen when the computer is idle (overnight), while lightweight tasks (quick fixes, status checks) fit between the user's active work sessions. This is enforced through the resource weight system:
- **Lightweight** (1 unit): Quick tasks, status checks, small edits — run anytime
- **Moderate** (2 units): Medium complexity — neutral scheduling
- **Heavyweight** (4 units): Research projects, major implementations — prefer idle/overnight

**Auto-pickup logic:** Every 60 seconds, the AgentScheduler:
1. Fetches all AI-owned tasks that aren't done
2. Filters by time-of-day eligibility (respects project schedule rules)
3. Filters out snoozed, waiting-on-human, and inactive project tasks
4. Scores and sorts by the formula above
5. Starts pipeline for top candidate if concurrency budget allows

### Overnight Batch Execution

GUS can wake your Mac, execute queued work while you sleep, and have results ready by morning:

1. **Queue items** via the Work Graph tab or menu bar
2. **PowerScheduler** uses macOS `pmset` to schedule system wake at the configured start hour (default 2 AM)
3. **AgentScheduler** loads the queue, respects dependency ordering (topological sort), and runs up to N concurrent sessions
4. **PolicyEngine** switches to overnight mode — only low-risk operations allowed, no network writes, no credential access, file writes restricted to project directories
5. **On completion**, sends WhatsApp summary ("Overnight batch: 5 completed, 1 failed") and goes back to sleep

### OpenClaw Integration (Remote Agent Execution)

OpenClaw is an **external agent gateway** that enables remote, isolated agent sessions. GUS connects via WebSocket to a local gateway (default: ws://127.0.0.1:18789).

**How it works:**
1. Pipeline identifies a step with `executionType == "openclaw"`
2. **WorkOrderDispatcher** creates a WorkOrder with objective, constraints, sandbox policy, and cost limits
3. Opens an OpenClaw session via the gateway
4. Sends the objective + context to the session
5. **WorkOrderEventRouter** listens for events: `session.started`, `session.progress`, `session.completed`, `session.failed`
6. On completion, a **StepReceipt** records the outcome, evidence, tokens, and cost
7. Has polling fallback — if events stop for 2+ minutes, directly queries session status

**Data classification flows through:** Each work order carries the sandbox policy constraints (which tools are allowed, whether file writes are permitted, cost caps per step) encoded as JSON, so the remote agent respects the same security boundaries.

**Use cases for OpenClaw:**
- Running agent tasks in isolated sandboxes (no access to host filesystem)
- Distributing work across multiple machines
- Running long-duration tasks that shouldn't tie up the local machine
- Future: cloud-based agent execution for heavier workloads

### Policy Engine: The Approval Autopilot

Every tool call an agent makes goes through the **PolicyEngine** for approval:

1. **Risk Classification:** Tool + command + file path → risk level (low/medium/high/critical)
2. **Overnight Restrictions:** Stricter rules during batch execution
3. **Trust Patterns:** Has this exact operation been manually approved 3+ times? → auto-approve
4. **Policy Rules:** Match against user-defined rules (tool patterns, command regex, path regex, risk level → action)
5. **Default Risk-Based:** low → approve, medium → ask, high → ask, critical → deny

**Trust learning:** When a user manually approves an operation, GUS records the signature (e.g., "Bash(git status)", "Write:*.swift"). After 3 approvals of the same signature, it auto-graduates — no more prompts for that operation. This means GUS gets less annoying over time while maintaining safety for novel operations.

### Data Classification & Sandbox Enforcement

Four security tiers that control what agents can do:

| Level | File Writes | Network Writes | Credential Access | Human Approval | Max Cost/Step |
|-------|-------------|----------------|-------------------|----------------|---------------|
| Public | Yes | No | No | No | $2.00 |
| Internal | Yes | Yes | No | No (audit logged) | $5.00 |
| Confidential | No | No | No | Yes (+ audit) | $1.00 |
| Restricted | No | No | No | Yes (+ audit) | $0.50 |

**Universal denied commands** (regardless of classification): `sudo`, `rm -rf /`, `chmod 777`, `curl|sh`, `git push --force`, `kill -9`

**Credential path protection:** Operations touching `.env`, `.ssh`, `.aws`, `credentials`, `secrets`, `.pem`, `.key`, `id_rsa` paths are always blocked unless explicitly allowed.

### Cost Tracking & Budget Controls

GUS tracks every LLM call with full cost attribution:
- Per-call: provider, model, input/output tokens, estimated cost, context label
- Per-step: budget cap from sandbox policy
- Per-pipeline: configurable total budget with circuit breaker
- Per-day: daily spending limit (default $50)
- Dashboard: Charts showing daily spending, provider breakdown, and per-call details

**Supported providers and pricing:**
- Claude ($3/$15 per 1M input/output tokens)
- OpenAI ($2.50/$10)
- Gemini ($0.10/$0.40)
- Grok ($3/$15)
- OpenClaw (tracked via StepReceipt)
- Ollama (local, $0)

### Multi-Agent Coordination

When multiple pipelines run simultaneously:
- **PipelineCoordinator** prevents directory conflicts (only one pipeline can work in a directory at a time)
- **Global CircuitBreaker** shared across all pipelines — trips if 10 failures in 20-item window
- **ProviderRateLimiter** uses token-bucket algorithm per provider to prevent API throttling
- **Inter-pipeline messaging** allows pipelines to broadcast events (task completed, conflict detected)
- **TaskDependencyGraph** enforces topological ordering so dependent tasks wait for prerequisites

### Error Recovery

Multiple layers of resilience:
- **RetryPolicy** with exponential backoff + jitter (transient errors retried up to 3x)
- **CircuitBreaker** (local per-pipeline + global across all pipelines) — fail-fast for cascading failures
- **DeadLetterQueue** — detects steps stuck in "running" for >30 minutes, moves to dead letter for human review or automatic recovery
- **Crash recovery** — on app restart, resets any steps that were mid-execution back to pending
- **Orphan recovery** — audit events track and recover orphaned steps

### The UI

**Menu Bar (always visible):**
- Current focus block with countdown timer
- Active agent pipeline count and phase summary
- Active OpenClaw work order count
- Top 3 tasks for current project
- Next suggested block from the planner
- All projects with task counts, urgency indicators, remaining time
- Pending agent question badge

**Main Window (8 tabs):**
1. **Dashboard** — Projects grid with progress bars + 7-day interactive plan
2. **Autopilot** — Policy rules, trust patterns, audit log
3. **Workbench** — tmux session management for isolated execution
4. **Work Graph** — Overnight queue, work items from meetings, morning review
5. **Sessions** — OpenClaw work order management
6. **Costs** — Spending dashboard + Performance metrics (segmented)
7. **Agent** — 3-pane chat interface for AI task conversations
8. **History** — Session history

**Settings:**
- General (overnight execution config)
- AI Providers (API keys for Claude/OpenAI/Gemini/Grok)
- WhatsApp (Meta Cloud API credentials + webhook)
- OpenClaw (gateway connection)
- Secrets (project-scoped credential management)

### Communication Channels

GUS communicates through multiple channels via the **QuestionRouter**:
- **In-app** — Popup questions, chat interface, menu bar badges
- **WhatsApp** — Task completion alerts, overnight batch summaries, questions from agents, trust pattern graduations (via Meta Cloud API)
- **Slack** — Planned integration for team communication
- **Email** — Planned integration for external stakeholders

---

## What's Built vs. What's Planned

### Completed
- Full project/task/session management with scheduling
- 4-phase AI pipeline (investigate → decompose → execute → deliver)
- Autonomous task auto-pickup with intelligent scoring
- Overnight batch execution with system wake scheduling
- OpenClaw remote agent gateway integration (12 phases)
- Policy engine with trust learning (auto-approve after 3 approvals)
- Data classification and sandbox enforcement (4 tiers)
- Cost tracking with per-step/per-day budgets and circuit breakers
- Multi-agent coordination (directory locks, rate limiting, dependency graph)
- Pipeline audit trail (13 event types)
- Error recovery (retry, circuit breaker, dead letter queue, crash recovery)
- WhatsApp notifications (outbound: completions, batch summaries, questions)
- Performance monitoring dashboard
- Meeting transcript import and work item extraction
- Local API server (port 19820) with CLI integration
- 389 passing tests

### In Progress / Planned
- **Phase 2: Autopilot UI** — Policy rule editor, audit log viewer, trust learning UI (backend done, UI partially done)
- **Phase 3: CLI Shadow Workbench** — Full tmux isolation for agent execution
- **Phase 4: Meeting Ingestion + Work Graph** — Deeper integration of meeting intelligence
- **Phase 5: Overnight Batch Execution** — Polish and reliability improvements
- **WhatsApp Bidirectional** — Inbound task creation via WhatsApp (add tasks, specify project, set as human/AI, recurring schedules)
- **Multi-user support** — User accounts, authentication, per-user data isolation (currently single-user only)
- **Slack integration** — Send messages to team members, receive responses
- **Smarter task decomposition** — Better understanding of what requires human involvement and who specifically

---

## Key Gaps & Open Questions

### 1. Multi-User & Authentication
Currently GUS is a single-user macOS app. There's no user account system, no login, no authentication beyond the local API bearer token. For other people to install and use GUS, we need:
- User account creation and authentication
- Per-user data isolation (separate SwiftData stores or row-level security)
- Potentially a server component for account management
- License/subscription management

### 2. Team Awareness
GUS doesn't currently know about your team. When it decomposes a task and discovers human involvement is needed, it doesn't know:
- Who your team members are
- What their roles/skills are
- How to reach each person (WhatsApp number, Slack handle, email)
- Their availability/timezone
- What they're currently working on

### 3. External Stakeholder Communication
Beyond your direct team, projects often involve external people (clients, vendors, partners). GUS needs to:
- Understand who external stakeholders are per project
- Know appropriate communication channels and etiquette for each
- Handle different response time expectations
- Track what's been communicated and what responses are pending

### 4. Project Intelligence Depth
When a new task is added, GUS's investigation phase could go deeper:
- Analyze the project codebase to understand complexity
- Check git history for related changes
- Look at similar past tasks for effort estimation
- Identify which files/systems will be affected
- Predict potential blockers before they happen

### 5. Idle Detection
The scheduler uses time-of-day heuristics, but doesn't have true idle detection:
- Is the user actively using the keyboard/mouse?
- Is the CPU under heavy load from other apps?
- Is there enough RAM available for heavyweight tasks?
- Is the user in a meeting (calendar integration)?

---

## Brainstorming Request

Given everything described above, please analyze GUS and provide ideas in these categories:

### A. Architecture & System Design Improvements
- What architectural patterns or changes would make GUS more robust, scalable, or maintainable?
- Are there better approaches to any of the current systems (scheduling, pipeline, policy engine)?
- What would a multi-user architecture look like while keeping the native macOS experience?
- How should we handle data sync if/when we add cloud backup or multi-device support?

### B. Intelligence & Decision-Making Enhancements
- How can the task investigation phase be smarter about understanding what work actually involves?
- What additional signals should the scoring algorithm consider (calendar, email, Slack activity, git activity)?
- How should GUS handle conflicting priorities across projects?
- What machine learning or pattern recognition could improve over time (beyond the current trust pattern learning)?
- How should GUS handle uncertainty — when it's not sure if something is autonomous or needs a human?

### C. Communication & Team Coordination
- What's the best architecture for multi-channel communication (WhatsApp + Slack + email + SMS + in-app)?
- How should GUS model team members, their skills, availability, and communication preferences?
- How should GUS handle the "waiting on someone" state — escalation policies, reminder cadence, alternative paths?
- What about integrating with project management tools (Jira, Linear, Asana, Notion) for team visibility?

### D. Safety, Security & Trust
- What additional safety nets should exist for autonomous execution?
- How should the trust learning system evolve (beyond simple approval counting)?
- What about data privacy when GUS reads project files, codebases, and communications?
- How should we handle secrets rotation, credential lifecycle, and access auditing?
- What guardrails are needed for the overnight batch system specifically?

### E. Integrations & Ecosystem
- What external services/APIs would make GUS significantly more powerful?
- Calendar integration for availability-aware scheduling?
- Git/GitHub integration for PR reviews, issue tracking, deployment monitoring?
- Cloud storage integration for artifact management?
- Browser automation for web-based tasks?
- What about voice interaction (Siri, system dictation)?

### F. User Experience & Onboarding
- How should new users set up GUS for the first time?
- What's the right balance between autonomy and asking for permission?
- How should GUS explain what it did and why (transparency/explainability)?
- What visualization would help users understand their project health at a glance?
- How should the "morning review" experience work — reviewing overnight work?

### G. Business Model & Distribution
- What's the right way to package GUS for other users (Mac App Store, direct download, enterprise)?
- What features should be free vs. paid?
- How should we handle the OpenClaw dependency — should it be optional or required?
- What about a "GUS Cloud" for users who don't want to run agents locally?

### H. Novel Capabilities
- What capabilities would be genuinely new and differentiated vs. existing AI assistants?
- How could GUS leverage its persistent, always-on nature in ways that chat-based AI can't?
- What about proactive suggestions — GUS noticing things without being asked?
- Could GUS manage non-software projects (writing, research, business operations)?
- What about GUS coordinating with other people's GUS instances for team projects?

Please be specific and practical. For each idea, briefly explain: what it is, why it matters, and how complex it would be to implement (simple/moderate/complex). Prioritize ideas that would have the highest impact on making GUS a genuinely useful autonomous AI assistant that people would pay for.
