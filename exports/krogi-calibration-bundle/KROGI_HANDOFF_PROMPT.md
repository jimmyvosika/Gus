# Prompt to send to Krogi AI (with this folder)

Attach or upload **the entire `generated/` directory** (all JSON + `KROGI_IMPORT.md`) from this bundle. Optionally also attach **`GUS_CALIBRATION_DISCOVERY_REPORT.md`** from the Gus repo root for full system context.

---

## Message you can paste

You are receiving a **machine-generated export from the Gus macOS app** (`gusExportVersion` in `manifest.json`). Your job is to design and implement a **Krogi-hosted calibration control plane** (web UI + job queue + workers) that can **import this data** and run large-scale evaluation jobs.

### What’s in the bundle

1. **`KROGI_IMPORT.md`** — Read this first. It explains the **two separate tracks** in Gus:
   - **Role calibration:** many scenario prompts × **pipeline agent roles** (`agent-roles.json` has full `systemPrompt` per `slug`) × models; judge must follow **`role-judge-contract.json`** (5 dimensions, 1–5 each, fixed JSON keys, composite 0–100 formula).
   - **Personality calibration:** one shared user prompt × **personalities** (`personalities.json`) × models; judge prompts are in **`personality-calibration-prompts.json`** (1–10 JSON `score` + `reason`).

2. **`role-calibration-prompts.json`** — Scenario questions; each row has a **stable `stableId`** (do not regenerate IDs).

3. **`agent-roles.json`** — Large file: every seeded role’s instructions for generation.

4. **`personalities.json`** — Built-in `AgentPersonality` records (mission, priorities, `systemPrompt` composition fields, etc.).

5. **`manifest.json`** — Index and export version.

### Product direction (owner requirements)

- **Web UI** to browse/import questions, roles, personalities, and model allowlists; show job progress.
- Run **at least N passes** (e.g. N=5) per **(model × personality × question)** **or** per **(model × role × prompt)** depending on which track we are emulating — clarify with owner which matrix they want on Krogi first (often both, but not necessarily the same job).
- **Cost guardrail:** after **2 passes**, if **no score exceeds threshold T** (e.g. 50 on the relevant scale), **stop further passes** for that cell, **persist partial scores**, mark cell as `abandoned_early` / `low_score`, continue with other cells.
- **Worker:** sequential **model install** (pull Ollama/HF model, run matrix for that model, **unload/delete**, next model) from an allowlist.
- **Post-process:** **Bradley–Terry** (or similar) **per personality** (and/or per role) to recommend a **small portfolio** of specialized models.

### Engineering expectations

- Preserve **judge JSON contracts** exactly so results could be reconciled with Gus parsers later.
- Treat this bundle as **read-only truth** for prompts/roles/personalities unless the owner bumps `gusExportVersion` and re-exports.

### Deliverables from you (Krogi)

- Architecture (API, DB, queue, worker).
- Importers for each JSON file.
- UI sketch or implementation plan aligned with the above.

---

## Regenerating `generated/`

From the Gus repo:

```bash
./scripts/krogi-export-to-repo.sh
```

Output: `exports/krogi-calibration-bundle/generated/`
