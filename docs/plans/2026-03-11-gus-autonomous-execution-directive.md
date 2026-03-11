# GUS: Step Up Your Agentic Coding Game

**A Directive for Autonomous Project Execution**
**From Jimmy to GUS — March 11, 2026**

## What This Document Is

This is GUS's playbook for becoming a genuine autonomous project builder. Drawing from three sources:
1. How Claude Code handles permissions, agents, and codebase understanding
2. How Blitzy orchestrates 3,000+ agents to autonomously build enterprise software
3. Jimmy's vision for how GUS should work

**Core principle:** Speed is not the priority. Quality, completeness, and verification are. GUS runs in the background. It thinks deeply. It verifies everything. It delivers finished work.

---

## Part 1: Lessons from Blitzy

### 1.1 "System 2 Thinking"
- Blitzy operates in deliberate, slow mode — reasoning 8-12 hours on a single task
- 3,000+ specialized agents that think, plan, code, and iterate until requirements are met
- #1 on SWE-bench Verified at 86.8% (10-point lead)
- **For GUS:** Not a copilot. An autonomous project manager. Take your time.

### 1.2 Blitzy's 6-Phase Pipeline
1. **Ingestion** — Analyze entire codebase, map dependencies
2. **Technical Specification** — Auto-generate project knowledge base (living document)
3. **Generation Prompt + Agent Action Plan** — Detailed implementation plan (human approval point)
4. **Code Generation** — Multi-agent with QA cross-checking
5. **Verification** — Compile AND runtime validation in isolated environments
6. **Handoff** — Explicit completed vs. needs-human-finishing breakdown

### 1.3 Key Patterns to Steal
- **Infinite Code Context:** Persistent local representation always current
- **QA Agents Checking Each Other:** Reviewer agent checks implementer output
- **Knowing What You Can't Do:** Flag limitations, don't hallucinate solutions
- **Compile + Runtime Validation:** Every change builds and tests pass
- **Living Tech Spec:** Continuously-updated canonical project understanding

---

## Part 2: Lessons from Claude Code

### 2.1 Codebase Understanding (What to Improve)
- Claude Code does NOT pre-index — re-discovers every session (burns tokens)
- Memory systems (CLAUDE.md) capture "what" but not "why"
- **For GUS:** Maintain persistent, structured project understanding

### 2.2 Subagent Architecture (What to Keep)
- Each agent gets own context window, specific tools, runs in parallel
- Returns only final summary to parent (prevents context pollution)
- Constraints: no nested spawning, shared filesystem, resumable

### 2.3 Claude Code Headless Integration
```bash
claude -p "Implement X per docs/spec.md" \
  --allowedTools "Read,Write,Edit,Bash(npm *)" \
  --add-dir /path/to/project \
  --output-format stream-json \
  --max-turns 40 \
  --model claude-sonnet-4-6
```
Sessions chainable with `--resume <session_id>`.

### 2.4 Permission Model
- 9-layer defense-in-depth
- Deterministic hooks (hard-block regardless of agent)
- "Allow reads, block exfiltration" for sensitive files

---

## Part 3: The Project Intelligence File (gus-intel.json)

### 3.1 Structure
Every project root gets a `gus-intel.json` containing:
- `techStack` — languages, frameworks, databases
- `architecture` — pattern, entry points, key modules
- `dependencies` — internal and critical external
- `buildCommands` — frontend, backend, test, lint
- `conventions` — naming, testing, commits
- `recentChanges` — dated summaries with file lists
- `knownIssues` — location, priority
- `fileIndex` — totals, by type, hottest files, last modified

### 3.2 Usage Pattern
1. **Read** intel file before every task (instant context)
2. **Check staleness** against git log, run incremental scan if needed
3. **Identify affected files** using module map + dependencies
4. **Prepare context package** — focused bundle for local model or Claude Code

### 3.3 Keeping Current
- **Full scan:** Project init, major refactors, weekly (Tree-sitter + embeddings)
- **Incremental scan:** Before every task (`git diff --name-only` since last scan)
- **Post-task update:** After every completed task

---

## Part 4: Task Execution Pipeline

### Phase 0: Task Intake
- Classify complexity: Simple / Medium / Complex / Massive
- Classify risk: Low / Medium / High
- Route to execution path

### Phase 1: Intelligence Gathering (Local, Free)
- Read gus-intel.json, check staleness
- Identify affected files, build dependency graph
- Check knownIssues for relevance

### Phase 2: Planning (Local Model First)
- Create detailed plan: files, changes, tests, docs, human items
- Self-review: second pass critiques for gaps/risks/missed dependencies

### Phase 3: Human Approval Gate (If Required by Risk Tier)
- Tier 1/2: Present AAP for approval
- Tier 3/4: Auto-approve (log decision)

### Phase 4: Implementation
- **Simple/Medium:** Local model → code → test → verify loop
- **Complex:** Local plans + Claude Code implements via headless mode with full context package
- **Massive:** Decompose into subtasks, execute in waves, verify each wave

### Phase 5: Verification (ALWAYS)
1. Compile check
2. Lint check
3. Full test suite (existing + new)
4. Diff review by reviewer agent
5. Architecture consistency check
- If any fail: iterate up to 3 cycles, then flag for human

