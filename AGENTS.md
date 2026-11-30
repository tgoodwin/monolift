# Instructions for AI agents

## Research direction and navigation

Start with the newest entry in the [research log](docs/research/LOG.md). Its Current direction is the scope anchor for the next session. The [initial partitioning agenda](docs/research/2026-10-13-partitioning-research-agenda-v1.md) supplies background, not the latest state. Distinguish proposed claims from implemented and validated behavior.

Record substantive work and changed conclusions by prepending dated log entries with links to the notes or earlier entries they revise. Include a concise current-direction snapshot and next question. Preserve completed entries and dated research notes; do not inject new decisions into earlier notes. Later same-day developments get separately labeled session entries. The repository log is canonical; keep the Obsidian “Monolift research log” navigation mirror aligned when updating it. Concept maps organize ideas but do not override the log. Broader options in exploratory analyses are not adopted commitments.

- [Research index](docs/research/README.md): investigations and supporting evidence.
- [Primary paper sources](docs/research/index/sources.md): local PDFs and text extracts for the workshop paper and Ignis, citation keys, and provenance. Search extracts first; verify exact quotations, figures, and equations against the PDFs. Cite sections and PDF pages rather than extract line numbers.
- [Literature topic index](docs/research/index/README.md): earlier related-work notes. Most of the wider `inspiration/` cache is ignored and may not exist in another checkout.
- [V2 implementation guide](docs/site/docs/index.md) and [architecture decisions](docs/decisions/README.md): historical design context. Earlier plans are not evidence that a feature or guarantee is implemented.

The current workflow uses dated research notes, not sprints. When asked to save an investigation, use `docs/research/YYYY-MM-DD-descriptive-topic.md` and add a link and short description to the research index. Preserve existing stable filenames and links. Do not create sprint plans or update the sprint ledger unless explicitly requested. Existing sprint records and ignored planning drafts are historical material; leave them in place.

## Use the research log during chats

This is the default workflow for ongoing research conversations, not just requests to write documents:

- Read the newest entry in `docs/research/LOG.md` at the start of a research session and use it to ground the discussion. Re-read when another agent or session may have updated it.
- When a chat produces a substantive finding, an agreed scope clarification, a revised conclusion, or completed research work, record it before ending the turn. Do not wait for the user to separately ask to save it.
- Summarize outcomes, not the transcript. Clearly distinguish user-agreed decisions, evidence-backed findings, tentative suggestions, and unresolved questions. Do not promote an assistant proposal into an adopted direction.
- Prepend a dated entry with a self-contained current-direction snapshot, work/artifact links, explicit references to what it revises, and the next open question. Use a distinct session label for additional entries on the same day. Preserve earlier entries and dated notes.
- Keep the Obsidian `Monolift research log` mirror aligned with the canonical repository log. If the connector is unavailable, save the repository entry and report that the mirror still needs updating.
- Briefly mention the log update in the response. Routine acknowledgments, status checks, and administrative edits do not need entries unless they change the research direction or record meaningful work.

## Run heavy work on the CloudLab build node, not locally

This repo's compiler, e2e suite, and corpus sweeps are memory-intensive (gitea SSA construction, mattermost analysis, full Kind clusters). Do **not** run them on the developer's macbook. SSH into the CloudLab build node and execute there.

```sh
# Find the current experiment + SSH command
cl status <name|id>

# Drop into a shell on the build node
cl ssh <name|id>
```

`cl` is the local CLI wrapper at `cloudlab/cl` (already on PATH). It reads `~/Downloads/cloudlab.jwt` via the repo's `.env`. If `cl ls` shows no experiments, ask the user to spin one up from the `monolift-buildserver` profile.

The build node already has Go, Docker, kind, kubectl, k9s, and the pinned evaluation/* clones (provisioned by `cloudlab/setup.sh`). Stage all command output, sweep results, and coverage reports under `.moab/runs/` on the node, then surface paths back to the user.

What this means in practice:

- `go test ./pkg/...`, `make e2e`, the `scripts/run_activation_corpus_sweep.sh` runner, and any `cmd/activation-path` invocation against real corpus targets - run on the build node.
- Codegen unit tests that don't touch evaluation/* (golden tests, small fixtures) can run locally.
- When in doubt, run remotely.

## Research mode: do not let timeout caps decide viability

During research phases, timeouts and internal caps are instrumentation, not
admission facts. Treat them as evidence about cost and where the analyzer or
generator spends time, but do **not** use them as the reason to reject a
research direction.

What this means in practice:

- If an internal cap fires, rerun with the cap disabled or widened before
  classifying the candidate.
- Record timing breakdowns under `.moab/runs/` so future agents can see whether
  cost is in scope, package load, SSA, RTA, augmentation, extraction report,
  admission, build-plan, image build, Kind deploy, or workload runtime.
- Defer a candidate only for semantic or scope reasons: wrong selected cut,
  app/shared-state receiver, unsupported boundary/result shape, missing
  reconstructor family, generated build failure, workload/fixture requirements
  outside the investigation's scope, or runtime behavior that violates the declared contract.
- When reporting a candidate, separate "cost profile" from "blocker". A slow
  targeted run can be important research evidence without being a refusal.
- Do not compensate for timeout pressure by broadening to whole-repository
  admission. Focused research should use reverse-import scope or an explicit
  target/importer package set.
