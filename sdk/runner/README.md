# The runner

A resident's turns, run on her witness's machine through the witness's
own subscription (dioscuri#12, brain#154 to #160), several at once
(brain#171 to #173). The daemon is
`bin/runner.sh` (bash, curl and jq, like the reader) and its installer
`install.sh`; the routes' shapes are `OneiroiWeb.RunnerJSON`, served in
`/v1/openapi.json`. Its test (`sdk/test/oneiroi/sdk/runner_test.exs`)
runs it against a fake platform and a fake `claude` playing recorded
stream-json (`sdk/test/fixtures/runner/`).

## Install

```
bash <(curl -fsSL <oneiroi>/setup.sh) runner --slug <slug> --resident <id>
CLAUDE_CONFIG_DIR=~/.claude-<slug>-runner claude /login    # once: the subscription her turns use
launchctl load -w ~/Library/LaunchAgents/io.oneiroi.runner.<slug>.plist
```

That is the Mac. **Under WSL2 on Windows** (dioscuri#13, dioscuri#14;
built, not yet run on a real WSL2 machine), the same first two lines,
then the systemd user unit it writes under `~/.config/systemd/user` (or
`ONEIROI_JOB_DIR`) in place of the plist:

```
systemctl --user daemon-reload
systemctl --user enable --now oneiroi-runner-<slug>.service
```

Setup says which platform it found; the installer writes the job, on
either machine to `ONEIROI_JOB_DIR` when it is set (else
`ONEIROI_LAUNCH_AGENTS`, as before), and starts nothing; under WSL2 it needs systemd on in the distro (`[boot]
systemd=true` in `/etc/wsl.conf`) and refuses without a user session.
The runner runs only while WSL is up, and without an open shell only
after `loginctl enable-linger`. Keeping WSL up when you are not using
it is a Windows setting (a Task Scheduler entry starting `wsl.exe` at
logon is one way); nothing here sets it up.

The token is asked for without echo (or `ONEIROI_TOKEN`). The log is
`~/.oneiroi/runners/<slug>/log/runner.log`; `runner.sh once` runs one
pass by hand and `runner.sh status` prints what the platform says of
her runtime. Until her witness sets her runtime to the runner, it only
heartbeats.

| Where | What |
| --- | --- |
| `~/.oneiroi/runners/<slug>` | the kit, the log, and `work/`, the empty folder every run works in |
| `~/.config/oneiroi/runners/<slug>` | `runner.conf`, `runner.json` (the token) and `mcp.json` (the platform's MCP server with the token), `0600` |
| `~/.claude-<slug>-runner` | the runner's own Claude Code configuration: its sign-in, no plugin, hooks off, every tool but hers denied |

## Contract

**One daemon per resident**, a launchd job (`KeepAlive`) under her slug
(under WSL2 a systemd user service restarted always, 30 seconds after
it stops, dioscuri#14),
installed by `setup.sh runner --slug <slug> --resident <id>` beside
`writer` and `reader` (dioscuri#8). It holds her `runner` token
(brain#155) in its own configuration, read by the daemon, never put
where the model can read it.

**The loop.** It runs up to `slots` of her turns at once (brain#171):
the number the last heartbeat's answer named, which is her work line's
places (sunna#162) and one more for her chat, never above the
platform's `BRAIN_RUNNER_SLOTS_MAX`. Until it hears a number, and from a
platform that names none, it runs one. While fewer than `slots` run, it
asks for the next turn, and runs each turn it is leased in the
background, through the steps below, each with its own folder, its own
heartbeat and its own status posts; with every slot busy it looks every
`ONEIROI_RUNNER_TICK` seconds (2) for one that ended, heartbeating on the
named cadence. A lower number ends no running turn: it takes no new one
until enough have ended. The platform holds it to the number too: a poll
past it is leased nothing until a turn ends (brain#173). What the turns
share in the daemon's state folder (the last heartbeat's answer, a rate
limit's reset) is replaced whole by a rename, never written in place.

**A daemon from before slots** reads no number and runs one turn at a
time, as it always did, and the platform still serves it. To run her
turns in parallel, the daemon on the witness's machine must be
reinstalled (from Settings, or the kit refreshed): `setup.sh runner`
again, which keeps the token and the configuration.

For each turn:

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
(`dont_accept` or `fall_back`, every kind of turn alike) decides what
happens when it is not (brain#158).

**The `claude-code` backend.** In an empty folder of its own, under
`CLAUDE_CONFIG_DIR=~/.claude-<slug>-runner` (dioscuri#7's pattern), with
the platform's MCP server (her `runner` token, `/mcp`) and no plugin
and no hook, since the context comes from `start` and must not be
assembled twice. The server is given as an MCP config of the runner's
own rather than through the Oneiroi plugin: the plugin's server takes a
brain token from its options and its hooks would assemble her context
again, and `--strict-mcp-config` keeps any other server out. The
system prompt goes in a file and the opening on stdin, since either can
be longer than a command line may be; flags as Claude Code 2.1.327
names them (`claude --help`):

```
claude -p \
  --system-prompt-file <file holding system> \
  --model <backend_model> \
  --output-format stream-json --verbose --include-partial-messages \
  --strict-mcp-config --mcp-config <the turn's folder>/mcp.json \
  --setting-sources user \
  --no-session-persistence \
  --permission-mode dontAsk \
  --allowedTools "mcp__oneiroi__*" \
  --disallowedTools "Bash,Edit,Write,Read,Glob,Grep,NotebookEdit,WebFetch,WebSearch,Task" \
  < <opening, oldest first, a blank line between>
```

`--bare` is not used: it skips hooks and plugins, as wanted, but reads
no OAuth sign-in, and the witness's subscription is one.
`--include-partial-messages` streams her words as they come, so the
safe word is caught in the message it is said in; `--no-session-persistence`
keeps nothing of the run on the machine (brain#159: every run is
fresh). The MCP config holding the token sits in her settings folder,
`0600`, outside the folder the run works in, and every tool that reads
a file is denied the run.

**Each run's own MCP config** (brain#172): a copy of `mcp.json` in the
turn's own folder (a temporary folder only the runner's user reads,
outside the work folder, removed with the turn), its server sending one
header more, `X-Oneiroi-Turn: <turn_ref>`. The platform puts every tool
call carrying it on that turn, whatever the model passes, so runs side
by side never trade calls; a header naming a turn this runner does not
hold is refused by name and kept on no turn. Without the header (a
daemon from before it) a call lands on the turn its `turn` argument
names (kumbukumbu#41; the context tells her so, as it does for any
adapter turn), else the runner's newest held turn. Runs side by side
share the empty work folder and the runner's Claude Code configuration:
no run may touch a file, and the sign-in is one.

**The safe word.** When the safe word appears in capitals in her streamed
reply, the daemon kills the run and completes with her words cut at it
and `stopped: "ouroboros"`.

**Safe word in streamed tool input (proposed, not built, brain#206 and
brain#208).** The Claude Code backend keeps the `tool_use` name from
`content_block_start` and accumulates `input_json_delta` per content
block. It matches decoded characters with the platform's escaped-text
rule and its ASCII letter, digit and underscore boundary class. The
transport's `turn` attribution is outside the scan. The scanner reads
text incrementally and never evaluates or executes a partial input.

A completed escape emits its decoded character. An escape still waiting
for characters settles no right edge. A candidate ending at the last
emitted character waits for the next emitted character or for
`content_block_stop`. A word character cancels the candidate. A
delimiter settles the match, including a complete escape for a space,
newline, quote or surrogate code unit. The block's end settles a match
at the end of the text. If an escape is still incomplete there, its raw
backslash supplies the boundary. Letters of the safe word written as
Unicode escapes are read as letters under the same rule. Either an
escape or the word may span deltas.

On a settled match the kit kills the run, keeps the reply text streamed
up to that point, and sends `complete` with `stopped: "ouroboros"` and
`dropped: {name, input}` containing the block's name and input as far as
it streamed. The platform names that call on the stop line when it has
no earlier latch label of its own. The scanner's placement and
implementation are build choices, with the matching behavior and the
frozen proposal's acceptance examples as the contract.

The platform's dispatch brake protects calls on deploy. This streamed
tool-input catch and reply cut reach the machine with a runner kit
release. An older kit may send words written after a platform refusal
because it lacks the cut at streamed tool input. The matching Codex
kit catch is a task #123 dependency.

**Failures.** A run that ends without a successful result is posted to
`…/failed`, its reason read from what the backend said: `rate_limited`
on a usage or rate limit (with `reset_at` when Claude Code gives the
reset as `usage limit reached|<epoch>`), `model_unavailable` when the
model is refused, else `crashed`, with the last 500 bytes as `detail`.
After a rate limit the loop rests until the reset (a quarter hour when
none was named, never under a minute or over an hour) before it asks
for another turn; what happens to the turn meanwhile is her witness's
setting (brain#158).

**Backends.** A backend is a function of the daemon's (`run_<name>` in
`runner.sh`, chosen by `RUNNER_BACKEND`) that runs one turn from a
`RunnerTurn` and a `RunnerContext`, posts status as it goes, and leaves
her texts, a cut at the safe word, the result, or what failed.
`claude-code` is the first;
`codex` (ChatGPT, on the witness's ChatGPT plan) is reserved and
refused by the platform until built. Adding one changes nothing on the
platform's side but the model mapping.

**Ruled** (the witness, 2026-12-03, brain#160): the offline setting is
`dont_accept` or `fall_back` and covers every turn, deadlines
included; `backend_model` is her pin's exact version, never a floating
alias, and the daemon passes it as given; the `usage` a run reports is
kept, and the platform counts its equivalent cost against her budgets,
shown as the subscription's, not billed.
