# nisaba: reasons

## #3
Spec §6.11. The check before the call is what makes a stop a stop
rather than a report: a line checked after the call has already spent
what it was there to refuse.

## #4
Spec §6.11, §6.4: the resident's ledger view is the one resident-
reachable surface where regression and drafting spend would show, and
the unawareness invariant names it.

## #5
Spec §6.11; the rows and the policy arrive with the subscription (P2).

## #9
Commanded loads an aggregate by replaying its stream, and two aggregate
modules on one stream race each other's expected versions; P0 already
built `mint_id` on the resident aggregate so another system could take
an id and write its own stream. The export question is left open rather
than answered by omission because answering it means deciding what a
resident's repository says about money.

A ledger writes a row per model call, the resident's own volume. The records bookkeeping of P0 sits on the resident stream because it is a few events a night; the ledger's are not.

## #10
`0.0000195` is a cost OpenRouter reports; a cent cannot hold it and a
float in a replayed event is a number that depends on the machine
replaying it.

## #11
A refusal on every call until a line exists was tried in thought and
rejected: the threshold collects the key before anything is drafted
(spec §6.2), and the means are a gift the flow asks for, not a gate.

Before the lines are set, a witness spending their own key with no line set is spending on their own silence, and refusing every call until a line exists would make the first conversation a settings page.

## #12
Conventions §8. The record failing after the spend is the case the
ordering in `Oneiroi.Nisaba.Ledgers` exists for, and reporting it as a
success would be the ledger not explaining a call it made.

A model call the ledger cannot explain is the one thing `non-asks.md` forbids.

## #13
A list price typed from a page is a measurement nobody took on the
calls this ledger records, and a wrong figure in a ledger is worse than
a marked zero.

Spec §6.11 allows a list-price estimate, but a price list is a measurement this codebase has not taken, and a guess in the ledger is money the witness cannot explain.

## #14
The check that exempted itself by tag would have a second
implementation of its own rule one ticket later; a path prefix is one
line and visible.

An escape tag on the port would be the port excusing itself.

## #15
Spec §3.1 and F53: "one per resident, started at the threshold"; §6.11:
"every resident has the floor policy without choosing it, and the
platform carries its cost."

## #16
Spec §6.11: "the buckets are data, not code"; "the first values are
placeholders... configuration with defaults until the platform is stood
up and measured." A policy by bucket id is what lets a bucket's value
change under every policy at once.

## #17
Spec §6.2: "`SubscriptionLapsed` is what puts the insurance policy into
effect"; §6.11: "the resident knows its policy on wake and says so: a
smaller brain with an honest explanation beats a larger one in
silence"; the floor's axes are the witness's turns and free time and
nothing else.

## #18
Spec §6.2: "`SubscriptionCancelled` is a custody event that moves the
resident to community custody at the end of the policy's term, and
never a deletion."

## #20
Fixture run 41240586421 ended eight of its twelve turns with no words
and no usage, each read as an ordinary reply and recorded at zero cost,
`estimated`. Whether those streams carried an error event or nothing at
all was not recorded, and the adapter ignored any event without
`choices`, so it could not have said. Both now fail the call, and a
turn that fails keeps the provider's words in its reason (brain#39),
so the next run will.

