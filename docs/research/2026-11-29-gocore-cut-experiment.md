# GoCore cut-execution experiment

**Status:** exploratory design; not an implementation specification.

## Goal

Use one GoCore program `P` to execute several candidate cuts `C` and compare their observable behavior. The first experiment should clarify what a cut means operationally before we design a Liftability Summary or decide whether Lean is needed.

```text
run(P, input)
runWithCut(P, C, input)
```

The initial result is an execution trace and observation comparison, not an admission verdict.

## Non-goals

This experiment does not initially attempt to:

- implement the Monolift compiler;
- define the final Liftability IR or Summary;
- prove arbitrary Go-to-GoCore lowering sound;
- model Kubernetes, real RPC, retries, or controller placement;
- build a Lean checker;
- establish a general theorem about all cuts.

## Core distinction

The user annotation can identify a **lift target**: a function, method set, interface implementation, or larger region the user wants moved. The actual **cut point** is a boundary selected on the activation path around that region. Several candidate cuts can therefore be evaluated for one program and one lift target.

```text
program P
  caller → candidate boundary C₁ → ... → lift target R
          → candidate boundary C₂ → ...
```

A cut is not initially a process split or a goroutine split. It is a selected function or region entry/exit in the GoCore execution, with an explicit boundary model applied at that transition.

## Initial semantic objects

Keep the objects separate so that the cut does not contain its own validity conclusion.

```text
P    GoCore program, with source/symbol identity metadata
C    candidate boundary selector over P
B    boundary behavior used by the experiment
Obs  observation projection over executions
```

A minimal candidate cut can be represented conceptually as:

```text
Cut {
    region:       selected function, method set, or region
    entry_scope:  selected invocation edges or all matching entries
    exit_scope:   corresponding returns
}
```

The source annotation is only the front-end notation. The semantic cut should refer to resolved function/method/region identities and, when necessary, a call-site or activation-path scope.

A boundary model is separate for now:

```text
BoundaryModel {
    argument conversion
    result conversion
    failure outcomes
    state/lifetime policy, when needed
}
```

The first boundary model can be deliberately small: supported values cross through a deterministic conversion, unsupported values refuse, and an injected boundary failure produces an explicit boundary outcome. It need not claim to model a real network.

## Execution model

GoCore supplies the execution of `P`. A small harness or meta-level interpreter supplies the cut behavior. At a selected entry edge, the cut-aware execution makes the boundary visible:

```text
evaluate call arguments
→ enter selected cut
→ apply argument boundary behavior
→ execute selected region and its permitted descendants
→ apply result boundary behavior
→ exit selected cut
→ resume caller
```

The harness should preserve the ordinary GoCore execution path when no cut is selected. The first implementation should avoid modifying GoCore's core semantics unless the experiment demonstrates that a hook is necessary.

The experiment can initially run the caller and selected region under one GoCore semantics. Separate heaps, service lifetimes, and persistent remote ownership are later boundary policies, not prerequisites for representing the cut itself.

## Observations

The comparison should use explicit observations rather than raw GoCore heap identity. The first observation record can include:

- returned values;
- error values;
- panics or boundary failures;
- selected state reads and writes;
- cut entry and exit events;
- call multiplicity, where relevant.

The basic question is:

```text
Obs(run(P, input))
compared with
Obs(runWithCut(P, C, input))
```

For success-only experiments, equality may be sufficient. Once boundary failures are introduced, the comparison should use a declared relation that permits only the failure outcomes the boundary contract exposes.

## First fixture strategy

Keep the three existing fixtures as focused semantic examples:

- `Shift`: value and result behavior;
- `Counter`: persistent receiver state and repeated calls;
- `shared-global`: cross-region access to one logical global.

Add one small nested-call fixture rather than changing the meaning of `Shift`. Its purpose is to make multiple candidate boundaries over the same `P` concrete:

```text
main → wrapper → helper → target
```

The harness should be able to try at least:

```text
C₁ = target boundary
C₂ = helper boundary
C₃ = wrapper boundary
```

The fixture should expose a stable success observation and an explicit failure-sensitive observation. The point is not to make the wrapper example the central case; it is to exercise the general operation of moving `C` while holding `P` fixed.

For the stateful fixtures, later experiments should vary the cut and lifetime policy without changing the original program:

```text
Counter method boundary
Counter method-set/region boundary
Increment-only global boundary
Increment + readCount region boundary
```

## Questions this experiment should answer

1. What source identity must survive Go-to-GoCore lowering so a cut can refer to a function, method, interface method, or region?
2. Is a cut best selected by function symbol, call site, activation-path edge, or a combination?
3. Which entry and exit events are sufficient to define a boundary?
4. Which value conversions must be modeled before the cut experiment becomes informative?
5. How should a boundary failure be represented in the caller's observation?
6. Which state and initialization behaviors belong to the cut itself, and which belong to a later lifetime policy?
7. Can the same `P` and observation relation distinguish valid and invalid candidate cuts without a Liftability Summary?
8. Does the resulting cut relation look like something worth formalizing in Lean?

## Implementation sequence

1. Pin a GoLean revision and confirm the current frontend and driver invocation.
2. Run the existing fixtures through GoCore without cut instrumentation.
3. Preserve or construct a mapping from source symbols to GoCore function identities.
4. Add a minimal cut selector and entry/exit trace events in a harness.
5. Add `runWithCut(P, C, input)` for a deterministic value boundary.
6. Add the nested-call fixture and compare several `C`s over one `P`.
7. Add explicit boundary failure injection and compare observations.
8. Extend the same harness to receiver lifetime and shared-global cases.
9. Only after these results, decide whether a summary, checker, or Lean model is warranted.

## Current hypothesis

The first useful formal object may be a cut-execution relation:

```text
cut(P, C, B) produces an execution relation over P
```

A future Liftability Summary, if needed, would be an automatically computed approximation of whether a particular `(P, C, B)` preserves the selected observations. It should not be designed before the cut-execution behavior is concrete.
