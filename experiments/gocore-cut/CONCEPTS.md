# Semantic Boundaries for Go Cuts

This document describes the concepts, current results, and open questions of
Monolift's GoCore cut experiment. Chronological decisions and session notes
live in the [research log](../../docs/research/LOG.md).

## Background

Monolift splits a Go monolith into separately deployable components and lets an
adaptive controller choose placements at runtime. Dividing a program requires
two concepts:

- A **cut `C`** is *where* execution splits: a function or method call
  interface separating an extracted operation (and its callees) from the
  surrounding caller.
- A **network boundary** is the deployment seam placed at `C`, where calls cross
  process boundaries, arguments and results are copied, memory is isolated, and
  remote calls can fail.

To study the semantic implications of inserting network boundaries, we
formalize their behavior as a configurable **boundary model `B`** inside
**GoLean**'s **GoCore** abstract machine, an executable operational semantics
for Go written in Lean 4. Before Monolift extracts code across a cut, it needs
an answer to one question:

> When does executing a Go program with boundary model `B` at cut `C` preserve
> the behavior of ordinary local execution, or fail only in ways the caller can
> handle?

## Overview

This document walks through the semantic model, our experimental results, and
our current proofs:

1. **Motivating Examples:** three small Go functions illustrating stateless,
   shared state, and contained singleton cuts.
2. **Local and Boundary Execution** *(implemented and tested)*: running each
   program locally and through a boundary model `B` in GoCore to compare caller
   observations via differential testing.
3. **Cut Reachability and Effects** *(implemented and tested)*: identifying
   heap locations reachable from both sides of a cut to explain why runs agree
   or diverge.
4. **Boundary Models and Empirical Results** *(implemented; 11 fixtures, 34
   tests)*: configurable copy, global isolation, persistent singleton, closure,
   and failure policies tested across canonical Go cases.
5. **Formal Proofs** *(in progress)*: Lean 4 invariants verified directly on
   the boundary copier, plus the target preservation theorem for full cut
   execution.

## Motivating Examples

Three small Go functions capture the main cases Monolift must distinguish:

```go
// 1. Stateless value operation: copying inputs and outputs preserves behavior.
func Shift(point Point) (Point, error) {
    return Point{X: point.X + 1, Y: point.Y}, nil
}

// 2. Shared mutable state: copying the pointer severs the caller's update.
func Mutate(value *int) { *value++ }

// 3. Contained stateful singleton: fails under stateless copy,
//    succeeds when one remote receiver persists across calls and callers
//    never read `c.n` directly.
func (c *Counter) Increment() (uint64, error) {
    c.n++
    return c.n, nil
}
```

## Local and Boundary Execution

A cut `C` is safe to extract under boundary model `B` when running the program
through `B` satisfies two criteria relative to ordinary local execution:

- **Behavioral preservation (when `B` injects no failures):** the caller
  observes the same return values, state updates, and termination outcome
  (normal return or panic) as in a local run. In shorthand,
  `Obs(⟦P⟧_{C, B}) = Obs(⟦P⟧)`.
- **Failure refinement (when `B` injects a fault at entry or return):** every
  caller observation either matches the local run or produces an explicit error
  value permitted by `C`'s signature.

To test whether a cut meets these criteria, we run a Go program `P` twice inside
GoCore and compare the caller's observations:

1. **Reference run (`⟦P⟧`):** ordinary local Go execution.
2. **Boundary run (`⟦P⟧_{C, B}`):** the same program with boundary model `B`
   intercepting calls and returns at cut `C`.

Monolift's compiler must decide whether a cut is admissible statically, without
executing the program on every input. Comparing `⟦P⟧` and `⟦P⟧_{C, B}` across
small fixtures gives us **differential testing** between local and boundary
semantics. Any candidate static admission rule that accepts a cut whose local
and boundary runs diverge in GoCore is immediately exposed as unsound.

## Cut Reachability and Effects

Across a network boundary, arguments and results are serialized into a
separate address space, so the callee receives fresh copies of its inputs.
Mutating memory reachable only from the cut cannot affect the caller. Local
and boundary runs diverge when a heap location is reachable from both the cut
and the surrounding caller and execution mutates it, as when `Mutate(&value)`
updates its deserialized copy while the caller's cell stays unchanged.

To locate these shared dependencies automatically,
[`Footprint.lean`](Monolift/Footprint.lean) computes heap reachability from two
sets of roots at cut entry:

- **Cut roots:** the operation's parameters, receiver, captured closure
  variables, and any package globals referenced by the cut or its callees.
- **Context roots:** the caller's suspended stack frames, all other live
  goroutines, and package globals referenced by surrounding code outside the
  cut.

```text
cut roots     --heap traversal--> cutReachable
context roots --heap traversal--> contextReachable

shared = cutReachable ∩ contextReachable   (excluding the cut's return slots)
```