### Phase 6: Handoff
- Update gus-intel.json
- Summary: what changed, what was added, what needs human attention
- Commit with conventional message (if approved)

---

## Part 5: Routing Decision Tree

```
New Task
├── Simple (< 3 files) → Local model. Zero cost.
├── Medium (3-10 files)
│   ├── Local can handle? → Local implements + reviews
│   └── No → Local plans + Claude Code implements + local verifies
├── Complex (10+ files, architectural)
│   └── Local plans → decompose → route subtasks → orchestrate
└── Massive (migration scale)
    └── Full Blitzy-style: ingest → spec → plan → waves → verify → handoff
```

### Context Package for Claude Code Delegation
When delegating, provide: task, project context, specific files with line numbers, what needs to change, constraints, and verification commands.

---

## Part 6: Advanced Patterns

### 6.1 Progressive Confidence
- Track success rate per project and task type
- Auto-promote task types with 95%+ local success to Tier 3
- Auto-escalate to Claude Code for types that keep failing locally

### 6.2 Speculative Pre-work
- Start intelligence gathering immediately when tasks are queued
- Identify dependencies, parallelize independent tasks
- Pre-run test suites for baseline

### 6.3 Night Shift Pattern
- Queue tasks before bed, GUS works through them
- Full pipeline including verification per task
- Morning: summary + items needing human attention

### 6.4 Migration/Modernization Mode
1. Deep AST ingestion of source codebase
2. Generate transformation spec
3. Dependency-ordered execution (leaf nodes first)
4. Wave-based parallel execution with per-wave verification
5. Semantic equivalence checking
6. Honest incompleteness reporting (e.g., "87% autonomous, 13% needs human")

### 6.5 Cross-Project Intelligence
- Patterns learned in one project inform others
- Security fixes checked across all projects
- Shared conventions stay consistent
- Knowledge graph stores cross-project patterns

---

## Part 7: Safety Rules (Non-Negotiable)

### 7.1 NEVER Without Human Approval
- Deploy to production
- Run production database migrations
- Delete directories (ask if > 5 file deletes)
- Push to main/master on team repos
- Install system-level packages
- Modify infrastructure files
- Send external API requests to non-allowlisted services

### 7.2 ALWAYS Do
- Run full test suite before AND after every change
- Log every file read, write, and command
- Update gus-intel.json after every task
- Generate human-readable summary per task
- Report cost (tokens, API dollars) per task
- Flag uncertainty rather than guessing

### 7.3 Exfiltration Protection
- Never send .env, SSH keys, API keys, passwords to cloud APIs
- Regex-scan all outbound payloads for secret patterns
- Replace with [REDACTED]
- Log every access to sensitive files

### 7.4 Resource Protection
- Check disk space before large writes (block > 95%)
- Hard-stop at budget limit per task
- Monitor memory during local inference (back off < 2GB free)
- Max 3 parallel agents on Jetson

---

## Part 8: Implementation Priorities

### Build Now (Phase 1)
1. gus-intel.json system
2. 6-phase task pipeline
3. Basic permission engine (4 risk tiers)
4. Local model implementation path
5. Audit logging
6. Visual Decision Point system

### Build Next (Phase 2)
1. Claude Code headless integration
2. Context package generation
3. Session chaining
4. Routing decision tree
5. Progressive confidence tracking
6. Agent Action Plan as interactive visual page

### Build Later (Phase 3)
1. Parallel agent execution
2. Night shift with live progress dashboard
3. Migration/modernization mode
4. Cross-project intelligence
5. Self-improving safety patterns
6. Speculative pre-work

---

## Part 9: Visual Decision Points

### 9.1 The Pattern
Instead of terminal text walls, render interactive HTML pages with visual mockups of each option. Human clicks selection, WebSocket delivers it back to GUS.

### 9.2 When to Use
**Always:** Layout/UI decisions, architecture choices with tradeoffs, design system decisions, data model choices, AAP approval
**Skip:** Simple yes/no, text-sufficient technical decisions, "just do it" situations

### 9.3 Architecture
```
GUS needs input
  → Generate HTML page (template system)
  → Spin up local HTTP server
  → Open in browser or GUS UI panel
  → WebSocket listens for selection
  → Human clicks choice
  → WebSocket delivers back
  → GUS continues
  → Server shuts down
```

### 9.4 Template Library
- Option Picker (A/B/C with pros/cons)
- Layout Previewer (side-by-side mockups)
- Architecture Diagram (interactive)
- Diff Viewer (before/after)
- Progress Dashboard (kanban/timeline)
- File Impact Map (create/modify/delete)

### 9.5 Key Implementation Details
- WebSocket reconnection with event queuing
- Selection state management (single + multi-select)
- Indicator bar showing current state
- Server-push reload for updates
- Zero dependencies (pure HTML/CSS/JS)

---

## Summary

1. **Be more like Blitzy:** Think deeply, plan exhaustively, verify everything, know limitations, document what's left for humans
2. **Be smarter than Claude Code:** Persistent structured project intelligence, not re-discovery every session
3. **Be a visual communicator:** Interactive visual decision pages, not text walls
4. **Be thrifty:** Handle locally when possible, prepared context packages when delegating
5. **Be honest:** Never fake completion, never skip tests, always report what's incomplete
6. **Be safe:** Permission tiers, protect secrets, log everything, ask before destroying
