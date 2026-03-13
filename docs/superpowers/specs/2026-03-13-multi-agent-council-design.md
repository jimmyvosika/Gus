# Multi-Agent Council System — Design Spec

**Date:** 2026-03-13
**Status:** Approved
**Scope:** Core agent infrastructure — independent agents with message bus, council voting, personality discovery

## Overview

A multi-agent council system where independent AI agents with specialized reasoning personalities collaborate on tasks. Agents communicate via a shared message bus, debate approaches, vote on solutions, and auto-resolve decisions with a human review queue. The system auto-discovers new specialist personalities when expertise gaps are detected.

## Design Decisions

- **Independent agents + message bus** (not shared pipeline with personas)
- **Real-time chat view + summary** for agent conversations
- **Auto-resolve with human review queue** for disagreements
- **Personality discovery in Phase 1** (not deferred)

---

## 1. AgentPersonality — Reasoning Framework Registry

A personality is a JSON-defined reasoning framework, not a character. Each changes an agent's system prompt: thinking style, priorities, output structure.

### Data Model

```
AgentPersonality
├── id: String (kebab-case, e.g. "systems-architect")
├── name: String ("Systems Architect")
├── category: PersonalityCategory
│   (.engineering, .ideation, .research, .strategy, .qualityControl)
├── mission: String
├── thinkingStyle: String
├── priorities: [String]
├── avoidances: [String]
├── outputFormat: String? (optional structured output template)
├── bestModelID: String? (learned — which model performs best)
├── confidence: Double (0.0–1.0, learned performance score)
├── version: Int (evolution tracking)
├── isBuiltIn: Bool (true for 25 core, false for discovered)
├── usageCount: Int
├── successRate: Double
└── createdAt: Date
```

### System Prompt Generation

Each personality compiles to a system prompt injected before the task prompt:

```
ROLE: Senior distributed systems architect
MISSION: Design scalable infrastructure
THINKING STYLE: Component-based reasoning. Analyze failure modes. Consider scaling.
PRIORITIES: reliability, scalability, modularity
AVOID: single points of failure, unnecessary complexity
OUTPUT: Structured architecture proposal with component diagram
```

### The 25 Core Personalities

**Idea Generation:** Creative Brainstormer, Product Visionary, UX Designer, Storyteller, Concept Synthesizer

**Engineering:** Systems Architect, Software Engineer, Platform Specialist, DevOps Engineer, Performance Optimizer

**Research:** Research Scientist, Data Analyst, Domain Expert, Context Analyst, Knowledge Synthesizer

**Business Strategy:** Startup Strategist, Market Analyst, Operations Planner, Financial Analyst, Growth Hacker

**Quality Control:** Skeptical Reviewer, Security Engineer, Risk Analyst, Efficiency Auditor, Decision Judge

### Storage

- Built-in: bundled JSON files, loaded on first launch
- Discovered: `~/Library/Application Support/GUS/personalities/discovered/`
- Retired: `~/Library/Application Support/GUS/personalities/retired/`
- Registry merges built-in + discovered on load

### Key Detail

The personality changes the system prompt, not the model. `ModelRouter` still assigns the best model for the step type; the personality is layered on top.

---

## 2. AgentChannel — The Message Bus

Project-scoped group chat for agent communication. File-backed for massive logs.

### Data Model

```
AgentChannel
├── id: UUID
├── projectID: UUID
├── sessionID: UUID (ties to CouncilSession)
├── name: String
├── createdAt: Date
└── segments: [ChannelSegment] (on-disk file references)

ChannelMessage
├── id: UUID
├── channelID: UUID
├── senderPersonalityID: String? (nil = human)
├── senderModelID: String?
├── recipientPersonalityID: String? (nil = broadcast, specific = DM)
├── messageType: ChannelMessageType
│   (.proposal, .critique, .question, .answer, .vote, .consensus, .status, .humanDirective)
├── content: String
├── metadata: [String: String]
├── timestamp: Date
└── segmentIndex: Int
```

### File-Backed Segments

