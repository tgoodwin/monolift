# A tentative partition model

October 14, 2026. Proposal for discussion, not an agreed calculus, implemented admission rule, or established correctness guarantee.

## short definition

A partition contains computation, its private mutable application state, and local handles for explicitly declared external resources. Other partitions interact with it through named operations carrying values and returning values or declared failures (i.e. RPC calls). Separation should preserve the application's normal results and effects, allowing only the additional behaviors specified by an explicit network-failure contract.

This follows the state-containment scope in the [research log](LOG.md). It narrows the possibilities explored in [From lifts to semantic boundaries](2026-10-14-from-lifts-to-semantic-boundaries.md) and [Semantic foundations options](2026-10-14-semantic-foundations-options.md). There is no automatic synchronization of application memory across partitions. Pure computations, singleton stateful services, and explicit databases fit the same model. Unsupported interactions may be refused rather than transparently emulated.

## 1. What belongs to a partition?

**Tentative definition.** A partition is a designated computation with an explicit set of callable operations, private execution state, initialization, and declared external-resource bindings. Its mutable application objects are accessible only through computation inside that partition. Containment concerns reachable aliases, not package names or variable declarations. Immutable constants may be copied when their identity is unobservable.

The private state may be empty, temporary, or persistent. A pure function needs no persistent state. A counter service retains its integer between calls. Both are partitions; neither establishes the correct lifetime of the other. A singleton remains one logical instance regardless of process placement. Two callers referring to that instance must not acquire separately initialized counters after extraction.

A database connection or pool is local execution state; the database is an external resource, not heap state moved into the partition. The binding identifies the database and relevant configuration, permissions, and consistency/session assumptions. Reconstruction must establish an equivalent binding, not copy a live socket. Observable transaction or session behavior must be respected; inability to establish this can justify refusal. Multiple partitions may access the same external database under its existing contract. That is not Monolift synchronizing application memory.

The workshop distinguishes ephemeral function servers from persistent interface servers, and explicitly considers stateful classes on dedicated services. Its reconstruction of clients motivates separating local handles from external resources, but supplies no general containment proof. [Workshop §§2.1, 3.1–3.2, PDF pp. 3–5.](../../inspiration/papers/monolift-plos25.pdf)

## 2. What crosses the boundary?

**Tentative boundary.** A caller identifies a partition instance and operation, supplies supported value arguments, and receives value results or declared errors. Values cross by a representation-preserving copy. A returned copy may subsequently be mutable in the caller, but it cannot retain an alias into the callee's mutable state. If copying changes observable source aliasing, refuse the boundary. External-resource operations are likewise explicit interactions, governed by their resource contract.

Initially exclude cross-boundary pointers, shared mutable slices/maps, callbacks, and opaque closure captures. Refuse a proposed function lift that writes shared globals. Refuse interface lifting when replacing a receiver with a proxy breaks a caller's concrete-type assertion. These are useful admission outcomes, not demands to invent distributed references or preserve every Go construct. A larger contained partition or developer refactoring may remove the conflict.

Local execution of an admitted boundary must obey the same value and containment discipline. A direct-call optimization needs evidence that it cannot expose sharing or different dispatch behavior. Being in one process does not itself permit bypassing the contract.

Ignis demonstrates why this restriction is substantive: its runtime handles references, aliases, property updates, and callbacks, with recipes selecting semantics. We reuse the lesson that these interactions matter, not its broader support obligation. [Ignis §§5.1–6, PDF pp. 6–9.](../../inspiration/papers/ignis-pldi19.pdf) Service Weaver's local-call/RPC distinction provides a direct operational comparison for placement-independent interfaces, not a proof of value-copy equivalence. [HotOS paper §§3.1–4.2, PDF pp. 2–3.](https://sigops.org/s/conferences/hotos/2023/papers/ghemawat.pdf)

## 3. What must remain true after separation?

**Normal behavior.** Observe operation results, application errors, and relevant external effects and their order. Preserve the identity of logical singleton instances and the initial-state relation. No effect becomes repeatable merely because its caller moved. If panic, identity, or timing-sensitive behavior matters to an admitted application, it needs a supported account or a refusal; the model must not silently erase it.

Start with sequential handlers and synchronous calls, or admit existing concurrency only where its ordering obligations are established. Containment does not authorize newly serializing previously concurrent behavior without justification. An operation can have several visible steps: a database write followed by another effect is not automatically one atomic transition. Keep required cross-partition order; distinct hosts do not imply independent effects.

**New network outcomes.** For the first proposal, transport may delay or lose requests/responses, but dispatches each logical invocation at most once. There are no automatic retries or local fallbacks. This is an explicit transport premise to establish, not a property inferred from using RPC. Process recovery is outside this first account.

Distinguish a normal/application-error response, a failure known to precede acceptance, and uncertain completion. A lost response after an increment or database write can yield uncertainty despite a committed effect. A delayed request may execute after the caller stops waiting. Uncertainty must therefore constrain subsequent execution, not claim rollback. Report known nonexecution only with evidence; otherwise report uncertainty. Database-originated failures remain governed by the database contract, separately from the new boundary transport.

