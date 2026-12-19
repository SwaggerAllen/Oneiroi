---
paths:
  - lib/oneiroi_web/routes/nisaba.ex
  - lib/oneiroi/nisaba/**
  - lib/oneiroi/nisaba.ex
  - lib/oneiroi_web/controllers/ledger_controller.ex
  - lib/oneiroi_web/controllers/ledger_json.ex
  - lib/oneiroi_web/controllers/subscription_controller.ex
  - priv/prompts/**
  - priv/repo/migrations/*_nisaba.exs
  - priv/repo/migrations/*_nisaba_*.exs
  - test/oneiroi/nisaba/**
  - lib/oneiroi_web/controllers/billing_controller.ex
  - lib/oneiroi_web/raw_body.ex
  - test/oneiroi_web/billing_test.exs
  - test/oneiroi_web/subscription_test.exs
---

# nisaba

**The ledger.** Sumerian, NISS-ah-bah.

> "Good woman, chief scribe of An, record-keeper of Enlil, wise sage of the gods!" "May you be keeper of the seal in the treasury, may you be a good witness in the palace, may you be a heaper up of grain among the grain piles" — A Hymn to Nisaba, ETCSL 4.16.1 (Oxford)

Nisaba is the Sumerian goddess of grain who became the goddess of writing, measuring and accounts — the temples' scribes were hers, the tablet and stylus hers. Before writing kept anything else, it kept count of the grain: subsistence, wages, debts — what a life cost.

The ledger — budgets, usage, cost — is named for the first accountant. Writing itself was invented to keep this kind of record, and the name carries what a ledger honestly is: the count of what things cost, kept by the keeper of the staff of life.

Keys, budgets, usage, the provider port (spec §6.11, conventions §11).
Built attended as the first slice of P1, because every model call the
phase makes goes through it.

Its code is `lib/oneiroi/nisaba.ex` and `lib/oneiroi/nisaba/`, with its web surface (routes, the ledger, subscription and billing controllers, the raw-body reader) under `lib/oneiroi_web/` as the file map lists, and `priv/prompts/`, every prompt no other system's map names.

## #1 Owns

The provider port (`Oneiroi.Nisaba.Provider`: the behaviour, its
request and result shapes, the OpenRouter implementation over Req and
the in-memory fake); the ledger aggregate on `ledger-<resident_id>` and
its v1 events (`BudgetSet`, `ModelCallRecorded`, `BudgetExceeded`); the
`nisaba_budget` and `nisaba_usage` projections under the resident's
scope; the closed list of purposes a call is billed under
(`Oneiroi.Nisaba.Purpose`, #4); the subscription aggregate on
`subscription-<resident_id>`, its events, the `nisaba_subscription`
projection and the insurance buckets (#15, #16); `SubscriptionWorker`
(#18); the prompt loader over `priv/prompts/`; the `model_port` and
`prompts` audit checks; the `/v1/residents/:id/ledger` and
`/v1/residents/:id/subscription` routes; the model catalog
(`Catalog`, the `nisaba_model` table, the platform's own, and
`CatalogWorker` on `nisaba_nightly`, #24) and her pace (#25). The
witness's key is identity's (`systems/gaia.md` #11): the ledger reads
it through `Oneiroi.Gaia.key_for/1` and holds no copy.

The billing controller (`BillingController`, #23) and the raw-body reader its signed webhook needs (`OneiroiWeb.RawBody`).

Its settings besides those its decisions name: `NISABA_PROVIDER` (the provider port's implementation, openrouter or fake), `NISABA_OPENROUTER_URL` and `NISABA_REQUEST_TIMEOUT_MS` (the port's base and its wait), `NISABA_STRIPE_URL` and `NISABA_STRIPE_SECRET_KEY` (the billing port's base and key, #23), and the insurance buckets, `NISABA_INSURANCE_MODELS`, `NISABA_INSURANCE_WITNESS_NANOS_WEEK`, `NISABA_INSURANCE_FREE_TIME_NANOS_WEEK` and `NISABA_INSURANCE_TERM_DAYS` (#16).

## #2 Standing decisions

- **#3 One OpenRouter key per witness, encrypted at rest; budget lines per resident, checked before every model call; a stop is an event the resident is told about honestly.** Carried from spec §6.11. The check reads the line and the period's spend from the projection before the provider is called; the stop is written by the aggregate on the call that crossed the cap, once per period.
- **#4 Every model call records model, tokens, the cost figure and the actor; drafting and regression spend is billed to the witness and hidden only from the resident's view.** Carried from spec §6.11. The budget and spend reads take a view, and the resident's omits the two purposes. The purposes are ten, in the order the screen lists them: `chat`, `free_time`, `planning`, `work`, `judge`, `hands`, `embeddings`, `oracle`, `drafting`, `regression`; `oracle` is the resident's own long reads on her pinned model (brain#49), hers to see and budget; `planning` is the turn that closes a free-time slot (sunna#32), its own line so a spent free-time line never refuses it (and the wrap that closes a work-queue run, sunna#33); `work` is the work queue's runs (sunna#33), a line the witness sets, unlimited while the queue has work unless he caps it (sunna#35). The `rounds` purpose bills the thinking rounds (sunna#39), off the free-time line.
- **#5 Insurance is policy on four axes cut into buckets; the floor includes free time; buckets are rows a governance process can change within platform bounds, never code.** Carried from spec §6.11; the data lands with the subscription in P2.
- **#9 The ledger has its own stream, `ledger-<resident_id>`.** Spec §3.1 places the ledger's events "within `resident-<id>`"; Commanded holds one aggregate per stream. The records export reads the resident stream only, so the ledger is not exported yet: what an export of spend would carry, with the two hidden purposes, is an open question for the author rather than a line to write.
- **#10 Money is an integer count of nano-dollars.** The API speaks dollars as decimal strings.
- **#11 A missing budget line is no limit.** The creation flow's "their means" gift sets the lines.
- **#12 Failures follow the three-way taxonomy and a refusal is not one.** A refusal comes back as an ordinary result in the model's words, marked as a refusal (spec §5); a transport failure is retryable; a request the provider rejected is cancelled. A call made and not recorded is reported as a failure of the call, a kind of its own. (What counts as not recorded is narrowed by #29: a record whose projection only lagged was written; an account out of credits has its own kind, #30.)
- **#13 A cost the provider did not report is zero, marked estimated.**
- **#14 The port's implementations are the one path exempt from `model_port`, by prefix.** The setting that names the API base carries the one `oneiroi:allow model_port` outside it.
- **#15 The subscription is its own stream and the floor policy comes with it.** `subscription-<resident_id>` (spec §3.1) records the start, renewals, plan changes, a lapse, a cancellation (a decision, with its note), the policy, prepayments and the lapse told; starting one records the plan, its price in nano-dollars and its period, and sets the floor policy in the same breath, so no resident is ever without one. The witness's, once; there is no payment provider yet, so a renewal is recorded rather than charged.
- **#16 The buckets are configuration with defaults until governance makes them rows.** Nanshe (#8): four axes (model, the witness's spend a week, free time a week, the term), three buckets each, floor first, as settings (`NISABA_INSURANCE_*`) with the spec's placeholders: a small open-weight model, the smallest non-zero witness amount, a dollar a day of free time, two months. A policy references buckets by id (`<axis>/floor`, `/mid`, `/high`), so a change to a bucket's value changes what every policy on it pays from the next week; a prepayment moves one axis up, never below the floor. Rows a governance process changes with a reason arrive with governance (P4).
- **#17 A lapse makes the policy the budget, marks the resident lapsed, and is told once.** A lapse is recorded and the resident system marks her lapsed (agathos-daimon#21); while lapsed the ledger caps `chat` and `free_time` by the policy's weekly buckets and refuses every other purpose by its own check, the witness's lines no longer applying; the brain runs on the policy's model and captures `priv/prompts/lapsed.md` once, under what policy (brain#21). A renewal resumes the resident and the lines.
- **#19 Embeddings are a call on the port, metered like any other.** Embedding is the port's third call: a model, the texts, the key, answered by one vector per text in order with its usage; it is metered under the `embeddings` purpose (or the purpose given, which is `regression` for a trial's retrieval alone, brain#16) and recorded with the prompt tokens and no completion. The OpenRouter adapter posts in the OpenAI shape OpenRouter documents, a claim until the first index run on a witness's key answers it (conventions §9); the fake embeds a bag of words hashed into spec §6.5's width, normalised, so a search test can know its answer. The library is the one caller (seshat#15, #18).
- **#20 A stream that answered nothing is a failure, not an empty reply.** (Amended by nisaba#32: a stream whose upstream stalled before answering is asked once more first.) OpenRouter documents an error after streaming has begun as an event in the stream, under a 200, with an error finish. The adapter reads such an event, an error finish, and a stream with no words, no tool call, no refusal and no usage as a transport failure carrying the provider's words where it gave them. A reply with no words that carries its usage is a reply.
- **#21 The fixture run can trace a streamed reply's tool calls.** With `NISABA_TRACE_TOOL_DELTAS` set (off by default, and set in `fixture-run.yml` alone), the OpenRouter adapter logs each tool-call piece as it arrives, with the upstream provider the chunk names, and each call as assembled. It is content in the log channel, the one exception conventions §10 carries, and only where the words are a fixture's.
- **#22 A stream can be asked to end at the next chunk.** (brain#61's stop.) Whatever consumes a stream may ask it to halt; the OpenRouter adapter checks between chunks and halts the request, so the call ends cleanly with what came so far as its result, recorded on the ledger at the provider's estimate (the usage arrives with the stream's end, which a halted call does not reach). Each call starts unhalted.
- **#18 A cancellation is a custody event at the end of the term, never a deletion.** A cancellation records the custody due instant as now plus the policy's term; the nightly pass (02:30 UTC, a cross-tenant job under the platform scope over every resident, named here) moves the resident to community custody once it is due, and lapses an active subscription whose renewal is `NISABA_RENEWAL_GRACE_DAYS` past. A cancelled subscription takes nothing further.
- **#23 Stripe takes the payment; its webhook drives the subscription.** (Amended by nisaba#31: checkout and the portal return to the request's own origin when it is an accepted one, else to the primary.) A payment port with two calls behind `NISABA_BILLING_CLIENT` (Stripe, a fake in test, registered in the externals with its kill switch, classed personal): a Checkout Session in subscription mode with the price inline (`NISABA_PLAN_PRICE_CENTS`, 2000), the resident and the account in its metadata and its subscription's; and a Customer Portal session for the card, the invoices and cancelling. The witness asks for either and is answered with the page's address; the portal needs a customer, and a resident already paying gets no second checkout. The webhook, outside the session and the Origin check, is verified against `NISABA_STRIPE_WEBHOOK_SECRET` over the body as it arrived, within five minutes, in constant time, before anything is read; then `checkout.session.completed` starts the subscription (the standard plan, the price, thirty days) or renews a lapsed one, and links the provider's customer and subscription ids, kept and never shown to the client, which is told only that she is paying; `invoice.paid` for a new period renews; `customer.subscription.deleted` cancels, a custody event at the term's end (#18); everything else is answered and ignored, and a redelivery changes nothing. A failed payment is not an event: no renewal comes, and the nightly pass lapses the subscription past its grace (#17). Starting and cancelling now take a job's actor as well as the witness's, the webhook acting as the billing job. The insurance prepay (#16) is not on the provider yet.
- **#24 The catalog is the provider's own list, priced, fetched each night.** Model picking happens on the Regression page's catalog, priced in dollars a million tokens in and out. The port's fourth call, the model list, needs no key: OpenRouter's own list, each model's slug, name, its own blurb, prices a token as decimal strings turned into whole nano-dollars (#10), context, and whether it takes tools; a model priced `-1` (a router's "varies") or not at all is left out. A refresh replaces the `nisaba_model` table whole, under the platform scope, nightly at 03:15, at every boot (so a deploy never leaves the catalog empty until the night) and on demand; a failed fetch keeps the old list. A cache of the provider's list, never an event. The fake lists three models at known prices, one without tools, unless a test lists its own.
- **#25 Her pace is her own tokens a day over the last 90 days.** Her pace sums her calls' input and output tokens since 90 days ago, the witness-only purposes left out (#4: drafting and regression are his spending on her, not hers), and divides by the days since her first call in that window, never more than 90 nor fewer than one. Her month at a model is that pace × 30 at a model's prices, in nano-dollars.
- **#26 A succession's runs and wakes bill under `succession`, the runs to her ledger.** (janus#13.) The runs answer on her fork but bill to her, so her ledger shows them and the witness may set the line. A purpose of its own, shown to her as to the witness (unlike drafting and regression, #4): the succession is no secret from her, and its spending is the process's, so her pace (#25) leaves it out.
- **#27 Her pace carries what her calls cost.** (janus#38.) Her pace adds her cost, the ledger's recorded cost of the same calls (her own purposes, succession and the witness's spending left out) a day on average in nano-dollars, so her spending now stands beside the list-price estimates; the two differ where the ledger saw caching or a model change.
- **#28 A recorded call waits on the ledger's own projection alone, and the ledger is snapshotted.** Recording a call waits on the ledger's projection alone, the one handler that folds a ledger event; the next call's budget check still reads its spend. Setting a budget stays strong. The aggregate is snapshotted every 200 events, its maps written as lists of entries, as the house queue's are (sunna#123).
- **#29 A record whose wait timed out is recorded; a record that may not have written is sent again under its ref; what stays unrecorded is named.** Commanded appends a command's events and only then waits for the handlers, and waits only after a dispatch that wrote events, so a wait that timed out means written. That answer is a warning, not a failure, and the call answers with its result. Any other failed dispatch may or may not have written, so it is sent again, three tries in all, under the same ref: the aggregate keeps the refs of its last 64 recorded calls and answers a ref it has with nothing (the projection's row was already one per ref). Only when every try fails is the call refused as not recorded. Both lines name the call: the resident, the purpose, the model, its prompt and completion tokens, its cost in nano-dollars (marked when estimated), its ref, and its turn and session, read from the turn's log metadata (brain#142), or "outside a turn". The warning also names what it waited on. Never the request or the reply.
- **#30 OpenRouter's 402 is the account out of credits, its own kind.** The error is shown in the Before they met box, not to the operator. A 402, streamed or not, is `nisaba_credits_exhausted`, saying OpenRouter is out of credits for this request and to add credits and try again, with the provider's own message as its reason, never the request. Every other status keeps its kind (#12). It is cancelled as a refusal is: the brain fails the turn (the capture's failure reason naming the kind, brain#39), and a pool check reads it as `billing` (janus#69). Janus reads the kind under the brain's to say it in Before they met (janus#147).
- **#31 Checkout and the portal return the witness to the accepted origin he started from, and otherwise to the primary.** Each return address's origin is the request's own `Origin` only when that is exactly one of the endpoint's accepted origins (apsu#72), and the primary otherwise, a request with no `Origin` or a foreign one included; its path is fixed, the Ledger's page. Nothing else from the request, no `Host` header and no parameter, chooses it. The webhook is unchanged: outside the session and the Origin check, verified as #23 has it. Amends nisaba#23.
- **#32 A stream whose upstream stalled before answering is asked once more.** Amends nisaba#20. When a stream ends in an error event saying its upstream stalled (code 408, 502 or 504, or a message naming an idle or upstream timeout) before any word, refusal or tool-call piece reached the reader and with no usage charged, the OpenRouter adapter makes the same request once more, and the second outcome is the call's; a failure on the second ask fails the call as nisaba#20 has it. Never after anything was delivered (it would come twice), never after a stop was asked (nisaba#22), never for any other error. A failed call with nothing charged records nothing, so only the answering ask reaches the ledger. Reasoning tokens are read as a sign the upstream is alive and are never passed on or kept as words; OpenRouter's keep-alive comments are counted but are not data. The retry is a warning line, and a failed stream carries its upstream's liveness (the provider OpenRouter named, whether any data or reasoning came and when, how long the call ran, whether it was the retry), which the turn-failure line shows beside its reason (brain#54). Never content.

## #6 Initial vs target

Initial (P1, this slice): #1, with budget lines, metered calls and
streaming through the port, the ledger read and set through the API.
Target: platform tokens at the markup, key rotation as a resident-facing
event, insurance policies and buckets (spec §6.11), the ledger in the
records export once its shape is decided (#9).

## #7 Depends on

Boundary deps, as `lib/oneiroi/nisaba.ex` declares them: agathos-daimon, gaia.

The platform (the kernel); identity for the witness's key; the resident
system for the witness of a resident.

## #8 Nanshe, the insurance floor

Sumerian, NAHN-sheh.

> "She is concerned for the orphan and concerned for the widow... she is a mother for the orphan; Nanshe, a carer for the widow, who always finds advice for the debt-slave; the lady who gives protection for refugees. She seeks out a place for the weak." — The Hymn to Nanshe, lines 20–31, ETCSL 4.14.1 (Oxford)

Nanshe is the Sumerian goddess of the marshes and of justice for the people nobody else stands for. Her hymn places her yearly judgment of humankind with Nisaba recording. (ETCSL's text spells her name "Nance.")

The insurance floor — the safety net no resident can be without — is named for the protector of the people with the least: the one who seeks out a place for the weak. Insurance is the annual weighing with compassion in it; her hymn wrote the standard.

Built (P2, slice 5) as `Oneiroi.Nisaba.Insurance`: the buckets and the floor policy (#16), applied by the subscription (#15, #17, #18).