Computing `shared` identifies which heap objects could cause local and boundary
runs to diverge. During execution, the observer also records reads and writes
and checks whether the cut modifies any location in `contextReachable` outside
its return slots:

- When `shared` is empty and no unserializable values or unresolved indirect
  calls cross the cut, serializing inputs and outputs preserves caller state.
- When the cut writes to a location in `contextReachable`, stateless copying
  breaks caller behavior. The cut then requires either a persistent singleton
  service (if callers never access that object directly) or refactoring.

## Boundary Models

[`Boundary.lean`](Monolift/Boundary.lean) defines network boundary behavior as
pure Lean functions over GoCore machine states, so the exact same code both
executes in tests and serves as the subject of formal proofs.

A `BoundaryModel` configures five independent behaviors at a cut:

- **Transport (`passthrough` or `copyByValue`):** either pass arguments and
  results directly in shared memory, or serialize them into fresh copies in an
  isolated address space. Channels are refused because they cannot be copied
  across a network.
- **Globals (`shared`, `isolatePerCall`, or `isolatePersistent`):** either
  share package globals with the caller, give each cut call its own isolated
  copy, or keep one persistent remote copy across calls while leaving the
  caller's globals untouched. The persistent copy starts from the globals as
  they stand right after package initialization.
- **Receiver (`perCall` or `singleton`):** either copy a method's receiver on
  every call, or bind it to one persistent remote object that serves all calls
  while leaving the caller's copy untouched. Monolift fixes singleton
  placement at startup and never migrates running state, so the remote object
  starts from its own zero value rather than from the caller's object.
- **Closures (`copyEnvironment` or `refuse`):** either copy a closure's
  captured variables across the cut, or refuse closures outright under a strict
  RPC policy.
- **Failures (`never`, `atEntry`, or `atReturn`):** inject no failures, halt at
  entry or return, or return a Go `error` (on every call or a single call).
  Cuts with no `error` return value refuse explicitly.

## Empirical Results

Running `go test -v ./experiments/gocore-cut` executes all 11 Go fixtures
(34 subtests) through GoCore and separates cuts into three operational classes:

| Class | Examples | Stateless copy | Singleton copy | Outcome |
| --- | --- | --- | --- | --- |
| **Stateless or isolated** | `Shift`, `nested-cuts`, `MakePtr` (returned pointer), `SumSlice` (reading a subslice) | **Agrees** | **Agrees** | Value operations, subslice reads, and newly allocated returned pointers preserve caller observations across copying. |
| **Contained singleton** | `(*Counter).Increment` called twice with no direct field reads | **Diverges** (`2` vs. `1`) | **Agrees** (`2` vs. `2`) | Retained state breaks under stateless copy and succeeds when the receiver persists remotely and callers access it only through the cut. |
| **Shared state or unserializable** | `Mutate(*int)`, shared global `count`, captured closure `count`, direct `counter.n` read, subslice write, map write, `chan int`, unmodeled `fmt.Println` | **Diverges** or **refused** | **Diverges** or **refused** | Any mutation visible to the caller outside the cut breaks isolation. Channels, strict closures, and unmodeled I/O refuse explicitly. |

Two failure experiments extend this classification:

1. **Error channels:** On `nested-cuts`, injecting an entry error into
   `Run(Point) (Point, error)` lets the caller catch and handle `err != nil`.
   Injecting the same error into `Shift(Point) Point` fails with an explicit
   refusal because `Shift` declares no error return.
2. **Lost requests versus lost replies:** When a caller retries
   `(*Counter).Increment` once after receiving an error, a lost request before
   execution returns `1`, while a lost reply after execution returns `2`. The
   model exhibits the duplicate increment that retry logic must guard against.

## Formal Proofs

Our proofs live in [`BoundaryProofs.lean`](Monolift/BoundaryProofs.lean),
[`BoundaryIsoProofs.lean`](Monolift/BoundaryIsoProofs.lean),
[`CutFragment.lean`](Monolift/CutFragment.lean),
[`CutFraming.lean`](Monolift/CutFraming.lean),
[`CutSimHelpers.lean`](Monolift/CutSimHelpers.lean), and
[`CutPreservation.lean`](Monolift/CutPreservation.lean), and verify the
executable Lean code in `Boundary.lean` and GoCore's `stepFn` directly using
only standard Lean kernel axioms and no unproven assumptions.

The proof plan has four layers, each building on the one before it:

1. **Boundary isolation** *(done)*
   - Copying arguments at cut entry and return values at exit never modifies
     caller memory, restores caller globals on return, and keeps every pointer
     reachable from copied values strictly inside fresh memory.
   - Copied values and heap graphs preserve the exact data and pointer
     structure of the originals, including shared internal aliases and cycles.
   - Unsupported forms (channels, strict closures, and missing error returns)
     always refuse explicitly.
