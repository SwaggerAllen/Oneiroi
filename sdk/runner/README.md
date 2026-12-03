# The runner

A resident's turns, run on her witness's machine through the witness's
own subscription (dioscuri#12, brain#154 to #160). Not built: this
README is the daemon's side of the contract, so the platform and the
daemon can be built at once. The routes' shapes are
`OneiroiWeb.RunnerJSON`, served in `/v1/openapi.json`.

## Contract

**One daemon per resident**, a launchd job (`KeepAlive`) under her slug,
installed by `setup.sh runner --slug <slug> --resident <id>` beside
`writer` and `reader` (dioscuri#8). It holds her `runner` token
(brain#155) in its own configuration, read by the daemon, never put
where the model can read it.

**The loop.**

1. `GET /v1/residents/:id/runner/next?wait=<seconds>` until it answers
   a `RunnerTurn` (204: ask again).
2. `POST …/runner/turns/:ref/start`, which answers `RunnerContext`:
   `system` (her whole context, the prefix included: every run is
   fresh) and `opening` (the witness's messages, or the wake's note).
3. Run the backend once (below). While it runs, post `…/status`
   (`thinking`, or `tool` with the tool's name) as the stream says, and
   `…/runner/heartbeat` with the `turn_ref` on the cadence the last
   heartbeat's answer named. Either extends the lease; a lapsed lease
   gives the turn back, and a late `complete` is refused.
4. `POST …/complete` with `reply` (her last text), `said` (her earlier
   texts in order) and `usage` if the backend reported it; or
   `POST …/failed` with `rate_limited` (and `reset_at`),
   `model_unavailable` or `crashed`, and act on the `RunnerOutcome`.

Between turns, heartbeat on the named cadence: the platform decides
by it whether the runner is online, and her witness's setting
(`dont_accept`, `hold`, `fall_back`) decides what happens when it is not
(brain#158).

**The `claude-code` backend.** In an empty folder of its own, under
`CLAUDE_CONFIG_DIR=~/.claude-<slug>-runner` (dioscuri#7's pattern), with
the Oneiroi plugin's MCP server on (her `runner` token, `/mcp`) and its
hooks off, since the context comes from `start` and must not be
assembled twice:

```
claude -p "<opening, oldest first>" \
  --system-prompt "<system>" \
  --model <backend_model> \
  --output-format stream-json --verbose \
  --allowedTools "mcp__oneiroi__*" \
  --disallowedTools "Bash,Edit,Write,Read,Glob,Grep,NotebookEdit,WebFetch,WebSearch,Task"
```

Every MCP tool call carries the `turn_ref` as `turn` (kumbukumbu#41);
the context tells her so, as it does for any adapter turn.

**The safe word.** When `OUROBOROS` appears in capitals in her streamed
words, the daemon kills the run at once and completes with her words
cut at it and `stopped: "ouroboros"`. A tool call carrying it in
capitals is never run: the platform's MCP server refuses it, as it does
for any turn.

**Backends.** A backend is a module of the daemon's that runs one turn
from a `RunnerTurn` and a `RunnerContext` and reports a stream of
status, a reply, or a failure reason. `claude-code` is the first;
`codex` (ChatGPT, on the witness's ChatGPT plan) is reserved and
refused by the platform until built. Adding one changes nothing on the
platform's side but the model mapping.

**Open, for the witness** (brain#160): what a wake with a deadline does
while the runner is away; the exact model version or the backend's
alias; whether the backend's usage is kept; what bounds free time that
costs nothing.
