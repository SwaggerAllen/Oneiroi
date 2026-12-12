---
paths: []
---

# settings-agreement

> **Retired 2026-11-18** (client#14): this screen was the first client's, removed with it. The current client's screens are `screens/next-*.md`; this page stays as the record, and because decisions cite it.


Settings: agreement and custody (spec §10) (Superseded: the current account of the agreement and who looks after her is `screens/next-soul.md`, its The agreement first, When a version of hers waits on the witness and The agreement in full sections; accepting a hand-over proposed to you is in its Not built list, and the report ladder is in `screens/next-settings.md`, its Backups, imports and reports section; this paragraph is the first client's, kept as the record.). Built 2026-11-05, as
`client/src/screens/settings-agreement/Agreement.tsx` under More
("Agreement"), from `GET /v1/residents/:id/agreement` and its
proposal, decision, renewal, export-wall and custody routes
(agathos-daimon#34): where the agreement stands (the version in force
and since when, or that none is agreed and everything stays as it is
today; due for renewal with a Renew); an open version with what it
changes, its note and prose, and Agree and Decline when the resident
proposed it, or "Waiting on" when the witness did; one note field every
action takes; the switches in four groups (privacy, what you may look
into, how memory works, what comes and goes), each with its label, the
words for its current draft state and a checkbox, and, where its value
in force is not its safe one, Switch off now (or on, for a privacy
term) to move it there at once with the note (agathos-daimon#38); a
switch moved that way says by whom and why, and that back needs a
version; a Propose card that
names what the draft changes and carries the vows' prose, disabled while
a version is open; and who looks after the resident, the export wall's
Locked and Revealed, and a hand-over by email, or the pending one with
Withdraw. Not built: the incoming side of a hand-over (accepting one
proposed to you), the version history list, and the report ladder.

Below the agreement, **Plugins** (Superseded: the current account of plugins is `screens/next-soul.md`, its Plugins and model section, with a slot change she proposed answered in the bell, `screens/next-mail.md`, its The bell answers in place section; this paragraph is the first client's, kept as the record.) (`Plugins.tsx`, brain#68,
agathos-daimon#37, from `GET /v1/residents/:id/plugins`): what her
context is assembled from, every memory slot one of them, each with its
name, key, what it is, whether it is on, installed and off or not
installed, and "carried over from before plugins" where it was; one note
field every change takes; per plugin the change that fits it (Propose
install, Propose on, Propose off for a memory slot, Switch off for an
installable one at once, Propose removal), nothing while a proposal on
it is open; her open proposals with Agree and Decline, his with
"Waiting for" her; the last five answered with their notes. An installable plugin
also shows its author and its audit: whether its copies match what was
installed, whether the catalog holds a newer version, and how many
turns it was in her context; its off is Switch off, at either party's
word. Not built: sources beyond the platform's catalog, and the public
ledger of asks.

Before the agreement, its adapters and reader part, Connections (below) (Superseded: the current account of Connections is `screens/next-settings.md`, its Profiles, keys and connections section; this paragraph is the first client's, kept as the record.): this doc is the screen's file map and
what the UI pass left for it, so a design pass finds a record rather
than a gap. The state list lives in the stories alone once they exist
(DESIGN §4); nothing here names a state.

Connections also carries **GitHub** (Superseded: the current account is `screens/next-settings.md`, its Profiles, keys and connections section, your GitHub read token; this paragraph is the first client's, kept as the record.) (`GithubToken.tsx`, gaia#24,
loaded by `GithubTokenContainer` from `/v1/me`'s `github`): whether a
read token is stored and since when, or that the resident's pull
request reads (brain#71) are anonymous without one, sixty requests an
hour; a password field to store or replace it (`PUT
/v1/me/github-token`), and Revoke, turned into its consequence before
it acts (`DELETE /v1/me/github-token`). The token is never shown.

Connections also carries **Routes and profiles** (Superseded: the current account of routes is `screens/next-settings.md`, its Kinds and routes section, and of profiles its Profiles, keys and connections section; this paragraph is the first client's, kept as the record.) (`Routes.tsx`,
xenia#19, `RoutesContainer` from `GET /v1/residents/:id/routes`): a
note field; the profiles, each with its label, key, whether revoked,
its origin or "signed in nowhere", whom it is signed in as, its reach
(sites or connector) and the routes bound to it, with Revoke or Restore
(each needs the note); a form to make a profile on exactly one site
(refused here when it is not one https origin), which then says to
sign it in with `reader.sh login <key>`; the routes, built-ins then
hers, each with its direction, kind, profile and cadence, an unable one
saying why, hers with what it reads for and "Ask a run"; her last ten
runs; and a form to define a route of hers through a standing profile
into a kind it may land in (the server's list).

Connections, the adapters part (Superseded: the current account of adapters, the reader's sites and research is `screens/next-settings.md`, its Profiles, keys and connections section; this paragraph is the first client's, kept as the record.), built 2026-11-02:
`client/src/screens/connections/` (`Connections.tsx`, stories and
tests) under More, loaded by `ConnectionsContainer` in
`client/src/app/App.tsx` from `GET/POST/DELETE
/v1/residents/:id/adapters`: what holds a token for the resident, each
with its role (brain, reader, worker, each said in words) and since
when; a token issued by a lowercase name and a role and shown once
with Copy and "I've saved it" (issuing a name again replaces its
token); a revoke that confirms in place; the revoked listed apart with
the day. Below them, the reader (built 2026-11-03, from `GET/PUT
/v1/residents/:id/reader` and `GET/POST /v1/residents/:id/research`):
its two allowlists (xenia#16), "Reading correspondence" and
"Research", one origin a line with a line under each saying what it is
for, that `*` means any site and, for Research, that an empty list
means the reader can't research at all, saved together, a refused save
keeping the draft and showing the server's meaning and remedy in the
card; and the research questions (seshat#38), newest first, each with
its number, question and status, an answered one's notes as
`<path>/task.md` to find in the Library, a failed one's reason, and a
form to ask one with optional pages to start from. Not built: an adapter's state, last capture and wakes today,
suspending rather than revoking, and the rest of this screen (the
contract and its versions, custody, the export wall).

## #1 Shows

(Superseded: the current account of the agreement, its versions, who looks after her and the export wall is `screens/next-soul.md`, its The agreement in full section, and of adapters `screens/next-settings.md`, its Profiles, keys and connections section; for an adapter's state, last capture and wakes today no current account was found; this section is the first client's, kept as the record.)

The dyad contract and its versions; who looks after the resident; the export wall in words; adapters with state, last capture and wakes today.

## #2 Does

(Superseded: the current account of renegotiating and setting the wall is `screens/next-soul.md`, its The agreement in full section, and of connecting an adapter `screens/next-settings.md`, its Profiles, keys and connections section; for the wall disabled during a transfer and suspending an adapter no current account was found; this section is the first client's, kept as the record.)

Renegotiate; set the wall (disabled during a transfer); connect or suspend an adapter.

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
