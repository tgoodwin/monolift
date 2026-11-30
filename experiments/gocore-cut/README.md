# GoCore cut experiment

This is Monolift-owned experiment infrastructure around the vendored GoLean
source. The GoLean checkout under `vendor/golean` remains an upstream
dependency; Monolift-specific cut observation code lives here.

The experiment compares ordinary execution with execution observed at a
selected GoCore function identity. It records selected entry and completed
return events, plus a dynamic heap-footprint snapshot at entry and the
selected activation's memory accesses. It does not yet model boundary failure,
value transport, continuation replacement, or a separate service lifetime.

## Build

```sh
cd experiments/gocore-cut
lake build monolift-cut
```

The local Lake project uses the pinned GoLean source at `../../vendor/golean`.

## Run

```sh
.lake/build/bin/monolift-cut run-with-cut \
  --input /path/to/wire.json \
  --function ProbeRun \
  --cut Shift \
  --boundary failure-free
```

The command emits JSON entry and return events followed by a cut-result record.
Entry events include the GoCore argument values and return events include the
values loaded from the selected frame's result locations. The result's
`footprint` object reports `callerReachable`, `cutReachable`, explicit
`transferRoots` for result slots, their non-transfer `overlap`, and the
`reads`, `writes`, and `writesOutsideTransfer` recorded by GoCore's memory-event
labels during the selected activation. This is a dynamic separation-style
observation, not a proof for all executions and not a comparison of complete
heaps. Values are rendered with GoLean's diagnostic representation for now;
this is not yet a stable wire-level value format. The selected cut is a GoCore
`FuncId`, not yet a source call-site selector.

`BoundaryModel` supports three explicit modes:

- `failure-free` records ordinary entry and return behavior.
- `fail-at-entry` records the selected arguments and then stops with a
  synthetic boundary-failure event before executing the selected function.
- `fail-at-return` records the selected result values and then stops with a
  synthetic boundary-failure event before the caller resumes.

These failure modes produce a stable harness-level result with
`"resolution": "unresolved"`. That means the experiment has not established
how the caller observes the failure. It does not mean that the caller hangs.

## Provenance

GoLean is vendored at commit
`d103936c56b19c77b9e5aa205ddcd98d721e233d` from
https://github.com/OathTech/golean. See `vendor/golean/LICENSE` and
`vendor/golean/THIRD_PARTY_NOTICES.md`.
