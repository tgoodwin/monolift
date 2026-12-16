# Lean liftability model

This directory contains the first formal model for the thesis's liftability
contract. It is an independent Lean model, not a Go compiler and not a network
transport model.

The broader component boundaries and exploratory roadmap are in [`docs/research/2026-11-26-liftability-architecture.md`](../docs/research/2026-11-26-liftability-architecture.md).

## What it models

`MonoliftLean.Liftability` defines:

- placement modes: stateless, singleton-owned state, and external state;
- an ownership vocabulary for caller, region, and external locations;
- abstract reads, writes, and alias escapes;
- an explicit error-channel requirement;
- a safety predicate for traces;
- a frame theorem showing that an admitted trace preserves caller-owned state.

The examples cover a pure value operation, caller-owned slice mutation,
caller-alias escape, singleton-owned receiver mutation, external state,
and a missing error channel. The trace examples are deliberately written in
Lean today. The [canonical Go examples](../testdata/liftability/README.md)
live outside this directory so static analysis and future verification can
share them. They are not wired into the Lean check.

`MonoliftLean.Boundary` adds the first stateful boundary model:

- an abstract heap with location identity;
- caller and callee resource separation;
- a frame condition for callee write footprints;
- local versus isolated boundary writes;
- explicit entry and return failure outcomes;
- a generic pointer-mutation counterexample showing that an isolated cut can
  change caller-visible state.

`MonoliftLean.Admission` adds the first ownership-free admission check:

- value arguments are treated as callee-owned copies;
- reference arguments, receivers, globals, and escapes are conservatively
  refused;
- `Shift` passes from its value-only effect summary;
- a pointer-mutating summary is refused without predeclared ownership sets.

The summaries are temporary semantic inputs for the generic checker. They are
not hand-written ownership assumptions; the next integration step is to derive
the same root and effect facts from Go analysis.

These models are boundary semantics, not transport implementations. They do not
model JSON, RPC, DSM, timeouts, retries, or a distributed network. The current
Lean results establish generic properties of the abstract summaries; they do
not yet establish that a Go SSA analysis produces sound summaries for
arbitrary Go.


## Run

Requirements:

- Lean via `elan`; `lean-toolchain` pins `leanprover/lean4:v4.35.0`.
- Bash and a C compiler for Lake's native executable build.

From the repository root:

```sh
cd lean
./run-liftability-check.sh
```

Expected output:

```text
Liftability checks passed: pure, aliasing, singleton state, external state, and error channel.
```

The check is intentionally self-contained. It does not analyze Go source yet,
run a Go interpreter, or model network serialization.
