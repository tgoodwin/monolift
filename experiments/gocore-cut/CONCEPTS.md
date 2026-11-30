# GoCore cut experiment concepts

This document describes the concepts and analysis goals of the GoCore cut
experiment. Implementation status and limitations are recorded in the
[research log](../../docs/research/LOG.md).

## The experiment

This research uses GoCore's executable abstract machine to explore the semantic
implications of introducing a deployment boundary within a Go program. Small Go
programs give us concrete cases in which to examine arguments, results, shared
state, and effects.

The experiment brings together three things:

- a **program and concrete run**, providing the behavior to examine;
- a **cut**, selecting a code region's interaction with the surrounding program;
- a **boundary model**, describing the behavior we want to explore at that cut
  (e.g., what if this cut was a _network_ boundary?).

Observations from those runs can help us develop candidate static analyses and
expose counterexamples to proposed boundary rules.

## Cuts

A **cut** selects where we study an operation's interaction with the surrounding
program. We want to understand what enters the operation, what it can access
or change, and what the caller observes when it returns. The analysis includes
the operation's callees and their state dependencies.

For example, selecting the call
[`Mutate(&value)`](../../testdata/liftability/pointer-mutation/main.go#L11)
raises a question about the caller's memory: the operation receives access to a
location that the caller can also reach. Selecting the value call
[`Shift`](../../testdata/liftability/nested-cuts/main.go#L16) gives us a simpler
case to compare against it.

## Boundary models

A **boundary model** specifies how arguments and results cross a cut, how state
is made available to the operation, and which outcomes the caller can observe.
It provides the assumptions under which we assess whether introducing the
boundary preserves the program's behavior.

For a network boundary, these questions include copying and reconstructing
values, assigning ownership of mutable state, preserving external-resource
access, and defining failure and retry behavior. State retained between calls
also introduces requirements on service lifetime and initialization.

## Analyses we want to explore

The goal is an interprocedural reachability and effect analysis: account for
state accessible to the operation and its callees, identify reads and writes,
and determine how those accesses interact with the surrounding program.

| Question | Analysis goal |
| --- | --- |
| What state can both sides of the cut reach? | Find reachable memory and aliases through arguments, receivers, closure captures, globals, and callees. |
| How does the operation use that state? | Determine read/write footprints, including mutations of captured or indirectly referenced state. |
| What must cross the boundary? | Identify argument and result graphs, alias relationships, and reconstruction requirements under the boundary model. |
| What behavior must be preserved? | Compare results, state changes, synchronization, ordering, and external effects. |
| What can the caller conclude after a failure? | Relate caller-visible outcomes to possible execution and effects, including repeated execution. |

## Exploring those questions with GoCore

GoCore exposes machine configurations, heap locations, and memory-access events.
We can use these to study reachability and effects during execution, then
compare ordinary execution with execution under a proposed boundary model.

```text
Go fixture
  -> nativefrontend (translates Go source into GoLean wire format)
  -> GoLean wire
  -> GoCore execution of the selected entry function (GoLean's frontend omits main)
  -> observations at the selected cut
  -> reachability and effect analysis
```

### Examining shared reachability

A **root** is a starting memory location for following references through the
heap. We want to examine two sets of roots:

- **Cut roots**: locations available to the selected operation through its
  arguments, receiver, closure captures, and globals used by it or its callees.
- **Context roots**: locations available to the surrounding program, including
  its local state, globals, and other goroutines.

Following references from each set gives the reachable memory on each side:

```text
cut roots     --reachability--> cutReachable
context roots --reachability--> contextReachable

shared = cutReachable ∩ contextReachable
```

The selected activation's local bindings contribute to the cut roots alongside
the other sources above. Roots and reachable sets evolve as execution allocates
memory, changes references, or acquires references through calls or communication.

Shared reachability identifies potential interaction. Read/write effects and
the boundary's ownership rules determine how that interaction must be preserved.

TODO: specify complete root discovery and tracking as execution progresses.

### Examining reads and mutations

For each operation, we want to determine which locations it and its callees
read or write, which remain accessible to the context, and which escape through
results or retained references.

For [`Shift`](../../testdata/liftability/nested-cuts/main.go#L10), the question is
whether the result depends only on the supplied value and whether its execution
changes any state observable by the context.

For [`Mutate`](../../testdata/liftability/pointer-mutation/main.go#L5), a write
through the supplied pointer updates caller-visible state. A boundary that
copies the pointed-to value must account for that update.

A closure presents the same question through a captured reference. If it
increments a captured counter, we need to know who else can observe that
counter and how the boundary preserves its sharing. State owned by a singleton
service can support mutations under an appropriate lifetime and ownership
contract.

### Arguments, results, and retained state

The boundary model determines how argument and result object graphs are copied
or reconstructed, which alias relationships matter, and where state retained
between calls belongs. Reachability and escape information help identify these
requirements, including state reachable through returned pointers or closures.

TODO: define the transfer and reconstruction model and its preservation obligations.

### From executions to static analyses

A concrete GoCore run supplies a trace of accesses and observations for its
inputs and execution path. These runs can expose counterexamples and serve as
test cases for an analysis.

A static analysis for admission must conservatively account for the behaviors
allowed by its assumptions, including indirect calls and state dependencies.
Unresolved dependencies need an explicit unknown result.

TODO: connect GoCore observations to conservative summaries and boundary checks.

## Experiment references

- [`README.md`](README.md): harness controls, build and run instructions.
- [`Cut.lean`](Monolift/Cut.lean): cut observation and boundary controls.
- [`Footprint.lean`](Monolift/Footprint.lean): experimental root and access collection.
- [Research log](../../docs/research/LOG.md): implementation details and open questions.