- Messages appended to JSONL segment files: `channel-{id}-seg-{000}.jsonl`
- Each segment caps at ~1000 messages or 1MB, rolls to next
- Stored in `~/Library/Application Support/GUS/channels/`
- In-memory: only current segment loaded. Older segments loaded on-demand for scrollback
- SwiftData `AgentChannel` model stores metadata; message content lives in files

### Message Routing

- **Broadcast** (`recipientPersonalityID == nil`): all agents see it
- **DM** (`recipientPersonalityID == "security-engineer"`): only that agent sees it, but visible to human in UI
- **Human directive** (`.humanDirective`): high-priority input, all agents see on next turn

### Agent Context Injection

Before each turn, agent gets last N messages (default 20) plus any DMs addressed to it, appended to prompt alongside task context and personality system prompt.

---

## 3. CouncilSession — The Orchestrator

Spawns agents, manages turns, triggers debate rounds, drives convergence.

### Data Model

```
CouncilSession
├── id: UUID
├── taskID: UUID
├── channelID: UUID
├── phase: CouncilPhase
│   (.assembling, .proposing, .debating, .voting, .executing, .delivering, .completed, .failed)
├── assignedPersonalities: [String]
├── roundNumber: Int
├── maxRounds: Int (default 3)
├── decisions: [CouncilDecision]
├── createdAt / completedAt: Date?
└── costCents: Int
```

### Session Lifecycle — 7 Phases

1. **Assembling** — Analyze task, pick 3-5 relevant personalities. Always includes Devil's Advocate. Lightweight LLM call to classify domain and select.

2. **Proposing** — Each agent produces independent proposal with its personality prompt. Run in parallel. Posted to channel as `.proposal`.

3. **Debating** — Each agent reads all proposals, posts `.critique` with strengths/weaknesses/suggestions. Agents can DM each other. Up to `maxRounds` (default 3). Early exit if agreement > 0.8.

4. **Voting** — Each agent scores every proposal: correctness, feasibility, innovation, clarity (1-10). Weighted by personality `confidence`. Posted as `.vote`.

5. **Executing** — Winning approach handed to existing `AgentPipeline`. Council output becomes pipeline's task spec. Executing agent gets winning personality.

6. **Delivering** — Pipeline delivery phase runs normally. Output posted as `.consensus`. Summary generated.

7. **Completed/Failed** — Cleanup, persist performance data, update confidence scores.

### Turn Management

Agents take turns within each phase (rotate order during debate). Each gets latest channel messages injected before its turn. Prevents runaway costs.

### Integration with AgentPipeline

Council wraps the pipeline. Phase 5 delegates to `AgentPipeline.run()`. Existing cost guards, circuit breakers, and fallback chains still apply.

### Cost Control

- Per-session budget: quick=200¢, overnight=1000¢, multiDay=3000¢
- Debate rounds capped if budget running low
- Existing `CostGuard` handles execution phase separately

---

## 4. CouncilVote & Review Queue

### Vote Model

```
CouncilVote
├── id: UUID
├── sessionID: UUID
├── voterPersonalityID: String
├── proposalPersonalityID: String
├── scores: VoteScores
│   ├── correctness: Int (1-10)
│   ├── feasibility: Int (1-10)
│   ├── innovation: Int (1-10)
│   └── clarity: Int (1-10)
├── rationale: String
└── timestamp: Date
```

### Weighted Scoring

```
rawScore = (correctness + feasibility + innovation + clarity) / 4.0
weight = voterPersonality.confidence (0.0–1.0)
weightedScore = rawScore * weight
proposalFinalScore = sum(weightedScores) / sum(weights)
```

### Consensus Resolution

- Top proposal > 7.0 and leads by > 1.0: **clean win**, auto-proceed
- Top two within 1.0: **merge** — consensus-builder agent combines best elements
- All proposals < 5.0: **weak council** — flag for personality discovery, escalate to human

### Agreement Confidence

```
agreementScore = 1.0 - (stddev of proposal final scores / mean)
```

