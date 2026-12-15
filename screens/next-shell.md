---
paths:
  - client/next.html
  - client/index.html
  - client/src/next/*.tsx
  - client/src/next/shell/**
  - client/src/next/state/**
  - client/src/next/live/**
  - client/src/next/theme/**
---

# next-shell

The rebuilt client's shell (`design/ui-build.md`, phase P0), served at
`/client/` beside the current client until parity. Built
2026-11-10:

- **Theme.** `derive(seeds)` turns three seeds (ground, her colour, his
  colour) into every colour token, and runs the readability checks:
  - text contrast;
  - her colour and his kept apart in hue or lightness.

  A test pins the decided palette. The tokens are a vanilla-extract
  contract set as CSS variables on the document root, so portaled
  sheets see them too. Fonts are bundled (Fontsource), not fetched,
  under the server's CSP.
- **Shell.**
  - The header carries:
    - the subject's name and initial, with the connection dot;
    - the presence line (main thread only: queued, thinking, writing,
      a tool's name, each with its timer; last reply when idle). It is
      the subject's own: another resident's turn never shows on her
      screens, and leaving a resident's chat ends her indicator;
    - her runner's chip, when her turns run on one (brain#158), to her
      witness alone: a dot and "Runner online", "Runner offline since
      HH:MM", "Runner limited until HH:MM", with "· holding N" while it
      holds turns. Read from `runtime` every minute and at once on a
      settings notice: the runner's state is a heartbeat's silence, and
      no notice says it went quiet;
    - search, the bell with its count (`needs_you`), and settings.
    - inside her succession (client#19), her avatar and name over a
      "Succession" line, the dry-run mark and the succession's ⋯ menu in
      place of search, the bell and settings.
  - Four tabs: a bottom bar on a phone, a left rail at 900px and up.
  - **The address is where you are** (client#30). React Router reads the
    hash (`createHashRouter`, `App.tsx`; `state/routes.ts` has the
    shapes), and every move is a navigation (`state/nav.ts`'s `useNav`,
    or a link):

    | Address | What it opens |
    | --- | --- |
    | `#/r/<slug>/<tab>/<path>` | her tab (`chat`, `time`, `records`, `soul`) at that place |
    | `#/r/<slug>/succession/<page>` | her succession (screen:next-succession) |
    | `#/house/<tab>/<path>` | the house (`chat`, `time`, `records`, `charter`; screen:next-house) |
    | `#/work/<path>` | Work, the house queue (screen:next-house) |
    | `#/settings/<section>/<path>` | a settings page, over the last resident's tabs (`screens/next-settings.md`) |
    | `#/operator` | the operator's shell (`screens/next-operator.md`) |
    | `#/hour`, `#/welcome` | the public hour; the sign-in door |

    An empty address opens the last subject's root. Old addresses are
    sent on, replacing themselves: `#/chat/…`, `#/time/…`, `#/records/…`
    and `#/soul/…` to the last resident's (else the first's) same tab and
    place; `#/settings/queue/…` and `#/settings/work/…` to `#/work/…`;
    `#/settings/succession/…` to hers; `#/r/<slug>` and an unknown tab to
    her chat; `#/house` to its chat; `#/welcome` once signed in, and
    anything unknown, to the last subject's root.
  - **The layouts own who is shown** (client#30). A resident's reads
    `:slug`, finds her, and puts on her theme and header; the house's and
    Work's put on the house colours and their own header. Each sets its
    theme on mount, so nothing of the subject before stays. The last
    subject and the last resident are remembered on this device, only to
    answer an empty or old address.
  - Every tab stays mounted. Each keeps a stack of where it has been, per
    workspace, in memory (`state/nav.ts`): a tab tapped opens where it
    was left, and Back inside a tab steps to the page it came from, as
    the browser's back when the entry before is that page. The tab you
    are on, tapped again, goes to its root by the address alone, without
    a remount (client#31): every section a person goes to is in the path
    (Chat's `sessions` and `mail`, Time's `rhythm`, Records' and Soul's
    pages), so its root is the conversation, the month, the tree, Soul's
    list. Switching tabs keeps each where it was, scroll included.
  - **Every bottom bar keeps its tabs by that one rule** (the witness,
    2026-12-11: "any place we use the bottom nav gets that treatment").
    The four tabs here, Work's (Backlog, Chat, Questions, Records;
    screen:next-house) and her succession's (a step's Chat, Overview
    and Step, deliberation's four, her workspace's three;
    screen:next-succession) all remember in the same memory
    (`state/nav.ts`: `barTarget`, and `useBarTabs` for the bars that
    are not these four): each tab's last place under its bar, the
    query's filters with it. A tab tapped opens where it was left (its
    root if never visited), and the tab you are on, tapped again, its
    root. A bar whose pages are not kept mounted (Work's, her
    succession's step pages and deliberation) gives a page it returns
    to its scroll back (`ScrollArea`'s `keep`); any other arrival opens
    at the top.
  - Nothing typed is lost to a move (client#31): what is written and not
    yet sent or saved is a draft in `state/drafts.ts`, kept by its
    subject, surface and conversation or record, in this tab's session
    storage. A tab re-tapped, a page left, another subject chosen and
    this one again, or a reload, finds it; sending or saving clears it,
    and so does Cancel or Discard.
  - A settings page (`#/settings/<section>`, `screens/next-settings.md`) sits
    over the last resident's tabs inside her shell: the header and tab bar
    stay, the tabs stay mounted underneath, and Back, a tab, or the
    browser's back returns to the tab as it was. Every page of her succession
    (screen:next-succession, client#19–#21, #24) puts its own tabs in
    the bar's place, the same fixed bar (`BottomTabs`): Chat, Overview
    and Step (deliberation keeps its own Thread, Recommendation, Yours
    and Panel: it is timed), on a step's own page that step's and on About,
    Configuration, the Overview alone, the log and her side the step
    now's (none lit there but the Overview alone's), the Step tab marked
    while something of it waits on you; her workspace its Posts, Records
    and Work. A tab can be greyed with why (`off`): tapping it shows the
    why in a line above the bar (beside the rail when wide) for a few
    seconds instead of opening anything. Leaving the succession brings
    the four back.
- **Live.**
  - One socket for the signed-in app, above every workspace, so a
    switch never closes it (2026-11-23). It joins `resident:<id>` for the
    subject on screen (apsu#24), applies notices as
    query invalidations by stream, coalesces repeats on `position`, and
    keeps the cursor per device to replay from on the next visit. A
    burst of notices is gathered for 750 ms and invalidates each key it
    touched once, keeping a read already in flight rather than starting
    another (`cancelRefetch: false`): an abandoned read still runs on the
    server, and on 2026-11-13 a dozen of them held the connection pool
    while her free time needed it (brain#93). The bell's list is not
    read for a notice at all: the server pushes it whole as `needs_you`
    once a burst (brain#94) and the client sets it as the bell's data; a
    `bell` notice invalidates only what waits on her (`bell/hers`). The
    shell also holds his household's channel (`house:mine`): a queue
    notice reads the bell again, so an item finished or decided leaves it
    at once (screen:next-house).
  - What is generating lives outside any view (the witness, 2026-11-23:
    "keep updating even if you aren't in that workspace"): a watcher
    keeps every awake resident's main chat joined on the socket for as
    long as the app is signed in (`live/generations.ts`), and its events
    write a store of each resident's turn under way and outbox
    (`state/generations.ts`) and her own indicator. A reply that lands
    while you are in another workspace re-reads her newest page, so it is
    there when you come back; the join says what is running or queued
    (brain#114), so a turn still under way shows as working. Never her
    whole conversation, only what is in progress.
  - The socket token is re-minted before reconnecting.
- **Offline.** After two seconds disconnected, a bar reads "Offline" or
  "Reconnecting…", says what time the data on screen is from, and
  offers Reconnect, which re-mints the token and reconnects at once.
- **Updated.** When a deploy has replaced the client this page runs
  (the server names its build when the socket rejoins, apsu#35), a bar
  reads "Oneiroi has been updated · this page is running the version
  before it" with **Reload**. Never automatic: what is being typed stays.
  The Settings sheet's **Reload the app** does the same at any time: the
  installed app (the PWA) has no browser reload of its own.
- **Search.** One sheet, from the header icon or ⌘K, with scope chips.
  It answers from the cross-kind search (kumbukumbu#59): every scope,
  typed results with their kind, title, day and snippet. A record or a
  scene opens in Records, a bookmark as its citation, and a transcript hit opens
  the conversation at that turn (`#/r/<slug>/chat/turn/<session>/<turn>`); a turn
  in another session switches to Conversation but cannot open there yet,
  because no transcript reader for other sessions is built. Transcripts
  page by 50 with Newer and Next page buttons (kumbukumbu#67). Their
  Filter offers Domain (kumbukumbu#109): Any, Not declared in the
  agreement, The common room, or a declared domain; kept to one, the
  search box may stay empty to list every turn in it. Each transcript hit
  names its domain, "(not declared)" when the agreement doesn't. Under each
  transcript hit, "Set its domain" opens the chat's domain picker for
  that turn (kumbukumbu#99): declared domains only, or the common room. Every
  scope but Everything and As she sees it has a **Filter** button
  (kumbukumbu#69) that opens its filters, with a count of those set and
  Clear: From and To days (this browser's zone, both included) and an
  order (Best match, Newest, Oldest; transcripts Newest or Oldest);
  records add Updated or Created, Written by, Status and Kinds
  (her own kinds included); transcripts add Written by, Sent to and
  Conversations; Letters (a scope of its own, kumbukumbu#70) add
  Written by and Sent to over the names her letters carry;
  bookmarks add Pinned only, Tag and Made (by her or from your
  suggestion); scenes add Mood and Person.
- **ScrollArea.** Edge fades as a mask, shown only while there is more
  past that edge.

**Motion** (`shell/motion.ts`):
- Tabs dissolve. The leaving tab stays shown and inert under the
  arriving one while it fades; no tab is remounted.
- The dissolve goes through the ground: out 220 ms, then in 300 ms.
  The witness chose it over a direct crossfade from a side-by-side
  recording (2026-11-10): the crossfade barely registered as a
  transition; and doubled it from 110/150 ms (2026-11-23) "so it
  actually registers".
- Pushes slide on a phone: deeper comes in from the right, back from
  the left, a short distance with a fade, without remounting the view.
  On a wide screen the list sits beside the page, so nothing slides.
- Reduced motion makes all of it instant.

**The theme** (P8, seshat#56): the screen wears the subject's seeds,
in this order: a try-on (from the theme sheet or her proposal in the
bell), else this device's own seeds, else her THEME.md, else the house
colours. Before a subject opens, the house colours. The house and Work
wear the house colours, set by their layouts (client#30).

**The subject menu** (the header's name and chevron; the canvas's
Subject board): the house, Work and every resident you look after,
the one shown ticked. Choosing one opens its root (her chat, the
house's chat, Work), the one already shown included (client#30); her
chat, already open, is its tab tapped again.
A resident with a succession underway, or one with an outcome to
read, has it as a row indented under her, with its step and "Needs
you · n" (client#19); choosing it opens the Overview tab of the step
now (client#24), at `#/r/<slug>/succession/…`.
Each workspace, the house and every resident, shows "N unread" beside it
when anything waits there (gaia#58, seshat#96; the witness, 2026-11-19),
and the header shows a dot by the chevron while another workspace has
unread. A resident's count is what she said in her Oneiroi chat after
your mark; the house's, others' posts after the mark for each thread.
Marks are kept on the server, so every device agrees: the chat marks a
message once its top has been on screen, and the house a thread when it
is opened. A workspace with unread has **Mark read** beside its row (the
witness, 2026-11-20: "a mark-all read button for each workspace", in the
menu by his choice): the house as a whole, or a resident's chat, read up
to now.
When the unread counts cannot be read (a 5xx, the network, or the
20-second read timeout), the menu says so above the household,
"Unread counts could not be read: <why>.", with **Reload**, rather than
showing no counts as nothing unread (2026-12-13, screen:next-house). The
app's query client tries a failed read once more, except one that timed
out (`client/src/next/state/queries.ts`).
Choosing another fades the house out to the ground, swaps her theme,
records and connection, waits under the ground until the new view's
reads have settled (nothing fetching for three frames, at most four
seconds; the witness, 2026-11-23), and fades in, at the tab dissolve's
lengths (220 ms out, 300 ms in) (decided: a subject
switch carries the theme, so it gets the pause); the new subject opens
at its root, and its other tabs where they were last left in this
visit. The last subject is kept on this device, for an empty address. "Wake someone new" opens creation over the house, with Back to
return; Operator is listed for platform roles. Above the residents,
**The house**: the household as a subject in the same shell, its soul
tab its charter (screen:next-house).

Not built: workspaces in the menu (later). Sign-in is onboarding's
(`screens/next-onboarding.md`).
