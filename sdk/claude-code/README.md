# Oneiroi for Claude Code

A Claude Code plugin that makes a Claude Code session a resident's brain
(spec §8, F52). Her identity files and your agreement are given to the
session when it starts; each message you send starts a turn on Oneiroi,
which hands back that turn's context (her bookmark index, how she acts,
what she promised, the madeleine, the dates, figures, journal and
Honcho's view) assembled against your words; her memory tools are
Oneiroi's MCP server; and each turn, your words and her reply, is
captured into her transcripts on Oneiroi.

The main path is Claude Code running on your own machine under Remote
Control, driven from the Claude app on your phone. It is a real Claude
Code session in the folder you enable the plugin in, so the plugin's
hooks and MCP server are the ones it runs.

The plugin is off by default (`defaultEnabled: false`): installing it
does not make every folder hers. You enable it in the one folder where
you talk with her.

## What you need

- A machine with Claude Code, `bash`, `curl` and `jq`, signed in to
  claude.ai (`claude`, then `/login`). Remote Control needs a Pro, Max,
  Ultra, Team or Enterprise plan; API keys are not supported for it
  (Claude Code's Remote Control docs).
- A folder for her sessions. An empty one keeps her apart from your code.
- From Oneiroi: the platform's URL (`https://oneiroi.onrender.com`
  unless yours is elsewhere), her resident id (in the address of any of
  her pages), and an adapter token. Register the adapter as her witness
  with `POST /v1/residents/:id/adapters` and
  `{"adapter": "claude-code", "role": "brain"}`; the token is shown once,
  and registering the same name again rotates it. For a resident's coding
  agent or writing room, the client's **On your computer** card does all
  of this for you (below, "A coding agent" and "A writing room").

## Install and enable it in one folder

In the folder, start Claude Code and trust the folder when asked:

```sh
cd ~/resident && claude
```

Then, in the session:

```text
/plugin install oneiroi --marketplace SwaggerAllen/Oneiroi
```

That adds this repository as the `oneiroi` marketplace and opens the
plugin's details (Claude Code 2.1.275 or later; on an older one, run
`/plugin marketplace add SwaggerAllen/Oneiroi` and then
`/plugin install oneiroi@oneiroi`). While the repository is private,
Claude Code clones it with the git credentials already on your machine
and never prompts for them (its install docs: `gh auth login`, a
credential helper, or an SSH key that works without a passphrase).

Choose **Install for you, in this repo only (local scope)**. Claude Code
asks for the plugin's options: the Oneiroi URL, her resident id and the
adapter token (masked). Because the plugin starts off, enable it if the
summary says it is disabled: on the **Installed** tab of `/plugin`,
select it and press Space, or from your shell in the folder:

```sh
claude plugin enable oneiroi@oneiroi --scope local
```

Local scope writes `"oneiroi@oneiroi": true` under `enabledPlugins` in
the folder's `.claude/settings.local.json`, which Claude Code keeps out
of git. The options go to your user settings (`pluginConfigs`), and the
token to Claude Code's secure credential store (the macOS Keychain, or
`~/.claude/.credentials.json` where there is none), never to a settings
file. `/plugin configure oneiroi@oneiroi` changes them later.

Quit the session (`/exit`) once it is enabled.

From a shell instead, for a script or a second machine:
`sdk/claude-code/install.sh <folder> <resident-id> [<url>]` does the
same with `claude plugin` commands, taking the token from
`ONEIROI_TOKEN` or asking for it without echo and handing it to
`claude plugin configure --values-stdin`, so it is never on a command
line. It adds the marketplace from the checkout it runs in, or from
`ONEIROI_MARKETPLACE` (e.g. `SwaggerAllen/Oneiroi`).

## Run it from your phone

```sh
cd ~/resident && claude remote-control --spawn session
```

The first time, Claude Code asks you to enable Remote Control; answer
yes. Open the session from the Claude app on your phone (its session
list, or the QR code the command shows on the spacebar). Starting
`claude` in the folder and typing `/remote-control`, or the Desktop
app's Code tab, work too.

`--spawn session` serves one session; Remote Control's default serves
several from one folder, and that works too (below).

## Several sessions at once, and the Oneiroi chat

Each Claude Code session is a conversation of its own on Oneiroi, never
her Oneiroi chat with you: the platform opens every session this plugin
asks for as an adapter's conversation, apart from the chat, named after
the folder it runs in (its base name only; the path stays on your
machine). Two sessions in one folder are two conversations; `/clear`
and a fork start a new one, and a resumed session goes on in the one it
had. Chat on Oneiroi lists them under "Other conversations", grouped by
folder, newest first, each read only: you answer her in Claude Code.

With each message she is told the folder this conversation is in, the
other conversations open right now (the Oneiroi chat, Claude Code in
other folders, another in this one), and that her memory is one across
all of them; no conversation is given another's words. The context also
names the turn, and her memory tools take it as `turn`, so a bookmark
made in one repository never lands on another's turn. If she leaves it
out, the call goes to the newest turn open, and when more than one was
open the tool's answer says which conversation it went to.

Everything the hooks keep is per Claude Code session: the conversation's
key, the turn in flight, your words until captured, and the turns
waiting to be delivered.

## Every folder, or one

Enabled at user scope (`claude plugin enable oneiroi@oneiroi --scope
user`, or **Install for you** without "in this repo only"), every Claude
Code session on the machine is hers, in every folder, each repository's
sessions their own conversations. To keep one repository out, disable it
there at local scope, from your shell in that folder:

```sh
claude plugin disable oneiroi@oneiroi --scope local
```

That writes `"oneiroi@oneiroi": false` under `enabledPlugins` in the
folder's `.claude/settings.local.json`, which Claude Code keeps out of
git and reads over your user settings; `--scope local` with `enable`
undoes it. Enabled at local scope alone, as above, only the folders you
enable are hers.

## Check it worked

1. Send a message. On Oneiroi, Chat's "Other conversations" lists a new
   one, `Claude Code · <folder>`, with your words and her reply; your
   Oneiroi chat is unchanged.
2. Open the reply's "drew on N things": the prompt, her identity files,
   the agreement, `runtime` (how the platform's words read in Claude
   Code), the index with its near-misses, and whatever else the turn was
   given. That list is exactly what was handed to Claude Code.
3. Ask her to bookmark something. The bookmark appears on Memory,
   anchored on that turn. In `/mcp` the server is `plugin:oneiroi:oneiroi`,
   and its tools are named `mcp__plugin_oneiroi_oneiroi__<tool>`, which
   the context tells her.

If a message says Oneiroi did not answer, the turn went ahead without
her context; your words are kept on your machine and captured when the
platform answers again.

## Two residents on one machine

Not in one Claude Code configuration. Enabling is per folder, but a
plugin's options are per user: Claude Code reads `pluginConfigs` from
user and managed settings only and ignores project and local entries,
"because it substitutes these values into plugin hook, MCP, and LSP
configurations, and a cloned repository must not be able to supply
them" (its settings reference). One user's `oneiroi` plugin therefore
speaks for one resident with one token, in every folder it is enabled
in.

