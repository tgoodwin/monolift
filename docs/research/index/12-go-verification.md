# 12 — Formal Verification for Go

How to model the Go code Monolift transforms, state what its generated components must do, and check that extraction preserves the intended behavior.

- [GoLean](https://github.com/OathTech/golean) — executable Go semantics and differential testing against native Go. Useful for finding mismatches involving aliases, value copies, and other Go behavior at a cut; passing tests are not a soundness proof.
- [Goose / Perennial](https://github.com/mit-pdos/perennial) — Go translation and Iris-based reasoning about ownership, concurrency, and component contracts. Distinguish the primary Lean branch from the Rocq branch and its fuller published crash and Grove reasoning stack.
- [Grove](https://pdos.csail.mit.edu/papers/grove:sosp23.pdf) — separation-logic techniques for distributed implementations, with explicit assumptions about message delivery, retries, and crashes. Those assumptions must match Monolift’s runtime contract before reusing its results.

Start with the [GoLean–Goose/Perennial comparison](../2026-11-29-golean-goose-perennial.md) for source pins, what we might reuse from each, and a proposed shared singleton-counter experiment. See also the [October semantics comparison](../2026-10-14-semantic-foundations-options.md) for broader alternatives and [09 — Distributed Correctness, Types, and Proofs](09-correctness.md) for related distributed reasoning.