- > 0.8: high confidence, auto-resolve
- 0.5–0.8: moderate, auto-resolve but flag for review
- < 0.5: low confidence, escalate to human via QuestionRouter

### CouncilDecision (Review Queue)

```
CouncilDecision
├── id: UUID
├── sessionID, taskID: UUID
├── question: String
├── winningProposal: String (summary)
├── runnerUp: String? (summary)
├── finalScore: Double
├── agreementScore: Double
├── wasAutoResolved: Bool
├── humanOverride: String?
├── reviewedAt: Date?
└── timestamp: Date
```

Persisted to `~/Library/Application Support/GUS/council-decisions.json`. Morning review UI shows unreviewed decisions. Override feeds back into personality confidence adjustment.

---

## 5. PersonalityDiscovery — Auto-Creating New Specialists

### Trigger Conditions (any fires discovery)

- Council session scores all proposals < 5.0 (weak council)
- Task domain has no matching personality category
- Human overrides > 3 decisions in same domain within 7 days
- ModelRouter can't classify step type into any personality's domain

### Discovery Pipeline — 5 Stages

1. **Gap Detection** — Analyze failed/weak sessions. LLM identifies missing expertise. Output: domain label + gap description.

2. **Candidate Generation** — Cloud LLM generates 2-3 candidate personality definitions (JSON matching AgentPersonality schema).

3. **Benchmark Testing** — Run each candidate against 5 test prompts (1 from failing task + 4 synthetic). Test on each available model to find best pairing.

4. **Scoring** — Score outputs on relevance, depth, actionability (1-10). Select winning candidate + best model.

5. **Registry Addition** — Save to `personalities/discovered/`, set `isBuiltIn = false`, post notification, log to review queue.

### Evolution

- `successRate` drops below 0.4 over 10+ uses → auto-retired
- `successRate` stays above 0.7 → confidence boosted

### Guard Rails

- Max 10 discovered personalities at any time
- Discovery runs at most once per council session
- Budget cap: 50¢ per discovery pipeline
- Human can delete any discovered personality from settings

---

## 6. UI

### Council Channel View

New tab alongside existing "Chat" tab in task detail. Shows live agent conversation.

- Color-coded agent badges with personality name + model
- DMs shown inline, indented with `→ recipient`
- Phase indicator + round counter + running cost at top
- Vote results as highlighted summary cards
- Input box at bottom posts `.humanDirective` messages
- Auto-scrolls during live sessions, scrollback loads older segments on demand

### Morning Review Queue

New dashboard card — "Council Decisions". Shows unreviewed auto-resolved decisions with Accept/Override/View Full Debate buttons. Also shows discovered personalities with Keep/Delete/View Benchmark.

### Personality Settings Pane

New tab in Settings. Shows all 25 built-in + discovered personalities with confidence scores, usage counts, success rates. Toggle enable/disable. Delete button for discovered ones.

---

## 7. Error Handling & Testing

### Error Handling

- Agent LLM failure during debate: skip that agent for the round. 3 failures → remove and replace with next-best personality.
- All agents fail: fall back to single-pipeline mode (current GUS behavior via FallbackChainExecutor).
- Append-only JSONL for channel messages: crash-safe persistence.
- Crashed sessions: on relaunch, detect sessions with phase != completed/failed, offer resume or abandon.

### Testing Strategy

- Unit: PersonalityRegistry (load, merge, CRUD)
- Unit: CouncilVote scoring math (weighted scores, agreement, merge triggers)
- Unit: AgentChannel (message routing, segment rollover, DM filtering)
- Integration: mock LLM → full council session lifecycle through all 7 phases
- File-backed: segment creation, rollover at 1000 messages, on-demand loading

### Integration with Existing Systems

- `AgentScheduler`: new `useCouncil: Bool` flag per task (overnight/multiDay default to council, quick skips)
- `TaskChatView`: new [Council] tab when council session exists
- `DashboardView`: review queue card
- `SettingsView`: personalities pane
- `QuestionRouter`: council escalates low-confidence decisions same way pipeline questions escalate
- Existing cost guards apply during execution phase
