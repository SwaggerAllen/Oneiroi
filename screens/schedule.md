---
paths: []
---

# schedule

> **Retired 2026-11-18** (client#14): this screen was the first client's, removed with it. The current client's screens are `screens/next-*.md`; this page stays as the record, and because decisions cite it.


Schedule (spec §10) (Superseded: the current account of the schedule is `screens/next-time.md`, its Rhythm section, each part below pointing to its own; this paragraph is the first client's, kept as the record.), built 2026-11-02: `client/src/screens/schedule/`
(`Schedule.tsx`, its stories and tests), reached from the bottom nav and
loaded by `ScheduleContainer` in `client/src/app/App.tsx` from
`GET /v1/residents/:id/schedule`. The state list lives in the stories
(DESIGN §4); nothing here names a state.

Built: the top bar names the day and the zone every time is read in.
**Time zone** (Superseded: the current account is `screens/next-time.md`, its Rhythm section, Time zone; this is the first client's, kept as the record.): the resident's zone, set from every zone the browser
knows or, when this device is elsewhere, in one tap ("Use <zone>")
(`PUT /v1/residents/:id/timezone`; Lily's stayed UTC until 2026-11-03,
and her free time ran at 6:30 and 14:30 Pacific). **Free time** (Superseded: the current account is `screens/next-time.md`, its Rhythm section, Her free time; this is the first client's, kept as the record.): under it, **One-off** (Superseded: the current account is `screens/next-time.md`, its Rhythm section, Her free time (one-offs and Add once); this is the first client's, kept as the record.) (sunna#45): the one-off slots ahead, each with its day and who added it, and a form, At (hour and minute) and On (a date, empty for today), Add once (`POST .../schedule/free-time/once`); one-offs never change the daily list. Then each
slot with what it did today, moved as a whole list
(`PUT .../schedule/free-time`; sunna#22: one to four, never none, so a
list of one has no remove button and a fifth cannot be added, said as
a bound). **Free time, remembered** (Superseded: not yet rebuilt; `screens/next-time.md` lists free time and rounds remembered as not built; this is the first client's, kept as the record.) (brain#53, sunna#25): the latest
runs from `GET .../schedule/free-time`, newest first, each with its day
and slot, ran or failed with the reason, its turns, and the receipts of
what it made as a short list in the platform's words ("nothing
written" when it made nothing); free time is private as to its words,
so nothing here opens its conversation. Read with the schedule and
again on coming back to the page; while it has not come the section is
not shown. **Rounds, remembered** (Superseded: not yet rebuilt; `screens/next-time.md` lists free time and rounds remembered as not built; this is the first client's, kept as the record.) (sunna#39): the latest rounds from
`GET .../schedule/rounds`, the same list's shape: each with its day and
drawn time, started (running, or stopped before it was recorded), ran
or failed with the kind, its turns, and what left it in the platform's
words ("nothing left it" when nothing did). **Check-ins** (Superseded: the current account is `screens/next-time.md`, its Rhythm section, Check-ins; this is the first client's, kept as the record.): the next one, each with today's outcome or its
last, added by label and time (`POST .../schedule/checkins`) or deleted
(`DELETE .../checkins/:key`, confirming in place). Each says what its note carries ("Carries: your words, Dates, Today's plan"), and "Edit the note" opens, in place, a box for the witness's own words and a checkbox for each part of the server's catalog with what it reads; saving sends the parts in the catalog's order and the words (`PUT .../checkins/:key`, sunna#28). **Rounds** (Superseded: the current account is `screens/next-time.md`, its Rhythm section, Rounds; this is the first client's, kept as the record.) (sunna#30): whether they are on, every how many hours and between what times (or outside quiet hours when those are set), each marked when it is the default, how many today and when the last one started, with "What happens in a round isn't shown here"; a form for the hours (0 is off) and the window, and "Back to the default" when either is her own (`PUT .../schedule/rounds`). The work queue moved to its own screen (sunna#38, `screens/more.md`). **Quiet hours** (Superseded: the current account is `screens/next-time.md`, its Rhythm section, Quiet hours; this is the first client's, kept as the record.): set
or cleared (`PUT .../schedule/quiet-hours`). **Dates** (Superseded: the current account is `screens/next-time.md`, its Important dates section; this is the first client's, kept as the record.): listed with
their kind and countdown. Every time is chosen by hour and minute
(`TimeField`, two selects, minutes in fives with a saved minute off
the step kept as its own option), never an `<input type="time">`: on
an iPhone a cleared one looks set while it is empty, and the second
check-in could not be added. Not built: the last check-in and today's
events, the digest, nightly and weekly jobs, changing a check-in's
label or time in place (the route exists, `PUT .../checkins/:key`, and
the note editor uses it, but nothing on the screen edits label or time), adding
or changing a date here, and pausing the resident, which has no route
of its own on this screen.

## #1 Shows

(Superseded: the current account is `screens/next-time.md`, its A day section (what is ahead, check-ins, free time and one-offs, and the sessions spoken) and its Rhythm section (check-ins with today's or their last outcome, free time, quiet hours), with what is planned today in `screens/next-chat.md`, its Sessions section; for the digest and the nightly and weekly jobs no current account was found; this section is the first client's, kept as the record.)

Today in the resident's zone: last and next check-in, today's events; the day's check-ins, digest and free time with last firings; quiet hours; nightly and weekly jobs.

## #2 Does

(Superseded: the current account of adding, changing and deleting a check-in and setting times and quiet hours is `screens/next-time.md`, its Rhythm section; for pausing the resident no current account was found; this section is the first client's, kept as the record.)

Add, change, delete a check-in; set times and quiet hours; pause the resident.

## #3 Rules from the design system

(Superseded: no `screens/next-*.md` section holds these rules; the current statement of them is `design/oneiroi-spec.md` §10, its "Rules the screens obey" paragraph and, for the client's words, its opening paragraph; this section is the first client's copy, kept as the record.)

Approve-and-wake exists only where a wake makes sense; every other
approval is reject or approve. A destructive action confirms once in
place by the button changing to its consequence, never in a modal. A
number the spec calls a bound says so beside it. Nothing says "AI", "the
model", "generate", "regenerate" or "error" as a heading, and "AI
refused" is never a feedback option. The client says Lily, you, your
agreement with Lily, who looks after Lily; the schema's words appear
only in settings and contract copy or not at all.
