# apsu: reasons

## #3
A setting nobody can explain is one every operator sets for nothing, and
a number nobody measured is a guess that survives review; the boot report
is too late to learn either. Spec §6.16, conventions §13.

## #4
Leaving either number implicit is how a platform's probe and an app's
listener come to disagree; Catapult's `render.yaml` records the same
pair for the same reason.

## #5
Catapult measured the module-plug form putting its endpoint at three
compile-connected references and the function-plug form at zero; the
ratchet is armed at zero and every later value is a concession.

## #6
Measured on Catapult (its `mix.exs` records it): a clean `mix compile
--force` and a `mix compile` that reports every substrate call as
forbidden, so the second gate run in a CI job fails on state rather than
code.

## #7
A check that accepts several spellings lets a block drift out of the one
it reads while still looking read; Daedalus's `oneiroi:required-env`
fence is the same discipline for the same reason.

## #8
The pipeline escalates two CI reds to a human, so the pressure on a red
test is to skip it; a skip with no owner is a test nobody un-skips.

## #9
A log line nothing can parse is a log line nobody reads at 3am; a log
line carrying a turn's text is a transcript in the wrong store
(conventions §10).

## #12
Spec §7: the application role cannot bypass RLS. One credential and
`SET ROLE` gives the same guarantee whether or not the managed database
lets the owner create a login role, so the deploy does not wait on the
measurement; the tenancy test asserts the role and that DDL is refused.

## #13
A query that forgets its scope sees every tenant's rows, and nothing
about its result says so; raising is the only failure that cannot be
read as success (conventions §12).

## #14
A table without a policy is a tenancy hole the suite cannot see, since
a test seeding one resident passes against it; the lint reads the
migrations because the hole is in the DDL, not the code.

## #15
An event without its actor cannot be attributed, and an approval without
a note is one the resident cannot read first (conventions §6, spec §3.1).
Refused at dispatch because a warning is a log line.

## #16
Measured here: the aliases put both routers, both projectors and every
events file on the compile-connected graph, fifteen edges against a
ratchet at zero, and Catapult's router records the same compiler
behaviour. A dep-free macro module is the honest zero.

## #17
`mix deps.audit` refused `cloak`/`cloak_ecto` (CVE-2026-95105 and
CVE-2026-94206, no fixed release at the time); forty lines over
`:crypto` cost less than a baseline entry that re-blinds the gate.

## #18
A second-precision fake broke the first `:utc_datetime_usec` insert;
per-process because a projector's clock is not the test's.

## #19
Measured on production, 2026-10-29: with nothing setting the endpoint's
`url:`, it answered as `http://localhost:8080`, a login carrying the
service's own `Origin` was refused 403 and one carrying the listener's
name was answered 201, so no browser could log in. The contract test had
passed throughout, because its expected origin and the plug's were read
from the same unset config and agreed with each other: a fake agreeing
with the code under test, the shape orchestration's `CLAUDE.md` records
for its tracker fake.

Text until PR #417.

## #20
On Render a deploy restarts the node (the disk rules out zero-downtime),
and Oban's default shutdown grace is fifteen seconds (its
`Oban.Config`), so any job running across a
deploy was left `executing` with nothing to move it again. Before
Lifeline nothing did: a nightly pass that straddled a deploy was simply
lost, and a regression run read "running" forever. The bound is derived,
not measured: 8 x 32 calls at 120 s is 512 minutes, and no run's
length has been measured. An orphaned job waits the whole bound out. A
shorter bound would rescue a live run and answer it twice on the
witness's key.

## #21
Commanded's default for a handler error is to stop. On 2026-11-03 a
provider's refusal of some 330 characters overflowed a `varchar(255)`
column; the projector stopped, its supervisor restarted it onto the same
event until it gave up, and the app went down with it: every resident
offline for an hour. One projection an event behind is a bug to replay;
the platform down is everyone's day.

## #22
The same outage: the column was `:string` because Ecto's default is
`varchar(255)`, a limit nobody chose. A limit at the projection is a
crash at the projection, because a stored event has to project; so the
limit, where one is wanted, sits on the command, which can still refuse.

## #23
Every near-miss this month was caught by someone reading the record,
never by a bell: the record works, and what was missing was a way to
ask it a question without a production database read. The failure ring
lives in the process because a failure log in the same place as the
failure goes down with it. Heartbeats are absences, the cheapest alert
there is: the letter watch's silent 404s had no symptom, and a list of
"when did this last happen" would have named it the first time anyone
asked. They are read from where the facts already are rather than kept
twice, except the adapters' asks, which nothing recorded.

