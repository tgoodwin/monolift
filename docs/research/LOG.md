# Monolift research log

Newest entries come first. The **Current direction** in the newest entry is the starting point for the next session. Entries record decisions and work, not implementation guarantees.

The repository copy is canonical. The Obsidian note “Monolift research log” is a navigation mirror; update both when recording a session. Detailed research notes remain linked historical artifacts.

## 2026-11-29 — Session 3 — Lean branch next-step discussion

### Current direction

The [thesis direction](thesis-direction.md) remains the baseline: establish admissible Go partitions separately from the controller's deployment and transition decisions. On `research/lean-experiments`, [the Lean architecture](monolift-liftability-architecture.md) explores checking abstract ownership/effect facts from Go SSA. No tool dependency or next implementation task was selected here.

### Findings and candidate next step

The [current Lean model](../../lean/MonoliftLean/Liftability.lean) proves a caller-write frame property over hand-authored traces. It does not establish that SSA summaries are sound, that receiver-derived state is exclusively owned, or that every admitted read still gets the right value after extraction. The branch removed its earlier GoLean experiment; the [preceding review](2026-11-29-golean-goose-perennial.md) still supports using GoLean as an independent test tool and Goose/Perennial later for one actual generated artifact. Suggested first experiment: connect the existing fixtures to a minimal SSA fact export and distinguish copied argument reads from live caller-heap dependencies. Keep unresolved effects explicit. No tests or proofs were run in this discussion.

### Next question

What is the smallest set of SSA evidence that lets Lean distinguish pure value operations, caller aliases, and a receiver that is only conditionally singleton-owned?

## 2026-11-29 — Session 2 — GoLean and Goose/Perennial comparison

### Current direction

