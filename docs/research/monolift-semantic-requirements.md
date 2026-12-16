# Monolift Distribution Requirements

Monolift copies application code into a service, wraps it with an RPC interface, and replaces local calls with client calls. The requirements below describe what this transformation must preserve and which differences it permits. Deployment policy chooses among the options that satisfy these requirements.

Properties 1–4 are the core requirements. Properties 5–6 are working properties; they may overlap with, or follow from, the earlier requirements.

## 1 State ownership

**Property: Only the owning partition may directly read or write a mutable memory location.**

Other partitions access that state through operations. This restriction includes state reachable through receivers, closures, globals, and other aliases.

A singleton counter belongs to its service. Callers cannot also read or update that counter directly. If the counter exists only in local memory, restarting the service resets it.

## 2 Pass by value

**Property: Boundary calls exchange copies of arguments and results and must not depend on shared mutable memory across partitions.**

Encoding and decoding must preserve the supported values.

For example, a function that updates the caller's buffer cannot simply receive a copied buffer and discard its changes. Such a boundary requires explicit handling or must be refused.

## 3 Correct call replacement

**Property: Without service or communication failures, a remote call must preserve the local call's results, state changes, and external effects.**

The wrappers must invoke the intended code with the required arguments, state, and dependencies. They must also preserve required synchronization and call ordering.

Moving the same body must not silently substitute a different database, filesystem, or configuration. Returning successfully must not precede completion of the operation. The transformation does not make an operation atomic unless the original implementation provides that guarantee.

This requirement concerns the changes introduced by distribution. It does not require specifying what each application algorithm is intended to accomplish.

## 4 Explicit failure semantics

**Property: Calls must obey a declared contract specifying when execution may repeat and what callers can conclude from each outcome.**

The outcomes distinguish:

- **Success:** the operation completed and its result was returned.
- **Known non-execution:** the operation did not start and will not later start for that invocation.
- **Uncertain completion:** the operation may be unstarted, running, interrupted, or completed. Some effects may already have occurred.

A timeout does not establish non-execution. Retries and local fallback require conditions that prevent unintended repeated effects. At-most-once execution would not, by itself, make an operation's effects all-or-nothing.

The guarantee about repeated execution, including after restart, remains to be specified; exactly-once behavior is not assumed.

## 5 Preservation of state sharing

**Working property: State shared by callers in the original application must remain shared through one authoritative owner after extraction.**

This requirement applies to the complete partitioning. It is not enough for each partition to own its memory independently.

Three independent counters do not implement one shared counter. Neither round-robin routing nor consistently routing each caller to its own counter preserves the original sharing. Monolift provides no state synchronization, so it does not replicate this shared mutable state.

## 6 Interchangeable instances for stateless operations

**Working property: A stateless operation must produce permitted results and effects regardless of which correctly initialized instance handles each invocation.**

An operation is stateless for these purposes when correct execution does not require instance-local application state retained from previous invocations. It may use temporary mutable memory.

Each instance must satisfy the same requirements for inputs, dependencies, results, and effects. Distinct invocations can then run on one long-lived service, multiple replicas, or instances created for individual invocations. Ephemeral state retained between requests can still make a service stateful; permission to lose it on restart does not establish that independent replicas are interchangeable.

For example, an eligible `hashPassword` operation can run on any worker. If it generates random salt, that randomness remains part of the operation; different valid results do not imply dependence on worker history. Multiple workers do not authorize duplicate execution of a single invocation.

## Deployment scope

A singleton service is initialized in its selected deployment. Monolift does not transfer a running object's state from local memory to a remote service. Live state migration, state handoff, and general protocols for replicating mutable state are outside scope.

Services may restart. Local memory is ephemeral and is initialized afresh after restart. Monolift neither synchronizes it across instances nor restores its previous contents. A successful call does not make its local state changes durable.

Application state that must survive restarts is assumed already managed by an external persistent database. Its durability and transaction guarantees come from that database and the application's existing use of it.

The compiler identifies permitted deployments and their requirements. A separate control layer chooses among permitted options. Stateless operations can offer several placement and lifetime choices; state retained between requests imposes additional constraints.
