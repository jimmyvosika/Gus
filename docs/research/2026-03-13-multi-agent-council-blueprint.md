# Multi-Agent AI System — Master Blueprint

## Source
User-provided design document, March 13, 2026. Originally designed for a separate multi-agent chat app; to be adapted for GUS.

## 1. System Overview
Multi-agent AI architecture where several AI models collaborate to solve problems:
- Multiple AI models working together
- Specialized AI personalities (roles = reasoning frameworks)
- Internal debate and consensus building
- Automatic discovery of new expert personalities
- Continuous performance tracking

## 2. Core Concept: Personalities as Reasoning Strategies
A personality is NOT a character — it's a specialized reasoning framework that changes:
- Reasoning style, priorities, biases, output structure

Flow: Prompt → Model Council → Specialized Personalities → Discussion/Debate → Consensus → Final Answer

## 3. The 25 Core Personalities

### Idea Generation
1. Creative Brainstormer
2. Product Visionary
3. UX Designer
4. Storyteller
5. Concept Synthesizer

### Engineering
6. Systems Architect
7. Software Engineer
8. Platform Specialist
9. DevOps Engineer
10. Performance Optimizer

### Research
11. Research Scientist
12. Data Analyst
13. Domain Expert
14. Context Analyst
15. Knowledge Synthesizer

### Business Strategy
16. Startup Strategist
17. Market Analyst
18. Operations Planner
19. Financial Analyst
20. Growth Hacker

### Quality Control
21. Skeptical Reviewer
22. Security Engineer
23. Risk Analyst
24. Efficiency Auditor
25. Decision Judge

## 4. Council Decision Algorithm
1. Independent Proposals — each model answers separately
2. Debate — models review each others' answers (strengths, weaknesses, missing ideas)
3. Scoring — criteria: correctness, feasibility, innovation, clarity (1-10)
4. Weighted Voting — per-model weights based on track record
5. Consensus Builder — merge best elements, resolve conflicts

## 5. Anti-Groupthink Measures
- Devil's Advocate personality (mandatory critic)
- Reliability metrics: council score, reasoning depth, answer similarity, disagreement level
- Trigger: if consensus_high AND reasoning_depth_low AND answer_similarity_high → discovery

## 6. Personality Discovery Engine
Trigger: council_score < threshold for multiple tasks
Process: Detect missing expertise → Generate candidates → Create tests → Evaluate → Select → Add to registry

## 7. Personality Registry Structure
```json
{
  "name": "Systems Architect",
  "mission": "design scalable systems",
  "thinking_style": "structured engineering reasoning",
  "priorities": ["reliability", "scalability"],
  "best_model": "qwen2.5-coder",
  "confidence": 0.91
}
```

## 8. Personality Prompt Design
Each personality prompt defines: Role, Mission, Thinking Style, Priorities, Biases, Output Format

## 9. Techniques for Small Models (7-8B)
1. Role Compression (short prompts)
2. Step-Based Reasoning (forced structure)
3. Multiple Drafts (generate 3, pick best)
4. Task Decomposition
5. Model Specialization (code vs reasoning)
6. Short Debate Rounds (3 rounds)
7. Tool Integration
8. Structured Output
9. Knowledge Memory
10. Temperature Diversity

## 10. Long-Term Evolution
System becomes: AI Organization with workers (models), job roles (personalities), departments (teams), meetings (council), hiring (discovery), performance reviews (tracker)