The [post-presentation thesis direction](https://github.com/tgoodwin/monolift/blob/e37ffdd/docs/research/thesis-direction.md) is the baseline: derive admissible Go partitionings, then let an adaptive Kubernetes controller choose among supported deployments and transitions. Keep compiler preservation and transition safety distinct. GoLean, Goose/Perennial, and CSL are relevant foundations to evaluate, not adopted dependencies or established Monolift guarantees.

### Findings

The [source review](2026-11-29-golean-goose-perennial.md) updates the [October foundations comparison](2026-10-14-semantic-foundations-options.md#goose-and-perennial-executable-state-models-and-implementation-refinement): Perennial’s primary branch is now Lean with Iris WP and adequacy, while the Rocq branch supplies the fuller published crash and Grove stack. GoLean ships an executable model and differential validation, not a program logic in the reviewed repo. Both frontends are trusted and produce different semantics. The suggested first use of both is to share fixtures and an abstract operation contract, not build a cross-model proof bridge.

### Next question

Can the current compiler emit a fixed singleton counter cut that Goose can translate and GoLean can help test on shared fixtures? Start with failure-free results and state effects; separately test and specify a lost reply after execution. No builds or proofs were run in this review.

## 2026-11-29 — Proposal and Obsidian scope audit

### Current direction

The November [thesis direction](thesis-direction.md) proposes a compiler for admissible Go partitionings and an adaptive Kubernetes controller that chooses among supported deployments. Stateful singletons can be extracted at startup; dynamic switching targets eligible stateless or externally backed operations. The [October CSL thread](#2026-10-19--session-3--csl-as-a-lens-for-partition-contracts) remains a candidate approach to ownership contracts and compiler preservation, not a selected proof method. This audit adopts no scope change or new guarantee.

### Findings

Compared `../proposal` (commit `ac25fb4`, especially `sections/liftability.tex` and `sections/adaptive-control.tex`), the upstream thesis direction, and the Obsidian research notes. The proposal PDF on `origin/main` (`e37ffdd`) matches `tgoodwin_proposal.pdf` byte-for-byte and predates the November 25 source edits. The October log and its vault mirror agreed but did not point to the November scope. The placement concept note treats a controller as optional, whereas the proposal makes adaptive control a thesis thrust while leaving policy novelty secondary. Historical notes remain intact. The proposal's failure-channel, equivalence, and transition claims need sharper distinctions: reporting is not safe handling, failure-free preservation is not failure-aware conformance, and two admissible deployments do not establish a safe transition between them.

### Next question

What is the minimum adaptive-controller deliverable for the thesis, and what must an operation's contract establish before it can switch between local and remote execution? The October singleton example remains useful for testing the separate compiler-preservation question.

## 2026-10-19 — Session 3 — CSL as a lens for partition contracts

### Current direction

Explore concurrent separation logic (CSL) as a way to clarify what a partition is, express its contracts, and reason about whether those contracts hold in compiled distributed code. Mutable application state remains contained within partitions; explicit external resources and singleton stateful partitions remain supported concepts. Grove and Goose/Perennial are possible resources, not selected foundations.

### Clarification and open direction

Broadens the preceding compiler-preservation discussion: the user's interest is in CSL's application to both the definition of partitions and verification of their compiled realization, rather than a commitment to Grove or a particular compiler-proof workflow.

Candidate questions are how ownership and permissions express state containment, how operation specifications expose permitted interactions, and how composition relates partition-local reasoning to the distributed program. These are avenues to investigate, not established results or adopted formal definitions. Logical separation must not be silently equated with physical process separation; communication and failures still need explicit semantics.

### Next question

Try expressing one singleton partition's state and operations using a small CSL-style specification, then identify what obligations its compiled call boundary introduces. Use that exercise to assess the fit of CSL and existing distributed separation-logic work before choosing proof infrastructure.

## 2026-10-19 — Session 2 — Compiler contract preservation clarified

### Current direction

Investigate using Grove and related Go verification machinery to verify that Monolift's compiler passes preserve the contracts we define. Mutable application state remains contained within partitions; pure computations, singleton stateful services, and explicit external databases remain relevant. No verification framework has been adopted.

### Clarification

The user clarified the preceding entry: the intended subject is the compiler's partitioning transformations and their contract preservation, not proving a scheduling or placement policy correct. Grove is an appealing candidate foundation, not an automatic compiler verifier. How to connect its reasoning to the actual passes and generated code remains to be investigated.

### Next question

For one compiler pass and a precisely stated boundary contract, what source assumptions and target guarantees would a preservation theorem require, and which parts could Grove/Goose/Perennial support? Distinguish a proof of a modeled transformation from verification of its implementation.

## 2026-10-19 — Building on existing verification foundations

### Current direction

Investigate formal guarantees for partitioning strategies, with mutable application state contained within partitions and explicit cross-partition operations. Pure computations, singleton stateful services, and external databases remain in scope; Monolift does not synchronize application memory across partitions. Conservative refusal remains valid. No proof framework or theorem has been selected.

### Discussion and candidate direction

The user expressed interest in building on Goose or Grove to establish guarantees about the partitioning strategies themselves. This develops the foundations question from the October 14 analyses, rather than restricting these tools to a later RPC-runtime verification task.

A candidate research structure is to define admissibility conditions for a strategy, then prove that applying it preserves specified application observations or satisfies an independently defined failure-aware contract. Goose/Perennial/Grove are possible semantic and proof foundations; their existing guarantees do not automatically establish a partitioning transformation correct. The connection from source Go to the model and from the model to generated distributed code remains a proof obligation.

### Next question

Which existing definitions and proof rules can support a theorem for one simple partitioning strategy, and what new transformation proof is required? Distinguish preservation of application specifications from preservation of all observable behavior. Retain the state-containment scope while assessing the machinery.

## 2026-10-14 — Session 3 — Tentative partition model completed

### Current direction

Investigate a small semantic account of admissible partitions. Mutable application state stays within a partition; Monolift does not synchronize application memory across partitions. Pure computations, persistent singleton services, and explicit external databases are included. Conservative refusals are intentional. Replication, migration, recovery protocols, and scheduler design are outside this investigation. No calculus or correctness theorem has been adopted.

### Work completed

Completed Astra's requested analysis in [A tentative partition model](2026-10-14-tentative-partition-model.md), and indexed it. The note answers the three questions with one proposed model, a conservative admissibility rule, and one candidate correctness statement, applied to a pure function, singleton counter, and database-using logic. It draws selectively on the workshop, Ignis, Service Weaver, multitier formalizations, FG, and Goose/Perennial/Grove. No compiler or corpus work was run.

### Tentative findings, not adopted decisions

- A partition contains computation, private mutable state, initialization, and local handles bound to explicit external resources. The database remains external; a singleton counter remains contained state.
- Boundary calls carry supported value copies and declared outcomes, without mutable aliases bypassing containment. Breaking global writes or concrete-type assertions can justify refusal.
- The candidate claim is finite-observation refinement of the original program extended only with explicitly accepted network failures. The proposed initial transport contract permits delay/loss and uncertain completion, assumes at-most-once dispatch, and excludes automatic retries/fallback. Those transport assumptions need evidence.
- The same contract must exclude duplicated singleton state and duplicate effects, including after lost responses. A proposed state-transition model is not yet a Go semantics or a compiler correctness proof.

### Relationship to prior work

Completes the [Session 2 dispatch](#2026-10-14--session-2--tentative-partition-model-dispatched) and applies the agreed [state-containment scope](#2026-10-14--state-containment-and-formal-semantics). It narrows, rather than adopts wholesale, the alternatives in [From lifts to semantic boundaries](2026-10-14-from-lifts-to-semantic-boundaries.md) and [Semantic foundations options](2026-10-14-semantic-foundations-options.md). Earlier notes and log entries were preserved.

### Next question

Review whether the proposed external-effect and uncertain-completion contract is acceptable. If so, write source/target transition rules for the three examples and test the one refinement claim, beginning with a counter increment whose response is lost. Do not treat the proposal as an agreed implementation direction before that review.

## 2026-10-14 — Session 2 — Tentative partition model dispatched

### Current direction

Develop a small formal account of admissible partitions. Mutable application state stays within a partition; cross-partition interactions are explicit. Pure computations, persistent singleton stateful partitions, and access to external databases are relevant. Monolift does not synchronize state across partitions. Conservative refusals are intentional; general replication, migration, recovery, and scheduler design are not prerequisites.

### Work initiated

Dispatched Astra with high reasoning to propose tentative answers to:

1. What computation, state, and external connections belong to a partition?
2. What can cross its boundary without bypassing state containment?
3. What observable behavior should remain true after separation, and how are network failures explicitly introduced?

The requested output is a short tentative model, an admissibility rule, and one candidate correctness statement, exercised against a pure function, singleton counter, and database-using application logic. The agent will consider the workshop, Ignis, Service Weaver, multitier formalizations, Featherweight Go, and Goose/Perennial, building on the two existing analysis notes.

### Relationship to prior work

Continues [State containment and formal semantics](#2026-10-14--state-containment-and-formal-semantics). This dispatch adopts no new theorem or formalism. The resulting model will be a proposal for discussion, not a validated guarantee.

### Next question

Review the tentative answers for simplicity, fidelity to the agreed scope, and a meaningful preservation claim before choosing a calculus or proof tools.

## 2026-10-14 — State containment and formal semantics

### Current direction

Investigate when a program can be divided into partitions that execute separately under explicit network contracts. **Mutable application state is contained within a partition; Monolift does not synchronize shared mutable memory across partitions.** Containment concerns access and aliases, not merely where a variable is declared.

The model includes pure computation partitions, persistent singleton partitions such as a counter service, and partitions accessing explicitly external databases or services. Stateless application containers with externalized state are an important motivation, but do not exclude singleton stateful partitions.

Use conservative refusals: global writes can make a function lift inadmissible, and concrete-type assertions that would break after interface lifting can cause refusal. Developers can refactor to satisfy the rules. The exact treatment of external effects remains to be defined; database access is not implicitly pure.

Network failures are explicit. Establishing admissible partitions does not require solving general state synchronization, replication, migration, or scheduler design. Functions and interfaces are useful workshop observations, not predetermined primitives of a calculus.

### Work completed

- Compared workshop function/interface lifts with Ignis and assessed Featherweight Go in [From lifts to semantic boundaries](2026-10-14-from-lifts-to-semantic-boundaries.md).
- Investigated Go verification and multitier proof approaches in [Semantic foundations options](2026-10-14-semantic-foundations-options.md).
- Made the workshop and Ignis PDFs and searchable extracts available for version control; indexed them in [Primary paper sources](index/sources.md). Service Weaver and the multitier survey already exist in the local literature collection.
- Created the Obsidian research map and linked concept notes. Added repository and agent navigation.
- Adopted dated research notes rather than sprint planning; historical sprint artifacts remain in place.

### Revisions and clarifications

Refines the [October 13 agenda](2026-10-13-partitioning-research-agenda-v1.md) and the two October 14 analyses above.

- Externalized state is a motivation, not a restriction to stateless partitions.
- “Owned mutable component” is expressed more directly as mutable state contained within a partition.
- The analyses' broad descriptors and operation taxonomies are exploratory checklists, not commitments to support every interaction.
- Semantic mismatches can justify refusal; formalization need not implement transparent workarounds.
- No calculus, proof assistant, or correctness theorem has been selected. Agent recommendations remain proposals.
- Earlier scope clarifications were inserted into the agenda and analysis notes during this discussion. Those edits already exist; from this entry onward, revisions are recorded here rather than repeatedly rewriting earlier notes.

### Next question

What small formal model can express state containment, explicit boundary interactions, and conservative admissibility? Use the workshop and Ignis as concrete references, and assess Featherweight Go, Goose/Perennial, and multitier formalisms as possible sources of definitions and proof techniques. Choose the observations and supported failure assumptions before committing to a theorem or tool.

## 2026-10-13 — Reframing around partitioning

Reconstructed from the discussion and saved agenda, rather than a contemporaneous daily log.

### Direction at that point

Reframe Monolift around semantically justified possible partitions and the development/deployment choices they enable. Moving from a modular workshop application to increasingly messy production code is useful engineering, but is not itself the central research question.

### Work completed

Wrote the [partitioning research agenda](2026-10-13-partitioning-research-agenda-v1.md), connecting the workshop and spring v2 work. Identified local development, resource/cost-oriented deployment, and diagnostic-guided refactoring as applications of the framework.

### Carried forward

Define admissibility against explicit semantics and contracts. Preserve the distinction between establishing possible partitions and choosing among them operationally. The October 14 entry narrows the state model and formal-research scope.

## Keeping this log

- Prepend a dated entry after substantive research work or a change of direction. Include current direction, work and links, what it revises, and the next open question.
- Carry forward a concise, self-contained current direction so readers need not reconstruct it from older entries.
- For later work on the same day, prepend a separately labeled session entry; do not silently rewrite an earlier decision.
- Treat completed entries and dated research notes as historical snapshots. Record substantive corrections in a new entry linking the affected passage. Mechanical link/typo fixes are fine.
- Keep detailed analysis in linked notes and artifacts in the research index. This is a research journal, not a sprint ledger or task checklist.

