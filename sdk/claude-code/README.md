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

A folder where a resident's Claude Code writes code, with her memory
attached and the shell and files there (dioscuri#15): where the queue's
implement and transfer steps are done. From the client: Settings →
Profiles, keys and connections → **On your computer** → **Set up the
coding agent** shows its token once (adapter `coding-agent`) and one
command, the same on a Mac or in a WSL2 shell:

```sh
bash <(curl -fsSL https://oneiroi.onrender.com/setup.sh) coder --slug <her slug> --resident <her id>
```

Paste the token when it asks. It makes `~/Oneiroi/<slug>-code`
(`coder.sh` from a checkout does the same), with settings allowing web
search and fetch and denying nothing, so every command and edit is
Claude Code's ordinary permission prompt, and a short `CLAUDE.md` for
code unless the folder has one already. The plugin goes under
`CLAUDE_CONFIG_DIR=~/.claude-<slug>-code`, apart from her writing room's
configuration. Sign in there once, clone the repositories it works on
into the folder (each one's own `CLAUDE.md` governs inside it), then
start it the way the script prints.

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
| Stop | `scripts/capture.sh` | Captures your words and `last_assistant_message`, the reply's final text, with the turn's ref and the platform's start instant. Spooled first, in this session's own spool, and delivered with anything spooled before it; capture is idempotent, so a turn sent twice is stored once. A refusal other than an outage moves the turn to `spool/rejected/` so it does not hold back the rest. |
| Stop, in the background | `scripts/letter-watch.sh` | Watches for house letters to this session's conversation and wakes the session when one arrives, so an answer reaches the session that sent the question (kumbukumbu#48). An `asyncRewake` hook: it polls Oneiroi every 30 seconds for the letters waiting (numbers and senders only, nothing marked read) and exits 2 for a letter it has not woken the session for, which Claude Code turns into a wake, idle or not, with that line. Each stop replaces the watch before it; it ends with Claude Code, on a refused token, or after a day. At most `ONEIROI_WAKES_PER_HOUR` (6) wakes an hour; the interval is `ONEIROI_WATCH_SECONDS`. |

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
