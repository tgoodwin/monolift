# Monolift research — index

This is the entry point for current research notes and historical investigations. Add a link and short description here whenever a new research effort is saved.

New research notes use `YYYY-MM-DD-descriptive-topic.md` at the top level. Preserve older stable filenames and references. Supporting artifacts belong in descriptive subdirectories; temporary scratch belongs in `/tmp/`. Historical sprint records remain available, but new research does not use sprint planning or ledger updates by default.

## Start here

- [Research log — current direction and daily history](LOG.md). Read the newest entry first.
- [Initial partitioning research agenda](2026-10-13-partitioning-research-agenda-v1.md); subsequent revisions are recorded in the log.
- [Primary paper sources](index/sources.md) — workshop paper and Ignis PDFs, text extracts, and citation conventions.
- [Literature topic index](index/README.md) — earlier related-work notes grouped by topic.
- [V2 implementation guide](../site/docs/index.md) and [architecture decisions](../decisions/README.md).

---

## Inspiration research (pre-sprint, Apr 21 2026)

Long-form research notes from multiple models, produced during Monolift v2 scoping. These drove the paper-corpus manifest below and are the background reading behind ADRs 0015–0018. Not sprint outputs; kept as reference.

- `GEMINI-Monolift-Research.md` — Gemini's first pass on Monolift research directions.
- `GEMINI-Monolift-Research-II.md` — Gemini's second pass.
- `claude_comprehensive_research.md` — Claude's long-form survey.
- `claude_research_notes.md` — Claude's working notes.
- `codex-research-report.md` — Codex's research report.

## Paper-corpus infrastructure (built from inspiration research)

Bibliographic scaffolding for downloading and organizing the external research papers the inspiration notes referenced. Not research output itself; infrastructure for consuming related work.

- `manifest.yaml` — paper download manifest; batches, URLs, destination paths, tags.
- `fetch.sh` — download script; `./fetch.sh --batch N` for parallel workers.
- `download.md` — notes on the download workflow.
- `acm-manual-downloads.md` — papers requiring manual download (ACM paywall).
- `index/` — downloaded papers organized by category.
- [Primary paper sources](index/sources.md) — selected repository PDFs, citation conventions, and bibliographic metadata for the workshop paper and Ignis; topic reading notes remain in `index/`.

## SPRINT-0007 — canonical-shape classifier + state-class inference

State probes and spec-rules extracted during SPRINT-0007's classifier work. Referenced by ADR-0015 and ADR-0016.

- `SPRINT-0007-caddy-state-probe.json` — Caddy extract probe.
- `SPRINT-0007-pocketbase-state-probe.json` — PocketBase extract probe.
- `SPRINT-0007-spec-rules.md` — spec rules derived from the probes.

## SPRINT-0015 — archetype utility analysis (Apr 23 2026)

Follow-up research to SPRINT-0013 answering the complementary question: *given a liftable region, when does lifting it actually produce value, and when is it net-negative?* Three parallel runs (opus + gpt-5.4 + gemini) grounded in the PLOS '25 paper and v1 region annotations. See `utility-analysis/README.md` for the sprint-specific index.

**Canonical outputs:**

- `utility-analysis/utility-scenarios-v1.md` — narrative composite; primary artifact.
- `utility-analysis/archetype-catalog-v1.md` does not exist for this sprint (vocabulary unchanged from v1); see `utility-analysis/per-archetype-cards-v1.md` for per-archetype utility analysis.
- `utility-analysis/per-archetype-cards-v1.md` — utility cards per archetype.
- `utility-analysis/prioritization-implications-v1.md` — how utility reorders v1 prioritization.
- `utility-analysis/evaluation-ideas-v1.md` — concrete demo / benchmark scenarios.

**Source artifacts (preserved for transparency):**

- `utility-analysis/runs/opus/` — deep walk; two-axis structural model; dynamic-placement-eligibility as separate predicate.
- `utility-analysis/runs/gpt-5.4/` — operator-attention as utility cost; root-narrowing demo.
- `utility-analysis/runs/gemini/` — breakeven inequality framing; named scenario narratives.

## SPRINT-0013 — distribution-archetype transforms (Apr 22 2026)

Multi-model parallel research on distribution archetypes, the auto-lift-vs-suggest boundary, and candidate ADR-0016 state-class additions. The large composite effort — ~200 KB across canonical + source artifacts. See `../sprints/SPRINT-0013.md` for the plan and closeout.

**Canonical outputs (merged composite across three parallel runs):**

