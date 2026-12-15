---
paths:
  - client/src/next/shell/Overlays.tsx
  - client/src/next/shell/overlays.css.ts
  - client/src/next/shell/notifications.ts
---

# next-bell-settings

The rebuilt client's bell, notifications explainer, Settings and
feedback (`design/ui-build.md` P5): sheets over the shell, from the
header's bell and gear. Built 2026-11-10.

- **The bell** counts what waits on the witness: the needs-you feed
  (brain#65, #72), plus the notifications question while it is
  unanswered (decided 2026-11-10).
  For a super admin, the operator's open items (apsu#31) come first under
  "The platform", each opening the operator shell, and count toward the
  number.
  - Each entry names what it is, what it concerns, and how long it has
    waited.
  - **The house's backlog** (brain#161): the house queue's steps waiting
    on him are a section of their own after the rest, "The house's
    backlog", in the queue's one order (sunna#143), each with its place
    in words; the same section on every resident's bell in the house. A
    step counts toward the number only on the bell it rings on (its
    task's owner's, or the house's first resident's for a witness's
    task; `about.rings`), as the push and the check-in count it. A
    merge's review into staging the platform has not merged yet carries
    its line under the entry (`about.merge_gate`: "Waiting on CI: 2
    pending, 0 failed.", sunna#182), in this section and in his own.
  - **Her succession's entries** (screen:next-succession, 2026-11-26)
    come first, above failures and the notifications question, as the
    server sorts them: "Succession · runs to judge", "· your results",
    "· the room", "· her question", "· your goodbye", "· your envelope",
    "· her backup repository", with "DRY RUN" on a dry run's. The line
    is the entry's few words ("4 to judge", "The room is open", "She asked");
    each opens the step's own page it names (`#/r/<slug>/succession/<page>`,
    the entry's `about.page`; the room's, deliberation's own page), the
    exception to opening on the Overview (client#24; Andrew, 2026-12-03:
    "it should drop you right onto that step's page"); one naming no step
    lands on the Overview tab of the step now (`…/succession/now`), and
    the backup's on Configuration.
  - **Her work line resting after a stop** (sunna#109, brain#124):
    "Work · her line rests after a stop", who stopped it, a link to the
    task and activity the stop failed, and **Resume her work line**,
    the only thing that takes it up again. The entry also lists every
    run the stop paused, each by its title and activity (`Work · #27`,
    27.1), linking to its activity; its one Resume takes them all up,
    with no resume per run (brain#167, sunna#165). A later stop while
    the line rests joins the same entry rather than making another: the
    entry lists every run the stops failed, the latest linked, and each
    stop is pushed once, under its own run's ref (brain#167, brain#77).
  - Asks, reply drafts, replies to send and pieces are answered in
    place (`screens/next-mail.md`); the rest open where they are decided,
    all in this client: an agreement entry Soul's agreement, a plugin
    proposal Soul's plugins, work and kind gates their Settings pages,
    the notifications question its page. Nothing opens the old client.
  - Work held for him (brain#86, sunna#54) is an entry of its own,
    "Work · waiting on you", its line the ask ("Work item #25 held:
    your word on two wordings"), opening the Work page, where he
    releases it with a note, or moves it done or dropped. A repo path
    the ask names is a link (brain#90; the witness, 2026-11-13): a file
    opens in Records' viewer, a folder (`…/`) opens Records' tree with
    it expanded (`#/r/<slug>/records/dir/<path>`; from Work, which has no
    Records, the last resident's, client#30), a web address (a GitHub URL for
    a file outside her tree) opens in a new tab, and the card's "Open in Work ›"
    opens the Work page. The Work page's held line links the same way.
  - **A turn that failed** (brain#88; the witness, 2026-11-13): every
    turn the provider refused for credit folds into one "OpenRouter is
    out of credits" entry, saying how many turns it refused and the
    provider's words, with "Add credits on OpenRouter" and "I topped up —
    dismiss". Any other failed turn (a check-in, free time, a round, a
    reply) is its own entry with the conversation and the reason, and
    Dismiss. Each also has an action that does something (brain#89; the
    witness, 2026-11-13): run it again as what it was, "Run free time
    now", "Run a round now", "Run the <label> check-in now" or "Wake her
    now", and on the credits entry "Topped up? Run them all again".
    Failures sort above everything else in the bell but her succession's
    entries, the notifications question included, and while one waits the bell's dot is the signal
    red and its label says something failed. Both look like failures (the witness, 2026-11-13): the
    signal red border and label with ⚠, on a faint red wash, the same
    red on every theme. Dismissing settles the failures (marked lost); the bell's
    push tells his devices of a new one like any entry. An entry and the
    chat's line for the same turn are one record (brain#143): settled in
    either, it leaves both; running one again settles with it every
    failure the same turn answers; and a run of one already run again or
    dismissed is refused, its words under the entry.
  - An item answered here stays in its place until the bell closes,
    folded to its title and recoloured: green with ✓ and what was
    decided (approved, approved to send, marked sent, noted, accepted),
    or grey with ✕ for declined, and the note under it. The count drops
    at once; the server's list can lag the answer, and a card that
    vanished or stayed open said nothing about what happened.
  - Her theme proposal (seshat#56) shows in place: her ground with both
    accents on it and her note; "Try it on" wears it until the bell
    closes; answered Accept or Decline with a note she reads.
  - **Waiting on her** (brain#76): what he started that she hasn't
    answered or read, with how long: his agreement proposals, soul
    edits, bookmark proposals, revisions, plugin proposals, unread
    letters, and a file she waits to write while his editor holds it.
  An agreement version the resident proposed waits there too, "An
  agreement version to answer", decided on the agreement page
  (agathos-daimon#48).
- **Notifications** explain themselves before the browser asks (the
  canvas's Push board):
  - Lily's line (C11) and her sign-off;
  - what they are for, and what never;
  - the system prompt only on "Turn on notifications";
  - "No thanks" answers for the account (gaia#25): the question and
    the bell's count clear at once, and no other device asks again;
    turning them on answers it too.
- **Settings:**
  - one group of the resident's sections: Theme (below); Ledger, Kinds
    and routes, Profiles keys and connections, Notifications and
    Regression (Work queue retired, sunna#106), each closing the sheet and opening its own page over
    the tabs (`screens/next-settings.md`); Correspondence, still opening in the
    current client;
  - Send feedback, and Operator for platform roles;
  - the account, and Sign out.
- **Theme** (Settings → Theme, seshat#56): her three seeds (the
  ground, hers, yours), each a swatch that opens a grid of colours
  twice the system picker's grid each way (24 by 20, dense at the dark
  end so a ground dark enough is there without black; the witness,
  2026-11-23), with the system picker beside it for anything between, worn on screen as you pick,
  with the seven readability checks the server also runs. Saved to her
  THEME.md with an optional note, or kept on this device only (a local
  override, never sent). Saving is refused while any check fails.
  Her proposals show in the bell with "Try it on".
- **A correction's notice** (seshat#139): an
  entry on the bell for each correction she makes and each proposal of
  his she accepts, pushed once as any new entry is; it stays unread until he opens it or
  the correction it names, never by being listed, counted or pushed.
  What waits on her lists his correction proposals and the notices of
  his own corrections and writes to her documents. Each notice shows
  its read state to its two parties alone.
  *As built* (2026-12-11): the bell's entry reads "A correction she
  made" with the correction's number, its record and its reason, and
  opens that correction read whole in Records, which opens it. What
  waits on her lists "Your correction" (a proposal) and "Your notice,
  unread" with the server's title, each opening Records' memory
  reports; the read states are on that page.
- **Feedback:** "Something's off" or "An idea", Lily's placeholder
  (C9), filed to the platform's triage list (gaia#20) with the tab it
  came from as its surface.

- **Her coder** (proposed, not built: sunna#218, sunna#219, truss#5,
  truss#6). A permission prompt from her coder, primary or secondary,
  is an entry of its own with **Allow** and **Deny**, naming the step,
  the runtime, the tool and the runtime's description of the action, and
  `secondary` for a delegated run; two prompts are two entries, each
  answered alone; the first answer wins, a late one reads that the
  prompt timed out and was denied. One entry each, rung once: the
  secondary limited ("Codex limit reached; Claude Code is doing 123.8
  itself; resets <time>", or no reset given) and its reset; a settled
  primary limit listing every step it blocked and any it could not, and
  why; a blocked step's known reset time; a bound conversation that
  ended; a delegation that ended after a reopen; the daemon offline
  with a letter held; and a wake that found the wrong target.
  Built (truss#10, sunna#221): when a start for a step handed off with
  no conversation open fails, one entry of its own (`StartNeededEntry`
  in `PermissionEntry.tsx`), never "A wake found the wrong
  conversation": "Her coder needs starting", the machine, how many
  letters are held, and the command that starts the coder ("Start your
  Codex coder: `oneiroi-codex <slug>`", or Claude Code's
  `oneiroi-claude-code <slug>`), with **Try again**, which asks for one
  more wake (`retryStartNeeded`) and shows what it came to for a few
  seconds ("Sent", "Still parked", no daemon, offline, a start already
  on its way, nothing waiting any more), a refusal in its words. When
  her primary has no daemon registered at all the same entry says so
  and still gives the command. It is the server's, derived and never
  stored: it shows while that start is parked and a step waits on it,
  and goes from the pushed list by itself the moment a conversation of
  her primary opens; Try again reads nothing back. "Truss daemon
  offline" counts, one entry per letter, the letters waiting for a
  conversation to be started, as the server counts them.
  *As built, the truss parts* (task #123): a prompt reads "Her coder
  asks", `· SECONDARY` for a delegated run, with the runtime, the tool,
  the runtime's description as text and the time left, and **Allow** and
  **Deny** (`PermissionEntry.tsx`); after an answer the entry stays in
  place with its outcome: sent, superseded by an earlier answer, answered
  at the machine, or timed out and denied. A primary's prompt names no
  step yet (truss#6's *As built*). "Truss daemon offline" names the
  machine, one entry per held letter; "A wake found the wrong
  conversation" names the machine, one per conversation; both open
  Settings' connections, where the witness registers a daemon (its token
  shown once), sees each machine online or offline since when, and
  revokes it (`TrussDaemon.tsx`). The bell's list is pushed to it
  (`live.ts`), and her own view of Settings shows no daemons, since only the
  witness reads them. The limit, binding and delegation entries are the
  queue's and not built here.

- **Her line passed over a waiting step** (sunna#224, built in task
  #181). When her line's check rests while the house shows a ready
  step of her coder's as waiting on her, the witness gets one entry,
  "Her line · passed over a step", naming the step, saying her line
  passed over a step the house shows as waiting on her and what it
  rested on; once per step per day in her zone, a second the same day
  adding nothing. It opens the queue, as her coder's other entries do
  (`CoderNotice.tsx`), and stands for the day.

Not built:
- "Report this" on failures;
- the always-visible alpha entry for feedback.
