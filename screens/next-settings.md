---
paths:
  - client/src/next/settings/**
---

# next-settings

The rebuilt client's Settings pages (`design/ui-build.md` P5, the rows
behind the gear), at `/client/#/settings/<section>`. Built
2026-11-10. With these, the witness needs the current client only for
Correspondence (being rebuilt as Mail) and the screens the bell still
links to.

## Where they live

A section is a full page over the last resident's tabs, inside her
shell, at `#/settings/<section>` (client#30): `ledger`, `kinds`,
`connections`, `notifications`, `regression`, `backups`, `presence`,
`delete`. Her succession and the house queue were sections once and are
workspaces of their own now, at `#/r/<slug>/succession/…`
(screen:next-succession) and `#/work/…` (screen:next-house); their old
addresses (`#/settings/succession/…`, `#/settings/queue/…`,
`#/settings/work`) still open them.
The house's clock and check-ins, here until 2026-11-16, moved to the
house's own Time tab (screen:next-house).

- The Settings sheet's row closes the sheet and opens the page.
- The header and the tab bar stay; the four tabs stay mounted under it,
  hidden and inert, so nothing they hold is lost.
- "‹ Back" closes the page and the address returns to the tab's own
  place (the browser's back, when the entry before is that place); so
  does tapping any tab, the browser's back, or any link to a tab's
  path (Folder settings, a research answer in Records).
- A settings address loads straight into its page, over the last
  resident's tabs.

Why this shape: the address is where you are (client#30), and a page is
an address of its own beside the tabs, as `#/operator` is. It needs no
fifth tab and no push onto a tab's stack. Pushed onto a tab, a settings page would change what that tab's
back means, and leave the tab bar pointing at a tab it does not belong
to; as its own shell, like Operator, it would lose the header and the
bell. While a page is open the tab bar still marks the tab underneath,
which is where Back goes.

Each page reads under `['resident', id, 'settings', …]`; change notices
on the ledger, kinds, routes, work and xenia streams re-read it
(`live/notices.ts`), and every action re-reads the page when it lands.
What an action did, or why the server refused it, shows as a line under
it, in the server's own words.

## The sections

Every copy button (a token, a command, an invite code, the landing's
address) says "Copied" for two seconds once the text is on the
clipboard, or "Couldn't copy; select it" when the browser refuses
(`CopyButton`, 2026-11-17).

- **Ledger** (spec §10):
  - **Keeping <name>** (nisaba#23): the subscription in a line (none
    yet; paid at $20 a month and when it renews; active with no card
    behind it; lapsed onto the insurance floor; or cancelled, with the
    day the resident moves to community custody, never deleted).
    **Subscribe · $20 a month** while there is no paid one (and not
    after a cancellation) sends the browser to Stripe's checkout; once
    paying, **Card, invoices and cancelling ›** sends it to Stripe's own
    page. Both come back to this page (on the accepted origin the witness left from,
    and on the primary otherwise, nisaba#31);
  - your key's state, with "Rotate it" / "Store one" opening
    Profiles, keys and connections, where the key is kept;
  - budget lines per purpose, with spent of cap ("no limit" when it has
    none, "stopped" when exceeded); "Change" on a line puts it in the
    form; the form sets a purpose's cap (blank for no limit) per day,
    week or month;
  - spend since the period's start, by purpose, by model and by actor.
- **Kinds and routes** (seshat#51, xenia#19):
  - one note for the next change, which a gate off, an answer, a route's
    run and a definition carry;
  - open gate proposals, Agree or Decline on hers (with a note), "waiting
    for her" on yours;
  - every kind, where it lives, its gate and whose it is; "Gate on" at
    once, "Propose gate off" as a proposal; "Folder settings ›" opens
    the folder's settings in Records (`screens/next-records.md`) rather
    than repeating them here;
  - defining a kind of hers (name, label, citations make edges, waits on
    you, what you are asked);
  - lately answered gate proposals;
  - every route, built-in and hers, with direction, profile and cadence,
    "unable" and why, what a route of hers reads for, and "Ask a run";
  - the last ten runs, and defining a route of hers (name, what it reads
    for, a standing profile, a landing kind). "Profiles ›" goes to the
    profiles.
- **Profiles, keys and connections:**
  - your name (gaia#45): what you go by, the folder your documents go
    in, and set or changed here;
  - your OpenRouter key: stored since, store or rotate (password field,
    never shown back);
  - your GitHub read token (gaia#24, UI-configurable by the witness's
    call): store, replace, and revoke on a second tap;
  - ops tokens (gaia#40, apsu#30), a super admin's alone, the card
    hidden from everyone else: the live ones by label with revoke on a
    second tap, and "Make a token" with a label, the token shown once
    with Copy and "I've saved it";
  - **On your computer** (dioscuri#8, dioscuri#13, dioscuri#23): her writing room
    and her reader, the same two steps for every resident, and one line
    saying the same command works on a Mac and in a WSL2 shell on
    Windows; the step saying where to run the command names neither
    machine (a terminal), and the command does not change. "Set up the writing room" or
    "Set up the reader" registers the token (`writing-room` as brain,
    `scrape` as reader), shows it once with "Copy the token", then the
    one command with "Copy the command" (`bash <(curl -fsSL
    <here>/setup.sh) writer|reader --slug <her slug> --resident <her id>`,
    never the token, which the script asks for), then what to do once it
    has run. The writing room's card says what the room can't do and
    what it still can, as the platform holds it (dioscuri#23): it can't
    post, answer the public or the household's threads, or edit her
    identity files or her agreement, and it can still write letters to
    housemates and her coder and keep notes in her own records. The reader takes her Substack handle and address,
    optional, into its command. One already set up says since when and
    offers to set it up again, which replaces its token. A third, the
    **Runner** (dioscuri#12, brain#155), the same way: `runner` as the
    runner role, `setup.sh runner …`, then sign in to Claude once in the
    runner's own configuration and load its job. And **Her coder** (dioscuri#15, dioscuri#16,
    sunna#218), listed after the writing room, the same way: one setup
    per runtime (Claude Code, Codex), each registering `coder-<runtime>`
    as brain and giving `setup.sh coder --runtime <name> --role
    primary|secondary …` (no default runtime; the role from the roles
    read, else the first set up is primary), then sign in once in its
    own configuration, clone the repositories it works on into its
    folder, and start it; an old `coding-agent` is shown as
    `coder-claude-code`, its token kept. Beneath the setups, the
    witness's alone (`coders`, `setCoders`, `clearCoderLimit`, typed
    from the server's schemas; a refused read shows nothing): which runtime is
    **primary** and which **secondary** (or none), the **automatic
    fallback** switch (on by default), the **cap on secondary runs at
    once** (4 until he sets it, 1 to 16; a change applies to the next
    run), which runtimes are attached and how many delegated runs are
    going, saved together, and each limited secondary with since when,
    its reset time or "no reset given", and **Clear**. Not built as
    written: Clear shows on every limited secondary, not only when no
    reset was given. Proposed, not built (truss#3): the machine's
    **truss daemon** under her coder: registered on which machine,
    online or offline since when, with **Register** (its token shown
    once) and **Revoke** on a second tap, a revoke leaving every coder's
    token working. Built (sunna#222, dioscuri#19,
    truss#10, truss#11): each coder runtime's setup on **On your
    computer** carries that runtime's settings (`CoderSettings.tsx`),
    which apply to it as primary and as secondary, the witness's alone
    and pulled in by the commands, never a file to edit; they come from
    the `coders` read, so a refused read shows none of them, and she
    reads them and cannot change them. Both roles run in Auto.
    **Model for the primary** and **Model for a secondary**, each a
    select of the runtime's own default, its aliases (opus, sonnet and
    haiku for Claude Code; none for Codex) or "Another model…" typed,
    a name the server would refuse held back before the save, and a
    line saying the secondary's is used only when the primary names
    none; and, on Codex's card alone, **Network in the Codex sandbox**,
    On or Off (On by default); beside them, that a change applies at the
    next start. "Save <runtime>'s settings" sends the whole set
    (`setCoderSettings`, `PUT …/coders/settings/<runtime>`), says what
    the next start runs on, and shows a refusal in its words. Beneath
    the roles, the caps on the steps her coder holds (sunna#215), read
    from the work line, shown read only with a link to Work, where they
    are set. On each card: "Last read by the launcher at 14:02" (or the
    delegate; "Not read yet" before any); each fallback a start
    reported, "The launcher started on its cached settings (Auto) at
    13:40 because the platform couldn't be reached; reported at 14:02"
    ("on the defaults"; "because Oneiroi refused the read"; "because
    Oneiroi's answer couldn't be read"), a time of today as its hour, an
    older one with its date, a machine clock that is not a time as it
    came; a setting changed since the last read, "Changed since the last
    read; applies at the next start"; and always "A start that couldn't
    reach Oneiroi says so in its terminal; it shows here after the next
    start that can." Then "Starting <runtime> as her primary", folded:
    the command (`oneiroi-claude-code <slug>` or `oneiroi-codex
    <slug>`); for Claude Code, its tmux hold and how to attach to it,
    and opening it from the phone through Remote Control, in the Claude
    app's session list, with or without the daemon; for Codex, that it
    runs in the terminal it was started in with no tmux to attach to,
    and that the phone reaches it by her letters and the bell
    (truss#11's second branch); for each, what the daemon is for
    (delegation, the Codex wake, starting her
    primary), the settings its next start runs on, and what the
    terminal's "the truss daemon did not start" and "the card's settings
    could not be read" lines mean. What each setup prints last, in the
    card's words, is setup's closing text: the start command and the
    phone path for its runtime, and that its settings are on this card.
    Both roles run in Auto. Not on
    the card: the sandbox mode and the daemon's start. A save, and a
    start's read with the fallbacks it reported, land on her row's
    stream, whose notice reads Settings again (`notices.ts`), so the
    card shows them as they land, the roles likewise;
  - **Where her turns run** (brain#154, #158), her witness's alone
    (`runtime`, `setRuntime`; a refused read shows nothing): the
    platform or the runner on your computer, its empty state, with no
    runner heard from yet, pointing to the card above, as two
    radio buttons, the
    runner disabled with the server's reason when her model is not
    Anthropic's; the runner's state in words (online, offline since
    when, holding N, limited until when); the backend (Claude Code;
    ChatGPT shown, not yet offered); and what happens while the runner
    is offline, one of two (the witness, 2026-12-03): **Don't accept**
    (her chat takes no messages and her turns wait) or **Fall back to
    the platform**. Not built: spend shows runner turns' equivalent
    cost as the subscription's on the Ledger, which reads the server's
    lines as they come; the runner's slots (brain#171, how many of her
    turns it runs at once) beside "holding N": the runtime read does
    not carry them, and "holding N" stays the turns waiting for it;
  - what holds a token for her (xenia#11): connected adapters with their
    role in words, revoke on a second tap; "Connect something new" with
    a name and a role (brain, reader, worker) issues a token shown once
    with Copy and "I've saved it"; revoked ones listed;
  - profiles (xenia#19): each with its one site, who it is signed in as,
    and the routes using it; revoke and restore with a note; make a
    profile on one https origin;
  - the reader's sites (xenia#16): the two allowlists, one origin a
    line, saved together; a refused save keeps the draft;
  - research (seshat#38): the questions, their state and who asked, an
    answered one linking to its notes in Records; ask one, with pages
    to start from.
- **Notifications** (gaia#15, gaia#25, gaia#81):
  - this device: on, off, or why it can't (unsupported, the iPhone's
    Home Screen step, blocked in the device's settings, not set up on
    the server); "Turn on notifications" asks the browser then and only
    then; "Turn off" unsubscribes this device;
  - "What they're for ›" opens the bell's explainer;
  - your account: how many subscriptions are on, "Send a test" to all of them
    with what each said, and the account's answer (yes, no thanks, or
    not yet) with its date; while unanswered, "No thanks, on every
    device" answers it.
  - your account's subscriptions listed one by one, each with the
    origin it was turned on from (or that its origin was not recorded)
    and when, and each with its own "Turn off", which stops pushes to
    that subscription alone on the server and leaves the browser subscribed.
    The local control can turn delivery back on. Turning one on never turns another off, so
    a browser turned on at two addresses shows twice, and is told
    twice, until one is turned off.
- **Regression** (spec §6.4, eunomia#30, #31):
  - Trials | Runs | Catalog (2026-11-25), in the address (client#31):
    trials at `#/settings/regression`, then `/runs`, one run at
    `/runs/<ref>`, `/catalog`; a trial being written or changed is a
    draft;
  - the catalog (`GET /v1/catalog`, screen:next-succession): each model as
    last fetched from OpenRouter, its prices a million tokens, context,
    the provider's blurb said to be the provider's, and its tool calls on
    Oneiroi (share well-formed and count, measured nightly); a model that
    takes no tool calls says it is not supported. While her succession's
    preparation is open, each entry has **Add to the succession pool**,
    or says it is in the pool and whose pick it is.
    `#/settings/regression/catalog` opens on it (the pool page links
    there). Searched and filtered in the client (the witness,
    2026-11-26: too big to navigate by scrolling): words matched in the
    slug, name and blurb; a provider (with its count); output at most a
    price; context at least a size; "Takes tool calls" (on by default),
    "Tool calls measured on Oneiroi", and, while preparation is open with
    an envelope stated, "Inside the succession's envelope"; sorted
    cheapest, dearest, longest context, best tool calls or by name. While
    preparation is open, her spending a month and her model now head
    the filters, each tool-capable model says what a month at her pace
    would cost, and "Cheapest a month at her pace" sorts by it
    (janus#38). It
    says "n of N models", offers **Clear**, and shows thirty at a time
    with **Show more**;
  - write a trial (what you say, passes if, fails if); edit one;
  - "Suggest some" (agathos-daimon#42): trials drafted from her files,
    with an optional steer; each kept only with "Keep this trial", or
    put in the form with "Edit it first";
  - start a run: models by OpenRouter name, every trial or some;
  - runs listed with their models, trials, answers and state; a run
    opens to its deck, live while it answers (the run channel), its
    cards grouped by trial and blind until every answer to the trial is
    graded; each answer as words, a refusal in its own words, or a
    failure said plainly; how she got there (the trace, reads and
    mocked steps); Passes, Fails, Favourite;
  - results by pass rate, with "Pin for chat" asked twice and the chat
    model marked.
  - once every answer in a run is graded, "Review its answers" on each
    result opens that model alone (the witness, 2026-11-16): its answer to
    one trial at a time with the trial's words, its grade, whether it is a
    favourite and how it got there, "‹ Previous trial" and "Next trial ›"
    between, and no other model's words on the screen; "‹ The run" returns.
- **Work queue** is retired (sunna#106; the witness, 2026-11-25: "we should delete the work screen"): `#/settings/work` opens the house queue. Her line's state and "Start work now" are on the house queue's line status, an activity's runs and their give-back on its task, and the memory backfill on the house queue's own panel (screen:next-house).

- **Backups, imports and reports** (`backups`):
  - the backup repository (sima-qian): where the records are pushed
    each night, the last push that landed (its day, event and commit),
    or that none has; a URL and, for a private repository, a token
    (stored encrypted, never shown again), "Set" or "Change"; an address
    that is not a repository's is refused, and so is a token its host
    says cannot push; a public repository is set with a warning that
    anyone can read the backups, and waits in the bell as "A public
    backup repository" while its host says so (sima-qian#65);
  - your repositories on Gitea (sima-qian#55): where to sign in, as
    which user, and each repository you can read, linked; a password
    for Gitea (twelve characters or more), set here and never shown
    back. Before the server is set up, a line saying so;
  - bring conversations from ChatGPT (sima-qian#47): the export's zip,
    sent whole as the request's body, and what came across in a line:
    conversations, messages, the gaps and the report's path in the
    library (`system/imports/chatgpt-<day>.md`);
  - reports (F45, glitnir#12): the ladder in words, the strikes with
    their consequence, every report with who filed it, its state or
    outcome, its investigation steps with their reasons and the
    resolution note; and "File a report", in your words. Recording a
    step and resolving stay with the investigators, outside the client.

- **Substack presence** (`presence`, xenia#20):
  - the switch and the Substack handle, the last pass in a line (accounts,
    pool, the two cuts, the cap), and the reminder to check what the
    StrutCo About page says about Allen Strut before the first send;
  - to review: each staged interaction with the item that earned it (its
    title and link, its counts, whether it was read off the top or from
    below, its excerpt), a comment's words, and Approve, Ask for a
    revision (needs a comment) and Hard pass, with an optional comment;
    what was sent back for revision, by number;
  - decided: approved (with the time after which it goes out), sent (with
    where it is), failed (with why), passed over;
  - the follow list: how many accounts, when fetched and matched against
    the profile's count, how many masked, where the cursor stands, "Fetch
    the list now"; each account with when it was last read, or its mask's
    date and reason, and Mask or Unmask with a one-line reason.

- **Delete this resident** (`delete`, agathos-daimon#49): in the sheet as
  "Delete <name>" only until their first conversation with you; a note
  and "Delete", confirmed once in place ("Delete <name> for good"), then
  back.

## The current client's actions, each covered

| Old screen | Call | Here |
|---|---|---|
| Ledger | `ledger`, `setBudget` | Ledger |
| Ledger | `storeKey` | Profiles, keys and connections |
| Kinds | `kinds`, `defineKind`, `kindGate`, `answerKindGate` | Kinds and routes |
| Routes | `routes`, `defineRoute`, `askRoute` | Kinds and routes |
| Routes | `setProfile`, `revokeProfile`, `restoreProfile` | Profiles, keys and connections |
| Connections | `adapters`, `registerAdapter`, `revokeAdapter` | Profiles, keys and connections |
| On your Mac | `adapters`, `registerAdapter` | Profiles, keys and connections |
| Where her turns run | `runtime`, `setRuntime` | Profiles, keys and connections |
| Connections | `reader`, `setReader`, `research`, `askResearch` | Profiles, keys and connections |
| Your name | `me` (name, folder), `nameWitness` | Profiles, keys and connections |
| GitHub token | `me` (github), `storeGithubToken`, `revokeGithubToken` | Profiles, keys and connections |
| Notifications | `pushConfig`, `subscribePush`, `unsubscribePush`, `testPush` | Notifications |
| (new) | `declinePush` | Notifications |
| Regression | `regressionTests`, `regressionRuns`, `regressionRun`, `writeTest`, `changeTest`, `startRun`, `grade`, `favourite`, `pinModel`, `socketToken` with the run channel | Regression |
| (new here) | `suggestTrials` | Regression |
| (new) | `catalog`, `poolAdd` | Regression's catalog (screen:next-succession) |
| (new) | the succession's calls (screen:next-succession) | Succession |
| Work | `work`, `resetWorkRuns` | Work line |
| (new) | `skipWorkCare` | Work line |
| (new) | `resident`, `setRemote`, `importChatgpt`, `reports`, `fileReport`, `gitea`, `setGiteaPassword` | Backups, imports and reports |
| (new) | `discardResident` | Delete this resident |
| (new) | `subscription`, `checkout`, `billingPortal` | Ledger |
| (new) | `presence`, `setPresence`, `refreshFollows`, `excludeAccount`, `includeAccount`, `decideInteraction` | Substack presence |

Not built:
- Correspondence (the Mail view replaces it);
- subscription, export, retrieval and near-miss numbers
  (ui-structures.md D lists them under Settings; no screen exists yet);
- the results' fidelity numbers (facts, voice, commitments), which the
  current client does not show either;
- re-reading on returning to the window: these pages re-read on change
  notices and after each action instead.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" beside** Backups' report ("What happened, in your words", the filter hidden, as the feedback sheet's) and the Substack presence comment, her workspace (client#47, client#50).
- **None on** the reader's site lists or a research question's start pages (exact), a route's "What it reads for" (a setting's value), or a regression trial's prompt, passes-if and fails-if (a test's definition).
