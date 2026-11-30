# GoCore cut experiment concepts

This is a short map of the concepts currently being explored in the GoCore
experiment. They are experimental conventions, not settled Monolift semantics.
The separate [`lean/MonoliftLean`](../../lean/README.md) model is speculative and
is not connected to this project.

Implementation:

- [`Cut.lean`](Monolift/Cut.lean): command-line inputs, boundary  selection (currnently just function name),
  execution, boundary entry/return observations, and JSON output.
  - [`selectedEntry`](Monolift/Cut.lean#L124): detects entry and captures the
    actual arguments.
  - [`selectedFrameExit`](Monolift/Cut.lean#L119): recognizes the selected
    frame's completed return.
- [`Footprint.lean`](Monolift/Footprint.lean): heap reachability and access
  comparison.
  - [`Footprint.atEntry`](Monolift/Footprint.lean#L116): snapshots the heap at
    cut entry.
- [`README.md`](README.md#build): build and run instructions.

## The experiment

```text
Go fixture
  -> nativefrontend (the Go-source frontend that translates fixtures into GoLean wire format)
  -> GoLean wire
  -> GoCore execution of an entry function
  -> observe one selected function activation
  -> report dynamic heap reachability and memory-access facts
```

## Concept map

```text
Program P
  |
  +-- Entry function: the function used to start the concrete run
  |
  +-- Cut C: a selected GoCore FuncId observed during that run
          |
          +-- selectedEntry: detects entry and captures actual arguments
      +-- selected frame: GoCore's runtime state for this function activation
          +-- continuation below the frame
            +-- result cells: GoCore locations (Locs) in the selected frame where the
              function stores its ordinary return values before the caller resumes
          +-- activation memory trace

At cut entry:
  roots = starting Locs extracted from frames, environment, and arguments
  caller roots  --reachability-->  caller footprint
  cut roots     --reachability-->  cut footprint
                                      |
  disjointness check: caller footprint ∩ cut footprint

During the activation:
  GoCore memory events --> reads / writes
  writes minus result cells --> writesOutsideTransfer
  writesOutsideTransfer ∩ caller footprint --> writesIntoCaller
```

This is a dynamic disjointness check inspired by separation-logic footprints,
not a proof of a separation-logic assertion. Shared reachability indicates
potential interference; writesIntoCaller records observed writes into caller-
reachable locations for this execution. Result cells are exempted from that
write check as described below.

## The manually chosen inputs

The command currently requires:

```text
--input <wire.json>       concrete GoLean program
--function <name>         function used to start the run
--cut <name>              GoCore function identity to observe
```

For example:

```text
--function ProbeRun --cut Shift
```

These are the only inputs that choose the program and observed function. The
root sets and locations are not manually configured. They are computed from
the GoCore machine state at runtime.

`--cut` currently selects a GoCore `FuncId`; eventually this will be a source-level annotation or call site. If the same function is called twice, this prototype does not yet
distinguish the two activations.

## How a selected activation is found

[`selectedEntry`](Monolift/Cut.lean#L124) checks each **machine configuration**—a
snapshot of GoCore's execution state, including the current control step,
active frames, heap, and pending calls—using GoCore's `entryCallSite?`. When the
configured `--cut` function is entered, it
captures the actual `GoValue` arguments and asks
[`Footprint.atEntry`](Monolift/Footprint.lean#L116) for a heap snapshot.

[`selectedFrameExit`](Monolift/Cut.lean#L119) recognizes the selected frame's
completed return after its deferred calls (calls registered by Go `defer`
statements), if any, have finished.

A **frame** is GoCore's runtime state for one active function invocation. The
selected frame holds that activation's environment and the locations used for
its return values. It is distinct from the continuation frames below it, which
represent the suspended callers. The observer uses the selected frame to
identify the cut's roots and result cells.

## GoCore heap and locations

GoCore has an explicit `Heap` model. References are `Loc` values, including the
locations inside `GoValue.addr` values. The observer uses that existing heap,
frame state, and memory trace. It does not create a second heap or invent
pointer identities.

## Reachability

A **root** is a starting `Loc`. The observer computes the locations reachable
from a list of roots by repeatedly looking up heap payloads and following any
locations they contain. It remembers visited locations, so aliases and cycles
are handled as graph reachability rather than assumed to be trees.

There are two current root sets:

- **Caller roots**: locations found in continuation frames below the selected
  frame.
- **Cut roots**: locations found in the selected frame's environment and in
  the selected call's arguments.

The implementation derives these with
[`valueRoots`](Monolift/Footprint.lean#L14),
[`envRoots`](Monolift/Footprint.lean#L25),
[`frameRoots`](Monolift/Footprint.lean#L28), and
[`callerFrameRoots`](Monolift/Footprint.lean#L57).

The result is two dynamic sets:

```text
callerReachable = locations reachable from caller roots
cutReachable    = locations reachable from cut roots
```

If the sets share a location, the selected activation and the continuation
can both reach that location. This is shared reachability, not yet a complete
ownership judgment.

## Result cells

The selected GoCore frame contains locations where its result values will be
stored. This document calls them **result cells**.

The implementation and JSON currently call these `transferRoots`. That name is
provisional and easy to misread: the experiment is not yet modeling network
transfer. For now, a result cell simply means:

> a location used for the selected function's ordinary return is excluded
> from the forbidden-write set.

It does not yet model the object graph reachable through a returned pointer,
serialization, copying, address renaming, or reconstruction.

## Footprint and access trace

A **footprint** is the dynamic summary of one observed activation. It combines:

- `callerReachable`;
- `cutReachable`;
- their shared locations, reported as `overlap`;
- locations read and written according to GoCore's `StepLabel.trace`.

The observer derives:

```text
writesOutsideTransfer = writes - result cells
writesIntoCaller      = writesOutsideTransfer ∩ callerReachable
```

The current JSON field for `result cells` is `transferRoots`.

The access trace reports what this execution did. It does not enumerate all
accesses possible for other inputs, branches, retries, or errors.

## Current examples

### Value operation: [`Shift`](../../testdata/liftability/nested-cuts/main.go#L10)

`Shift` receives a value rather than an address into caller state. Its observed
non-result footprint is disjoint from the caller's reachable locations, so the
probe reports:

```text
status: disjoint
overlap: []
writesIntoCaller: []
```

### Pointer mutation: [`Mutate`](../../testdata/liftability/pointer-mutation/main.go#L5)

`Mutate(&value)` receives a location that the continuation can also reach.
GoCore records a write to that location, so the probe reports:

```text
status: overlap
overlap: [Loc ...]
writesIntoCaller: [Loc ...]
writesOutsideTransfer: [Loc ...]
```

The location is discovered from the runtime heap and argument value. Nothing
in the experiment special-cases `Mutate` or a particular location number.

## BoundaryModel

[`BoundaryModel`](Monolift/Cut.lean#L18) is currently only a harness control:

- `failure-free` runs normally;
- `fail-at-entry` stops before the selected function executes;
- `fail-at-return` stops before the caller resumes.

These are synthetic observations. They do not yet model a Go error, panic,
timeout, retry, serialization failure, continuation rewrite, or caller-visible
failure behavior.

## What is still provisional?

The experiment currently relies on several simplifying conventions:

- roots are inferred from frames and values, not from a proven ownership
  discipline;
- the result-cell exemption is shallow and not a transfer/reconstruction
  model;
- unsupported pointer-bearing forms need explicit `unknown` handling rather
  than being silently treated as having no roots;
- access collection does not yet identify recursive, repeated, or concurrent
  activations precisely;
- the result is dynamic evidence for one execution, not a universal proof.

The next questions are how to resolve source-level cut annotations, represent
unknowns, identify one activation, model value transfer, and compare execution
with an actual boundary transformation.
