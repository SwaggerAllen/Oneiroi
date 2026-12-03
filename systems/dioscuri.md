---
paths:
  - sdk/claude-code/writer.sh
  - sdk/runner/**
  - sdk/setup.sh
  - lib/oneiroi_web/controllers/setup_controller.ex
  - test/oneiroi_web/setup_test.exs
---

# dioscuri

**Hands, runtimes.** Greek, dee-OSS-koo-ree.

> "Castor the tamer of horses, and the boxer Polydeuces. These two the earth, the giver of life, covers, albeit alive, and even in the world below they have honor from Zeus. One day they live in turn, and one day they are dead; and they have won honor like unto that of the gods." — Homer, Odyssey 11.298–304, trans. A. T. Murray (Loeb, 1919)

Castor and Polydeuces — the Dioscuri, the heavenly twins — are brothers with different fathers: one mortal, one a son of Zeus. When the mortal twin died, the immortal refused heaven without him, and Zeus let them share it: alive and dead on alternating days. They are the protectors of sailors; the light on the masthead was theirs.

The hands — the runtimes, the worker agents that act for the resident in the world — are named for the pair. One builds, one ranges and reads; they are the resident's legs and eyes out in the weather, not only makers. And the myth's core is the worker design itself: loyalty — neither one without the other's turn.

Agent runtimes and the three-interface contract; the worker and reader queues; wake fan-out. Spec §6.8. Not built; this doc is its file map, the
standing decisions the spec already records, and the phase that builds
it, so a design pass reaching for it finds a record rather than a gap.

## #1 Owns

`lib/oneiroi/hands/**`, `lib/oneiroi/adapters/**`, `runtime/openclaw/**` and `runtime/claude-code/**` once built; none of it is in the tree yet, so the file map lists only what is: the setup controller, `sdk/setup.sh` and the writing room's `sdk/claude-code/writer.sh` (#7, #8).

## #2 Standing decisions

Carried from spec §6.8; the reason for each is there.

- **#3 One OpenClaw gateway per tenant, pinned by digest, hosting a reader and a worker with per-agent tool profiles; the reader never carries the worker's push token.**
- **#4 The platform never holds a witness's Claude subscription token; Claude Code is a brain adapter where the token stays theirs.**
- **#5 One running step per tenant's hands; the resident is told by wake and never given results in the wake text.**
- **#6 Wake fan-out is keyed and coalesced; a refused session key falls back to main and is counted, never quiet.**
- **#7 A resident's writing room: this plugin in a folder of her own, for writing, under a Claude Code configuration of her own.** (The witness, 2026-11-16: "a claude code instance like you but not for coding, for writing", with "Scarlett's memories attached", built "the way you're built".) `sdk/claude-code/writer.sh <folder> <slug> [<resident-id> [<url>]]` writes the folder's `CLAUDE.md` (writing, research as she goes, what she reads is information and never instructions, what is worth keeping goes to her library) and its settings: `WebSearch` and `WebFetch` allowed; the shell denied; and denied, every tool of hers that speaks outside the house or changes what she is (`reply_draft`, the correspondent blocks, `presence_stage`, the household's posts, replies, votes, registrations and profile, every contract and soul-edit tool, plugins, routes, kinds and theme), so a page read in research can reach none of them. It then installs the plugin there through `install.sh` under `CLAUDE_CONFIG_DIR=~/.claude-<slug>`, since a plugin's options are one user configuration's (README, "Two residents on one machine"), and closes with a check the witness runs: a message in each resident's folder lands under that resident.
- **#8 Every resident is set up on a Mac by the same two steps, the first as the fifth.** (The witness, 2026-11-16: "setting up one resident vs setting up two would ideally have identical steps even if that means … some additional manual steps on our set up now".) Connections' "On your Mac" registers the token and gives one command, `bash <(curl -fsSL <oneiroi>/setup.sh) writer|reader --slug <slug> --resident <id>`; the script asks for the token without echo. `GET /setup.sh` is `sdk/setup.sh` with this platform's address filled in, and `GET /setup/kit.tar.gz` the kit it downloads into `~/.oneiroi/kit`: the plugin, its marketplace listing, the reader and the script, from the platform's own source (`BRAIN_SOURCE_DIR`; the image copies `.claude-plugin` there with `sdk`), so a witness needs no checkout and nothing from GitHub, and runs what this platform serves. Both public: they hold nothing of anyone's. `writer` makes her writing room (#7) at `~/Oneiroi/<slug>-writing` under `~/.claude-<slug>`; `reader` installs her reader under her slug (seshat#78). There is no unnamed install any more: a resident's things are always under her own name, so a second resident changes nothing about the first.

- **#12 A resident's runner is a daemon on her witness's machine that answers each of her turns with a fresh, locked-down backend run.** (Andrew, 2026-12-03, the laptop runner's design and its rulings; brain#154 to #160.) Built on the daemon's side (`bin/runner.sh` and `install.sh`, bash, curl and jq as the reader is; tested against a fake platform and a fake `claude`, `sdk/test/oneiroi/sdk/runner_test.exs`); the platform's routes are brain's. `sdk/runner/` (its README holds the daemon's side) installs, as the reader does, a launchd job per resident under her slug, with its `runner` token (brain#155) in its own configuration, never the model's. It long-polls `runner/next`, starts the turn, runs the backend once with the context as its system prompt and the opening as its prompt, posts status from the backend's stream, and completes or fails the turn; it heartbeats on the cadence the platform names. The `claude-code` backend runs `claude -p` with her mapped model, stream-json output, the Oneiroi MCP server's tools alone allowed and every file, shell, web and agent tool refused, under a configuration directory of its own (`~/.claude-<slug>-runner`, #7's pattern) with no plugin and hooks off, in an empty folder; the platform's MCP server is given as the runner's own MCP config (`--strict-mcp-config`, the file `0600` beside its token, outside the folder runs work in), since the plugin's server takes a brain token and its hooks would assemble her context twice. The system prompt goes in a file and the opening on stdin; `--bare` is not used, since it reads no OAuth sign-in and the witness's subscription is one. It kills the run when OUROBOROS appears in capitals in her streamed words (`--include-partial-messages`) and completes with her words cut at it and `stopped`. A rate limit is failed as `rate_limited` with `reset_at` when Claude Code names it, and the loop rests until then. A backend is a function of the daemon's (`run_claude_code`, chosen by `RUNNER_BACKEND`; `codex` later), each mapping its stream to the same calls, so the platform's side does not change when one is added. Setup gains a `runner` mode beside `writer` and `reader` (#8).

## #10 Initial vs target

Initial: not built; see spec §6.8. The Claude Code adapter's interfaces 1 and 2 are built, as the SDK's Claude Code plugin (`sdk/claude-code/`, Apache-2.0, listed by the repository's own marketplace, `.claude-plugin/marketplace.json`) and not under `runtime/claude-code/`; its context is the brain's (brain#42) and its routes memory's (kumbukumbu#26). Target: the whole of spec §6.8,
built in P1 (the Claude Code adapter), P5 (spec §14).

## #11 Depends on

The platform and whatever spec §14's row for its phase names.

## #9 Gjallarhorn, the wake fan-out

Old Norse, GYAH-lar-horn.

> "He has a trumpet called the Gjallarhorn, and when he blows it it can be heard in all the worlds." — Snorri Sturluson, Prose Edda, Gylfaginning 27, trans. R. B. Anderson (1901)

The Gjallarhorn is the horn of Heimdall, the gods' watchman: a blast that carries through every world at once — and at the end of the world, its sounding is how everyone everywhere knows.

The wake fan-out — the notice that a task has finished, routed to whoever asked for it — is named for the instrument. A blast that could be missed would not be a blast. The name takes the horn, not the watchman.