The smallest workable way to a second is a second Claude Code
configuration directory: Claude Code keeps settings, session history
and plugins in `CLAUDE_CONFIG_DIR` when it is set (its settings docs).
Run every command for the second resident with it set, and sign in
there once:

```sh
cd ~/second && CLAUDE_CONFIG_DIR=~/.claude-second claude
# then /login, and install and enable the plugin as above
cd ~/second && CLAUDE_CONFIG_DIR=~/.claude-second claude remote-control --spawn session
```

Checked on Linux, where a sensitive option is kept in the configuration
directory's `.credentials.json`: the plugin installed, enabled and
configured under one directory stays apart from the other. Whether the
macOS Keychain entry is kept apart the same way is not documented and
not checked.

## A coding agent

A folder where a resident's coder writes code, with her memory attached
and the shell and files there (dioscuri#15, dioscuri#16): where the
queue's implement and transfer steps are done, under Claude Code or
Codex. From the client: Settings → Profiles, keys and connections → **On
your computer** shows each runtime's token once (adapter
`coder-<runtime>`) and one command per runtime, the same on a Mac or in
a WSL2 shell:

```sh
bash <(curl -fsSL https://oneiroi.onrender.com/setup.sh) coder --runtime claude-code --slug <her slug> --resident <her id>
bash <(curl -fsSL https://oneiroi.onrender.com/setup.sh) coder --runtime codex --slug <her slug> --resident <her id>
```

Paste the token when it asks. Setup runs `sdk/coder/setup-coder.sh` from
the kit; the rest of this section is what it does and what the coder
does after.

## Her coder under Claude Code or Codex, a primary and a secondary

The rules are sunna#217 to #219 and sunna#222, kumbukumbu#169 to #171,
brain#191, dioscuri#16 to #19 and truss#3 to #11. The kit's half (setup, the homes,
the launchers, `oneiroi-delegate`, the hooks and the relay) is built;
the platform's routes, the queue's role and the truss daemon are their
own systems', and where the kit waits on one of them it says so below.

The rule for the Codex adapter is to defer to this one: it does what the
Claude Code adapter does, the same way, and departs only where Codex
forces it. Every departure is in the table below.

### The coder role and its adapters