## #21
Three fixture runs on 10-31 had a call's arguments arrive as one object
twice over, the last six times. The wire now sends one object (brain
#10), but whether the provider sends them twice or this adapter joins a
piece twice is not measured, and nothing recorded could say. The author,
10-31: log the raw tool-call stream for now, and audit the logging once
real people are on the platform.

Measured on PR 26's fixture run 41251374640, the first with the trace
on: 58 calls, 7 doubled. All 7 were routed to CoreWeave, which streamed
the whole arguments object twice, as two pieces after the one naming the
call; all 51 routed to Groq sent them once. The join here is right, the
pieces concatenated as the format says; the repetition is CoreWeave's.

## #22
Ending a call by killing the process that runs it loses the words and
the ledger row together; asking the collector to halt keeps both, at
the cost of an estimated price for the words that were sent.

## #23

Stripe's own pages because the platform should never hold a card: no
card field, no PCI scope, and the cancelling the spec requires to be
easy is the provider's own button. The price is given inline rather
than as a product made in the dashboard, so the setting is the price
and nothing has to be kept in step by hand. The webhook is the only
way a payment becomes a fact here, so it is checked over the bytes
before anything is believed, and each event maps onto a command the
subscription already had (start, renew, cancel): the provider is a new
caller of the old rules, not a second set of rules. A failed payment is
left to the grace the nightly pass already applies, because a card's
retries are the provider's business and a lapse is ours. The
resident's id rides the provider's metadata so no webhook needs a
lookup across tenants to know whom it is about.

## #24
A price list is a measurement (#13 said this codebase had not taken one); the provider publishes its own, and fetching it is the measurement. Nightly is often enough for prices that change by the week, and a table read beats a call out on every page that shows a price. Replacing the list whole keeps a model the provider dropped from lingering with a stale price. Tool support is listed because a resident lives through her tools: a model without them is not a candidate for anyone.

## #25
The estimate is there so the envelope's cost is seen coming, not to set it. Her own calls are what a successor would make; the witness's drafting and regression are his choices about her and would make her look dearer than she is. Dividing by the days she has lived in the window, rather than by 90, keeps a young resident's average honest.

## #26
Billing the screening under `regression` would hide from her a process she started and consented to, and folding it into chat would make her look dearer than she is. A line of its own lets the witness set its budget and both of them see it.

## #27
An estimate at list prices says what a pace would cost on a model; what it does cost now is the ledger's, and an envelope is set against the second.

## #28
A strong dispatch waits on every strong handler there is, not on the ones that read what it wrote, so a metered call was as slow as the slowest projection in the platform, and under a loaded database one of forty was always slow. The ledger's only reader of its own events is its projection; waiting on that keeps the guarantee the next budget check needs and drops the forty-handler wait nobody needed. Snapshots are the same fix for the load side: a stream that gains an event for every call never stops growing, and a restart should not replay a resident's whole spending history before her next call.

A dispatch under strong consistency returns once every strong handler in the platform has acknowledged its events, the house queue's release manager (sunna#125) among them, whichever stream the events are on. The aggregate's stream holds every call she has made, and an aggregate started after a deploy read all of them before the first call could be recorded. Waiting on one projection takes the ledger off the slowest handler's clock; it does not make the database faster.

## #29
"Not recorded" was false: the event was in the log, so the cost was never lost, and failing the call threw away a reply the witness had paid for. A failure line that says neither which call nor what it waited on sends whoever reads it to the database to find out, which is the read the line exists to spare. Sending a record again is only safe when a second copy cannot count twice, so the aggregate remembers the refs it has recorded.

## #30
A 402 is not a malformed request: nothing about the request was wrong, and the remedy is the witness's (add credits), not a fix to the code. Read as `nisaba_request_refused`, the reading wake's failure looked like a bad request and told nobody what to do. Its own kind lets every reader name the cause and the remedy in plain words.

## #31
A session cookie belongs to the one host that set it, so a witness returned to another origin than the one he paid from lands signed out in the middle of paying. Returning him to his own origin keeps him signed in, and checking it against the accepted set first keeps the address from being anything a request could name: a return built from whatever arrived would send a witness, after paying, wherever a forged request pointed.

## #32
A production resident's turns failed at about two minutes each: OpenRouter opened the stream, its upstream sent nothing, and OpenRouter ended the stream with a 504 idle-timeout event, while other turns on the same model answered after four minutes of streaming. The stall is the upstream's, not the request's, so a second ask often answers. It is safe only while nothing has reached the reader, since streamed words cannot be taken back, and while nothing has been charged, since a failed call is not recorded and a charge on it would be lost. One retry, not a loop: the turn's own timeout bounds the wait, and two stalls in a row say more about the upstream than a third ask would. The liveness on the failure tells a silent upstream from one that reasoned and then stopped, which is what decides whether a slow model or a broken one is to blame.
