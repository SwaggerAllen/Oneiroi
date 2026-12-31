---
paths:
  - client/src/next/time/**
---

# next-time

The rebuilt client's Time tab (`design/ui-build.md` P3), at
`/client/#/r/<slug>/time` (client#30). Built 2026-11-10.

- **Calendar | Rhythm,** both mounted, the view in the address
  (client#31): the month at `#/r/<slug>/time`, a day at `/day/<date>`,
  Rhythm at `/rhythm`; Time tapped again opens the month. A check-in's
  words being changed are a draft, its form opening on them again.
- **The month:**
  - Sunday first, arrows across months and years. The month shown is in the address (`time/month/YYYY-MM`, this month at the root, client#32), so Time tapped again comes back to this month and Back steps through the months paged.
  - Today in the witness's colour.
  - Past days are raised. Under each date, from one read of the month
    (`GET …/days`, sunna#48): a lilac dot if she wrote in her journal, a
    blue dot if a session was spoken in that day, a bar for her scenes
    (longer with more), and a ring for free time ahead.
  - A day opens as `day/YYYY-MM-DD` on this tab's stack.
- **A day:**
  - Her journal, by kind (plan, note, todo, wrap) or by when she wrote
    each, oldest or newest first; each entry with its time; done todos
    struck. With more than three entries: a search over the words and
    a filter by kind with each kind's count, and the heading says how
    many of how many show. A long word or path wraps inside the entry.
    Under each entry, a proposal of yours on its classification
    (kumbukumbu#135, the row as `<day>/<n>`): the one waiting on her,
    if one is, and Propose a domain, the document viewer's form
    (screen:next-records). Her answer takes it off the line; the route
    lists only what waits, and a row does not carry its classification,
    so an accept or a decline is not shown here.
  - Ahead (today's rest, or any later day as it stands): the check-ins
    (moved past quiet hours when they fall in them), her free time and
    one-offs, and how many rounds of her own the day holds.
  - Her scenes with their times, and "not finished" when the night's
    pass didn't close the day.
  - The sessions spoken in that day, with their span and message
    count; a private one shows only its two times (kumbukumbu#60). A
    session opened and never spoken in (a work session that ended
    before a word) is left out, here and in the month's blue dot, and
    the day says how many were.
- **Rhythm** (`Rhythm.tsx`), ported from the current client's Schedule,
  every time HH:MM in her zone:
  - **Check-ins:** the next one; each with today's or its last outcome
    and what its note carries; **Change** (label, time, your words and
    the parts read when it fires, `PUT /schedule/checkins/:key`) and
    **Delete**, which confirms once in place (the button becomes
    "Delete <label>"); **Add a check-in** (label and time).
  - **Her free time:**
    - each daily slot moves by changing its time, and a slot can be
      added, up to four (sunna#22's bound);
    - none can be removed from here: the witness moves her free time
      but never takes it away (the free-time term,
      scheduling-notes.md). The current client offered "Remove slot"
      when there was more than one; this one does not;
    - each daily slot says what today recorded for it (ran, rested,
      failed, or missed with its reason), or, with nothing recorded,
      not yet today before its due instant and due, nothing recorded yet
      after it, never missed (sunna/free_time#3);
    - one-offs are listed with who added them, and **Add once** takes a
      time and a day (empty is today);
    - **Missed**, below the one-offs: the slots missed in her last seven
      days (`api.freeTimeMissed`), latest due first, each its day and
      time, one-off where it was one, and its reason when it has one;
      hidden when there are none.
  - **Rounds:** the cadence and window in effect (or that they come
    outside quiet hours), how many today and when the last started;
    set every N hours (0 is off) and the waking window, or **Back to the
    default** (`PUT /schedule/rounds`).
  - **Quiet hours:** set from and to, or clear
    (`PUT /schedule/quiet-hours`). Beside them, **Work in quiet hours**
    (sunna#173, #177), On or Held, in the words her line's read uses,
    set by the witness alone (`PUT /schedule/work-in-quiet-hours`); with
    no quiet hours set it says the setting has no effect and is still
    shown; a change asks her line at once and moves a step held for
    quiet hours.
  - **Time zone:** every zone the browser knows, and "Use <device
    zone>" when the device is elsewhere (`PUT /timezone`).
  - **House check-ins** (sunna#65, #68): each of the house's check-ins
    with its time on the house's clock, configured for her as her own
    check-ins are: "Carries for <her>: …", and **Change** in place for
    what she is asked to report, in your words (empty, the default
    line), and the parts read for her when it fires, the same catalog's
    checkboxes, none by default; Save, Cancel
    (`PUT /residents/:id/schedule/house/:key`). Each resident's are her
    own, so Lily's and Scarlett's differ. The check-ins themselves are
    set on the house's Time tab (screen:next-house).

Every action the current client's ScheduleContainer offers is here
(`setFreeTime` as move and add, `addFreeTimeOnce`, `addCheckin`,
`changeCheckin`, `deleteCheckin`, `setQuietHours`, `setRounds`,
`setTimezone`) except the two reads listed below. Checked in a browser
against Mira through the worktree's Vite server: Rhythm reads, a
check-in added and deleted.

- **Schedules that name a template** (sunna/checkins#3, #6; xenia#30).
  The Rhythm's check-in form and the house's Time tab stay as they are.
  Beside the house's check-ins a witness reads and sets, in **Schedules**,
  each schedule that names one of the house's templates: its key, label,
  time, clock (a resident's or the house's), template and project, the
  holders of the roles the template leaves open and its holds (quiet
  hours and her digest, offered only on a resident's clock), never a
  plugin; **Add a schedule**, **Change** and **Remove** (confirmed once
  in place, naming its clock, since a key is unique only on its clock).
  A save or removal sends the household's queue notice. Its sheet says
  that each task ends when the next one opens, so on a daily schedule
  unfinished work is dropped with its task, and for a template with an `influencer.pass` it advises a
  time well clear of midnight. A template that cannot resolve every
  holder is refused, the server's words naming the step. Each check-in
  form saves one schedule (sunna/checkins#3, #6, #9): a check-in of hers
  is saved with the quiet-hours hold on, and checking its digest part
  sets the digest hold, the server setting both. The sheet also gives its template's steps their settings
  (sunna/queue#36): a field for each setting a step's plugin declares,
  and on a step held by each resident one of each resident's own, a blank
  one not given; the card lists those given, by step. A setting its
  step's plugin does not let a schedule give, a witness's from anyone
  else, is refused, the server's words naming it.

- **Important dates** (Rhythm, spec §6.7): each with its kind (a
  deadline, an anniversary, a window, every year) and its countdown;
  added, changed and removed (remove asks twice). A date is a day, kept
  as noon on it so no zone moves it across midnight. The month marks a
  day holding one with a diamond, named in the day's label.

Not built:
- the year view;
- recurrence (scheduling-notes.md);
- free time and rounds remembered beyond the Missed list (`api.freeTimeRuns`, `api.rounds`:
  each run with what it made), which the current client's Schedule
  shows; ui-structures.md D puts recent runs in Chat › Sessions;
- the dates list (the current Schedule lists them read only), and
  setting dates (`GET/POST /dates`, `PUT/DELETE /dates/:n` have no
  client caller).

## Scheduled tool-family additions

In Rhythm (brain#193), a one-off or recurring free-time item
can name families or whole-family selections to expand. The item shows
who named them. A witness's additions belong to items he schedules and
leave the resident's core and saved selections in effect. While the
verb grammar is on (brain/tools#12) nothing is folded, so additions
rest, kept and shown, with no effect.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" beside a check-in's words** in Rhythm, and beside a report's words, her workspace (client#47, client#50).

## Copy citation

Not built: proposed by task #196's decision transfer (client#70 to client#72; the control, its coverage and its examples are screen:next-shell's).

- **A day**: each session row copies `transcript/<session>`; journal entries and scenes have none (no citable form, T277 and T210), and the day's journal and scenes files carry the control in Records' viewer.
- **Important dates**: each row copies `date/<n>`.