- `distribution-archetypes-v1.md` — narrative research note; primary artifact.
- `archetype-catalog-v1.md` — the 8-archetype catalog with per-gate pass records, retirements, cross-target citation matrix.
- `distribution-archetypes-followups.md` — four buckets (state-class additions for ADR-0016, ADRs ripe to draft, still-open empirical questions, implementation spikes).
- `annotations/README.md` + `annotations/{caddy,pocketbase,miniflux,listmonk,gitea,mattermost}.md` — per-target composite summaries with cross-run attribution.

**Source artifacts (individual runs, preserved for transparency):**

- `runs/opus/` — deepest walk; 7-archetype vocabulary; structural two-axis boundary model; 5 evidence-signal proposals.
- `runs/gpt-5.4/` — concise 4-archetype vocabulary; per-archetype threshold framing; `connection-hub-buffer` composite lens.
- `runs/gemini/` — broad bundle-coverage walk; contributed `filesystem-bound-singleton` archetype.
- `runs/gemini-run-1/` — first gemini attempt; sampled rather than exhaustive (violated the sprint's no-sampling fence). Preserved for transparency.
- `runs/gemini-run-2/` — second gemini attempt; MCP tool-infrastructure failure blocked subagent delegation. Preserved for transparency.

## Inspiration research (post-sprint, May 2026)

Targeted research into the industry shift back toward modular monoliths, focusing on economic and operational virtues identified in the 2016–2026 decade. These findings ground the Monolift "extraction path" philosophy.

- `modular-monolith-virtues-v1.md` — Synthesis of virtues, case studies (Amazon, Segment), and DDD technical blueprints.

---

## Partitioning research agenda (October 2026)

- [2026-10-13-partitioning-research-agenda-v1.md](2026-10-13-partitioning-research-agenda-v1.md) — high-level reframing around semantically admissible network boundaries, alternative application partitionings, and development and deployment policies. Connects the workshop and spring v2 work and identifies questions for subsequent research sessions.
- [2026-10-14-from-lifts-to-semantic-boundaries.md](2026-10-14-from-lifts-to-semantic-boundaries.md) — source-grounded comparison of workshop function lifts, interface lifts, and Ignis module boundaries; assesses Featherweight Go as a semantic scaffold and proposes operation-specific boundary contracts, admissibility obligations, and candidate correctness statements.
- [2026-10-14-semantic-foundations-options.md](2026-10-14-semantic-foundations-options.md) — compares FG, Goose/Perennial/Grove, three primary multitier formalizations, and Service Weaver; separates preservation from accepted-contract conformance and develops three scoped proof approaches around owned state, uncertain completion, and joint partitioning.
- [2026-10-14-tentative-partition-model.md](2026-10-14-tentative-partition-model.md) — tentative answers about partition contents, value-only boundary interactions, and preserved observations; one conservative admissibility rule and failure-aware refinement claim tested against pure computation, a singleton counter, and database-using logic.

## Thesis direction

- [Thesis direction](thesis-direction.md) — the PLOS ’25 experiments, proposed partitioning and transformation semantics, adaptive deployment control, and scope.
- [Full thesis proposal](thesis-proposal-2026-11-11.pdf) — the 24-page November 2026 proposal, including the Kamera context and the complete Monolift sections.
- `thesis-figures/` — PNG renderings of the two preliminary Monolift experiment figures used by that note.

## Go verification foundations (November 2026)

- [GoLean and Goose/Perennial for Monolift](2026-11-29-golean-goose-perennial.md) — compares executable Go semantics and differential testing with Iris ownership and component proofs; distinguishes Lean Perennial from Rocq/Grove and proposes a shared singleton-counter experiment.
- [GoCore cut-execution experiment](2026-11-29-gocore-cut-experiment.md) — exploratory design for running one GoCore program under several candidate cuts and comparing observable behavior before defining an admission verdict.
- [Monolift distribution requirements](monolift-semantic-requirements.md) — the properties a lift must preserve (state ownership, pass by value, and related requirements) and the differences it permits.

## How to add a new research effort

When a research session produces outputs here:

1. Save the main note as `YYYY-MM-DD-descriptive-topic.md`; place supporting artifacts in a descriptive subdirectory.
2. Add a dated section here linking each output and briefly describing it.
3. Link relevant agenda questions, primary sources, and prior investigations. Distinguish evidence from proposed claims.
4. Preserve earlier notes when a follow-up changes the conclusions and index the follow-up. Do not rename historical artifacts merely to match the new convention.
5. Prepend a dated entry to [LOG.md](LOG.md), linking the work and any prior conclusions it revises. Update the Obsidian log mirror. Preserve completed entries and earlier notes instead of injecting new scope decisions into them.
