# GoCore cut experiment

This is Monolift-owned experiment infrastructure around the vendored GoLean
source. The GoLean checkout under `third_party/golean` remains an upstream
dependency; Monolift-specific cut observation code lives here.

For a guided map of the concepts and their current status, see
[`CONCEPTS.md`](CONCEPTS.md).

The experiment compares ordinary execution with execution under a configurable
`BoundaryModel` at a selected GoCore function or method identity. It records
per-invocation entry and return events, cut-versus-context heap reachability
(including interprocedural globals, closures, and other goroutines), memory
accesses, exit escapes, and the entry probe's final return value.

## Build

```sh
cd experiments/gocore-cut
lake build Monolift.BoundaryProofs monolift-cut
```

The local Lake project uses the pinned GoLean source at `../../third_party/golean`.

## Run

```sh
# Inspect available GoCore FuncIds and globals on a wire file
.lake/build/bin/monolift-cut run-with-cut \
  --input /path/to/wire.json \
  --list-funcs

# Execute a Probe entry function with a cut and boundary model
.lake/build/bin/monolift-cut run-with-cut \
  --input /path/to/wire.json \
  --function ProbeRun \
  --cut Shift \
  --boundary copy-by-value
```

The command emits JSON entry, return, and boundary-failure events followed by a
final result record containing `status`, `entryCount`, `probeResults`,
`invocations`, and `footprint` (`cutRoots`, `cutGlobalNames`, `contextRoots`,
`contextGlobalNames`, `shared`, `reads`, `writes`, `writesIntoContext`, `exit`,
and the `unaccountedPreExistingAccesses` soundness check). Values are rendered
with GoLean's diagnostic `Repr` format.

`--boundary` supports:

- `failure-free`: ordinary passthrough execution with observation only.
- `copy-by-value`: deep-copies argument/result graphs (and closure captures)
  and isolates globals per call; channels fail closed with `unsupported`.
- `copy-no-closures`: same as `copy-by-value`, additionally refusing closures.
- `singleton-copy`: persists a remote copy of the receiver and remote globals
  across repeated invocations while isolating the caller heap.
- `fail-at-entry` / `fail-at-return`: halts the harness at entry or return with
  `"resolution": "unresolved"`.
- `error-at-entry` / `error-at-return`: delivers a Go `error` return value if
  the cut signature has a trailing `error` result, or fails closed with
  `no-error-channel`.
- `singleton-error-at-entry-once` / `singleton-error-at-return-once`: injects a
  single caller-visible boundary error on invocation `0` under `singleton-copy`
  to compare lost-request versus lost-reply retry behavior.

## Test

After building `monolift-cut`, run the `testdata/liftability/` fixture suite from the repository root:

```sh
go test -v ./experiments/gocore-cut
```

## Provenance

GoLean is vendored at commit
`d103936c56b19c77b9e5aa205ddcd98d721e233d` from
https://github.com/OathTech/golean. See `third_party/golean/LICENSE` and
`third_party/golean/THIRD_PARTY_NOTICES.md`.
