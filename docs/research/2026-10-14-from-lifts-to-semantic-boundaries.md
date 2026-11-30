# From lifts to semantic boundaries

October 14, 2026. Research interpretation and proposed formalization; not an implementation specification or a statement of validated compiler guarantees.

## Finding and scope

Scope clarification after discussion: the [agreed starting assumptions](2026-10-13-partitioning-research-agenda-v1.md#agreed-starting-assumptions-as-of-october-14) govern this exploration. Mutable application state is contained within a partition, including persistent singleton partitions; external storage is also supported conceptually. Monolift does not synchronize state across partitions and can refuse unsupported interactions. The descriptor and operation taxonomy below are research checklists, not requirements to support every case or solve replication and migration.

The workshop's function lifts, its interface lifts, and Ignis's module boundaries are three useful observations about distribution. They do not establish that functions, interfaces, or modules must be the primitive of a new calculus. Their common subject is a region's interaction with its context: what enters and leaves, what state remains authoritative, which effects and orders are observable, and what happens when communication fails.

A promising foundation for the [current research agenda](2026-10-13-partitioning-research-agenda-v1.md) is therefore a **boundary contract indexed by a distribution operation**. Placing one state owner remotely, replicating its computation, and migrating that owner are different operations with different obligations. A semantic framework could expose a set of justified choices to performance, cost, and local-development policies. A policy would choose within that set; a favorable cost estimate would not establish admissibility.

This note separates three kinds of statement:

- **Paper evidence:** what the cited papers explicitly describe or claim, including their prototype descriptions. These are not fresh audits of either implementation.
- **Interpretation:** consequences or assumptions inferred from those descriptions, with gaps kept explicit.
- **Proposal:** candidate definitions and correctness statements for future Monolift research. None is proved or implemented by this note.

The investigation reads the papers, not the current compiler. It makes no claim that workshop restrictions still describe v2. It does not design a scheduler, run a corpus sweep, or rank research directions by analysis time.

## Sources and citation convention

PDF page numbers below start at 1, following the [source catalog](index/sources.md).

- **M:** Goodwin et al., *Monolift: Automating Distribution With the Tools You Have at Home*, PLOS 2025. [Repository PDF](../../inspiration/papers/monolift-plos25.pdf), [publication](https://doi.org/10.1145/3764860.3768327). Central evidence: §§2.1–3.2, PDF pp. 3–5; evaluation §§4–4.2, PDF pp. 5–6.
- **I:** Vasilakis et al., *Ignis: Scaling Distribution-Oblivious Systems with Light-Touch Distribution*, PLDI 2019. [Repository PDF](../../inspiration/papers/ignis-pldi19.pdf), [publication](https://doi.org/10.1145/3314221.3314586). Central evidence: §§2.3–3.2, PDF pp. 3–4; §§5–6, PDF pp. 6–9; §10, PDF p. 14.
- **FG:** Griesemer et al., *Featherweight Go*, OOPSLA 2020, Article 149. [Author-hosted PDF](https://homepages.inf.ed.ac.uk/wadler/papers/fg/fg.pdf), accessed October 14, 2026; 29 pages, SHA-256 `32afc2adfffceb68d3fc02a10fd557bdf475c381236f443630fcf3de0ed9e89a`. This source was downloaded to temporary storage for inspection, not added to the repository's retained-paper catalog.

The local extracts were searched first. The workshop's PDF pp. 3–5, Ignis's PDF pp. 7–9 and 14, and FG's formal syntax, typing, reduction, and theorem pages were visually checked. Citations describe the papers rather than claiming independent validation of their systems.

## What the three boundaries actually distribute

| Question | Workshop function lift | Workshop interface lift | Ignis module boundary |
|---|---|---|---|
| Source-level selection | Annotated function definition. | Annotated interface definition, with an implementation and dependencies reconstructed from application instantiation. | Import edge between a parent and child module; interposition on the value returned by import. |
| Remote unit and lifetime | Function exposed through one HTTP endpoint; prototype server exits after responding. | One endpoint per interface method; prototype server continues running. | A process imports the selected module and Ignis; its exported value graph is wrapped, and calls can reach replicas. |
| Boundary interactions described | Call arguments, response, and execution of dependencies. | Method arguments and responses, plus persistent implementation/dependency lifetimes. | Calls and results; callbacks; property accesses and mutations; exceptions; references, aliases, constructor results, and collection events. |
| Semantic decisions | Developer selects lifts and delegation conditions; compiler reports restrictions; runtime chooses local or remote invocation. | Same split, but stateful service placement creates additional obligations beyond the method signatures. | Recipes encode developer knowledge and select state/order/environment behavior; runtime transformations implement it. |
| Key limit | A function is not automatically pure or replayable. | An interface is not automatically an ownership boundary or a replication license. | A module is not automatically safe under every recipe; general failure handling remains incomplete. |

Evidence for the first two columns: M §§2.1–2.2, PDF p. 3; §3.1, PDF pp. 4–5; §3.2, PDF p. 5. Evidence for Ignis: I §§2.2–3.2, PDF pp. 2–4; §§5.1–6, PDF pp. 6–9; §10, PDF p. 14. The final row is interpretation, except the explicit Ignis failure limitation.

### Workshop function lifts: invocation lifetime is a real distinction

**Paper evidence.** The vision associates functions with ephemeral tasks and interface implementations/classes with network services. It explicitly distinguishes offloading to another instance from migration. In the prototype, a lifted function's server exposes one endpoint and exits after its response. The compiler reconstructs dependencies, supports dependencies such as database clients and loggers, checks parameter serializability, and reports that lifted code must not contain heap operations. It warns about stateful operations and package-level references because it does not synchronize process state. [M §§2.1–2.2, PDF p. 3; §3.1, PDF pp. 4–5.](../../inspiration/papers/monolift-plos25.pdf)

**Interpretation.** Short process lifetime removes the need to retain the *task's private in-process state* between completed calls. It does not remove database writes, logging, mutation through aliases, resource allocation, or initialization effects. The syntactic category `func` therefore does not justify an effect-free semantics. Reconstructing a client must also be distinguished from reproducing the identity and state of the external resource to which that client connects.

The paper describes JSON conversion of function/method parameters and an HTTP response. It does not supply a complete relation for encoding results, preserving their dynamic types and aliases, transporting callbacks, or reporting transport failures. Those are specification gaps in the paper, not evidence that every such shape was supported or forbidden. Its phrase about heap operations is an asserted prototype restriction, not an ownership theorem or a precisely defined language subset. [M §3.1, PDF pp. 4–5.](../../inspiration/papers/monolift-plos25.pdf)

### Workshop interface lifts: a service boundary carries a lifetime

**Paper evidence.** The workshop explicitly permits the design possibility of a stateful class always invoked on a dedicated remote service. Figure 2's interface example has a database dependency and an effectful registration operation. The prototype reconstructs instantiation dependencies and exposes all annotated interface methods through a persistent server. Consequently, the paper does not equate all lifts with stateless functions. [M §2.1, PDF p. 3; Fig. 2 and §3.1, PDF pp. 4–5.](../../inspiration/papers/monolift-plos25.pdf)

**Interpretation.** A persistent implementation can have a single private state owner without requiring automatic synchronization with the rest of the application. That possibility needs an alias and access discipline: callers must not retain another mutable route to that state. An interface's method set does not establish that discipline. Nor does it say whether two references denote one service instance, two independent instances, or replicas of one logical instance.

Switching requests between a local receiver and an independently initialized remote receiver is a different claim from placing one receiver remotely at startup. A counter with private mutable state illustrates the difference: a single remote owner can implement one counter; alternating between two owners can expose divergent counts. Choosing the always-remote policy could satisfy a suitable contract even when dynamic delegation or replication cannot. This is a proposed semantic distinction, not a claim that the workshop proves the counter case safe.

**Correctness limit.** Identical signatures and the same external API are the workshop's compatibility claims. They are not observational equivalence proofs: a caller can observe a different result, effect order, panic, or failure through an unchanged API. The evaluation uses a Social Network application ported from microservices, with interfaces built from its existing functional packages, and measures alternative decompositions and dynamic delegation. It demonstrates useful architectural choices in that setting; it does not establish correctness for arbitrary annotated Go programs. [M §2.2, PDF pp. 3–4; §§4–4.2, PDF pp. 5–6.](../../inspiration/papers/monolift-plos25.pdf)

### Ignis: module interfaces include behavior beyond method signatures

**Paper evidence.** Ignis's transformations traverse the value graph exposed by a module, copying and wrapping values; they do not inspect function closure environments. Its module-interface presentation uses a DAG of primitives, functions, and objects. Blocking calls receive returned results; for nonblocking calls a wrapper invokes the supplied continuation when the result arrives. Exceptions are rethrown in the parent context. [I §3.2, PDF p. 4; §5.1, PDF pp. 6–7.](../../inspiration/papers/ignis-pldi19.pdf)

Ignis goes substantially beyond argument copying. It describes distributed identifiers and alias metadata to preserve reference relationships, including methods returning their own receiver. Constructor results become remote objects with method stubs. Collection hooks release distributed-reference bookkeeping. Property interposition detects updates, including nested ones. Environment adaptations redirect output streams and can replace filesystem access with a distributed implementation. These mechanisms make reference identity, object lifetime, state changes, and external resources explicit concerns of distribution. [I §5.2, PDF pp. 7–8.](../../inspiration/papers/ignis-pldi19.pdf)

Recipes decide which mechanisms are needed and which semantics the resulting system should have. The logger example separates ordering of calls from ordering of direct property updates; the latter is deliberately relaxed under a developer expectation about setting logging levels. Defaults are described as conservative, but the paper explicitly acknowledges that developers can supply incorrect recipes. Recipe inference is future work rather than a general sound analysis of arbitrary module behavior. [I §6, PDF pp. 8–9; §10, PDF p. 14.](../../inspiration/papers/ignis-pldi19.pdf)

**Interpretation.** It would be inaccurate to contrast a proposed Monolift semantics with an Ignis design that ignores state or ordering. Ignis already exposes semantic trade-offs at boundaries. A more defensible research distinction would be a precise account of which obligations are checked, which assumptions are trusted, how multiple boundaries compose, and which operations follow from that evidence. That remains a prospective contribution and needs wider related-work comparison.

The module graph and asynchronous style are useful enabling structure, not proofs that arbitrary modules are independent. In particular, absence of syntactically nested callbacks does not by itself establish independence of effects in their continuations. The paper's reliance on developer recipes matters here. Likewise, its DAG presentation and lack of closure traversal should not be silently generalized to a verified treatment of all cyclic heaps or captured shared state. These are limits on what this reading establishes, not newly discovered implementation bugs.

## Failures and correctness: what the papers leave open

| Issue | What the paper establishes | Consequence for this research |
|---|---|---|
| Workshop transformation | Same wrapper signatures and external API; prototype constraints and performance experiments. No formal execution/failure model or preservation theorem is presented. M §§2.2–4, PDF pp. 3–6. | State the observations and assumptions before saying that a partition preserves behavior. |
| Ignis semantic adaptation | Runtime mechanisms and recipe-selected behavior, with conservative defaults claimed and erroneous recipes acknowledged. I §§5.2–6, PDF pp. 7–9. | A recipe is a semantic commitment whose validity still needs evidence; it is not automatically a proof. |
| Ignis failures | Table 2 includes an `On_Fail` hook defaulting to `throw`; §10 explicitly says general replica failures and network partitions are not adequately handled. I §6, PDF p. 9; §10, PDF p. 14. | An exception path or failure hook is not an exactly-once effect or recovery guarantee. |
| Ignis ordering | Sequence metadata and recipe-controlled ordering are described. The logger example does not enforce the same order on direct accesses. I §5.2, PDF p. 8; §6, PDF p. 9. | Define which events are ordered and the scope of that order. Do not substitute a single `ordered` flag for a history model. |

**Proposed failure distinction.** A call may be known not to have started, may have completed with a response, or may have an uncertain outcome because the response was lost after an effect. A timeout can indicate uncertainty; it does not prove nonexecution. Retrying or locally falling back after that uncertainty can repeat a database insertion. An existing `error` result provides syntax for an outcome but does not establish that callers interpret the new outcome correctly.

For an initial failure model, crashes and lost/delayed messages could be explicit events, with uncertain outcomes exposed and automatic retries excluded unless justified separately. Whether cancellation prevents starting an operation, interrupts it, or merely stops waiting must be stated. Idempotence, deduplication, and transactional external services are possible additional contracts, not consequences of using RPC. This is a proposed specification choice; neither paper supplies this complete contract.

## Featherweight Go: reusable structure and missing semantics

**Paper evidence.** FG supplies structures, interfaces, method calls, field selection, and type assertions. Its implements relation uses method sets. Values are nested structure literals; reduction uses substitution and evaluation contexts. The syntax and reduction contain no mutable store, pointer operations, goroutines, channels, or network. Higher-order behavior can be represented using objects with an `Apply` method, but this does not model Go closures or remote callbacks. [FG §§2.1, 3.1–3.4, PDF pp. 4–5, 11–15.](https://homepages.inf.ed.ac.uk/wadler/papers/fg/fg.pdf)

FG's preservation and progress theorems allow a failing type assertion to panic. Separately, FGG-to-FG monomorphisation has a typing result and a bisimulation theorem; that is not a distribution theorem. [FG §3.5, Theorems 3.3–3.4, PDF p. 15; §5.4, Theorems 5.3–5.4, PDF p. 24.](https://homepages.inf.ed.ac.uk/wadler/papers/fg/fg.pdf)

**Proposed reuse.** FG offers a compact Go-facing vocabulary for dispatch and an example of separating typing from transformation correctness. Adopting that vocabulary would not require making interfaces the unit of partition. The choice should follow the needed semantic observations.

For a boundary calculus, we would still need to define regions, ownership and state transitions, observable effect events, messages, and failures. If concurrency is in scope, interleavings and synchronization also need rules. A value-only fragment could support a useful first codec or dispatch lemma, but a proof limited to that fragment must not be presented as a guarantee for privately mutable services. Conversely, a region/transition model could remain language-neutral and use a Go fragment only for its implementation correspondence. These are alternatives, not a decision already made.

One immediate test case is a proxy replacing an interface implementation. A caller may perform a concrete-type assertion on that interface. Merely implementing the same methods does not ensure the assertion has the same outcome. A future model must preserve the relevant dynamic-type observations, restrict contexts that can make them, or explicitly change the contract. This is our proposed counterexample to signature-only reasoning.

## A tentative semantic boundary descriptor

**Proposal.** Treat a region as a designated set of computations and state, together with its interactions with the rest of the program. It may eventually map to one function, one receiver instance, several methods, or a larger region. Require a precise mapping once the calculus is chosen; the word “region” alone does not solve aliasing or closure.

Use the following descriptor as a research checklist, not an established minimal tuple:

```text
B = (R, Ports, State, Effects, Order, Lifetime, Failure, Environment)
```

| Field | Information needed |
|---|---|
| `R` | Computations/state inside the boundary; all ways the surrounding program can interact with them, including outbound dependencies. |
| `Ports` | Incoming/outgoing calls, arguments, results, callbacks and asynchronous events; type and representation relation; value copy, ownership transfer, or remote-handle meaning. |
| `State` | Ownership and aliases; private mutable state, immutable replicated data, or explicitly external state; logical identity of receiver instances. |
| `Effects` | Observable reads/writes and other actions; external capabilities; permitted repetition, commuting operations, and atomicity assumptions. |
| `Order` | Required program/call/effect order, concurrency and reentrancy rules, and any serialization scope. |
| `Lifetime` | Initialization, per-call versus persistent resources, shutdown/release, and authority to retain references after a call. |
| `Failure` | Allowed outcomes, uncertain completion, crash/restart behavior, cancellation and retry rules. |
| `Environment` | Configuration, resource bindings, library/service assumptions, and restrictions on permitted callers/contexts. |

Attach a separate evidence record to each obligation: established by analysis, supplied as a developer/library assumption, enforced by runtime protocol, or unresolved. Keep assumptions visible in the result. An ownership protocol might establish “one active owner” under stated assumptions; a runtime check cannot retroactively make a duplicated non-idempotent effect harmless.

This descriptor separates semantic possibility from the generator's available adapters. A particular codec or reconstructor is an implementation witness for an obligation, not the definition of every admissible boundary. It also leaves room for a narrow contract that refuses shared mutable aliases while permitting owned service state or explicit external storage.

### Three illustrative instantiations

These are constructed examples, not evaluated claims about current Monolift support.

1. **Value computation.** A region computes a deterministic result from immutable input and immutable configuration, with no observable effects or retained references. A value codec and failure-free transport may suffice for remote placement and independent replication. Failure outcomes still need a separate contract; replaying pure work can be harmless while losing its result remains observable.
2. **Owned counter.** A persistent region alone owns `n`; clients access it only through operations, and initialization establishes one authority. Remote placement may be admissible if required call order is preserved. Independent replication is not thereby admissible. A retained pointer to `n`, a returned mutable alias, or an unmodeled callback into the owner invalidates that simple argument.
3. **Registration with external storage.** The region reconstructs a database client and issues `Insert`. Fresh local process state does not make `Insert` pure. Its admissibility depends on the database binding and consistency contract, operation identity if retry is permitted, and the caller's interpretation of uncertain completion. Replicating the client process may be possible while duplicating a request remains unsafe.

## Candidate admissibility and proof obligations

**Proposal.** Keep semantic validity, static certification, generation support, and policy preference as separate relations. For a program `P`, region `R`, proposed contract `B`, and requested operation `op`, write schematically:

```text
Gamma; Assumptions |- (P, R) admissible[op] : B

op in {remote-placement, replication, migration}
```

Here `Gamma` supplies types and program facts; `Assumptions` states trusted environment, library, context, and execution-model premises. The judgment means that obligations for that particular operation are satisfied. It must eventually be defined by rules or a semantic relation; the notation is not itself a decision procedure. Initially, migration can be outside the supported relation rather than being implied by successful placement.

A candidate rule would require the following premises, with exact formulations still open:

- **Boundary closure:** every interaction affecting observations is internal or represented by a port/effect contract; hidden global access and aliases cannot bypass mediation.
- **Representation:** argument and result conversion preserve the chosen value, identity, and dynamic-type relation. Callbacks and handles require explicit protocols or exclusion, rather than pretending they are ordinary values.
- **State and initialization:** remote setup produces related initial state and the declared authority structure; accesses and retained references obey ownership rules.
- **Effects and order:** permitted executions respect the declared effect and causal-order constraints, including reentrant and asynchronous interactions when admitted.
- **Failure conformance:** all exposed outcomes fit the failure contract, including cases where effects occur without a response; retry/fallback behavior has its own justification.
- **Operation-specific obligations:** placement preserves one authority where required; replication has an independence, partitioning, or consistency argument; migration additionally relates transferred state and in-flight work.

A checker can soundly establish this judgment for some programs while returning “unknown” for others. A semantic conflict, an unproved condition, a missing backend capability, and high analysis cost should remain distinct diagnostic categories. Failure of a conservative check is not proof that no valid partition exists.

For a set of cuts `C`, require a **joint** judgment, rather than assuming a conjunction of single-cut judgments suffices. Two individually plausible extractions can recreate the same state owner twice, disagree about a shared external dependency, or introduce a callback cycle that invalidates ordering/liveness assumptions. Establishing composition will require compatibility conditions on ownership, ports, dependency bindings, ordering, and failure propagation. This is a central research problem, not bookkeeping after admission.

## Candidate correctness statements and their limits

The following are targets to choose among and sharpen, not established Monolift or Ignis results.

**1. Failure-free correspondence.** Under an explicit no-crash/reliable-delivery model, related initialization, well-formed contexts, and an admitted operation, the source region and its remote realization could have matching observable outcomes/traces, ignoring transport-internal steps. The observations should include results, relevant effects, identity/type tests, and panics when those are in scope. Whether the right relation is equivalence, a simulation, or refinement depends on which source nondeterminism must be retained. A weak/stuttering relation is more plausible than requiring one transport step for every source step. Termination and divergence need explicit treatment; safety alone is insufficient for a progress claim.

**2. Conformance to a failure-aware distributed specification.** Define `Spec_B(P)` to add exactly the outcomes and nondeterminism permitted by the boundary contract. A target statement is:

```text
observableTraces(compile(P, C, placement), Assumptions)
    subset-of observableTraces(Spec_B(P), Assumptions)
```

This is a safety/refinement target. It does not by itself prove completion, availability, exactly-once effects, or useful error handling. If the specification allows arbitrary effects after every timeout, the inclusion could be vacuous; it must retain meaningful invariants, such as permitted effect multiplicity, authority, and per-operation causal relationships. Liveness needs separate fairness and recovery assumptions.

**3. Policy independence within an admitted choice set.** For every placement/decomposition in a jointly certified set, the resulting program satisfies the same chosen contract. This would allow cost, latency, resource, or development policies to share a semantic foundation. It would not authorize runtime movement between those placements: safe endpoints do not imply safe transitions. A policy that changes state/consistency semantics must select a different contract and satisfy its obligations explicitly.

**4. Local-mode correspondence.** A local mode that executes the same boundary protocol, including copying and ownership restrictions, could be related to remote execution under a stated transport/failure model. Ordinary direct calls are a separate mode and may preserve aliases that remote execution cannot. Testing one local run never proves all remote schedules or failures; any transfer claim must state which behaviors the local harness can represent and which properties the formal relation covers.

## Follow-up landscape: Service Weaver and multitier semantics

These comparisons should be included in the next related-work pass. They were located through the existing [manifest](manifest.yaml) (IDs `101` and `002`) and [topic indexes](index/README.md); the relevant primary-paper passages were checked online. They have not received the same depth of review as M, I, and FG here. Earlier index judgments about novelty or placement should be rechecked rather than inherited.

**Service Weaver.** Ghemawat et al., *Towards Modern Development of Cloud Applications*, HotOS 2023, separates logical components from physical processes. Its components are long-lived replicated agents accessed through interfaces, with calls local or remote according to placement. That makes it a direct comparison for the owned-service and policy-independence questions, not merely an adoption-cost comparison. The follow-up should examine how component state, initialization, retries, aliasing, and testing constrain the placements the framework promises. The paper's proposal should also be distinguished from the capabilities of a particular implementation version. [Primary paper, §§2–3.2, PDF pp. 2–3.](https://sigops.org/s/conferences/hotos/2023/papers/ghemawat.pdf)

**Multitier languages.** Weisenburger, Wirth, and Salvaneschi's *A Survey of Multitier Programming* provides a particularly relevant entry point: §4.5 distinguishes semantics for a whole distributed program, splitting transformations with separate target semantics, and interpretations through an existing calculus. It distinguishes type soundness from behavioral equivalence and other properties; §5.2 addresses failures. [Survey, §4.5, PDF pp. 20–21; §5.2, PDF p. 23.](https://programming-group.com/assets/pdf/papers/2020_A-Survey-of-Multitier-Programming.pdf)

Their explicit language support for distribution is a different design goal from retrofitting legacy code, but it does not make their semantic results less relevant. Follow the survey to primary formalizations to compare observations, state/effect models, communication assumptions, and source-to-split-program relations. In particular, ask which obligations the language guarantees by construction and which Monolift would need to establish through analysis or explicit contracts. This may supply reusable proof structure or reveal that a proposed guarantee already exists. No novelty claim should rest on excluding these systems because they introduce a programming model.

## Research choices now exposed

The comparison supports a framework centered on justified alternatives, with functions and interfaces used as examples and implementation mappings. It does not yet select the smallest adequate formal model. The next substantive choices are:

1. Choose observations and the failure contract before selecting a theorem. Decide whether uncertain completion is visible, whether termination is in scope, and which contextual operations (type assertions, identity, callbacks) must be preserved.
2. Compare a value/effect region model with an owned-state region model using the three examples above. A value fragment can establish an initial lemma; the owned-state example tests whether the model addresses the service case central to interface lifts.
3. Specify an explicit source-to-model correspondence for supported Go constructs and trusted libraries. FG can contribute dispatch/type structure, but a mutable or concurrent extension would need new rules and proofs.
4. Demonstrate composition on a small dependency diamond and a callback case. These expose authority duplication and order assumptions more directly than increasing corpus size.
5. Evaluate one unchanged semantic contract under distinct policies: for example, separate versus consolidated placement for resource use, and protocol-enforcing local execution for development. Measure utility afterward; no scheduler design is required to establish the semantic question.

The strongest tentative contribution is not that Monolift can distribute code that Ignis cannot, nor that using a compiler inherently preserves behavior. It is an explicit relationship between program evidence, boundary contracts, admissible operations, joint partitionings, and the choices available to developers and deployment policies. Establishing that relationship remains the research work.