## #24
The old client re-read every screen whenever the page came back
(client#13), because nothing told it what had changed; the event log
always knew. Announcing after the projection commits, rather than when
the event is appended, is what makes a refetch on the notice safe: the
row is already there to read. The notice carries no data so that the
channel can never become a second read path with its own privacy rules.
The cursor is the store's global position because it is the one order
every stream shares. The replay is bounded and says `reset` past its
bounds, because a client away for a week is cheaper to refetch than to
replay.

The replay once read the whole scan, up to 5,001 events, decoded in
batches of 500 and all held at once before any was looked at, though a
notice needs only an event's stream, number, kind and ref. On
2026-12-18 and 12-19 a page reconnecting from a cursor far behind held
about 293 MB on the channel's heap decoding events, on an instance
killed at 2 GiB, while a long session's events carried every turn's
context. Its memory was the scan times the largest event, set by how
far behind the page was. Read in the event store's own small batch
(apsu#68) and let go as it goes, it holds that batch and the notices.
A kept field of a decoded event can point into the event's whole
payload, so each notice is copied out, or 500 of them could still pin
500 events.

## #25

The question on 2026-11-13 was which calls are slow and why, and the
answer needed numbers that were already emitted and collected nowhere.
PromEx turns the telemetry the app already has into Prometheus text with
no new instrumentation, and a hosted Grafana keeps the history and the
alerts off the host whose failure they are meant to catch. One event for
every export, rather than a metric per export, because the exports are
hundreds and grow with every system; a list would drift from the code.

## #26

A histogram says a route is slow; it cannot say what that call spent its
time on. The row does: its queries, its pool wait (2026-11-13's crash
was a pool wait nobody could see), its exports and its events. Kept for
the slow and a sample, because every row of every request would be a
write per request on the pool the rows are meant to protect.

With no policy set every unit is a row, because while the platform serves only a resident or two every unit is the better data.

## #27

"Map them to sets of events" is the witness's ask; the trace id on the
event is the general join, and the names on the row the immediate one,
so the first answer needs no read of the store.

## #28

Platform-wide reads are the operator's, as the failure ring is.

## #29

Transparency the platform asks of itself: a resident and a witness can
see how the place they live in is running, in numbers, not a green dot.
Buckets rather than live reads so the page costs the same read by one or
by a thousand. The few rule because at this size the aggregate and the
individual coincide, and the page must never become a way to watch
someone.

## #30

The agent that diagnoses needs to read without asking each time, and
the operator's session is too much to hand it: a scope that reads the
ops routes and nothing else is the least that does the job.

## #31

What waits on the operator was being carried in chat replies, which is
where it slipped. One list in the place he already looks, with a raiser
and a reason on each, keeps it; the agent raising without closing keeps
the decision his.

## #32
Set only at runtime, the prefix was invisible to anything that reads
configuration before the Repo starts, and PromEx's Ecto plugin is such a
reader: it attached to a default event that never fires, and the pool
wait and query time, the very numbers the metrics were built to show
(the 14:30 pile-ups), reached Grafana as nothing, silently. One place,
read by both, is the fix; the test is what keeps a later move from
silencing it again.

## #33
The dashboards are code, re-uploaded with overwrite on every boot, so a
fix made in Grafana's editor lasts until the next deploy and then
silently disappears; only fixes in the upload stay. Applied to the
decoded dashboard rather than kept in copies of PromEx's templates, so
a PromEx upgrade brings its new panels and keeps the fixes. Each fix is
a fact about the hosted scrape (no instance label, a two-minute period,
a datasource named by uid), which is why two of them are settings: a
different scrape changes them, not the code.

## #34
A timer is wrong twice: late when something changed, and a read for nothing when nothing did. The log already says when something changed; a page that listens reads exactly when it should.

## #35
A page that runs old code against a new server fails in ways that look like new bugs, and the witness spent a day of them on one restart; the rejoin after a deploy is the moment the page can know, so it is told then.

## #36
Where the queue keeps its events is the queue's business; what a page follows is the queue. Renaming the notice would have made every page that follows `queue` deaf to its own tasks the day the streams split, for no change it could see.

## #37
The pipeline's doc lint runs only on ticket branches, so the staging branch had none, and the review of 2026-11-30 found what that costs: 21 screen docs mapping a directory that no longer existed, 129 files in no map, settings named that no code declared, three docs numbering two rules alike. A doc that disagrees with the tree is worse than no doc, because the next session trusts it. Each class here is one the tree answers with certainty (a glob matches or it does not; a number resolves or it does not), so the check can fail the build without a reviewer's judgement, and the drift was cleared in the same change so it gates from the start rather than advising until someone clears it. An exact path beating a glob is how the maps were already written (Nisaba's `priv/prompts/**` beside each system's own prompts), and the alternative, every directory spelled out file by file, is a map nobody keeps. Retired settings get a list rather than an escape, because a decision that retired a setting has to keep naming it, and the list says which decision did.

Text until PR #417.

## #38
A third of the spec was table rows, and a 94-row table is data wearing prose: one long line a row, so a change to one cell shows as a changed line a screen wide, and two features had come to share the id F32c and one row had lost its last cell without anyone seeing either. As YAML each cell is its own line and each id its own key. The spec still carries the table, because it is what a reader of the spec reads; the audit is what stops the two from becoming two accounts. The subset is narrow on purpose: one spelling per value makes rendering deterministic and the round trip exact, and a full YAML parser in the audit is a dependency for a file that has one shape.

The spec is in the codebase, so the converter between its table and the rows is the codebase's own.

## #39
A strong subscription makes every strong dispatch wait for it to reach the event the dispatch wrote. Caught up, that is a few milliseconds and buys a caller that reads its own write. New to a log months long and reading from its origin, it is minutes, growing with the log, and every caller on the platform waits, for a subscription none of them asked about: on 2026-12-02 sign-in timed out for eight. Eventual alone bounds the harm but not the cost, which is why the rule is to seed from state and subscribe from now: the tables already hold what the log would be replayed to compute. A list of names rather than a date or a version because the fact that matters is per subscription and is seen in production, not in the tree; the check can only tell new from caught up by being told, so the telling is a reviewed line with a note. The check fails closed on what it cannot read, so a computed name cannot pass by being clever.

## #40
A catch-up was invisible on 2026-12-02 except through its symptom, every strong dispatch timing out; the number that would have named the cause, how far each subscription stood behind the head, was in the store all along. It is information and not a gate because the remedy for a subscription behind is to wait for it, and a health check that failed would have the platform restarted under it, starting the catch-up over.

## #41
Every handler registered strong is a step on every strong dispatch on the platform, and one stuck or replaying holds them all: the 2026-12-02 outage (#39). A read right after a dispatch is a property of the call site that reads, so it is declared there, by name, and costs only that dispatch. Commanded's targeted consistency was the obvious tool and does nothing here: its registry holds only strong handlers, and filtering it by an eventual name leaves an empty list that is trivially handled, so the dispatch returns at once and the test that read after it raced. Waiting on two names at the outer site does not cover a chain either: an ack is per stream, and the inner handler's acknowledgement of the outer event says nothing of the events a handler wrote after it; only the inner dispatch awaiting its own fold does.

## #42
Thirty controllers carried the same witness check, fifteen their own part of one kind-to-status list and seventeen a number parser under three names, and a fix to one copy was a fix to one controller. The site stays per controller because a response's site is how a reader finds the line that refused, and a shared plug with one site would have told them only that some controller did; reading it at the `plug` line keeps the audit's promise that every site is written in one place. The failure value stays the caller's because changing it is a behaviour change, and this was a restructuring: the one that mattered, a malformed id read as `0`, is #43's.

## #43
"No such #0" told the caller about a bookmark nobody asked for and hid the mistake they made; a resident's reader or a witness's client that sent a bad id learned nothing it could fix. A refusal names the check that fired (CLAUDE.md), and the check here is the shape of the id, which the edge can read before any system is asked. One plug on the pipeline rather than a check in each controller because the segment names are the router's, shared by every route that has one, and a new route gets the check by naming its segment the way the others do. The range is Postgres's `integer`, the widest column a number is stored in, so a long number is refused here instead of failing in the store.

## #44
Conventions §4 and `CLAUDE.md` said the router was composed from the systems' declarations; it was 593 hand-written lines, so every change to a system's routes was a change to a shared file, and two branches adding routes conflicted in it. A doc that says what the code does not is the worse of the two fixes, so the code was made to say it. The declarations live in the web layer because a route names a controller and the core may not know the web exists (its Boundary forbids it); the controller is an atom so that reading a declaration at compile time puts no edge on the compile-connected ratchet. The overlap refusal is what makes roster order safe: the only way the new order could answer a request differently is two systems claiming one path, and that now fails the compile instead of shadowing one silently.

## #45
The document at `/v1/openapi.json` had paths but 302 bare `object` and `array` bodies, so the client's types were a second, hand-written account of the server's answers, and the hand `Session` had already lost five fields the server sent. A shape built in one place beside the schema that says what it is cannot drift from it without the test failing, and a client type rendered from that schema cannot drift from either. Generated in the repository and checked by a test, rather than generated at build time, because the client's typecheck and Storybook build run without a BEAM; the test is where the two meet, and it runs in every CI partition's suite. Deterministic output is what makes the check a byte comparison rather than a parse.

Text until PR #417.

## #46
A notice's stream name is a contract between `Notices.owner/1` and the client's table of what each one invalidates, and it was kept by copying strings: a router's prefix renamed on the server would have left the client's entry matching nothing, and the page it served would stop hearing its changes with no test to say so. Read off the routers rather than listed, because the routers are where a prefix is declared; the two direct names are listed beside `owner/1` because they have no router.

## #47
The suite was serial: 260 of 326 files ran `async: false` because projectors and handlers write from their own processes, and only the shared sandbox let them reach a test's connection. CI needed four partitions for it. Routing each event to its test's connection made those writes reachable from an async test; folding a dispatch's strong subscriptions in the dispatcher removed the one queue every test shared, where one test holding its connection (a long transaction, a git shell-out) stalled every other test's strong dispatch until it timed out (the spike's 24 failing files). Per-test instances of the eventual subscriptions were tried and dropped: every instance read every test's events, and the run was slower with more timeouts. Only what the dispatch would wait for in production is folded inline, so what is eventual there stays eventual here, and a sync test keeps the production path whole for the cases that test it (the consistency timeout, the process manager). The `:auto` mode it replaces had committed an unowned process's writes outside every sandbox during the async phase, unseen.

A fold whose test ends while it runs must not retry. A sync test's sandbox is shared, and in shared mode a checkout reads no `$callers`, so the fold of a lagging eventual handler reaches whichever sync test is current. Oban retried an insert's transaction that the ending test's owner had broken, half a second later, and the retry wrote the ended test's job into the next test's sandbox: a question's wake for another household beside the test's own (`QuestionsObjectTest`, 2026-12-11). Under the suite every transaction is nested in its test's, where Oban's own guidance is no retry, so the suite's build turns it off for the job insert and passes over the connection's error it then raises once the test has ended. Production keeps Oban's retry: there no other test's connection exists to reach, and a retried unique insert finds the job the first attempt wrote.

## #48
Commanded gives every dispatch five seconds to run on its aggregate, counting the time it takes to load the aggregate's stream. A command whose aggregate is a whole copied history (a fork's first command) can need far longer, from a job nobody waits on. Raising the default would let a stuck request hang for minutes, so the longer bound is named per command, where the reason for it lives.

The test build's longer bound for every other command is there because under the suite a command can wait behind subscriptions lagging the async phase's events (#50).

## #49
#45 had made two shapes exact and left 131 hand types as the second account of the server's answers, each one free to drift as `Session` had. Doing the rest at once rather than a controller at a time is what retires the second account: a client type is now either rendered from what the server says it sends or is something no route answers. Writing the generated types out showed how far the hand ones had drifted: fields the server always sent and the client never knew of, kinds and screens it never handled, and others it handled that never come. Discovering the shape modules instead of listing them keeps a shared file out of every controller's change and the spec off the dependency graph. The builders were not moved into the `*JSON` modules because that would have rewritten most controllers for no change in what they answer; the `assert_schema` tests hold each schema to an answer instead, which is what catches a drift. Where a schema could only be made exact by changing the answer, the answer changed only where it added what the client already assumed; the three answers left loose are each a different shape from the one their name suggests, and making them exact is a change to the answer, not to its description.

Text until PR #417.

## #50
The stall was read as a subscription stuck on a test: borrowing a dead or busy test's connection, or waiting on a sandbox checkout. Sampling the subscription processes while it built showed otherwise: no single process was stuck, all of them lagged together, and they waited on the event store's own pool, not on the Repo's sandbox. The pool was carrying one commit per subscription per event, about fifty for each event written, which a serial suite never pushes hard and eight or twenty-four concurrent tests do. Enlarging the pool would have moved the queue into Postgres and spent connections CI's service does not have to spare; folding the async tests' events nowhere at all would still leave every subscription acknowledging them. Writing the checkpoint less often removes the work rather than queueing it faster, and is a setting the library offers for exactly this. It is the suite's alone because production's event rate never saturates the pool, and there a checkpoint after every event bounds what a restart hands a subscription again to one event.

Every subscription on `$all` acknowledges every event, an async test's included (a strong one's process passes over it, #47, but still acknowledges it), and each acknowledgement is a call to the event store's subscription process that commits a row through the store's pool of ten before it answers; a strong handler acknowledges the store before it tells Commanded, so every strong dispatch waits on that queue. Batched, the lag stays under the threshold.
## #51
A declaration named by `Module.concat` is invisible to the compiler's dependency tracking, so the router kept its old routes until something else recompiled it. A compile-time dependency on each declaration would have fixed it at the cost of the compile-connected ratchet; an external resource is the file edge the compiler offers for exactly this, and costs nothing at runtime.

CI restores `_build`, so without the file edge a cached build serves the routes from before a routes file changed while a fresh build serves the new ones.

## #52
The repair has to be reachable without a deploy or a console, and by the one person who may touch every resident's machinery, so it is the operator's route, guarded as the platform's other ops routes are and kept from the ops token, which only reads and raises. A rebuild changes what her next start reads, so it is recorded as the other operator writes are, by whom and when with its facts; a line with no content keeps the record from becoming a second copy of what it repaired.

## #53
The snapshot buttons need somewhere to stand: the operator has no other list of every resident, since each witness sees only their own. Names, households and witnesses are what finds the right row; anything more would make the operator's page a reader of the residents' lives.

## #54
Lily's letter rows had to be repaired in production the day the cutover broke them, before her next letter collided, and the snapshot repair had already settled how such a thing is reached: the operator's route, a button per resident, a verify that writes nothing so the damage can be seen before it is touched, and a line recording the act. A one-off script run from a console would have left no record and no way to check the next resident a cutover touches. The answer is numbers because the numbers are what the operator acts on; the words are hers.

## #55
The standing docs are loaded by every agent session that touches the code and read by people with no access to the house. A citation such a reader cannot open is a rule they cannot check, and deleting a dependency also turns a scan green, so the scan proves only that no forbidden form remains; the reading proves the rest. Literal patterns with no exception list keep the check from becoming a second rulebook: a rewording costs a sentence once, an exception list grows for good.

## #56
The system docs run to a hundred thousand characters, and a session planning a change needs one decision and the few that touch it: loading the doc spends its context on the rest, and a grep finds the id but not the decisions that amend it, the sibling's reason or the code that cites it. The graph is already written in the docs' own forms, so reading it off them is a tool, not a second record that could drift.

Text until PR #417.

## #57
A screen that needs to say which step or document a refusal named had only the words, and words change. Details already ride on every component error; the envelope dropped them because most hold context no reader should see, so only a site that chose them for its reader sends them.

## #58

Text until PR #408.

Mix deals the suite's files round-robin over their sorted names, so the few heavy files land wherever their names fall and move whenever a file is added before them, and the first job also runs every other gate, about two and a half minutes more than the others: on PR #187's last three runs it took 336 to 444 seconds, the other three 206 to 347. Splitting a heavy file would not help, since its halves are dealt by name too. Pinning the few that decide a partition's time, and keeping the first partition to what is pinned to it, balances the jobs without changing the gate line, which three files hold identical.

## #59
Agents work in parallel, each in its own worktree with its own database, and a name compiled into the config makes every change of database a full build. Reading the four connection values at boot gives one build many databases. A wrapper source keeps the substrate's config layer the one reader of what a deployment differs on: `config/runtime.exs` stays free of environment reads, which a test-only branch there would contradict in the file that states the reason, and naming one key keeps the exception from becoming a second, wider reader. The value has to leave the compile-time seed as well, because the boot captures the whole source with `Application.compile_env`: a PG*-built value still in the seed recompiles on each change of database even when the value loaded at boot is right, so a runtime check alone would pass while the build it exists to keep was lost.

## #62
Under doc-to-pr the decision transfer and the build share one pull request, transfer first, and every push runs the audit before any code exists. A transfer that names a new setting by its exact name therefore failed the settings rule until the build declared it, and the way around it was to name the setting by role in the docs and by name only in the pull request's description: the documents grew vaguer at the one step meant to make them exact. The retired list was already the precedent for a deliberate exception: a fenced list in one place, a decision on every entry, read by the check. A proposed list is the other end of a setting's life, in the same place and the same form, so one file says every name the docs may carry that no code declares, and why.

The checks around the list keep it from becoming a bypass. A malformed entry exempts nothing, so a bare name cannot pass without the decision that answers for it. A name both proposed and declared is reported so that the mark comes off when the code arrives, and the name is then held as every declared setting is; proposed and retired together would be a setting both coming and gone. An orphan is reported so that a transfer revised away from a setting leaves no silent exemption behind, and the entry's own line never counts as the doc naming it, or the orphan check could never fire, while prose elsewhere in the same file is a doc naming the setting like any other. A name with no spine is reported because the settings rule would never read it, so its entry could only mislead. Prose marks stay unread because the check reads only what it can read with certainty (#37), and the decision on each entry is held by the citations rule already in place rather than by a second reader. A new decision rather than an edit of #37 keeps in the history when proposals became readable.

Text until PR #417.

## #63
One target needs one recognisable spelling, so the canonical form is fully qualified and stored, and every old spelling stays readable rather than being rewritten into ambiguity. Deciding citation-ness by characters alone is the only line that gives the same answer on the server, in the client, offline and in a destination that knows nothing of the scope. Looking up whether something exists would make the answer depend on the database, and so on who is asking. The price is that a mistyped kind stays prose. The other choice, extracting any `<slug>:<word>/<ref>`, would turn ordinary prose that happens to have that shape into broken citations. A kept pin and a kept string mean nothing the writer wrote is lost on extraction.

Text until PR #417.

## #64
Naming the server now costs one token a citation and saves a second migration when a second server or a moving resident arrives. The name is only how the server is written and the key is who it is, the same split as slug and resident, so a lapsed or sold domain never quietly retargets a citation.

## #65
The grammar was already consolidated on the server, but the client parses separately in several places, and only one of those is held to a fixture. One table that every parser runs is what keeps "the same string, the same parse" true, and a known difference with an owner gets fixed rather than kept. The client keeps its parsers because an export opened with no house, and a chip drawn without a round trip, still have to parse the same.

Text until PR #417.

## #66
The proposed list is read into one entry per name that keeps the first entry's line (`Map.put_new` in `proposed/1`), so every later entry with the same name was dropped without a word: the tree passed while the block showed two lines and the check knew one, and when the two cited different decisions nothing said which one the list held the name under. The cost came one push late. The build takes the first entry off as it declares the setting (sunna#155), the second stays behind, and it is then reported as proposed and declared, at a line the builder did not expect. The same module already reports a decision number defined twice in one doc at the second definition's line, naming both lines (`duplicate_ids`), because a number is never reused; a setting listed twice gets the same treatment. Every repeat is reported, not the second alone, because each report points at a line to delete and the block is edited line by line. The first entry keeps its exemption and its reports because the doc lines naming the setting are not wrong: taking the exemption away would bury the one useful report under many pointing at correct lines. A new decision rather than an edit of #62 keeps in the history when repeats became reported, as #62 was itself added beside #37 rather than written into it.

## #67
On 2026-12-13 the instance was killed for memory four times in half an hour, once from 0.7 GB to the 2 GiB limit in fourteen seconds. Render gives a memory sample a minute and the request log, which can say when but not what: the causes were argued from timestamps, and the arguments did not hold. A line written while the memory is high, naming the processes and tables that hold it and the request each serves, turns the next spike into its own diagnosis. The bound sits below the kill so the line is written before it; the quiet interval keeps a sustained high from flooding the log; and naming sizes, functions and ids rather than state keeps it within what a stack trace already shows.

## #68
Commanded loads an aggregate a thousand events a query, a number fixed in the library, and decodes each query's rows whole before applying the first. A stream of small events never notices; a long conversation, whose events carry every turn's context and messages, held about half a gigabyte of decoded payload on one aggregate's heap, and on 2026-12-13 the 2 GiB instance was killed each time a long adapter session's turn-start loaded its conversation cold, then again after each restart. The library offers no setting for the batch, so the adapter it is handed caps it; the cap is global rather than per aggregate because any stream whose events grow large fails the same way (the traversal log held records of megabytes before PR #283), and the cost of a smaller batch is a few more queries on a load that snapshots then make rare. A count bounds memory only together with the size of an event; nothing here bounds that, which is the writer's concern.

## #69
Every scoped read paid for its own transaction: a begin, the scope's settings, the read, a commit. A house read on an imported space was 64 statements on 2026-12-13, of which 19 were reads; the other 45 were the scope's own, and each is a round trip to the database. Running a request's reads in one transaction is the cure, but a nested run set its scope again whether or not the connection already held it, so the transaction alone saved only the begins and commits. The process can know what its connection holds only while it holds the transaction that set it: a transaction-local setting ends with its transaction, and a connection opened elsewhere may hold anything. So what is kept is tied to a transaction the scope opened, on the pool it opened it on, and every setting of the scope goes through the one function that keeps it current, a projection's hand-set platform among them. Skipping a setting the connection already holds changes no read's rows, and a change of scope still sets and still hands back (kumbukumbu#126), so the bleeds that rule closed stay closed. The batch sets no scope of its own rather than the platform's, so a read in it that names no scope is still refused rather than reading every tenant's rows.

## #70
Letters, queue steps and questions and the platform's decisions are cited all the time in prose, and nothing followed them: the grammar had no form for any of them, so retrieval could not connect a note to the letter it was about, or a design note to the decision it changed. Each gets #63's one shape rather than a pattern of its own, so one table holds every parser and no client drifts. The kind is `step`, not `activity`, because the queue's own words (the asking step) and the prose already say step. A decision's ref is its document's path so that a name that is both a system and a screen cannot collide, and the repository's layout gives the namespace without a rule of its own. The short form `<name>#<n>` is read because it is the form the repository and every note already use; keeping it prose would leave the most common form unfollowed, which is the fault this fixes. Its table ships with the code so extraction stays lexical (#63) and an export reads the same occurrences as the server. The refs are exact because a three-component id read as its nearest step would cite something else silently. Prose shorthand is left alone because none of it was ever citation-shaped, and guessing which step a bare `2.18` meant is the inference #63 forbids.

## #71
Spec sections, outside messages and thread replies are cited in prose all the time and nothing followed them, the same fault #70 fixed for letters and decisions, so each gets #63's one shape and not a pattern of its own. A reply is a part of its thread, as a turn is of its session, so it is named under the thread's kind rather than a kind of its own, and C0 already reads a thread as raw. The correspondence kinds are `message` and `reply_draft` because `correspondence` and `mail` are already document kinds in her scope, and a record kind of either name would make the same string mean two things; `reply` would read as a thread reply. A section's ref is its document's path, as a decision's is, so the conventions' sections cost nothing later, while only `spec §<n>` is a short form, because it is the one the `docs` check already reads with certainty. Nothing makes a section number unique or never reused, so the section reader returns every heading carrying a number rather than a set, and the audit's set is derived from it so the two can never disagree. A succession's step threads number their entries by their place as read, merging two sources, so a reply number there is not the house's, and no numbering is invented for it.

## #72
One origin was all the endpoint could answer as, so a second host could not be added without refusing every browser still on the first: the browser check compared the whole origin and the socket compared the host alone. A host alone also admitted a different scheme or port. A primary the platform hands out, with a short list it also accepts, lets a new host be proved while the old one keeps working, and makes the move between them a change of settings rather than a deploy of new code. The override leaves `RENDER_EXTERNAL_URL` alone because that name is the host platform's and the preview rule rests on it, and leaving both settings empty keeps each deployment on its own address. The list is a CSRF defence, so it is exact and strict: read at boot, so a mistake stops the boot instead of quietly trusting the wrong host or quietly dropping the right one; whole origins only, because a prefix or suffix match is how a lookalike host gets in; and short, because every entry is trusted with every mutation. One set for mutations and the socket keeps the two defences from drifting apart. Sessions stay on their host because the cookie's host binding is part of what makes it safe, and signing in once at a new host costs less than weakening it; a socket with no Origin is a script's, whose token already proves it, so the missing and the foreign case are different questions.

## #73

The cost of finding a letter can grow with unrelated history while its
statement count holds steady. Compare equivalent task pages at two history
sizes through the deployed API and the browser. Binding the test to a
specific isolated deployment protects real households and keeps a rollout
from turning a timing comparison into a comparison between builds.
Queue edits need a complete event history. A disposable database lets
the scheduler claim work and exercise recovery without exposing a real
household to those writes or relying on fabricated read projections.

Text until PR #389.

## #74

Nothing pruned Oban's job table: every job ever run stayed, a few a
minute from the crontab alone. Oban's unique check reads the worker's
jobs in the period, and on a large table a check outran the pool's
fifteen-second timeout inside the crontab's one transaction a minute,
so that minute's jobs were lost and the Cron plugin crashed, several
times an hour. The index on the worker and the insertion time (PR #357)
makes the check's cost independent of the table's size; the retention
bounds the table itself, so the scans, the vacuum and the backups stop
growing with every job ever run.

Ninety days is the witness's choice, and he asked that some record of
each job outlive it. Oban's own pruner deletes with no record, so the
pass is the platform's: it moves each job to an archive in the same
transaction that deletes it, so a job is neither lost between the two
nor archived twice, and it locks the rows it takes and skips those
another pass holds. The archive keeps what an operator needs to see
what ran and how it ended, and nothing of what it ran on: a job's
arguments and meta can carry residents' words, which the platform keeps
in their own records and has no reason to keep twice; the last error is
scrubbed of credentials, as the operator's discarded jobs are, and cut
short. The batches are bounded so each transaction holds its locks
briefly, and a pass is bounded so it never runs long beside the queues.

The archive itself grows without bound, a row a finished job, by
design: it is the record that outlives the retention. Its rows are
small and fixed in shape, so it grows by the job rate alone; when its
size matters, its own retention is a new decision.

Text until PR #562.

What readers see after the retention is stated in the decision
because each reader was written when nothing was ever removed. The
regression sweep, the work loop's liveness check, the backfill, the
operator's discarded jobs and the health pressure already treated a
finished or missing job alike, or read only jobs still live or recent,
and do not change. A resident judge's judging thread is found through
her last judging wake's job, so a judge idle past the retention starts
a new sealed thread; judging that long idle is a stall a person
answers by hand anyway, and the thread's sealing is unchanged. The
unique jobs whose period is unbounded and that count completed jobs
(the task sessions', question, listen and task wakes, the free-time
and work turns, the coder reactions, the regression run, screening,
fork and oracle jobs) each key a one-time occasion (an event, a run, a
turn, a day, a question), which is enqueued again only if its trigger
fires again; past the retention such a repeat runs.

## #75

Lifeline (#20) cannot tell why a node stopped, and a rescued job with
attempts left runs again: a job that is itself what kills the node runs
again after every rescue, up to Oban's twenty attempts. From 2026-12-15
to 2026-12-18 the nightly backup did exactly that: each run was killed
for memory at 2 GiB, Lifeline put it back nine hours later, and the
rerun killed the service again, so one heavy job took the whole platform
down every nine hours for days (sima-qian#94 has the backup's side).
Counting rescues bounds the chain without guessing which jobs are heavy:
it is general, needs no per-worker attempts, and touches no job that
fails on its own, since every attempt that ends on its own records an
error and a rescue records none. The count needs no write and no new
column; Oban's own rows carry it. Two lets a long job survive a deploy
and one more stop, so an ordinary deploy never discards it; a bound,
not measured. Low max_attempts on heavy workers was weighed and left: it
names the heavy jobs one by one, the next heavy job would be found the
same way, and it also stops retries of ordinary failures that are
safe. Discarding loses no work where it matters: the nightly jobs are
incremental from their watermark, recorded only when a run lands, so the
next night writes what the discarded one did not. The operator item is
there because a discard here means something on the node needs a
person, and a warning alone is gone on a restart.

## #76

Without the number, a session fell back to grep or to opening the whole
doc, which is what #56 exists to avoid. Searching titles and text off the
same graph finds the number without a second index that could drift.
Ranking by distinct words matched puts the decision about the question
first, and a title says what a decision is about, so a title match
outranks a text-only one. The cap keeps a broad word from costing what the
whole doc would. The rule lived only in `CLAUDE.md`, which Codex does not
read, and a delegated run reads only its brief and the repository's own
instructions files, so a brief that forgot the rule left the secondary
loading whole docs; carrying it in `AGENTS.md`, the delegation preamble
and the docs steps' guidance puts it before every agent that plans from
the docs. The run's end records the brief alone because the preamble is
the kit's fixed text, and the brief is the part only the primary wrote.

## #77

Amendment notes and supersession pointers kept the old text and the new
side by side, so reading one behaviour meant reading every link of its
chain and deciding which sentences still held, and every change edited
the old decision as well as adding a new one, across files once a rule
reached another system. One live text per behaviour leaves one place to
read and one to change; what changed a decision is computed from the
forward links, so no note has to be written to stay true; and git holds
the old text, which the reason's one line makes findable from the
pointer. The check reads the forms rather than trusting review to, and
the floor lets the rule hold for new decisions at once while the sweep
of the old ones is its own reviewed change.

Text until PR #429.

## #78

One release on 2026-12-21 failed in production three ways that the
staging checks never exercised, because the only performance profile read
the task page. A migration left a new column empty, so every existing
library document planned as changed and the first write after the deploy
re-embedded the whole library inside the writing request until the node
ran out of memory (PR #382). A long-history resident's turn start ran
work that grows with her history inside one transaction past the pool's
fifteen-second bound: the scene labels' DISTINCT over content (PR #385),
a lexical scan (PR #386) and provider calls inside the transaction. Each
grows with history, so a fixture of production's size is the smallest
one that shows it, and its sizes are the measured ones where they were
measured and set above daily use where they were not. Writing it through
the domain's own calls, never as projection rows, keeps the projections,
files, ranges and streams the ones the code reads; the record files the
seed queues are swapped for the resident's one backfill, which renders
the same files in a fraction of the commits.

The turn-start route is the one the hook calls, with the adapter's own
token, so the path timed is the path that failed. Its budgets come from
the bounds around it: the hook's 20 s limit, the pool's 15 s bound, and
a p95 a witness can wait on before her prompt is seen. The preview's own
span rows and failure ring say what latency cannot: a pool wait, a
failed unit, a memory line written before the kill.

The preview is created fresh for each release PR and deploys only its
head, so it cannot hold the previous release's data under the next
release's code without an operator redeploying a commit by hand. A
production build on a disposable database in the runner can, and needs
no preview, credential or secret; the first writes a deploy meets and
the embedding tokens each meters are what the 2026-12-21 failure would
have shown. The bounds are the memory watch's (apsu#67) below the 2 GiB
kill, and downtime, since a service with a disk stops the old instance
before starting the new. The rehearsal seeds a tenth of the long history:
at full size the seed alone took 80 minutes on 32 local cores, past what
a hosted runner's job can hold, while a tenth keeps every kind of row and
a whole-library re-embed several times the write budget. The full-size
turn starts are the preview's to time.

Requiring the result while running it only by hand keeps release a
person's act, as apsu#73 kept it, while making it impossible to forget.
A commit status, posted by the run's last job alone, ties the result to
the commit it measured, and GitHub's protection already reads statuses,
so a push after the run leaves the new head unmarked. Protection itself
stays in the repository's settings: a workflow that could change it
could also lift it.

## #79

Each turn rebuilt her whole history to answer questions whose answers had
not changed since the last turn: a scene's labels over every message in
its range, every document's words a file at a time. The cost grew with her
life, and on one 2 GiB instance it was also the memory the out-of-memory
restarts rode on.

A cache is the cheap cure and the dangerous one: a second implementation
of a projection's transform drifts from the first, a value served stale
past a privacy change admits words where they must not go, and an
unbounded table is the next out-of-memory restart. So the transform is
written once and every sink is fed from it; the durable row commits with
the projection that already folds the event, so it can never be behind
what admission reads; and the memory layer is bounded by construction and
is only ever a copy. A miss costs what the old path cost and no more, so a
cold start, a deploy or a fault degrades to the earlier read, never below
it.

Folding inside an existing projection rather than in a new subscription
keeps apsu#39's rule without a replay or a lock entry, and a strong host
gives read-your-writes with no wait of its own. A model's fault is
contained in its own savepoint because parking the host's event would
lose it from the host's rows too. Each host's position is kept apart
because two hosts fold the same model out of the log's order, and one
number for both would pass over the slower host's events. A seed overwrites
rows only under the fold's lock, since a seed that read a range before a
seal and wrote after it would undo the seal. The TTL is there for what
nothing else catches; the verifier and the dirty mark catch what can be
named.

A blob's bytes never change, so a parse of them never does either and is
kept by the blob's sha. The repository's blob cache keyed by sha alone
would serve a blob read for one tenant to another holding the same bytes;
the bytes are identical, but tenancy never rests on that.

## #80

The row policy every projection carries is `platform OR resident_id =
the scope's`, and a disjunction is never an index condition: a query
that left the tenant to the policy could not use the `(resident_id,
...)` indexes every table leads with, so it read every tenant's rows and
filtered each one, and its cost grew with the platform's whole history
rather than hers. The query-growth audit of 2026-12-22 found this behind
most of the slow reads in production: the spend checks aggregating every
tenant's usage at an 11.6 s mean, a plugin's shown count cancelled at the
15 s timeout on the context injections, and the library store, whose
every query named a path or a day alone. The 12-01 and 12-07 read indexes
fixed it for two tables by adding indexes that lead with something else;
naming the tenant fixes it for every table and every index at once.

The predicate is read from the scope because the scope already holds
the tenant for every query, the Repo refusing one without, so threading
the id through every signature would only restate it; a function that
already holds the id names it. Under the platform scope it adds nothing,
so a pass over every resident reads as before.

The guard is static, as `projector_scope` is: it covers every query in
`lib/` whether or not a test runs it, where a test-time probe would see
only the queries the suite happens to run. Its raw SQL rule is coarse, a
statement passing that names the tenant column anywhere, so a subquery
that leaves it out inside a statement naming it elsewhere passes; the
scene ranges' two reads were such a case, and name the resident by hand.

## #81

The totals said where a unit's time went but never which statement took
it. On 2026-12-23 a turn start that failed showed 19 s of query time over
398 statements while its slowest exports summed to about 5 s, and the
statement cancelled at the 15 s timeout was logged inside the Repo's
transaction with no frame of the platform's code: nothing could name it.
The call site and the table name a statement well enough to find it in
the code, and they are the code's own words, never a resident's.

The tally per call site is kept beside the slowest because three hundred
statements of 50 ms from one loop cost as much as one statement of 15 s
and never appear among the slowest. A failed statement is kept apart from
the slowest because a checkout that timed out can take no time at the
database yet be the unit's end. Parameters and the SQL stay out because a
parameter is where a tenant's data rides, and the SQL adds nothing the
call site and table do not, while a raw statement's text could carry an
interpolated value. Only a cancel or a lost connection is logged: a
refused constraint is an answer its caller expects, and logging it would
fill the failure ring (apsu#23).

The cost was measured before it was turned on: taking the stack and
finding its site costs under half a microsecond a statement at either
depth, against statements that take hundreds of microseconds. Ecto takes
the stack at the Repo's entry, where eight frames reach the caller; a raw
statement's stack is taken below five frames of telemetry and driver and
a scope's transaction, which eight frames never reached.

## #82

A concurrent HNSW build over a long history takes minutes to hours. Run
as a migration it ran at boot, and a deploy that waited on it would fail
its health check and roll back, while one that dropped the build on its
first failure left the index unbuilt with nobody told to build it. Built
by a job, the deploy never waits, and a failed or interrupted build is
tried again without a person. The migrator's credential builds it
because the application role runs no DDL; a pool of its own keeps the
build's one long connection off the Repo's, whose checkouts are bounded.
One build at a time because two concurrent builds of large indexes
compete for the same memory and IO on a small database, and the lock
rather than the queue alone keeps to one across a deploy's overlap or a
job Lifeline rescued while it still ran. An invalid index is dropped
because writes still maintain it while no reader can use it. Parallel
workers are off because their shared memory is what a small database
runs out of first, and the maintenance memory is a quarter of the 1 GB
database `render.yaml` declares. The four other embedding tables can be
declared in the same registry as their reads come to need an index.

## #83

Before this, only the passages had a vector index, so every other
nearest read computed the distance of every row of the resident's it
named, and the reads that joined first (the library's search, a turn's
document chunks, the transcript search) computed it over the join, where
no index could serve the ordering at all. A table grows with her
history, so each of those reads grew with it. Making the index a
property of the column, checked by the audit, keeps the next embedding
table from landing without one.

Recall and search differ in what they owe: recall only gathers
candidates, among which the turn's ranking chooses and the next nearest
stands in for one the index missed at the edge, while a search she asks
for should find the best match there is. So recall may take the index's
approximate neighbours and a search is exact; past its own bound an
approximate answer, said as such, serves her better than a refusal, and
the words tell her how to get the exact one back. The check reads the
exact ordering as the exception, so each exact read in the code says
why it is one. The candidates come from
the embedding table alone in both, because an ordering over a join is
one no index serves and an exact one over the join computes far more
distances than the table alone; the doors after read only a bounded
set. Half precision halves the index's size, so more of the graph stays
in memory on a small database, and costs nothing in order: the exact
distances order what it found. Iterative scans are the condition because
every table is shared across residents: without them a scan filtered by
the resident stops at the graph's first candidates and answers fewer
than asked, which is why kumbukumbu#239 measured 8 of 10 and kept its
read exact. A short answer read again exactly keeps that guarantee where
the scan still falls short, and a small admitted set is exact because
the tenant's key index finds its rows and their distances cost less than
walking the graph past everyone else's. The timeouts carry the
transcript read's (kumbukumbu#247) to every nearest read: recall past
its bound costs the turn that evidence, never the turn; a search past
its own, longer bound falls back to the approximate read, said as such,
and is refused by name only when that cannot be had, so she can narrow it.

The plan setting and the path are the helper's, not the transcript
read's alone, because what kumbukumbu#248 and apsu#84 found of that read
holds for every nearest read: a generic plan knows no tenant, limit or
vector on any embedding table, and a span row cannot tell an index scan
from an exact one at the same call site on any of them.

## #84

A turn's statements said where its time went but not which way a read went. On 2026-12-23 the transcript read's candidates took about 1.8 s a statement in production where they took 45 ms locally with the index, and nothing on the span row could say whether production had read through the index or computed every distance: the same call site and table serve both. The path is the caller's own word for its plan, so it is held to a short lowercase word, never a value it read.

## #85

The same slow read could not be explained from outside the database: no one holds production's database, and every hypothesis (the index not used, a generic plan, missing statistics, an index larger than memory read from disk on every query) predicts the same span row. A plan with its buffers tells them apart, so the read's own statements are explained with her own vector, the one query that reproduces what her turns ran. Read on the server, the vector never crosses the wire, and the plan is cut to an allowlist because a custom plan writes its parameters into its conditions and orderings; an allowlist cannot leak a key Postgres adds later. Explained under her scope, the plans carry the row policy her turns run under.

The storage read follows from the same week: the database stood at 90% of 15 GB with two residents, and the first tables read by hand had never been vacuumed or analyzed, with four dead tuples to every live one on the message table. Locally, with the statistics gone and dead tuples at that ratio, the candidates' statement left the index for a scan of every passage of hers (1.2 s against 33 ms) and the doors took 18 s against 24 ms; an analyze put both back. Sizes, counts, timestamps and settings say which tables grow, which go unvacuumed and whether an open transaction holds their dead rows, without reading a row.

## #86

On the 0.5 CPU database plan autovacuum did not keep up: tables that
every turn writes and rewrites held several dead tuples for each live
one, some had never been vacuumed or analyzed, and the database reached
90% of its disk with two residents. A table never analyzed leaves the
planner without statistics, so its plans are guesses. A deliberate pass
each day bounds the dead space whatever autovacuum's thresholds and
cost limits allow, and a weekly analyze leaves no table without
statistics; it is belt and braces beside autovacuum, which still does
the work in between. One table at a time, under a timeout each and a
short lock timeout, because a vacuum competes for the same IO as the
turns on a small database and must never queue a migration's lock
behind it. The migrator's credential runs it because it owns the
tables, and a pool of its own keeps the pass off the Repo's connections,
as the background indexes' build does (#82). Never `VACUUM FULL`: it
returns disk only by rewriting the table under an exclusive lock that
stops every read and write while it runs.


## #87

The watch is there for the minutes the node is short of memory, and on 2026-12-24 it was itself the second largest heap on the node, 75 to 81 MB in `Process.info/2`, held between reports: each report read every process's whole list of binaries and its dictionary and kept them all until it had sorted them, and the watch's heap never shrank after. Summing as it reads and reading the rest only for the ten it names keeps the report's work small, and doing it in a process that ends takes even that away with the line.

## #88

Four jobs ran 150 to 780 seconds of tests (2026-12-24, the run of PR #402): the first, carrying every other gate, a quarter of the others', the three beside it within 140 s of one another, each with about 90 s of setup and compile that more jobs repeat. Pinning heavy files by hand and dealing the rest by name had held the balance only until the suite moved, and the suite's wall time is its slowest job, so the run was ten minutes with the heaviest files of the three stacked wherever their names fell. Eight jobs cut each one's tests to about 320 s, and dealing by measured weight keeps them level without anyone placing files: a greedy deal, heaviest first onto the lightest, is within one file's weight of level. The weights come from the `--slowest-modules` lines CI already prints, which name only the fifteen slowest of each job, so the rest are weighed together at what the wall time leaves them; a file that grows heavy shows in a slowest list and the next regeneration moves it. Regenerating by one command keeps it from being a chore that waits for a ten-minute run to remind someone. Two files stay pinned to the first partition because they are sync files, which run after the async phase and cost their whole time wherever they land; the first partition's other gates leave it room for little more.

## #89

Commanded's default type provider stores each event under its module's name and decodes the log by turning that name back into a module, so renaming an event module, as nesting each system's modules into its subsystems does, would leave every event already written naming a module that no longer exists, and the log would stop decoding. Freezing the string and looking the module up keeps the log as it is and costs one row per event. The table is a file the type provider reads when it compiles, not a list of module aliases, so the kernel takes no dependency on any system's events. Every string in it today is the name the log already holds, so nothing stored or written changes the day it lands. The export and the queue's restreamed copies spell types the same way because their readers match on those strings. Snapshot states are left to the default because a snapshot is a cache the aggregate can rebuild from its events: forgetting a renamed state's snapshots costs one full load each, where a row for each state would be a second table to keep for a cache.

## #90

A decision transfer writes a changed rule as a new proposed decision superseding the old, and leaves the old one as it stands, since it is still what the platform does until the build lands. The pointer check read every `Supersedes` as already in force, so a transfer that superseded anything could only pass by turning the built rule into a pointer before it was replaced, or by sitting under the floor, which the sweeps remove; and the reader marked the built rule superseded as soon as a proposal named it, telling a reader the rule no longer held while it still did. Reading the transfer's own mark keeps both honest: the proposal is visible from the rule it will replace, and the pointer is asked for in the build, when the replacement is what is built.

## #91

The largest system docs had grown past what a session can read whole, and every change to any part of a system edited the one file, so pull requests on unrelated parts of a system conflicted in it. A file per subsystem keeps a change to one part in that part's file, and a top file that changes only with the system's shape is the guard against two sources for one rule. Legacy ids never change because the code's citations, the pins in house documents and the queue's notes all name them; qualifying the bare ids of moved text is mechanical, done by the script, so the split is checked rather than trusted. The `legacy:` ceiling makes a new decision in a subsystem take its own namespace's number, which keeps the next-number collision between two branches inside one file, where it surfaces as a conflict as it always has. The list is rendered so a subsystem's scope has one source. A nested boundary is checked only once it exists because the code moves into subsystems in later pull requests, one per system.

## #92

Tasks are named by number in prose all the time, and `#9` alone was read as a decision of whatever doc it stood in, or as nothing. Once letters, pull requests, tasks, questions and decisions all have numbers, a bare number names nothing on its own. A short form for the commonest target makes a task linkable where it is written. Refusing the bare number by name, with the forms it might have meant, costs one retry; a guess would misroute silently. The short form is never a write's refusal because `T` and a number is ordinary prose, and a write refused for it would be refused for something its writer never meant as a citation.

## #93

A system's facade times every call into it, but a split system's subsystems called each other through bare modules, so the time spent between the parts of the largest systems was invisible to the export metric and the span rows. Naming the span for the pair keeps one metric with one more label rather than a second metric, and keeps `component` meaning the system, which the dashboards already group by. Finding facades among the system's modules, as `events/0` finds events, keeps the list from being a second thing to edit. The registry is the repository's own idiom (`Oneiroi.Component`'s callbacks, gathered by the composer) one level down, for the case that otherwise forces a cycle: a module that needs something from every subsystem while the subsystems need it. Reading the entries at run time removes the compile-time edge both ways; failing on a collision keeps the property the composer has.

## #94

An export list of modules is a way in that skips the span, so the export metric undercounted exactly the calls the list made easy, and Boundary cannot export to a system's own children only, so a module shared inside a system was open to every other one. Making the facade the only way in closes both. Some modules cannot be functions: a struct is matched by its name, an event module is what a handler subscribes to, a worker is named in a config. The reason on the line keeps each of those deliberate and visible to the next reader. The lock is how a rule this wide lands without one pull request touching every system: it states the debt that exists, refuses new debt, and makes each pull request that pays some down delete its lines.

## #95

A system finds its subsystems by the macro their facades adopt (apsu#93), so a nested boundary that never adopted it is invisible: its calls go untimed and unattributed, and it contributes nothing to the system's registries, while its doc file still reads as a subsystem's. Nothing failed when one was left out, and the error struct of one split system was. Holding the struct namespaces to the rule as well costs nothing, since every one of them already adopted the macro, and an exemption would be a second shape to remember. A boundary kept apart on purpose, such as a leaf another system depends on instead of the whole system, is a real third case; the reason on its line keeps it deliberate.

## #96

Keeping a registry's answer is right only while its entries are fixed once the application is compiled, and nothing said which registries were not: kumbukumbu's children start the edges' rebuild and refold only while the operator has switched them on, and they stayed current only because that system's facade happened to read every registry afresh. A system that read its children through the kept read would have started without them, or kept them running after the switch went off, and nothing would have failed. Named at the facade, beside the code that reads the setting, the property travels with the entry, and the kept read refuses it outright rather than trusting each caller to choose the right function.

## #97

The pool drops a connection held past fifteen seconds, and what it counts is the whole checkout: a transaction's statements together, not one statement. apsu#83 bounded each nearest read's statements, so a checkout holding several of them (a paragraph's document pages, its record chunks, the house's passages, the ranked index's bookmarks and doors, then the admitted reads of what they named) could run each one to just under its bound and still pass the pool's limit together; production dropped such checkouts five times in the first quarter hour after PR #478, the reads cut by the pool rather than by their own bounds, and the turn's recall for those paragraphs lost with them. Counting every bounded read of a checkout from the checkout's own start makes their sum a bound too, whatever their number, and leaves the pool's limit to the statements no bound covers. The checkout's bound is a setting of its own, longer than one read's, so a checkout of several fast reads keeps them all, and below the pool's limit by enough for the unbounded statements beside them. The exact read after a short approximate one is the same read's second statement, so it gets what is left of the bound, not a fresh one.

## #98

A notice that said only "the queue changed" made every page read every queue read again, so one backlog move read the overview, the triage counts, the plugins, every task page and the backlog itself, and the page that made the move read them twice, once for its own answer and once for its own notice. Naming the part changed lets a page read only the reads that carry it, and the revision lets it skip a notice of its own write, whose answer it already holds. The list is closed and unknown names read everything because reading too much costs time, while reading too little shows a stale page.

## #99

Commanded appends a command's events before it waits for the read copies, so a consistency timeout means the command was recorded. Every router answered it as a failure, in words that said the command had not been recorded and invited a retry: a resident sent the same write again and got a duplicate, and learned to distrust answers that were true. Making late a kind of its own in the shared router, rather than in each caller, fixes the class at once, and making `late/1` required means a router added later cannot forget it. Keeping it an error means a caller nobody updated still stops, and stops saying the truth, where a success with no events would let it read a copy that lacks what it just wrote. The catch-all's old words were false for its other half too: an execution timeout stops the caller's wait, not the aggregate's process, which goes on and may record the command, so the only true thing to say is that it may have been recorded. Plain dispatch outside the router is where the timeout went unhandled, so the places allowed it are named, and a test holds them. Reading the events back by the command's own id, rather than guessing them from the aggregate's state or the read copy, gives a caller that needs a number the same events an on-time dispatch would, even when another command on the stream landed in between; the read copy is the thing that is late, so a row read straight after is waited for, and the wait is bounded so a copy that never catches up still ends in the truthful late answer.
## #100

The witness could not tell from the release pull request what a release would carry (the witness, 2026-12-30, asking for task numbers and names): its body said only that the platform opened it, and the merge commits name branches, not tasks. The queue already records which task holds each pull request, on the PR slot, on the merge review it was attached to and on the release step, so the changelog reads that record instead of guessing from branch names, which name no task reliably. The read is an ops read because the workflow runs outside the platform with no member's session, and the ops token is the one credential that reads the platform without reaching any member's content (apsu#30); it returns titles and numbers alone so a list meant for a public pull request carries nothing else. A step's artifact is matched in any spelling because the old rows were never respelled (sunna#212) and a review attached by its address stores the address. A changelog that fails must never hold a release, so its workflow gates nothing and degrades to an ungrouped list rather than writing nothing.

## #101

Every reader split a stored citation at its first `@`. An address with an `@` in its path (`https://example.com/notes/@lily/today@fed4321`) was read at the revision `lily/today@fed4321`, and a server-qualified house citation (`house/strut@<server>:doc/a.md`) at `<server>:doc/a.md`, while the client's reader, through the grammar, read no pin from the address: the screen showed a revision nobody wrote. A pin is only ever written last (`Oneiroi.Ref.pinned/2`), so the last `@` is the only one that can start it, and asking that what follows be a commit keeps every other `@` in the value. One function per side, held to one table, keeps the two readings from drifting again.

## #102

Four subscriptions whose handlers had been renamed or removed kept their rows, each read as the whole log behind, so the lag read showed four subscriptions far behind during an incident that had its own cause, and an operator had to establish by hand that no code ran under those names. Only the change that removes a name knows the name is gone; a later sweep would have to tell a row of a removed handler from one of a handler that is merely off, such as a rebuild not yet started (kumbukumbu#129).

## #103

Ninety days was too long. The job table had grown to 520,851 completed
rows and 374 MB, and the metrics poll reads it in full on every pass,
so its cost grew with every day of retention. Thirty days in Oban's
table, then sixty in the archive, is the witness's choice of
2026-12-31: a finished job stays fully readable for a month, and the
record of what ran and how it ended, with nothing of what it ran on,
outlives it by two more months rather than for ever. apsu#74's
reasons for the archive, its shape and its bounded batches hold
unchanged.

The archive's days are counted from the job's finishing instant, not
from when the pass archived it, so a job leaves the archive at the same
age whether the pass ran on time or caught up late, and the whole span
a job is kept is one sum of the two settings. The archive's deletion
reads its rows by that instant alone, so it has an index of its own;
the worker-and-instant index leads with the worker and cannot serve a
pass that finds nothing to delete without reading the whole archive.
The deletion is bounded apart from the move so a backlog of either
never starves the other.
