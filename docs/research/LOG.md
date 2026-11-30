# Monolift research log

Newest entries come first. The **Current direction** in the newest entry is the starting point for the next session. Entries record decisions and work, not implementation guarantees.

## 2026-11-30 — Session 5 — Unified cut roots and an advisor-facing conceptual account

### Current direction

Explain the desired interprocedural reachability and effect analysis over the selected operation and its callees. Use cut roots for all sources of memory access on that side, and context roots for the surrounding program. Track sharing, reads/writes, escapes, and their preservation under a boundary model. The selected activation's bindings contribute roots; no separate semantic analysis of that frame was identified as necessary. Root discovery, changes during execution, and conservative summaries remain research obligations.

### Agreed clarification and documentation

The user wants the [concepts document](../../experiments/gocore-cut/CONCEPTS.md) to support an advisor discussion by explaining the intended analysis. Reworked it around that purpose, replacing the current-evidence table with analysis goals and consolidating cut roots and the boundary-roots placeholder into one concept. This revises [Session 4](#2026-11-30--session-4--concepts-distinguish-the-analysis-goal-from-the-current-probe): implementation status belongs here, while concise TODOs identify unfinished definitions in the conceptual account. Frame-specific sets can still explain provenance or support instrumentation. No new algorithm or implementation task was selected. The user also asked to avoid repeated “X, not Y” constructions and incidental caveat paragraphs.

### Implementation details retained from the prior account

- [Footprint.atEntry](../../experiments/gocore-cut/Monolift/Footprint.lean#L116) currently derives `cutRoots` from the selected environment and arguments, and `callerRoots` from suspended continuation frames. The conceptual cut/context root sets are broader analysis goals. The current snapshot has no independent global roots or complete view of other goroutines; [closure capture traversal](../../experiments/gocore-cut/Monolift/Footprint.lean#L14) covers captures present in inspected values. Unsupported pointer-bearing forms need explicit unknown handling, and recursive, repeated, or concurrent activations need precise identification.
- The [JSON report](../../experiments/gocore-cut/Monolift/Footprint.lean#L143) calls ordinary result cells `transferRoots`, removes those cells from `overlap`, and computes `writesOutsideTransfer = writes - transferRoots` and `writesIntoCaller = writesOutsideTransfer ∩ callerReachable`. These exemptions are shallow. Empty reported overlap supplies insufficient evidence for safe extraction. Transfer/reconstruction and behavior preservation remain to be modeled; the concept document's `shared` expression describes the intended reachability intersection without encoding the report's result-cell exception.
- [BoundaryModel](../../experiments/gocore-cut/Monolift/Cut.lean#L18) currently selects ordinary observation or synthetic stops at entry/return with unresolved caller-visible failure semantics. Entry/return observers inspect GoCore configurations and completed deferred-call handling. The harness starts the selected function after package initialization; precise CLI details remain in the [experiment README](../../experiments/gocore-cut/README.md). The separate `lean/MonoliftLean` model remains speculative and unconnected to this experiment.

Only documentation changed. The conceptual account describes goals; code behavior is unchanged.

### Next question

What root and effect semantics account for the whole cut and its context as references and ownership change during execution, and what generic preservation claim should a conservative summary support?

## 2026-11-30 — Session 4 — Concepts distinguish the analysis goal from the current probe

### Current direction

Account for all state an operation may access and how its reads and mutations interact with the surrounding program. Treat the current entry-time argument/environment root snapshot as an exploratory probe, not an adopted complete analysis or a sufficient admission criterion. The broader analysis and the meaning of boundary roots remain open; no implementation change was selected.

### Documentation clarification

Updated the [concepts document](../../experiments/gocore-cut/CONCEPTS.md#analyses-we-want-to-explore) at the user's request to make the distinction explicit. This carries forward the [accessible-state clarification](#2026-11-30--session-2--accessible-state-extends-beyond-the-current-cut-roots) and [closure finding](#2026-11-30--session-3--closure-captures-and-observable-mutation). The reachability section explains why the prototype begins with the selected activation, names the missing scope, and preserves boundary roots as an open question rather than presenting a third implemented root set. Empty overlap does not establish isolation or safe extraction. Only documentation changed.

### Next question

What broader roots and execution observations are sufficient to account for boundary-relevant state, including global and transitive dependencies and sharing with the rest of the program?

## 2026-11-30 — Session 3 — Closure captures and observable mutation

### Current direction

Continue accounting for the operation's full potentially accessible state, as clarified in [Session 2](#2026-11-30--session-2--accessible-state-extends-beyond-the-current-cut-roots). Captured mutable state is part of that scope. Judge boundary compatibility by ownership, sharing, and preservation of observable effects; mutation alone does not establish incompatibility. No new admission rule or implementation task was selected.

### Clarification and source finding

A closure can mutate a captured variable without an explicit pointer parameter. Copying its environment can change which state is updated and what surrounding code observes. State contained within a service can still support stateful operations under the declared boundary and lifetime contract.

The current observer already has capture-aware mechanisms: [GoCore entryCallSite?](../../vendor/golean/GoLean/GoCore/Machine.lean#L5501) includes captured values in function-value call arguments, and [valueRoots](../../experiments/gocore-cut/Monolift/Footprint.lean#L14) follows captures inside a function value. Closure state is therefore not categorically absent from current cut roots. This source finding does not validate end-to-end closure coverage, global dependencies, or preservation under extraction. No fixture runs, tests, or concept-document edits were made.

### Next question

Can a closure-mutation fixture distinguish the captured cell's observed write and caller sharing, then expose what a copying boundary would fail to preserve?

## 2026-11-30 — Session 2 — Accessible state extends beyond the current cut roots

### Current direction

Continue exploring cuts and boundary models through GoCore executions, with Lean's generic proof obligations separate from concrete observations. Boundary analysis must account for the operation's potentially accessible state, including dependencies through callees. The current entry-time argument/environment reachability is partial evidence, not a complete memory footprint or an admission guarantee. No analysis implementation or new boundary policy was selected.

### Clarification

The discussion of [cut roots](../../experiments/gocore-cut/CONCEPTS.md#examining-shared-reachability) exposed a scope distinction: [Footprint.atEntry](../../experiments/gocore-cut/Monolift/Footprint.lean#L116) traverses locations from the selected environment and arguments; it does not independently add globals used by the function or its callees. A global write can therefore be absent from this root-based sharing calculation even though it appears in the access trace. Caller roots from suspended continuation frames likewise do not establish all state reachable by the rest of the program, including other goroutines.

This makes explicit an existing requirement in [state ownership](monolift-semantic-requirements.md#1-state-ownership), rather than adopting a new one. Receiver and closure state, globals, indirect dependencies, and allocations or references acquired during execution all need accounting appropriate to the boundary contract. Accounting for state does not imply copying all of it: arguments, partition-owned state, temporary allocations, and external resources can have different roles. A dynamic run observes accesses for that run; general admission needs conservative coverage of possible accesses or explicit unknowns.

This qualifies the current report's interpretation without changing the [preceding startup finding](#2026-11-30--goleans-omission-of-main-is-a-harness-scope-decision). No code or concept-document edits, builds, or tests were made in this clarification.

### Next question

What minimal GoCore observation or analysis accounts for globals and transitive state dependencies on both sides of a cut, while keeping observed accesses distinct from conservative possible accesses?

## 2026-11-30 — GoLean's omission of main is a harness scope decision

### Current direction

Continue evaluating GoCore executions as evidence for cut and boundary analyses, while keeping Lean's generic proof obligations distinct from concrete observations. The [preceding proof-authority clarification](#2026-11-29--session-6--what-lean-and-golean-add-beyond-an-ordinary-checker) remains in force. No whole-program frontend extension or proof dependency was selected.

### Finding

Source inspection explains the `main` caveat in the [experiment concepts](../../experiments/gocore-cut/CONCEPTS.md). The vendored [frontend emitter](../../vendor/golean/tools/nativefrontend/emit.go#L233) explicitly drops the main unit's `main`: native Go uses it to print observations, while GoCore executes a named subject function, matching the differential coverage harness. The [entry-mode rationale](../../vendor/golean/tools/nativefrontend/entrymode.go#L21) describes the oracle harness supplying `main` around subjects. Its [recorded scope decision](../../vendor/golean/tools/nativefrontend/entrymode.go#L63) keeps `main` unexported in both modes; exporting it in default mode with its own native oracle remains a possible later extension. This is a frontend/harness scope choice, not evidence of an inherent GoCore limitation.

For Monolift, [runCut](../../experiments/gocore-cut/Monolift/Cut.lean#L240) executes modeled package initialization and then the selected function directly. Consequently, setup performed only in the application's `main` is not automatically part of that run. This qualifies the baseline being observed; it does not establish whole-program behavior or change the notion of a cut. No builds or tests were run for this source inspection.

### Next question

For the next cut fixture, what caller context and application setup must be represented explicitly when execution begins below `main`?

## 2026-11-29 — Session 6 — What Lean and GoLean add beyond an ordinary checker

### Current direction

Lean is worthwhile only if it is the proof authority for generic semantic claims, not merely the implementation language of a placement predicate. A normal-language checker can compute admissible placements. Lean should instead let Monolift prove once that accepted summaries satisfy an abstract contract, and potentially check proof-carrying summaries or a verified checker. GoLean may provide a source operational semantics and an Iris-like logic layer, but its exact maturity and relationship to the checked-in GoLean model need verification before making it a foundation decision.

### Clarification

The useful separation is between three obligations: the Go SSA analysis must soundly produce a summary; the Lean checker must be sound for the abstract summary semantics; and the generated partitioned program must preserve the source contract under explicit transport assumptions. Lean directly helps with the second and can later help relate the first or third. It does not make an executable predicate more trustworthy merely because that predicate is written in Lean.

GoLean and a Liftability Summary are compatible. GoLean can supply an executable source semantics and support differential tests or a later proof that GoCore executions are abstracted by the summary. A custom summary remains useful because it is the product-specific abstraction needed for placement sets, ownership assumptions, unknowns, diagnostics, and annotations. Goose/Perennial remains the stronger candidate for proof-oriented ownership and generated-handler obligations, subject to its supported source subset.

### Next question

Can a restricted GoCore fragment support a useful abstraction theorem from executions to Liftability Summaries, and which generic Liftability theorem should be made kernel-checked before implementing an executable checker?

## 2026-11-29 — Session 5 — Liftability summaries in relation to GoLean and Goose/Perennial

### Current direction

Treat a custom Liftability IR as a small abstract fact summary or certificate boundary, not as a replacement for GoLean, Goose/Perennial, or concurrent separation logic. The likely architecture has separate layers: Go SSA extracts conservative facts; Lean checks generic liftability rules; GoLean can provide executable source/model comparisons; Goose/Perennial/Grove can later support deeper proofs of generated code and distributed protocols. No framework or dependency has been selected.

### Comparison and clarification

GoLean's JSON wire translates a Go program into GoCore, an executable operational model. That is useful for modeling values, aliases, and observations and for differential testing, but it is broader than the liftability question and does not by itself prove that an analyzer's admission rule is sound. Goose translates a supported Go subset into GooseLang terms intended for Iris-style reasoning. Perennial supplies separation-logic specifications and adequacy machinery; Grove supplies distributed reasoning patterns and explicit protocol premises. These systems are stronger candidates for concrete execution or generated-handler proofs than for an automatic arbitrary-Go admission checker.

A custom summary creates product-specific possibilities: set-valued placement queries, conservative unknowns, source-level diagnostics, ownership annotations, and alternate analysis frontends. It also creates a semantic gap. The summary must preserve stable root identities, aliases, boundary shapes, effects, and provenance; otherwise Lean may prove a theorem about an incomplete or misclassified summary. User annotations should instantiate declarative ownership or external-resource assumptions, not require users to write Lean proofs.

The current `Owner` labels in the Lean trace model are too close to conclusions. A better boundary keeps SSA facts such as `write(receiver)` and `write(global count)` separate from cut facts such as `receiver is uniquely region-owned` or `global count remains caller-reachable`. This makes the `shared-global` case expressible and makes the singleton assumption visible.

The liftability problem overlaps with the frame and ownership concerns of concurrent separation logic, but is not yet a CSL proof. A first summary can act as a coarse footprint and ownership abstraction. Later, Goose/Perennial could prove a generated adapter or handler using predicates, invariants, codec contracts, and transport assumptions. The static summary cannot by itself establish retry safety, failure semantics, or preservation of the concrete operation's results.

### Candidate staged approach

1. Define a minimal abstract summary with roots, boundary shapes, reads/writes/escapes, result aliases, and explicit unknown effects.
2. Analyze whole-cut reachability and ownership separately from the operation summary.
3. Have Lean compute admissible placements and prove generic frame-style properties over admitted summaries.
4. Use GoLean-style differential tests to expose aliasing and transformation mismatches on a restricted fragment.
5. Use Goose/Perennial/Grove for one concrete generated singleton or RPC artifact if a deeper proof is needed.

This extends the prior [architecture](2026-11-26-liftability-architecture.md) and [GoLean/Goose comparison](2026-11-29-golean-goose-perennial.md) without selecting a proof stack. The remaining question is whether the first custom summary should be treated as an analysis result, a checkable certificate, or both.

### Next question

What trust boundary and soundness obligation should connect Go SSA to the minimal summary, and which parts should be tested with GoLean versus proved with Goose/Perennial or a restricted Lean model?

## 2026-11-29 — Session 4 — Lean as a reusable liftability checker

### Current direction

Use very small canonical Go programs as test vectors for a reusable Lean model, not as the subjects of user-authored theorems. Monolift users should not need to write Lean theorems about their arbitrary applications. The compiler should extract facts, and a generic Lean checker should reason about those facts and return admissible placements or refusal.

### Clarification and candidate next step

The new [liftability fixtures](../../testdata/liftability/README.md) are useful because they isolate three analysis questions: copied value data with no retained state, receiver state that may be singleton-owned, and a global whose access remains shared with the caller. Their expected observations should become regression tests for the Go-to-Liftability-IR extraction, not separate formal theorems about `Shift`, `Counter`, or `Increment`.

The reusable proof boundary remains the abstract one in the [liftability architecture](2026-11-26-liftability-architecture.md): Go SSA produces a normalized summary, Lean interprets that summary, and generic theorems establish properties such as caller-state preservation when the summary satisfies the placement contract. If ownership or an effect cannot be established from the analysis, the result should remain unknown and admission should be refused. Any future user-facing annotations should declare facts or constraints, not require users to write Lean proofs.

This clarifies the preceding Session 3 suggestion to connect the fixtures to a minimal SSA export. The current Lean model still proves properties of hand-authored traces; it does not yet establish that the Go analysis produces sound summaries or that generated wrappers preserve the concrete program's behavior.

### Next question

What is the smallest Liftability IR and mechanically checked Go SSA lowering that distinguishes the three fixtures, while keeping the generic Lean theorem independent of any particular application?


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

