# Semantic foundations: three scoped options

October 14, 2026. Source-grounded research assessment and proposed proof targets; no new implementation or proved Monolift guarantee.

## Recommendation

Scope clarification after discussion: use the [agreed starting assumptions](2026-10-13-partitioning-research-agenda-v1.md#agreed-starting-assumptions-as-of-october-14). “Owned state” here means mutable application state contained within a partition. Pure computations, singleton stateful partitions, and explicit external storage are all relevant; no automatic state synchronization across partitions is intended. The options below inform a small formal account and do not commit the project to replication, migration, recovery protocols, or support for interactions that can instead be refused.

Start with a small **owned-state transition model** and an independently specified observation relation. Use a typed splitting calculus if the next claim needs to connect that model to source-language constructs. Use Goose/Perennial/Grove when the question becomes whether an actual boundary implementation realizes the model. These are complementary layers, not competing answers to the same problem, and full Go verification is not a prerequisite for the first two.

The [preceding note](2026-10-14-from-lifts-to-semantic-boundaries.md) identified useful obligations but did not select a minimal formal object. Its eight-field descriptor should remain a checklist. For a first model, state, labeled transitions, ownership, and a representation relation do the formal work; ordering and failure properties constrain executions of that model. Restrict the distribution operation to **static partitioning and placement with one logical owner per mutable region**. Replication, migration, and automatic failover are separate extensions, not prerequisites.

The central distinction is between preserving an existing application's observations and satisfying a newly accepted distribution contract. Both can be worthwhile. Calling the second the first would conceal precisely the semantic change the framework should expose. This note develops that distinction, compares concrete foundations, and works through a small joint-partition example. It follows the [research agenda](2026-10-13-partitioning-research-agenda-v1.md), without choosing a scheduler, expanding a corpus, or making a novelty claim.

## What kind of foundation is needed?

| Layer | Its question | Useful evidence here | What does not follow automatically |
|---|---|---|---|
| Source operational semantics | What can the original program do? | FG for values, interfaces, dispatch; Goose models for richer Go state and concurrency. | A distributed execution model or preservation by extraction. |
| Distributed operational semantics | What can the generated system do, including transport and failures? | Multitier target calculi; Grove's node/network model. | Correspondence with the original application. |
| Program logic | How can individual implementations and shared-state invariants be proved correct? | Perennial and Grove. | A sound partition analysis or compiler transformation. |
| Transformation correctness | How are source executions related to generated executions? | Neubauer–Thiemann's splitting result; Eliom's simulation; FG's separate monomorphisation result as proof architecture. | Correctness of a different transformation, runtime, or failure contract. |

An analysis can discharge premises of such a theorem. A library contract can supply another premise. Neither should be conflated with the theorem itself. Conversely, introducing explicit ownership or distribution constructs does not make multitier work irrelevant: it reveals what must be established by construction, analysis, or an explicit assumption when the input is an existing application.

## Primary-source findings

PDF pages below are one-based, not printed proceedings pages. The survey's §4.5, PDF pp. 20–21, led to the three multitier papers selected here: one general splitting transformation, one staged compiler simulation, and one placement-aware distributed calculus. They cover materially different proof obligations rather than three variants of the same technique. [Weisenburger, Wirth, and Salvaneschi, *A Survey of Multitier Programming* (2020).](https://programming-group.com/assets/pdf/papers/2020_A-Survey-of-Multitier-Programming.pdf)

### FG: compact dispatch semantics, not a mutable-service model

**Evidence.** FG's syntax and reduction describe nested structure values, interfaces, method dispatch, and type assertions, without a mutable heap or concurrency. Preservation and progress allow assertion failure. FGG-to-FG monomorphisation has a separate bisimulation result; it does not concern distribution. [Griesemer et al., *Featherweight Go* (OOPSLA 2020), §§3.1–3.5, PDF pp. 11–15; §5.4, PDF p. 24.](https://homepages.inf.ed.ac.uk/wadler/papers/fg/fg.pdf)

**Assessment.** Reuse the dispatch/type fragment when dynamic types are observations that the boundary must preserve. Adding mutable ownership, effects, and communication is new semantics and new proof work, not instantiation of an existing FG theorem. A proxy with the same method set may still change a concrete-type assertion. A calculus can instead make a port abstract, but the source-to-calculus correspondence must then establish that the admitted caller cannot observe the hidden concrete type. Functions or interfaces need not be the partition primitive.

### Goose and Perennial: executable state models and implementation refinement

**Evidence.** Perennial's 2019 Goose subset includes structs, maps, slices, pointers, and goroutines; its model treats data races as undefined. That prototype excludes interfaces and first-class functions. Its file model concerns process crashes, with file data retained by the kernel. The Goose translation is trusted, not a verified Go compiler. [Chajed et al., *Verifying Concurrent, Crash-safe Systems with Perennial* (SOSP 2019), §§6–7, PDF pp. 9–11.](https://people.csail.mit.edu/nickolai/papers/chajed-perennial.pdf)

Perennial proves concurrent forward simulation and recovery forward simulation. The latter requires operation triples, a recovery triple, crash invariance, and crash-invariant idempotence, with related initialization. These establish implementation refinement of a supplied specification, not automatic extraction correctness. [Same paper, §4, Theorem 1, PDF p. 7; §5.5, Theorem 2, PDF p. 9.](https://people.csail.mit.edu/nickolai/papers/chajed-perennial.pdf)

**Version qualification.** The historical interface limitation is not a claim about all later Goose tooling. The current repository's `goose_lang/lang.v`, inspected October 14, 2026, includes interface values, method-resolution instructions, and type assertions. Syntax is evidence of a richer model, not proof of complete translation coverage or a ready-to-use interface-distribution theorem. Pin a revision and audit the specific rules before a pilot. [Current primary source.](https://github.com/mit-pdos/perennial/blob/master/src/goose_lang/lang.v)

**Assessment.** This is a stronger starting point than FG for privately mutable implementations. It is also a larger commitment. Ownership assertions and abstraction relations could establish a handler's state contract without verifying an entire application. The Go-to-model trust boundary, library assumptions, and connection between a source program and its extracted implementation would remain explicit obligations.

### Grove: distributed composition, with substantive RPC premises

**Evidence.** Grove models multithreaded nodes with heaps and durable files, independent crashes, and a network that may lose, reorder, or duplicate messages. Its separation-logic infrastructure supports compositional distributed proofs, including a linearizable key-value application. [Sharma et al., *Grove: A Separation-Logic Library for Verifying Distributed Systems* (SOSP 2023), §3.1, PDF pp. 5–6; §§5.1–6, PDF p. 12.](https://pdos.csail.mit.edu/papers/grove:sosp23.pdf)

Its RPC rule lifts a handler triple `{P} f {Q}` to a call triple only when `P` is duplicable: retransmission may execute the handler repeatedly. Exclusive authority to execute an operation once is not duplicable. Exactly-once handling is a separate library layer. The paper does not establish liveness. [Same paper, Table 1, PDF p. 2; §3.3, PDF pp. 7–8.](https://pdos.csail.mit.edu/papers/grove:sosp23.pdf)

**Assessment.** This is directly relevant to ownership and failure-aware contracts. But a retrying RPC proof cannot simply be substituted for a proposed no-retry/uncertain-outcome protocol. Its preconditions, return behavior, and failure model must match the chosen contract. Nor does a verified replication library force replication into the initial Monolift model. Reusable infrastructure is valuable precisely because its assumptions are stated.

### Neubauer–Thiemann: splitting correctness with a carefully scoped observer

**Evidence.** The source is a typed sequential functional calculus with effectful operations assigned to locations; only base values cross locations, not pointers or functions. Operations use a nondeterministic interpretation to account for environmental effects rather than an explicit shared heap. Operations at different locations must not interfere. The development inserts communication and extracts communicating slices. [Neubauer and Thiemann, *From Sequential Programs to Multi-Tier Applications by Program Transformation* (POPL 2005), §1, PDF p. 2; §§3–4.1, PDF pp. 4–5.](https://citeseerx.ist.psu.edu/document?doi=fba8f6452634ee3329df8fc582a2f0cdb7c53c4a&repid=rep1&type=pdf)

The slice-extraction result is weak bisimilarity **when observing effects at each location separately**. It is not unrestricted equivalence of a globally ordered effect trace. Its abstract channel semantics does not model network loss or crashes. [Same paper, §5.3, PDF p. 8; §7.6, Lemmas 14–15 and Fig. 13, PDF p. 11; publication DOI.](https://doi.org/10.1145/1040305.1040324)

**Assessment.** This is the clearest reusable splitting-proof architecture in the selected set. For Monolift, the important choice is whether independent location projections are sufficient observations. A shared database or a caller comparing two effects may require stronger cross-region ordering. Adding owned heaps and proving their separation would be new work; treating all effects at different hosts as independent would assume away the problem.

### Eliom: converters and a source-to-split execution relation

**Evidence.** Eliom's formal core models one webpage's staged execution: server evaluation queues client fragments, then client evaluation follows. It distinguishes server/client types and explicitly typed converters. The formal scope is not an ongoing interactive web server. Compilation produces separate server/client ML programs; later native/JavaScript compilation is outside that translation. [Radanne, Vouillon, and Balat, *Eliom: A Core ML Language for Tierless Web Programming* (APLAS 2016), §§3–4, PDF pp. 6–11.](https://www.irif.fr/_media/users/balat/2016aplas-eliom.pdf)

Under its constant-typing hypothesis, Theorem 1 is subject reduction; Theorem 2 constructs a synchronized chained target execution for a terminating source execution. That forward simulation statement should not be upgraded to arbitrary target-trace equivalence or failure preservation. [Same paper, §5, PDF p. 15.](https://www.irif.fr/_media/users/balat/2016aplas-eliom.pdf)

**Assessment.** The reusable idea is to specify the source's distribution-sensitive execution and conversion relation before proving splitting. Its staging discipline is not the ongoing mutable-service behavior needed here. Neither heterogeneous converters nor typed serialization alone establish preservation of aliases, identity, or application effects.

### ScalaLoci: placement and explicit remote access are proved properties

**Evidence.** ScalaLoci's core includes peers, remote accesses, explicitly captured remote blocks, and a reactive store with variables and signals. Its proofs establish progress, preservation, static placement, and explicit remote access. The core reduction system does not include the network-loss/crash machinery of the implementation's failure discussion. [Weisenburger, Köhler, and Salvaneschi, *Distributed System Development with ScalaLoci* (OOPSLA 2018), §§6.1–6.5, PDF pp. 13–19, especially Fig. 3 and Theorems 3–7.](https://mirko-koehler.de/wp-content/uploads/2024/12/2018_Distributed-System-Development-with-ScalaLoci.pdf)

The paper separately discusses error propagation, supervision, and communication guarantees; those descriptions are not a source-to-generated-code preservation theorem. [Same paper, §§4–5, PDF pp. 11–13; §7, PDF p. 19.](https://doi.org/10.1145/3276499)

**Assessment.** Explicit capture and placement typing suggest precise boundary-closure obligations. Its mutable reactive store also makes “multitier semantics are pure” an incorrect generalization. However, type/placement soundness does not by itself prove arbitrary owned-state service contracts, compiler correctness, or preservation through failures.

### Service Weaver: an operational comparison, not a substitute semantics

**Evidence.** Service Weaver separates logical components from physical processes; interface calls may be local or RPC, and components are long-lived replicated agents. Generated code handles communication. Its atomic rollout concerns component versions, not atomicity of application state changes; the paper acknowledges indirect cross-version interaction through persistent storage. [Ghemawat et al., *Towards Modern Development of Cloud Applications* (HotOS 2023), §§3.1–4.2, PDF pp. 2–3; §4.4, PDF p. 4; §5.4, PDF p. 5.](https://sigops.org/s/conferences/hotos/2023/papers/ghemawat.pdf)

**Assessment.** This directly motivates testing one logical application under several placements, including a development configuration. It does not establish that every component's mutable state admits every placement or replica count. For this investigation, compare the contract maintained by co-location and RPC, rather than assuming interface compatibility or testing supplies a preservation theorem. This is a reading of the HotOS proposal, not an audit of current Service Weaver behavior.

## Fix the claim before choosing the machinery

The remainder is a proposal, not a result attributed to the sources.

### Two obligations that must not be merged

Let `P` be the existing program, `T(C, pi, P)` a transformation using cuts `C` and static placement `pi`, and `Obs` the declared application observations. Fix admissible contexts `K` and environment assumptions `E` independently of the transformation. Define `A <=obs B` to mean inclusion of their finite observable traces under those contexts and assumptions.

**Preservation claim.** In a failure-free model, require

```text
T(C, pi, P) <=obs P
```

This is a safety refinement: the target introduces no new observed finite behavior. If retaining every allowed source behavior matters, require the reverse inclusion too. Neither finite-trace inclusion nor equality, alone, establishes termination or fairness-sensitive liveness. A proof of simulation only from source to target does not establish the displayed target-to-source inclusion without another argument.

**Accepted-contract claim.** Let `S` be an independently specified application contract and `D_F(S)` its explicitly accepted extension for failure model `F`. Require separately

```text
P <=obs S                         [under the source's assumptions]
T(C, pi, P) <=obs D_F(S)          [under the declared distributed assumptions]
```

These statements do not imply equivalence of `P` and the target: two implementations can refine one permissive specification while differing observably. If the intended claim is preservation, retain the direct relation to `P`. If a changed contract is intentional, identify the changed observations and who accepts them. An existing `error` result is not evidence that the application already accepts uncertain completion.

Prevent specification-by-implementation vacuity by fixing `S`, `Obs`, and the allowed extension before inspecting target traces. Specify normal results, state invariants, effect multiplicity and causal relationships, not merely “whatever the runtime returns.” Demonstrate at least one incorrect target that the contract excludes. Keep trusted library/environment axioms separate from proven premises. A reference implementation can help explain `S`; it should not silently be both the specification and the implementation being checked.

### Minimal common model

Start with a composition of labeled transition systems, not an eight-component boundary tuple. Each region has private state `s_r`, named operations with value arguments/results, and transitions `s --a--> s'`. A separate ownership map assigns each mutable resource one logical owner. A representation relation connects values at a port to encoded/decoded values. Observable labels record calls, normal/application-error results, and selected external effects; internal steps are hidden as `tau`.

For the first instance, omit exported heap references, callbacks, reflection, arbitrary interface-value serialization, and owner migration. Operations can mutate owned state. They need not all be atomic: an operation with two externally visible effects has two transitions unless an actual transaction contract justifies one. Treat external storage as another explicitly modeled resource, not a fresh private copy wherever its client is reconstructed.

Choose observations deliberately. If application behavior can distinguish type assertions, panic, identity, or effect order, preserve those observations or state the source-context restriction that removes them. Wall-clock latency need not be an observation for a functional contract; timeout outcomes are observations if the API exposes them. Co-location must not quietly restore aliases forbidden across a network boundary.

### Failure uncertainty is a state, not a rollback

A request needs a logical invocation identity and a lifecycle distinct from the caller's knowledge: issued, accepted, effect committed, and response observed are different events. A caller reporting `Unknown(q)` does not end server execution. A delayed request may commit afterward. The contract must constrain those future effects as well as the prefix before the timeout. Generating a new wire-request identifier does not create a new application invocation; the effect bound is attached to the original invocation `q`.

For an initial atomic counter operation, an acceptable extension permits zero or one increment for a request whose outcome is unknown, while preserving the increment's normal specification. That bound requires an at-most-once execution premise or protocol. Merely disabling client retries is insufficient on a transport that can duplicate requests. Start with a single-delivery transport abstraction, or explicitly require duplicate suppression; do not smuggle either assumption into “RPC.” No fallback or retry is allowed after uncertainty in this first contract. Crashes/restarts and durability can be deferred while message loss/delay already expose the central issue.

For a non-atomic operation, replace the counter's zero-or-one-commit story with its specified transition prefixes. A timeout between an external write and an owned-state update may leave the write visible. Calling the whole operation atomic would be a false specification, even if the interface offers only one method.

## Three concrete approaches

### A. Owned-region transition systems and histories

**Scope.** A finite graph of regions, one authority per mutable region, immutable value payloads, serialized handlers initially, and explicit external-resource operations. Cuts group these regions into processes; `pi` places the groups. Local and remote edges implement the same port semantics. No replication, movement, recovery, or general Go semantics is assumed.

**Prospective theorem.** Let `S` be the unplaced composition and `Valid(S,C,pi)` establish compatible ports, exclusive ownership, related initialization, and preservation of the required causal/effect order. Let `N0` be reliable failure-free communication and `Bridge` satisfy value/dispatch correspondence. Prove, for every valid static cut/placement pair,

```text
Tr_obs(Realize_Bridge(S,C,pi), N0) = Tr_obs(S)
```

Here traces are finite prefixes; the unplaced specification includes invocation/response scheduling, not instantaneous magical calls. Prove the two inclusions by relating owner state, pending calls, and in-flight messages. Separately, with the precise uncertain-outcome extension above, target

```text
Tr_obs(Realize_Bridge,F(S,C,pi)) subset-of Tr_obs(D_F(S))
```

The second relation is not preservation of failure-free `S`. A failure-capable local harness can implement the same `D_F(S)`; ordinary direct calls do not automatically do so.

**What this buys.** Owned mutable state, effect/order obligations, joint cuts, and static policy independence are central rather than deferred to a heap-free special case. An optimizer or local-development policy may select any `Valid` pair without entering the proof. Ownership is logical, not “one copy per process.”

**What remains new or omitted.** Defining the bridge, network, invariants, and simulations is new work. An arbitrary existing Go program is not yet connected to `S`; that correspondence is a separate assumption or proof. The model can characterize meaningful partitions before an analyzer finds them. No availability, termination, full Go coverage, replication, or runtime transition between valid placements follows.

**Smallest intellectual experiment.** Give the two-client/one-owner example below explicit rules and construct the state/message simulation. This is a short paper proof exercise, not a mechanization or compiler project.

### B. A typed source calculus and a splitting transformation

**Scope.** A small language with private mutable regions, synchronous port calls, immutable transferable values, explicit effects, and a Go-like dispatch fragment only where needed. Adapt multitier splitting proof structure, not an entire multitier language. Boundary closure and ownership are typing/effect premises. Begin without failures, callbacks, arbitrary pointer transfer, or concurrent access within a region.

**Prospective theorem.** For a well-typed source term `e`, jointly admissible cuts `C`, valid static `pi`, related initial heaps, correct codecs, and an environment respecting the declared effect contracts, prove

```text
Gamma; Own; Eff |- e admissible C
        implies e ~obs Split(C,pi,e)
```

Choose `~obs` as weak bisimilarity for the modeled call/result/effect labels, with a separate statement if divergence preservation is required. Do not quietly weaken the observer to independent per-location traces when clients can observe cross-region order. Type soundness and representation correctness are supporting lemmas, not substitutes for this theorem.

**What this buys.** A source-to-transformed-program claim, with ownership and conversion rules that a future analysis could certify. It makes precise why a cut is admissible, rather than merely proving one runtime satisfies a manually assigned service specification.

**What remains new or omitted.** Private heap rules, region closure, effect dependencies, joint extraction, proxy representation, and their simulation are new. FG does not supply those proofs. A mapping from actual Go into the calculus is another obligation; a theorem about the calculus must be reported as such. An abstract port may hide dynamic representation, but concrete Go type assertions must then be rejected by a justified context restriction or explicitly represented and preserved. No failure theorem follows from the failure-free splitting result.

**Smallest intellectual experiment.** Define only allocation, a private mutable cell, port call, and returned scalar; prove or refute splitting for the counter diamond. Then add one interface dispatch/type-assertion example. If this requires a large Go fragment before the ownership argument becomes visible, prefer A for the first research result.

### C. A proof-backed boundary implementation using Goose/Perennial/Grove

**Scope.** Pin a supported Go/model/toolchain revision. Verify a narrow boundary implementation and selected handlers against independent operation specifications. Reuse state-ownership logic and distributed reasoning where their assumptions match. This need not verify an entire application or retrofit every Go feature.

**Prospective theorem.** Given handler proofs relating concrete heaps to `S`, client proofs satisfying port preconditions, an initialization proof creating exactly one owner, and a bridge/protocol proof matching `F`, derive

```text
all finite observable histories of VerifiedBoundary(handlers, clients, C, pi)
    belong to Hist(D_F(S))
```

Quantify over compatible jointly assembled configurations, not arbitrary code. Crashes require the applicable crash/recovery invariants and a matching durability model; they are not justified by an ordinary handler triple. If reusing a retrying RPC library, discharge its retry premises or put a proved duplicate-suppression layer around the non-idempotent operation. A postcondition on a returning RPC does not imply that the call returns.

**What this buys.** Implementation-level evidence for ownership, concurrency, and selected network/failure behavior; a reusable trusted contract for later transformation proofs. Interfaces and dynamic types can be included only to the extent established by the pinned model and translation, rather than asserted from a tool's name.

**What remains new or omitted.** The bridge specifications/proofs, application abstraction relations, composition premises, and any source-to-extracted correspondence. A verified service contract is not proof of preserving its pre-extraction caller's observations. Translation and execution-model trust assumptions remain. Liveness and replication are not needed for this scoped result.

**Smallest intellectual experiment.** First write the counter handler's ownership pre/postcondition and lost-response history on paper. Check whether the chosen RPC specification can express `Unknown` with a still-pending operation. Only then consider a minimal mechanized counter/bridge proof; if the library's retry semantics differ, record the mismatch instead of changing the application contract to fit it.

## Worked discriminator: two callers, one counter

This is a constructed semantic experiment, not a test of current Monolift. Regions `A` and `B` each hold a port to the *same* logical owner `O`. `O` alone owns integer `n`, initially zero. `Inc(q)` atomically increments `n` once and returns its new value; `Read` returns `n`. Assume sequential completed calls in the first two rows so scheduling ambiguity cannot explain the result.

| Configuration or execution | Required observation/classification | Obligation exposed |
|---|---|---|
| `A.Inc` completes, then `B.Inc`; all regions co-located or `O` remote | Results `1`, then `2` in both placements. | Co-location and distribution preserve one logical owner and normal dispatch. |
| Extracting `A` and `B` independently reconstructs a separate `O` for each | Results `1`, then `1`: reject against the original contract. | Individually plausible cuts do not establish joint admissibility. |
| `Inc(q)` commits; response is lost; caller sees `Unknown(q)`; later `Read` | `Read = 1` is allowed, not evidence of rollback. | Caller knowledge and committed state are separate. |
| Request is delayed past `Unknown(q)` and commits later | A later transition from `n=0` to `n=1` remains allowed. | Uncertainty does not freeze server state at timeout. |
| Runtime internally retries with a new wire identity after the lost response | A second increment for the original application invocation violates the contract. | Retry/fallback is a semantic decision, not a performance optimization. |
| `A` retains a raw pointer into `O`, or a result exports that pointer | Outside this model's admissible contexts. | Ownership/closure must be established, not inferred from a method signature. |
| Caller asserts the interface value has `*Counter` dynamic type, but extraction returns a proxy | Distinguishing context unless the assertion is preserved or the context explicitly excluded. | Method compatibility alone is insufficient. |

The joint invariant is simple: the two ports name the same owner, and each accepted request contributes at most one specified state transition. Co-location may change physical routing but not this invariant. A shared database dependency similarly needs one agreed resource contract; two reconstructor calls do not establish two independent databases or one shared one without binding evidence.

The example also catches a weakness in excessively broad specifications. A contract allowing an arbitrary counter value after `Unknown` would accept the unsafe retry and owner duplication; it would not express the application's intended state semantics. Conversely, insisting that failure always means no increment excludes a legitimate lost-response execution. A useful contract excludes the former without denying the latter.

## Decision and next intellectual experiment

Choose **A as the next conceptual experiment**, not yet as the permanent calculus. It directly tests the research question with owned state and a joint partition, without committing to full Go verification. Use **B** if the desired contribution is a static admissibility discipline plus a splitting theorem; use **C** when implementation-level assurance becomes necessary. A can supply the specification for C, and B can connect source constructs to A. These links themselves require proofs and should not be presumed.

The next artifact should be a compact derivation containing: the counter's source/target transition rules; the observer and ownership invariant; a simulation relation covering pending messages; and two countertraces, duplicate ownership and retry after uncertainty. Establish the failure-free relation first, then state exactly which accepted failure extension changes it. Try the same contract under co-located and separated static partitions. That exercise will determine whether the proposed abstraction explains a real choice before adding another language feature or proof assistant.

The unresolved choices are consequential but bounded: which cross-region effect order is observable; whether ports are abstract to callers; which transport/deduplication premise enforces at-most-once execution; and how a supported Go fragment is related to the model. None requires scheduler design, migration, or a broad code-coverage campaign to investigate.

## Evidence and scope of this pass

The cited primary PDFs were read using searchable extracts and inspected directly at key formal definitions/theorem pages, including Perennial PDF p. 9, Grove p. 8, Neubauer–Thiemann p. 11, Eliom p. 15, and ScalaLoci p. 19. FG's formal pages were checked in the preceding investigation. Downloads and rendered pages remained in temporary storage; no new retained-paper catalog entry is implied. Moving repository references are dated observations, not pinned implementation baselines. This pass changed only this research note and its research-index entry; it ran no compiler, corpus, or deployment experiment.
