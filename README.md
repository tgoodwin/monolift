# Monolift

Monolift is a research compiler for deriving alternative Kubernetes deployments from an existing Go application. The goal is to establish which boundaries are valid and let a control plane choose among supported deployments as demand and available resources change.

## Research starting points

- [Research log — start here](docs/research/LOG.md) — current direction in the newest entry, daily work, and explicit revisions to prior conclusions.
- [Thesis direction](docs/research/thesis-direction.md) — the PLOS ’25 experiments and plots, the proposed compiler guarantees, and the adaptive deployment control plan.
- [Initial research agenda](docs/research/2026-10-13-partitioning-research-agenda-v1.md) — background on the October 2026 reframing; follow the log for subsequent decisions.
- [Research index](docs/research/README.md) — dated notes, prior investigations, and supporting evidence.
- [Primary paper sources](docs/research/index/sources.md) — the workshop paper and Ignis, with repository PDFs, searchable text, and citation conventions.
- [Literature topic index](docs/research/index/README.md) — prior reading notes grouped by topic. The literature cache is kept locally.
- [Design and implementation tour](https://tgoodwin.github.io/monolift/) — walkthrough, compiler internals, and design history.
- [V2 implementation guide](docs/site/docs/index.md) and [architecture decisions](docs/decisions/README.md) — design and implementation history.

New investigations use dated research notes linked from the research index. Existing [sprint records](docs/sprints/) preserve historical v2 work; they are not the current planning workflow. The agenda describes proposed directions, not guarantees already established by the prototype.

Read [AGENTS.md](AGENTS.md) before running analyses or tests. Heavy compiler work, corpus sweeps, and e2e tests run on the [CloudLab build node](cloudlab/README.md).

## Dev workflow — test memory budget

Classifier-test memory pressure is gated by a committed watchdog harness. The default `make memcheck` (full-suite) target will be reliable once SPRINT-0010-GOLDENS lands the Caddy integration-test golden update + diagnostic-duplication fix. Until then, use the stage-specific targets:

- `make perf-rss-shape` — shape-package stage.
- `MONOLIFT_CORPUS_TESTS=1 make perf-rss-pocketbase` — PocketBase corpus stage.

See `test/memcheck/README.md` and `docs/sprints/SPRINT-0010-CLASSIFIER-PERF.md` for the harness contract and measurement history.