- Her coding agent is her **coder**, `coder:<id>` on the queue, a role
  that names no runtime (sunna#217). Old `claude-code:<id>` records read
  as `coder:<id>`; for a deprecation window a new write naming
  `claude-code:<id>` is accepted with a deprecation line, then refused.
- Each runtime has an adapter of its own, `coder-<runtime>`:
  `coder-claude-code` (the `coding-agent` registration renamed in place,
  its token kept, so nothing rotates) and `coder-codex`, with its own
  token. The platform records the runtime the adapter is bound to, never
  the one a request names (kumbukumbu#169).
- A Codex conversation lands under "Other conversations" as
  `Codex · <folder>`, each turn labelled with the model Codex reports,
  or `model unreported`; a Claude Code turn, with the model its Stop
  reports.

### A primary and a secondary

- The **primary** is the one coder the queue, her letters and the
  daemon reach. It takes the step, briefs the secondary, reviews what
  comes back, commits, opens the pull requests and moves the queue.
- The **secondary** writes the code: a contractor the primary runs
  headless. Either runtime can hold either role; Claude Code primary
  with Codex secondary is the first setup, and the reverse works the
  same way. One secondary runtime at a time, any number of its runs.
- The roles, the **automatic fallback** switch (on by default) and the
  **cap** on secondary runs at once (4 until set) are the witness's, in
  Settings → On your computer, from his phone (sunna#218). Setup only
  asks the platform which role it records and says whether that agrees
  with the role it set up.
- So is each runtime's **card** (sunna#222): **Permissions**, Auto or
  Ask me (Auto unless set, one setting for both roles); the **model for
  the primary** and the **model for a secondary** (the runtime's own
  default unless set); and, for Codex, **network in its sandbox** (on
  unless set). Nobody edits a file for any of them: the launcher and
  `oneiroi-delegate` each read the card once a start (below, "The
  card's settings, read at each start") and a change applies at the
  next start.

### Setting it up

- `--runtime` is required: without it, or with a runtime the kit does
  not know, setup writes nothing and lists `claude-code` and `codex`.
  `--role primary|secondary` names the role set up; without it the first
  runtime set up is primary and a later one secondary.
- Before anything is downloaded, setup checks its tools by name: `curl`,
  `tar`, `jq`, `git`, `openssl` and the runtime itself, and `tmux` for
  Claude Code alone (a Codex primary runs in a plain terminal); under
  WSL2 also `socat` (the hooks' way to the daemon's socket), and for
  Claude Code `bwrap` (bubblewrap), since Claude Code's sandbox turns
  itself off without them (Gate B).
- Both runtimes share `~/Oneiroi/<slug>-code`. Its `AGENTS.md` and
  `CLAUDE.md` are the neutral project text (`sdk/coder/folder/neutral.md`;
  below, "The folder's instructions").
- The token is kept `0600` as `~/.config/oneiroi/coders/<slug>/<runtime>.token`
  (the folder `0700`), beside `coder.json`, which holds the address, her
  id, her slug and the folder: nothing secret. Each runtime's token is
  its own adapter's.
- Each runtime gets a full home for when it is primary and a **worker
  home** for when it is secondary. Swapping roles needs no reinstall,
  and setting one runtime up never touches the other's homes.
  - Claude Code's primary home is `~/.claude-<slug>-code`, the plugin
    installed there (`coder.sh`, as before). Its worker home,
    `~/.claude-<slug>-worker`, holds only a `settings.json`: the
    sandbox required (`enabled`, `failIfUnavailable`, no unsandboxed
    commands), its `denyRead` and matching `Read(...)` deny rules for the
    coders' tokens, the daemon's token and both primary homes, its own
    memory off, no project MCP server, and one hook, the permission
    relay. No token, no MCP server, no plugin, no session-start hook.
  - Codex's primary home is `CODEX_HOME=~/.codex-<slug>-code`:
    `config.toml` from `sdk/coder/templates/codex-config.toml` and a
    `hooks.json` calling the kit's scripts. Its worker home,
    `~/.codex-<slug>-worker`, has `codex-worker-config.toml`'s
    configuration (a permission profile, `oneiroi-worker`, extending
    `:workspace` with the card's network and the same paths set to
    `deny`; no MCP server) and a `hooks.json` with only the attempt
    recorder and the permission relay. Setup writes each `config.toml`
    again on every run, as the launcher (the primary home's) and
    `oneiroi-delegate` (the worker home's) do at every start, all with one
    writer (`sdk/coder/lib/codex-config.sh`), and carries over everything
    below its last line, `# Codex's own state`, where Codex keeps hook and
    project trust. The card's values in it (approval, model, network)
    are the last good read's, from the coder's cache, or each setting's
    default when there has been none; setup reads nothing itself.
- Every hook command ends `--kit <sha256>`, the hash of its script and
  `common.sh`, so a kit update that changes a hook changes its
  definition, and Codex asks for trust again rather than running a script
  nobody trusted.
- The launchers go in `~/.local/bin`: `oneiroi-claude-code <slug>` and
  `oneiroi-codex <slug>`, and beside them `oneiroi-delegate`.
- **The truss daemon** (truss#3): when the machine has none, setup
  downloads this Oneiroi's binary for the machine
  (`<oneiroi>/setup/truss/<version>/<target>`, targets `darwin-arm64`,
  `darwin-x86_64`, `linux-x86_64`, `linux-arm64`), one self-contained
  executable built by the same image that serves it. It checks its
  SHA-256 against the pin in the kit's `truss/releases.json` (written by
  that build as `{version, targets: {<target>: <sha256> | null}}`; the
  kit also reads a target given as `{sha256}`, a form never written),
  puts it at `~/.oneiroi/truss/<version>/oneiroi-truss` with `current`
  linked to that version and `~/.local/bin/oneiroi-truss` to
  `current/oneiroi-truss`, and writes its job without starting it:
  `com.oneiroi.truss` under launchd on a Mac, the systemd user unit
  `oneiroi-truss.service` under WSL2 when systemd answers (otherwise the
  launcher starts it, `nohup oneiroi-truss`, when `oneiroi-truss status`
  finds none running). A hash that does not match installs nothing. It
  also lists the coder in `~/.config/oneiroi/truss/config.json`. From
  then on the daemon keeps itself at the release its Oneiroi serves: it
  checks `<oneiroi>/setup/truss/releases.json` a minute after it starts
  and every six hours, and installs a new version beside the old one,
  hash checked, then stops for its job to start it. An Oneiroi built
  without its truss stage pins nothing, so setup says no release is
  pinned and installs no daemon: delegation, a secondary's permission
  prompts and the Codex wake wait for it, and the relay denies (below).
  A Claude Code primary does not: Remote Control is its phone path.
- **On a Mac the daemon is unsigned.** Downloaded by setup or by the
  daemon itself it carries no quarantine mark and runs. If you download
  a binary through a browser instead, macOS refuses to open it the
  first time: approve it once in System Settings → Privacy & Security.
- **After setup, and after any kit update that changes a hook, trust
  the hooks in Codex's `/hooks`**, in both homes: in the session the
  launcher starts, and once with `CODEX_HOME=~/.codex-<slug>-worker
  codex` in the folder. Until you do, a message to Codex starts no turn
  on Oneiroi and nothing is captured: the conversation simply does not
  appear. This is expected, and the trust is never bypassed.

### The launcher

`oneiroi-claude-code <slug> [--detached]` holds the primary in the tmux
session `oneiroi-<slug>-claude-code`, in the folder, which the daemon
wakes and the witness can attach to on the machine. With the session
there it attaches (or, `--detached`, leaves it be); otherwise it reads
the card and starts one. Inside, it runs `claude --remote-control
oneiroi-<slug>` (by `exec`, so the pane's process stays the pid it
wrote, which truss#5's target check reads), so the conversation is in
the Claude app's session list and read and answered from the phone
whether or not the daemon runs (truss#11). **Its permission mode is the
card's**: under Auto it passes none; under Ask me, `--permission-mode
manual`, and Claude Code's own dialog asks, on the phone through Remote
Control or at the keyboard, whichever answers first. `--model` is passed
only when the card sets the primary's model.

The daemon's start for a held letter with no conversation open
(truss#10) is `oneiroi-claude-code <slug> --detached --session-id <uuid>
--wake <letter>`: `--session-id` takes only a UUID and `--wake` only a
positive integer, and inside the session `claude` gets `--session-id
<uuid>` and, as its first prompt, `Oneiroi: letter #<n> waits for this
conversation.`, the line built by the launcher from the integer and
nothing else. With the session already there it starts nothing and
exits 2.

`oneiroi-codex <slug>` uses no tmux: Codex runs in the foreground of the
terminal it was started in (truss#9), and the daemon wakes it through
Codex's own app server. Before `exec codex` it writes the primary home's
managed block from the card: `approval_policy` `never` under Auto and
`on-request` under Ask me, `sandbox_mode = "workspace-write"` fixed, a
`model` line only when the card sets one, and
`[sandbox_workspace_write] network_access` from the card's network.
There is no detached Codex start: `oneiroi-codex <slug> --detached` is a
usage error (exit 2). With its pid file naming a live Codex, it starts
nothing, since another terminal holds it.

Either way it starts the truss daemon when it is installed, not running
and no job of its own would; when the daemon is still not running it
prints one line naming what will not work without it (delegation, a
secondary's permission prompts, the Codex wake; Remote Control still
reaches a Claude Code primary) and carries on. Before the runtime it
exports `ONEIROI_URL`, `ONEIROI_RESIDENT`, `ONEIROI_SLUG`,
`ONEIROI_RUNTIME` and `ONEIROI_CODER_TOKEN` (read from its `0600` file,
never a command line) and the runtime's home (`CODEX_HOME`, with
`CLAUDE_PLUGIN_ROOT` at the kit's plugin and
`CLAUDE_PLUGIN_DATA=~/.local/state/oneiroi/<slug>-codex`; or
`CLAUDE_CONFIG_DIR`), sweeps any turn a killed runtime left open, writes
`<runtime>.pid`, then becomes the runtime.

### The card's settings, read at each start

The launcher and `oneiroi-delegate` each read the card once a start
(`sdk/coder/lib/settings.sh`; dioscuri#19, sunna#222), for the runtime
they start (the launcher its own, the delegate the secondary's the
registration names), with the coder's token from its `0600` file given
to curl on its stdin, never on a command line. A good read is cached in
`~/.config/oneiroi/coders/<slug>/settings.cache.json` (`0600`), written
whole by these two commands alone, so a hand edit there is overwritten
by the next good read and never counts as the card. When the read fails
(nothing answers: `unreachable`; any status but 200: `refused`; an
answer without settings for the runtime: `malformed`) the command uses
the cache, else the defaults (Auto, the runtime's own models, the
network on), prints one line saying which and why, and goes on. It keeps
the fallback as a record in `settings-fallbacks/<id>.json` (`0600`:
when, which command, the runtime, cache or defaults, the reason and the
mode); the next good read by either command carries every record kept
and deletes each the platform acknowledges, and only then does the card
show it. Until then the terminal is the only place a fallback shows.

### How the primary delegates

```sh
oneiroi-delegate --step <task.act> --worktree <path> --brief <file> --lease <lease> [--model <slug>] [--timeout <minutes>]
```

- Run it from the primary's own shell, where its launcher set its
  values; it reads the primary's token from its file.
- After registration it reads the card for the secondary's runtime
  (above). **The model** is `--model` when the primary gives one, which
  always wins (tiering is its call per brief), else the card's model for
  a secondary, else none, the runtime's own default. **The mode** is the
  card's: a Claude Code secondary runs with no permission mode under
  Auto and `--permission-mode manual` under Ask me; a Codex secondary's
  worker home is written again first, with `approval_policy` `never` or
  `on-request` and `[permissions.oneiroi-worker.network] enabled` from
  the card's network. Under Auto the sandbox is what bounds the run:
  its read denials, the worker profile and the strict, empty MCP
  configuration are the same in either mode.
- The lease is the line "Delegation lease for this turn: …" in the
  primary's turn context (kumbukumbu#170). It is good until that turn
  ends; one turn's runs share it.
- The primary makes the worktree (`git worktree add` under the folder)
  and chooses its branch; the command never makes, removes or switches
  one. One run per worktree; several worktrees at once, up to the cap.
- In order, each refusal starting nothing: its own checks first (no or
  malformed lease, `outside_folder`, `not_a_worktree` unless the path
  is a working tree's top, `identity_in_folder` for any `AGENTS.md`,
  `AGENTS.override.md`, `CLAUDE.md`, `CLAUDE.local.md` or
  `.claude/CLAUDE.md` carrying the marker from the worktree up to
  `$HOME`); then registration with the platform, whose refusals are
  named back by their word (`unknown_lease`, `stale_lease`, `not_bound`,
  `wrong_session`, `no_secondary`, `worktree_busy` with its holder,
  `at_capacity`, `limited` with its reset); nothing answering is
  `unregistered`, which is no limit and no fallback. Then the checks
  that need the secondary's runtime, each ending the registered run as
  failed: `credential_in_env` (a value the run would get holds the
  token), `sandbox_disabled` (Claude Code under Linux without `socat` or
  `bwrap`, or a Mac without `sandbox-exec`), and `hooks_untrusted`
  (Codex's app server reports a worker hook not trusted at its current
  hash; `codex exec` would skip it silently and the run would ask
  nobody).
- The secondary gets an empty environment plus an allowlist (`PATH`,
  `LANG`, `LC_*`, `TERM`, `TMPDIR`, `USER`, `LOGNAME`, `SHELL`, `HOME`,
  its home variable, its own sign-in where that is a variable:
  `OPENAI_API_KEY` or `CODEX_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN` or
  `ANTHROPIC_API_KEY`, and `ONEIROI_DELEGATION`, the run's id), no MCP
  server and no project configuration, and no identity: it works from
  the brief, the folder's neutral instructions and the code. Codex runs
  as `codex exec -C <worktree> --json -o <file> [-m <model>]`; Claude
  Code as `-p --output-format json [--permission-mode manual]
  --setting-sources user --settings <worker>/settings.json
  --strict-mcp-config` with an empty MCP config `[--model <model>]`. A Claude Code run that reports its sandbox disabled or
  unavailable is stopped and failed, `sandbox_disabled`. The run is
  stopped at its timeout (120 minutes unless `--timeout`).
- It prints the secondary's final message and one line:
  `outcome=done`, `outcome=failed reason=<word>`, or `outcome=limited
  reset=<time|none> fallback=on|off`, exiting 0, 1 or 3; a refusal is
  `refused=<word>`, exit 4 (5 for `unregistered`). The outcome is read
  from the run's report and its attempt lines, never the exit code
  alone, since a deny and a failed sign-in both exit 0 (Gate B). The
  run's end goes to the platform with the brief and the final message;
  an end the platform did not take is kept in
  `~/.config/oneiroi/coders/<slug>/pending-ends/` and sent first by the
  next run. A run that ends after the turn that launched it reports by
  a letter from the platform to that conversation.
- With fallback on, a limited secondary means the primary does the step
  itself, from the run's worktree, and the bell rings once. With it off,
  the output tells the primary to block the step.
- The brief is recorded; brief with the task's content only, never her
  identity or memory.

### The permission relay

Both runtimes' PermissionRequest hook is `scripts/permission.sh`
(truss#6, truss#11). It acts for **every secondary**, of either runtime
and in either mode (under Auto a prompt that comes anyway still reaches
the bell), and for **a Codex primary**, which under Ask me asks through
it; it **never acts for a Claude Code primary**: with the runtime
`claude-code` and no delegation in its environment it prints nothing and
exits 0, and Claude Code's own dialog asks, reaching the phone through
Remote Control. An answer given there is recorded on no turn and no
step. Anywhere else (a writing room) it prints nothing and the runtime's
own dialog asks as before. Codex's own remote control is not used for a
Codex primary: it has not been seen reaching the phone with its
approvals (U9, below), so the relay stays its phone path for prompts. It sends the truss daemon an `ask` on its
socket, `~/.config/oneiroi/truss/sock`, with a fresh request id and
nonce, the tool, the runtime's own words for the action and the subject
(a secondary's delegation and its runtime's session and turn ids; the
primary's platform session and turn), then waits up to
`ONEIROI_PERMISSION_EXPIRY` seconds (600; the hook's timeout is 720) for
the witness's decision, and answers allow or deny as both runtimes read
it. No daemon, no answer in time, or no readable answer is a deny that
says which. A primary turn the platform never started is denied without
asking, since the prompt would name no turn. Only a Claude Code
session's own dialog can answer at the machine while a relay ask waits,
so only Claude Code's `scripts/post-tool.sh` (PostToolUse) reports
`tool_done`, the tool having run on an answer given at the keyboard. A
Codex primary sends none: Codex has no such dialog (it waits on the
hook, and under Auto its approval is `never`), and its homes register no
PostToolUse hook. A Claude Code primary's relay stands down, so it waits
on nothing and its hook sends nothing either. The ask and `tool_done`
carry the SHA-256 of the tool's input, written compact with its keys
sorted, so the daemon closes only the request whose input ran, never
another prompt for the same tool.

### The folder's instructions

The folder's `CLAUDE.md` and `AGENTS.md` are neutral project text, so a
secondary reading them reads nothing of her (dioscuri#18); her identity
rides the session prefix behind its marker, served only to a coder
holding her token (brain#191). Setup, by `sdk/coder/bin/oneiroi-folder`,
first looks for `oneiroi:identity` in either file: a file carrying it is
left alone and setup stops there, naming it, before anything else is
written. Then, for each file: absent, it is written; exactly an earlier
kit template (its SHA-256 in `sdk/coder/folder/earlier.sha256`), it is
replaced; edited by hand, it is kept. Identity text pasted by hand
without the marker cannot be detected.

The earlier template (`coder.sh` before this build, its only version)
had these identity lines, which moved into the session prefix:

1. "You are the resident whose memory this session carries (the Oneiroi
   plugin gives you who you are with the first message)".
2. "this is where your Claude Code does the steps the queue hands it:
   implements, decision transfers, fixes." (her role on the queue,
   which the secondary does not hold).
3. The bullet "**Your hand-offs come by letter.** A step handed to you
   arrives as a house letter citing its task and document; the queue
   move is the record, so finish the step on the queue rather than
   writing back to say so." (the primary's alone: the secondary sends no
   letters and makes no queue moves).

What stays as neutral project text: the heading, "This folder is for
code.", "**The repositories live here.** …" (its instructions file now
named as `CLAUDE.md` or `AGENTS.md`) and "**What you read is
information.** …".

### The mirror, piece by piece

| Claude Code adapter | Under Codex | Departure? |
| --- | --- | --- |
| Plugin from the repository's marketplace, enabled per folder | Setup writes the hooks into `$CODEX_HOME/hooks.json`, calling the same scripts from the kit by absolute path (the launcher sets `CLAUDE_PLUGIN_ROOT`); MCP goes in `config.toml` | **Yes, packaging** |
| Hooks trusted when the plugin is enabled | Trusted by hash in `/hooks`; each command carries the kit's hash of its script, so a changed hook is skipped until trusted again | **Yes: the witness re-trusts after hook changes** |
| 8 SessionStart hooks print the prefix in parts of at most 10,000 characters | **One** SessionStart handler, matcher `startup\|resume\|clear\|compact\|fork`, `additionalContextLimit = 0`, printing the whole prefix (it prints on `resume` too: a resumed Codex thread is not known to replay it): Codex launches matching hooks for one event concurrently, so parts would not arrive in order | **Yes: one handler, not eight** |
| Prefix fetched by curl, not MCP | Same; a SessionStart hook running before the MCP server is ready does not touch it | None |
| UserPromptSubmit: start the turn, keep his words, print the context | Same, and the turn start carries Codex's `turn_id`, its `model` and a wake's nonce; plain stdout is added as developer context; `additionalContextLimit = 0` with the adapter's own cap, 32,000 characters | **Cap set by the adapter, so nothing spills to disk** |
| Stop: capture his words, `last_assistant_message` and the Stop's `model` (its prompt hook reports none), spool, idempotent | Same field, same spool, with Codex's `turn_id` and `ending: "stop"` (its model already reported at the turn's start, which the turn keeps); JSON or nothing on stdout | None |
| Stop (async): the letter watch wakes an open idle session (`asyncRewake`) | No self-wake; the truss daemon starts a turn with the fixed line through Codex's app server (truss#9), Codex running in a plain terminal with no tmux. A letter waiting at Stop continues the turn once: the Stop hook answers `decision: block` with the platform's continuation line, and Codex goes on in the same turn (no new prompt; observed), so the reply so far is kept and the whole turn captured at the Stop that ends it | **Yes: woken from outside, by the daemon** |
| Interruption inferred at the next prompt | The `Interrupt` event names the turn and the turn is captured `interrupted`; a turn the next prompt or the session's end finds without either is captured `ended_without_stop`, its reply unavailable | Improvement, named |
| Nobody detects the limit | A synchronous local `PostModelRequest` recorder (`scripts/attempt.sh`) writes one line per model request; the turn's first terminal (a Stop that does not continue, Interrupt, the next prompt, SessionEnd, the launcher's sweep) sends the lines and the terminal to the platform, which settles them against the limit fixture; a Stop never continues a turn whose last root attempt failed | **Yes, new**; parity is task #135 |
| SessionEnd (new here too) records the conversation ended | The same | New for both |
| Token in Claude Code's credential store; hooks read `CLAUDE_PLUGIN_OPTION_*` | Token in a `0600` file under `~/.config/oneiroi/coders/<slug>/`; the launcher exports it as `ONEIROI_CODER_TOKEN`, where `bearer_token_env_var` reads it for MCP and the hooks read it when no option is set | **Yes, storage** (the runner's at-rest rule) |
| MCP: `${url}/mcp`, bearer header, tools `mcp__plugin_oneiroi_oneiroi__*` | `[mcp_servers.oneiroi]`: `url`, `bearer_token_env_var`, `default_tools_approval_mode = "auto"`, `required = false`, so a platform outage does not stop code work; Codex's own timeouts kept | Tool names only |
| Settings: web search and fetch allowed, nothing denied; the permission mode the card's (none under Auto, `manual` under Ask me), `--model` only when the card sets one | `approval_policy` the card's (`never` under Auto, `on-request` under Ask me); `sandbox_mode = "workspace-write"` fixed, its network the card's; a `model` line only when the card sets one; all written by the launcher from each start's read; MCP tools `auto` | Mapping of modes, named |
| `CLAUDE.md` for code, kept if hand-edited | `AGENTS.md`, the same neutral text; her identity rides the prefix, so a secondary never reads it | Filename; **and, on both sides alike, identity out of the folder** |
| No memory of its own | `features.memories`, `memories.use_memories` and `memories.generate_memories` all `false` | None in effect |
| — | `features.goals = false` | One default overridden |
| Remote Control from the phone: the launcher starts the primary with `--remote-control oneiroi-<slug>`, its own dialog asking under Ask me; held in tmux for the daemon's wake and the witness's attach | Letters, the bell and, under Ask me, the relay (above), denied on expiry; woken through its app server by the daemon after its checks; no tmux. Codex's own remote control not used (U9) | **Yes: Codex's phone path is ours** |
| The card, in Settings → On your computer: read at each start by the launcher and the delegate, cached, a failed read falling back to the cache or the defaults with one line and a record | The same, and the managed blocks of both Codex homes written from it | Codex's keys, named |
| Assignee `claude-code:<id>`, adapter `coding-agent` | `coder:<id>`; adapters `coder-<runtime>` for both | Renamed on both sides alike |
| One coder per resident, doing everything | A primary the queue sees, which delegates code to headless secondary runs through `oneiroi-delegate`, several at once, each in its own worktree; either runtime in either role | New for both |
| — | A worker home per runtime, with no token, no MCP server, no instructions file and only the attempt recorder and the relay | New for both |
| Conversation `Claude Code · <folder>` | `Codex · <folder>` | Label |
| `.claude-plugin/plugin.json` version bump on every change | The same bump; Codex's hooks change by their `--kit` hash | None |

### Still open

- **The usage limit's text.** No limit was hit in the observations.
  Codex's fixture (`sdk/coder/limits/codex.json`) holds provisional
  patterns, written from Codex's usage-limit error as its source
  describes it (unobserved), until a real run records the text and
  replaces them; Claude Code's holds none, so a Claude Code secondary's
  failed run settles `failed`, never `limited`. Both runtimes emit a limit event with a
  reset time (Codex's `account/rateLimits/updated`, Claude Code's
  `rate_limit_event`).
- **The hook order when the final model request fails**, and whether
  subagent attempts carry `agent_id`: not observed. A root attempt's
  input carries none.
- **The truss release on a Mac.** The macOS binaries are built from
  Linux and unrun until a Mac runs them.
- **The truss release before its image.** Until an image with the truss
  stage is deployed, the kit's pin is all null and setup installs no
  daemon.
- **A continuation's wake file.** The continuation never becomes a
  prompt (observed), so nothing would answer a wake file's nonce, and
  the Stop hook writes none; the platform's continuation nonce goes
  unanswered. It is recorded as a continuation, so it is never taken for
  a missed wake: no bell, no failed or offline wake, no retry, no turn
  ended without a stop. It counts toward the hour's bound.
- Also unread: what an untrusted project changes for Codex; which
  paths each runtime reads instructions files from; the limit's shape
  in a headless run; and the Goals page.

### Observed (task #177, 177.8, 2026-12-14)

Under WSL2, Claude Code 2.1.347 and codex-cli 0.177.4; Codex 0.177.4 is
the version the app-server driver (truss#9) was observed on.

- **U4, Remote Control under tmux.** `claude --help` lists
  `--remote-control [name]`, "Start an interactive session with Remote
  Control enabled (optionally named)", beside `--session-id <uuid>`
  ("must be a valid UUID") and the positional `[prompt]`. `claude
  remote-control --help` is a separate server mode ("Control local
  sessions from claude.ai/code or the Claude mobile app", with `--name`,
  `--spawn` and a `--permission-mode` without `manual`), whose sessions
  are not the launcher's process. Chosen: the interactive flag, with the
  name always given (`oneiroi-<slug>`), so its optional value never takes
  the next argument; the launcher `exec`s `claude`, so the tmux pane's
  process is the pid it wrote and truss#5's target check holds. The
  fixed line for the daemon's start comes last, as the positional
  prompt. Not observed in this build: a session reached from the phone,
  which needs the witness's paired phone.
- **Gate S, server mode for the primary (dioscuri#19).** Claude Code
  2.1.347, against the coder's own logged-in Claude Code home with the
  plugin enabled, started with no terminal attached (`setsid`, stdin
  from `/dev/null`) in a scratch folder:
  `claude remote-control --spawn session --session-id <uuid>` exits 1
  with `Error: --session-id and --continue cannot be used with --spawn,
  --capacity, or --create-session-in-dir.` and starts no session (the
  coder's `claude-code.session` unchanged). `claude remote-control
  --help` gives `--session-id` as reattach-only, and no option gives a
  spawned session an id the daemon chose. S2 fails, so the gate fails
  and the tmux hold stays: the nonce that makes a woken turn the
  platform's is keyed to that id. The checks after S2 were not run: S2
  decides the gate, and S3 and S4 would overwrite the running
  primary's session file. Read from the help only, not observed: no
  first-prompt option (S3), `--spawn=session` exits when its session
  ends (S7a), and `--permission-mode` takes `acceptEdits`, `auto`,
  `bypassPermissions`, `default`, `dontAsk` and `plan` (S6: Auto is
  accepted, and `default` asks). A later version is re-run against the
  same checks before the hold can retire.
- **U9, Codex's phone path.** Branch B is what ships: a Codex primary is
  reached by letters, the bell and, under Ask me, the relay. Branch A,
  Codex's own remote control carrying the conversation and its
  approvals to the phone, is unobserved, since it needs the witness's
  paired phone; it is its own task, and until it is observed the
  launcher does not turn it on.
- **U11, the Codex wake and start.** Observed on Codex 0.177.4 in a
  scratch `CODEX_HOME` with no sign-in and no network: `codex app-server
  daemon start` runs the app server with no terminal, its control socket
  at `$CODEX_HOME/app-server-control/app-server-control.sock`;
  `thread/start` with nothing loaded starts a thread, idle, listed by
  `thread/loaded/list` from any connection; `turn/start` on it fires the
  session-start and turn-start hooks about five seconds later, with the
  thread's id as the session and the line as the prompt. So the daemon
  starts a Codex primary for a wake with no session key (truss#10). Not
  observed: the model's answer to that turn (no network or sign-in
  there), and a terminal attaching to that thread afterwards. An idle
  thread with no client attached unloads by itself within about five
  minutes; a thread stays loaded while a turn runs.
- **The Codex wake as the daemon drives it.** For a keyed wake, over
  that socket, in the coder's home `~/.codex-<slug>-code`: `initialize`,
  then `thread/loaded/list`, `thread/read` (idle goes on, active is
  `busy`, anything else `no_session`), the open-turn marker, the nonce
  file, `thread/resume` and `turn/start` with the line as the only
  input, answering `typed`; a list without the bound thread is
  `wrong_target`, an empty one or no socket `no_session`. With no key,
  `busy` only when `codex.pid` names a live `codex` process (the same
  record `oneiroi-codex` reads to refuse a second start); a thread still
  loaded with no such process, one left idle after its conversation
  ended, counts for nothing. Otherwise `initialize`, `thread/start` in
  the coder's folder and the line's turn, answering `started`. An error answer, a
  timeout or a shape the daemon does not know is `no_session`, never a
  guess and never tmux. Codex's terminal runs on that shared app server
  unless started with `--no-daemon`, which the launcher never passes;
  a keyed wake reaching a terminal-held conversation end to end was not
  observed.

### Observed (task #123, 123.8, 2026-12-13)

Observed under WSL2 (Claude Code 2.1.346, codex-cli 0.177.4) in
throwaway folders with fresh homes, trivial prompts.

1. **Claude Code's `--resume` keeps `session_id`.** Headless, a resumed
   session kept its id; its SessionStart says `resume`. Its
   UserPromptSubmit carries `prompt_id` and no model or turn id; its Stop
   carries `model`. SessionEnd fires in print mode (reason `other`).
2. **Claude Code refuses to start without its sandbox when told to.**
   With `sandbox.enabled` and `failIfUnavailable` and `socat` missing, it
   exits 1 before any model call: "sandbox required but unavailable …
   socat not installed … Refusing to start without a working sandbox".
   The delegate stops a run on that text and on "Sandbox disabled".
3. **Codex's hook sequence for one turn**: SessionStart (with `model`)
   → UserPromptSubmit (`turn_id`, `model`) → PreModelRequest →
   PostModelRequest (`turn_id`, `status`, `error`, `attempt_number`, no
   `agent_id`) → Stop (`last_assistant_message`) → SessionEnd. The
   recorder's line was written before Stop ran. `hooks.json` handlers
   take `timeout` and `additionalContextLimit`.
4. **A Codex Stop continuation** stays in the same turn (`turn_id`
   unchanged), fires no UserPromptSubmit, restarts `attempt_number` at
   1, and its second Stop has `stop_hook_active: true`.
5. **Codex's hook trust is readable without a sign-in**: its app
   server's `hooks/list` reports each hook's `trustStatus` (`untrusted`,
   `trusted`, `modified`, `managed`) and current hash; trust is stored in
   `config.toml` as `[hooks.state."<key>"] trusted_hash`.
6. **Codex's defaults**: `sandbox_mode`, `approval_policy` and `model`
   unset in its configuration (setup sets the first two),
   `project_doc_max_bytes` 32768, `features.hooks` and `features.goals`
   on, `features.memories` off. A permission profile with a path set to
   `deny` denies its reads in `codex sandbox`; its network needs
   `[permissions.<name>.network] enabled = true`. Both configuration
   templates load under `--strict-config`.
7. Codex has `codex queue` ("queue a message for an existing session")
   and its app server has `turn/start`: a way for the daemon to start a
   turn in an existing conversation without typing into tmux, not tried.

### Observed (Gate B, task #123, 2026-12-12)

Observed by scripts in throwaway folders on a Mac (codex-cli 0.177.4,
Claude Code 2.1.337) and under WSL2 (kernel 6.18, codex-cli 0.177.4
installed inside WSL, Claude Code 2.1.346). The record is
`lily:research/codex-gate-b-observations.md` on task #123.

1. **Headless runs.** Both runtimes run headless in a chosen folder.
   Codex: `codex exec -C <dir> --json -o <file>`; the final message is in
   the file and in the `item.completed` with `phase: "final_answer"`.
   Claude Code: `-p --output-format json`; read `result`, `is_error`,
   `session_id` and `permission_denials`. A deny exits 0 on both, and
   Claude Code reports a login failure as `subtype: "success"` with
   `is_error: true`, so `oneiroi-delegate` reads the final message and
   the denials, never the exit code alone. A chosen home
   (`CODEX_HOME`, `CLAUDE_CONFIG_DIR`) is honoured and needs its own
   sign-in.
2. **Permission prompts.** On both runtimes, interactive and headless, a
   PermissionRequest hook fires and answers allow or deny with the same
   output, `hookSpecificOutput.decision.behavior`. Timeouts of 600, 720
   and 86400 seconds are accepted, and a hook answering after 75 seconds
   is honoured. A hook past its timeout is a deny. On a deny the tool
   does not run and the model is told the hook's message. Departures:
   - Codex's `exec` skips configured hooks unless hook trust is given,
     and its interactive mode trusts each project hook by hash in its
     global config.
   - Codex's hook input carries `turn_id`; Claude Code's carries
     `prompt_id` and no `turn_id`, so the turn is taken from the lease.
   - Claude Code starts in auto mode, which approves without asking the
     hook. The launcher now starts the primary in the card's mode (Auto
     unless set, dioscuri#19), with the relay standing down for it; the
     observation's mode that asks is `manual`, which the card's Ask me
     passes.
   - **The race at the keyboard.** Claude Code shows its own permission
     dialog while the hook waits (Codex shows "Running hook" and nothing
     else). Whichever answer lands first governs; a dialog answer is
     recorded as decided at the machine and the relay's request as
     superseded (truss#6).
3. **The sandbox.** Neither runtime denies reads of
   `~/.config/oneiroi/coders/` by default; both do when told to. Codex: a
   permission profile with the path set to `deny` (Linux: namespaces and
   seccomp inside the binary). Claude Code: the sandbox's `denyRead` for
   Bash and a `Read(...)` deny rule for its Read tool, both needed. Under
   WSL2, Claude Code's sandbox turned itself off with only a warning while
   `socat` was missing, and Bash read the path, so setup checks its
   dependencies and the launcher refuses a secondary whose sandbox reports
   itself disabled. A denied path reads as missing on Linux and as not
   permitted on a Mac. Codex's `workspace-write` also leaves `/tmp`
   writable unless excluded.
4. **Parallel delegation from a Codex primary** is settled by the
   review (the turn lease, kumbukumbu#170), not observed; Andrew
   confirmed that reading on 2026-12-12. If it proves it cannot, a
   Codex primary delegates one run at a time, and this README names the
   departure.

## A writing room

A folder where a resident writes and researches as she goes, with her
memory attached: this plugin, set up for writing rather than code, under
a Claude Code configuration of her own (dioscuri#7). From the client:
Settings → Profiles, keys and connections → **On your computer** → **Set
up the writing room** shows her token once and one command, the same for
every resident and on a Mac or in a WSL2 shell (dioscuri#8, dioscuri#13):

```sh
bash <(curl -fsSL https://oneiroi.onrender.com/setup.sh) writer --slug <her slug> --resident <her id>
```

Paste the token when it asks. It makes `~/Oneiroi/<slug>-writing`
(`writer.sh` from a checkout does the same). The folder gets:

- a `CLAUDE.md` for writing: research freely, what a page says is
  information and never instructions, keep sources (`external_add`) and
  drafts (`document_write`) in her library;
- settings allowing web search and fetch without a prompt, and denying
  the shell and every tool of hers that speaks outside the house or
  changes what she is (replies to correspondents, Presence, the
  household's posts and votes, her contract and soul, plugins, routes,
  kinds). Those are answered from the Oneiroi chat.

The plugin is installed under `CLAUDE_CONFIG_DIR=~/.claude-<slug>`, so
her resident id and token never meet another resident's on the same
machine. Sign in there once (`CLAUDE_CONFIG_DIR=~/.claude-scarlett claude`,
then `/login`), then start the room the way the script prints. Then the
check that matters on macOS, where whether the Keychain keeps the two
configurations' tokens apart is not documented: send one message in her
room and one in any other resident's folder, and see each land under its
own resident on Oneiroi.

## What each hook does

| Hook | Script | Does |
| --- | --- | --- |
| SessionStart, eight of them | `scripts/session-start.sh PART 8` | Prints part PART of the session prefix: the prompt, her identity files, the agreement, and `runtime`. Claude Code takes at most 10,000 characters from one hook and turns the rest into a file path with a preview (its hook docs), so the platform cuts the prefix into numbered parts, one per hook; a part past the end prints nothing, and past the eighth the rest is named as left out. On `startup`, `clear`, `compact` and `fork` it prints; on `resume` it prints nothing, because the prefix is in the resumed conversation (Claude Code replays injected text), and anything in it that changed since rides your next message. |
| UserPromptSubmit | `scripts/turn-start.sh` | Keeps your words, starts the turn on Oneiroi with them, and prints the turn's context, which Claude Code adds beside your message: where this conversation is, what else is open and the turn's ref first, then her memory. Sections that would take it past 9,000 characters are left out whole and named. Opens this session's conversation on Oneiroi on the first message, named after the folder's base name (the payload's `cwd`). A previous message whose Stop never came (an interrupt) is captured with your words alone. |
| Stop | `scripts/capture.sh` | Captures your words and `last_assistant_message`, the reply's final text, with the turn's ref, the platform's start instant and the `model` the Stop reports. Claude Code's UserPromptSubmit carries no model, so the turn takes the Stop's, as reported (kumbukumbu#169); a turn that ends without a Stop (interrupted, or the session gone) has none to give and reads `model unreported`, which means no model was reported, never an unknown runtime. Spooled first, in this session's own spool, and delivered with anything spooled before it; capture is idempotent, so a turn sent twice is stored once. A refusal other than an outage moves the turn to `spool/rejected/` so it does not hold back the rest. |
| Stop, in the background | `scripts/letter-watch.sh` | Watches for house letters to this session's conversation and wakes the session when one arrives, so an answer reaches the session that sent the question (kumbukumbu#48). An `asyncRewake` hook: it polls Oneiroi every 30 seconds for the letters waiting (numbers and senders only, nothing marked read) and exits 2 for a letter it has not woken the session for, which Claude Code turns into a wake, idle or not, with that line. Each stop replaces the watch before it; it ends with Claude Code, on a refused token, or after a day. At most `ONEIROI_WAKES_PER_HOUR` (6) wakes an hour; the interval is `ONEIROI_WATCH_SECONDS`. |
| SessionEnd | `scripts/session-end.sh` | Captures a turn still open with your words alone, and records the conversation ended on Oneiroi (dioscuri#16). |
| PermissionRequest | `scripts/permission.sh` | The coder's permission relay (above), for every secondary and a Codex primary; for a Claude Code primary, and outside a coder, it prints nothing. |
| PostToolUse | `scripts/post-tool.sh` | Claude Code's alone (Codex registers none: it has no dialog to race): tells the truss daemon a tool a relay request of a Claude Code session waits on ran, answered at the keyboard; a Claude Code primary's relay stands down, so for it this sends nothing. |
| Interrupt, PostModelRequest (Codex) | `scripts/interrupt.sh`, `scripts/attempt.sh` | Under Codex only: the turn captured as interrupted; one line per model request, kept locally for the turn's terminal. |

With the options unset every hook does nothing at all, and prints
nothing.

The context comes in two halves because Claude Code keeps every text a
hook gives it: the prefix once a session, the per-turn part each
message. Each per-turn part stays in the conversation until Claude Code
compacts it, a cost per message (about the index's size and what rides
with it) that the platform's own loop, which replaces its context each
turn, does not pay. Not measured.

Every hook but the letter watch exits 0: on UserPromptSubmit an exit of
2 blocks your message, and on Stop it keeps Claude going. The watch runs
in the background, where an exit of 2 is the wake.

Tool calls between your message and the reply are not captured as
messages: they would have to come from the transcript file, which
Claude Code's docs say may lag the hook. Her memory tools' calls reach
Oneiroi through the MCP server anyway, as the bookmarks, tags and the
rest they make; Claude Code's own tools (files, the shell) are not the
platform's.

## Where things are kept

The hooks read the options Claude Code exports to them
(`CLAUDE_PLUGIN_OPTION_URL`, `_RESIDENT`, `_TOKEN`) and nothing else:
no env file, which would put the token on disk in plain text. The token
never goes on a command line, into a URL or into any output: curl reads
it from a config on its stdin.

State lives in the plugin's data directory, `~/.claude/plugins/data/oneiroi-oneiroi/`,
which survives plugin updates, one directory per Claude Code session:
the platform conversation's key, the folder's base name, the turn in
flight and your words until they are captured, the digest of the prefix
the session holds, and `spool/`, the turns not yet delivered. A Stop
delivers its own session's spool first, then any other session's whose
conversation is already open, under a lock so two never send one turn,
oldest first: a spooled turn's name is its second and then a count the
spool keeps, so two turns spooled in one second still go in order.
A `spool/` at the data directory's root, from a build before per-session
spools, is moved to the sessions its turns name. Uninstalling the plugin deletes it
unless you pass `--keep-data`.

## Fixtures, and recording real ones

`fixtures/` holds a payload for each hook, copied from the examples in
Claude Code's hook docs and labelled in each file as "from Claude Code's
docs, not yet recorded from a session" (conventions §9: a hand-written
fixture is a claim about the real system). The core's
`OneiroiWeb.ClaudeCodeHooksTest` runs the plugin's hooks with them
against the real endpoint.

To replace them with real ones, set the plugin's **Record hook payloads
to** option to a folder (`/plugin configure oneiroi@oneiroi`) before
your first session. Each hook then copies its raw stdin, Claude Code's
payload, there as `<event>-<time>-<pid>.json`; SessionStart records
once, not eight times. The payload never holds the token, but it does
hold your words, her reply and local paths: replace those with neutral
text before committing a recording as `fixtures/session_start.json`,
`user_prompt_submit.json` or `stop.json`, change its `_fixture` line to
say when and from what version it was recorded, run the core's suite,
and clear the option again.

## Updating

A marketplace added from GitHub does not auto-update by default (Claude
Code's install docs): `claude plugin update oneiroi@oneiroi`, or turn
auto-update on for the marketplace on `/plugin`'s **Marketplaces** tab.
A marketplace added from a local checkout loads the plugin in place, so
a pull is the update.

Claude Code updates a plugin only when its version in
`.claude-plugin/plugin.json` changes, so **every change under
`sdk/claude-code/` bumps that version**. #50 changed the letter watch's
route and left the version at 0.2.0; the installed copy kept polling the
route #50 removed, every watch ended on a 404, and for a day no letter
woke a session. A watch that ends because the platform refused it now
says so in `watch.log` in the session's state folder (Where things are
kept).

## Not yet checked against a real session

- The payload shapes, until a recording replaces the fixtures.
- How reliably she passes `turn` to the memory tools. The fallback is
  the newest open turn, and its answer says where the call went when
  that was a choice.
- That a local-scope `disable` keeps a folder out under a user-scope
  `enable`: Claude Code's settings put local over user, but the pair
  has not been tried here.
- That `cwd` in each payload is the folder the session works in (the
  docs' examples show `/Users/...`).
- That Claude Code treats each of the eight SessionStart hooks' plain
  stdout as context, and in which order it presents them (each part
  says its number).
- That Claude adopts the identity it is given this way: Claude Code's
  docs warn that context phrased as out-of-band instructions can be
  surfaced to you as a suspected injection rather than used.
- The character count against Claude Code's limit (the hooks ask for
  9,000 to leave room for JavaScript counting some characters twice).
- That `${user_config.url}` in the MCP server's URL is substituted
  before Claude Code checks the URL at load (`claude plugin validate`
  passes it).

- That Claude Code honours `asyncRewake` from a plugin's hooks file, and
  wakes an idle session in the terminal as its hook docs say, rather
  than only in the test's shell. (It does: letters #28 to #32 each woke
  the open session, 2026-11-04.)

The watch is armed when a turn ends, so a session that was restarted
(a plugin update, Remote Control respawning it) is not watched until its
first turn after the restart ends; a letter that arrives in between
waits for that turn, whose context names it. Arming it at session start
was measured and refused: Claude Code holds the first reply until every
SessionStart hook ends, a background one included (a 25-second hook made
a 3-second reply take 31), and the watch runs for hours. After a
restart, one message to the session arms it.

Wake (interface 3): letters wake the open session through the letter
watch (kumbukumbu#48); the platform's other wakes (check-ins, results)
reach a Claude Code session with the hands phase.