2. **Cut body framing** *(done)*
   - For a global-free sequential subset of GoCore (covering locals, arithmetic,
     comparisons, structs, pointers, assignments, allocations, loops, branches,
     and direct calls), every execution step inside a cut started from
     `Boundary.onEntry` leaves all non-global caller heap cells unchanged and
     keeps the fresh region closed.
3. **Stateless preservation** *(done; target landmark)*
   - Combines layers 1 and 2 via lockstep simulation over GoCore's `stepFn`:
     for an admissible global-free sequential cut, running through
     `copyByValue` takes the exact same steps as the local reference run,
     leaves every caller heap cell identical after `onReturn`, produces
     isomorphic return values at cut exit, and returns exact value equality for
     pointer-free results (such as structs of values and primitives).
4. **Singletons and failures** *(later)*
   - Extend preservation to persistent singletons (when callers never access
     the receiver directly), read-only startup globals, and prove that injected
     boundary errors only produce error outcomes permitted by the cut signature.

## Connecting Semantics to the Compiler

Prior work on verifying Go systems, such as Goose, Perennial, and Grove,
translates a supported Go subset into a formal language and proves properties
about one hand written application against a small trusted network library.
Monolift faces a different problem: its compiler must automatically analyze
existing Go monoliths and decide which cuts can safely cross a network boundary.

Four established architectural paths connect a formal semantics in Lean to a
real Go compiler:

1. **Verified compiler pass (CompCert, CakeML):** implement the analyzer and
   transformer inside Lean over GoCore and run it directly as the compiler.
   This gives the strongest guarantee on the supported Go subset, though real
   applications using unmodeled standard library packages fail closed.
2. **Translation validation (Alive2, CompCert validators):** keep the compiler
   in Go, emit a compact checkable certificate for each candidate cut, and
   verify that certificate in Lean. This avoids verifying the entire Go
   compiler while requiring a clean trust boundary between Go analysis facts
   and Lean checks.
3. **Formalized rules with a differential oracle (our current path):** prove
   the admissibility rules sound in Lean over GoCore (Layers 1 through 3),
   implement matching static checks in Monolift's Go compiler
   (`pkg/compiler/liftability`), and differentially test the Go analyzer
   against GoCore fixtures to expose soundness bugs and missing rules.
4. **Generated runtime verification (Goose, Perennial, Grove):** verify that
   Monolift's generated RPC client, server handler, codec, and retry logic
   satisfy the contract assumed by `BoundaryModel`. This complements Path 3:
   Path 3 justifies when a cut is admissible, while Path 4 justifies that
   generated transport code implements the boundary contract.

## Next Steps

[`compiler_crosscheck_test.go`](compiler_crosscheck_test.go) runs Monolift's
static analyzer (`pkg/compiler/liftability`) side by side with the GoCore
differential oracle across 16 cuts in `testdata/liftability/`. It fails when
the analyzer admits a cut that GoCore shows diverging, unless the cut appears
in an explicit list of known gaps. The first run found three gaps:

1. **Map writes** *(fixed)*: the analyzer missed writes through a map argument.
   Variants of `PutKey` and `Mutate` that return `error` now confirm the
   analyzer refuses map and pointer writes for the effect itself, rather than
   for a missing error return.
2. **Contained singletons** *(known gap)*: the analyzer admits
   `(*Counter).Increment` without checking that the receiver persists remotely
   or that callers never read it directly. Admission needs separate rules for
   stateless cuts and contained singletons, which also shapes Layer 4.
3. **OS side effects** *(open)*: the analyzer reports reachable `os` and
   `syscall` packages but has no rule that refuses them.

## References

- [`README.md`](README.md): build commands, CLI flags, JSON schema, and `go test` usage.
- [`Monolift/Boundary.lean`](Monolift/Boundary.lean): pure copy, singleton, and failure transitions.
- [`Monolift/BoundaryProofs.lean`](Monolift/BoundaryProofs.lean) and [`Monolift/BoundaryIsoProofs.lean`](Monolift/BoundaryIsoProofs.lean): Layer 1 boundary isolation and graph isomorphism proofs.
- [`Monolift/CutFragment.lean`](Monolift/CutFragment.lean) and [`Monolift/CutFraming.lean`](Monolift/CutFraming.lean): Layer 2 cut body framing proofs over GoCore's `stepFn`.
- [`Monolift/CutSimHelpers.lean`](Monolift/CutSimHelpers.lean) and [`Monolift/CutPreservation.lean`](Monolift/CutPreservation.lean): Layer 3 lockstep simulation and stateless cut preservation landmark proofs.
- [`Monolift/Cut.lean`](Monolift/Cut.lean): GoCore cut driver and JSON observer.
- [`fixtures_test.go`](fixtures_test.go) and [`testdata/liftability/README.md`](../../testdata/liftability/README.md): executable fixture suite.
- [Research log](../../docs/research/LOG.md): chronological session history.
