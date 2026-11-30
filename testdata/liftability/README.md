# Canonical Go examples for liftability

These stand-alone programs give static analysis and future verification work the same examples to reason about. Each `main` is an observation harness, **not** part of the proposed cut. Run the examples from the repository root:

| Run | Proposed cut | Source observation | What the example should test |
| --- | --- | --- | --- |
| `go run ./testdata/liftability/stateless` | `Shift` | `input={2 7} output={3 7}` | A positive stateless case: the operation reads a by-value struct, returns a new value, and has no retained state. What facts establish that copying the boundary values preserves the result? |
| `go run ./testdata/liftability/pointer-mutation` | `Mutate` | `1` | A negative isolated-boundary case: a pointer argument permits a write through caller-visible state, so the copy-only root/effect check should refuse it. |
| `go run ./testdata/liftability/singleton-counter` | `(*Counter).Increment`, with its receiver state and initialization assigned to one owner | `1` then `2`, on separate lines | A conditional positive case: the same initialized receiver must serve both calls, and the caller cannot directly access its mutable state after extraction. A receiver-derived store alone does not prove ownership. |
| `go run ./testdata/liftability/shared-global` | `Increment` alone, leaving `readCount` with the caller | `before=0 after=1` | A negative case for this cut: `Increment` writes the same global that `readCount` observes. A remote copy would leave the caller’s count unchanged. This is about cross-cut access, not a blanket rule against globals. |
| `go run ./testdata/liftability/nested-cuts` | `Shift`, `ApplyShift`, or `Run` | `input={2 7} output={3 7}` | The same program exposes several candidate boundaries around one computation. `Run` provides an error channel while the inner candidates do not, allowing cut behavior to be compared without changing the source program. |

The counters deliberately use the same kind of update and have explicit error returns. What distinguishes them is who can access the mutable location after the cut, not whether the signature can report an error. These are expected source observations and proposed admission cases, not results from Monolift’s analyzer, generated code, or a Lean proof.