This small contract avoids designing retry machinery. Grove nevertheless shows why the premise matters: its retrying RPC rule requires duplicable preconditions because handlers may execute repeatedly; that theorem cannot be imported for arbitrary non-idempotent operations. [Grove §3.3, PDF pp. 7–8.](https://pdos.csail.mit.edu/papers/grove:sosp23.pdf)

## A conservative admissibility rule

**Proposal.** Admit a set of cuts only when there is evidence for all five conditions:

1. **Containment:** every mutable application object belongs to one partition; no cross-boundary alias bypasses its operations.
2. **Boundary closure:** all cross-partition calls and external effects are declared; supported arguments/results preserve their relevant value meaning and dispatch behavior.
3. **Initialization and bindings:** state and resource setup are related to the original program; singleton identity is preserved jointly across all cuts.
4. **Execution discipline:** the generated calls preserve required effect/order behavior, including any admitted concurrency; external-resource assumptions are stated.
5. **Failure compatibility:** transport meets the chosen contract and callers explicitly accept its new outcomes. An existing `error` return alone does not establish that acceptance.

Evidence may come from analysis, a trusted library/developer assertion, or a runtime guarantee; record which. An unresolved premise gives “not established,” not a claim of semantic impossibility. A demonstrated global-write, alias, or type-assertion mismatch gives a concrete refusal. Neither requires supporting a more elaborate runtime.

Joint checking is essential but small in scope: if two cuts both depend on one counter, initialization must preserve that one counter. This is a consistency obligation over the proposed partitioning, not a synchronization protocol.

## One candidate correctness statement

Let the reference be the original program's partition-respecting execution, augmented **only at the declared boundaries** with the accepted network outcomes above. The extension retains the original operations, state transitions, external-resource behavior, and normal results; it additionally permits nonexecution or uncertainty consistent with transport events. Fix it independently of generated code.

> For every jointly admissible partitioning and static placement, every finite observable execution of the separated program is allowed by this failure-extended reference, under the declared initialization, transport, and external-resource assumptions.

In short: `observations(separated program) ⊆ observations(failure-extended original)`.

Without network failure, the reference reduces to the original program's observations. The claim then excludes new wrong results/effects, but is a safety refinement, not a promise of termination, availability, or preservation of every source schedule. With network failure, it is conformance to an explicitly accepted extension—not unconditional equivalence to the original application.

The extension must still reject duplicate increments, invented database writes, changed successful results, and duplicated singleton state. Defining it as “whatever the runtime does” would make the claim vacuous. For a multi-effect operation, uncertainty permits only its actual legal execution prefixes and continuations, not arbitrary state changes or assumed transactionality.

This theorem remains to be defined and proved. A state-transition abstraction also needs a justified correspondence to the supported Go program; a proof about the abstraction alone would not establish compiler correctness. Static cost/performance or local-development choices can share the same contract by choosing among admitted configurations. No runtime movement between configurations follows.

## The same model in three cases

| Case | Contents and boundary | Preservation test and refusal |
|---|---|---|
| Pure `Add(x,y)` | Empty persistent state; value inputs/result; no external effects. | A successful call returns the original sum. Lost communication may lose knowledge of the result. Hidden global writes invalidate this pure instance. |
| Singleton counter | Private `n`; `Inc` and `Read`; one initialization; value results. | Sequential successful increments return `1`, then `2`, whether co-located or remote. A lost reply may leave `n=1`. Duplicating the counter or exporting `&n` is refused. |
| Database-using logic | Private client/pool and any contained local state; explicit binding to the same database; value inputs/results. | Preserve specified queries, writes, transactions, and successful results. A lost reply can follow a committed write; no automatic retry. Unknown binding/session semantics or hidden external effects prevent admission. |

The counter is neither excluded nor converted into an external database. The database case is not declared pure. The difference is where state resides, not three incompatible definitions of partition.

## Small semantic basis and selective reuse

A **state-transition model** is a tentative starting point: partition state plus operation steps labeled by calls, results, and external effects. Pure computations simply leave persistent state unchanged. This is sufficient vocabulary to pose the three tests without selecting a proof assistant.

FG contributes compact value, interface, and dispatch definitions, but its published core has no mutable heap or concurrency. Using FG alone would miss the counter; adding state and transport is new work. Goose supplies a richer Go-oriented state/concurrency model, while Perennial supplies implementation-refinement proof techniques. Its 2019 translation is trusted, and its then-current subset excludes interfaces; neither limitation nor theorem should be generalized to all later versions. These are possible sources of definitions and proof support, not commitments to full Go verification. [FG §§3.1–3.5, PDF pp. 11–15](https://homepages.inf.ed.ac.uk/wadler/papers/fg/fg.pdf); [Perennial §§4, 6–7, PDF pp. 7, 9–11](https://people.csail.mit.edu/nickolai/papers/chajed-perennial.pdf).

The multitier survey distinguishes operational semantics, splitting correctness, and type soundness. Its selected primary works offer specific reuse: Neubauer–Thiemann's splitting architecture, Eliom's explicit conversion/source-target relation, and ScalaLoci's explicit remote access. Their guarantees differ: per-location effect bisimilarity, simulation of terminating staged execution, and type/placement soundness respectively. None proves this mutable-partition/failure claim. Reuse their separation of obligations, while proving containment, codecs, joint initialization, and failure-aware correspondence anew. [Survey §4.5, PDF pp. 20–21](https://programming-group.com/assets/pdf/papers/2020_A-Survey-of-Multitier-Programming.pdf); [Neubauer–Thiemann §7.6, PDF p. 11](https://doi.org/10.1145/1040305.1040324); [Eliom §5, PDF p. 15](https://www.irif.fr/_media/users/balat/2016aplas-eliom.pdf); [ScalaLoci §§6.4–6.5, PDF pp. 18–19](https://doi.org/10.1145/3276499).

**Next question.** Is this narrow external-effect and uncertainty contract acceptable? If so, write the source/target transition rules for these three examples and check the candidate refinement, starting with the counter's lost-response trace. That would test the proposal without expanding into synchronization, replication, migration, recovery, or scheduling.
