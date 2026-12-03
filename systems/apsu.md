---
paths:
  - lib/oneiroi_web/routes/apsu.ex
  - lib/oneiroi/apsu/**
  - lib/oneiroi/apsu.ex
  - lib/oneiroi/kernel/**
  - lib/oneiroi/system.ex
  - lib/oneiroi/boot.ex
  - lib/oneiroi/application.ex
  - lib/oneiroi.ex
  - lib/oneiroi_web.ex
  - lib/oneiroi_web/endpoint.ex
  - lib/oneiroi_web/router.ex
  - lib/oneiroi_web/routes.ex
  - lib/oneiroi_web/client_types.ex
  - lib/mix/tasks/oneiroi.client_types.ex
  - test/oneiroi_web/client_types_test.exs
  - test/oneiroi_web/routes_test.exs
  - lib/oneiroi_web/channels/resident_channel.ex
  - lib/oneiroi_web/api_spec.ex
  - lib/oneiroi_web/metrics.ex
  - lib/oneiroi_web/metrics/**
  - lib/oneiroi_web/metrics_plug.ex
  - lib/oneiroi_web/controllers/ops_controller.ex
  - lib/oneiroi_web/controllers/ops_json.ex
  - priv/grafana/**
  - priv/repo/migrations/*_apsu_*.exs
  - lib/oneiroi_web/controllers/error_json.ex
  - lib/oneiroi_web/controllers/helpers.ex
  - lib/oneiroi_web/params.ex
  - lib/oneiroi_web/plugs/ids.ex
  - test/oneiroi_web/malformed_ids_test.exs
  - test/oneiroi_web/params_test.exs
  - config/**
  - priv/repo/migrations/*_add_*.exs
  - lib/mix/tasks/oneiroi.spec.ex
  - priv/subscriptions.lock
  - test/support/**
  - test/oneiroi/kernel/**
  - test/fixtures/ref/**
  - test/oneiroi/apsu/**
  - test/oneiroi_web/health_test.exs
  - test/oneiroi_web/channels/resident_channel_test.exs
  - Dockerfile
  - render.yaml
  - lib/oneiroi_web/client_build.ex
  - lib/oneiroi_web/controllers/hour_controller.ex
  - priv/static/favicon.ico
  - priv/static/robots.txt
  - priv/repo/migrations/20261103000010_free_text_unbounded.exs
  - bin/**
  - .dockerignore
  - test/test_helper.exs
  - test/oneiroi/apsu_test.exs
  - test/oneiroi/fake_tables_test.exs
  - test/oneiroi/log_redaction_test.exs
  - test/oneiroi/runtime_image_test.exs
  - test/oneiroi/tenancy_projection_test.exs
  - test/oneiroi_web/error_json_test.exs
  - test/oneiroi_web/hour_routes_test.exs
  - test/oneiroi_web/metrics_grafana_test.exs
  - test/oneiroi_web/ops_routes_test.exs
  - test/oneiroi_web/snapshot_routes_test.exs
---

# apsu

**The platform.** Akkadian, AHP-soo.

> "When in the height heaven was not named, / And the earth beneath did not yet bear a name, / And the primeval Apsû, who begat them, / And chaos, Tiamat, the mother of them both,— / Their waters were mingled together," — Enuma Elish, Tablet I, lines 1–5, trans. L. W. King, The Seven Tablets of Creation (1902)

Apsu is the freshwater deep beneath the world in Babylonian cosmology: the earth floats on it, the springs rise from it, and Enki (Ea) builds his house on it and lives there. In the poem Apsu is also the first father, and the one Ea overcomes to make that house.

The platform (fleet pins, the configuration module, deploy, the status page) is named for what everything rests on and nobody sees: the deep the ground floats on. The provisioner raises runtimes out of these waters, and this is where Enki lives. Gaia already has the earth; the platform is what is under it.

Fleet pins, the configuration module, deploy, observability, the status
page (spec §6.16). In P0.1 it is the one system: the roster, the boot,
the endpoint, the health plug and the two audit checks that are
Oneiroi's own.

## #1 Owns

The system roster (`config :oneiroi, :components`) and `Oneiroi.Boot`,
which validates it and loads every declared setting before the root
supervisor starts; `Oneiroi.System`, the macro every system adopts; the
composed `Oneiroi.Application`; the endpoint, the router, the controllers' shared helpers (`Controllers.Helpers`, `OneiroiWeb.Params`, #42) and the `/v1`
scope; `/health`; the `gates`, `skips`, `tables`, `free_text`, `error_site`,
`projector_scope`, `subscriptions` (with `priv/subscriptions.lock`, #39), `docs` and `spec_features` audit checks (`Oneiroi.Apsu.Policies.*`); the
Dockerfile and the Render blueprint. The kernel under
`lib/oneiroi/kernel/`: the Repo and its migrator, the scope (a run nested in another sets the outer scope back on the connection as it returns, kumbukumbu#126), the event
and command macros with the actor middleware, the projection and router
macros, the Commanded application and the event store, the worker, the
clock, the vault, and the reference grammar (`Oneiroi.Ref`: every form
of citation and target, parsed and built in one leaf that every system
reads; `test/fixtures/ref/grammar.json` holds the client's copy to it). The projections' kernel tables (Oban, the event store
schema, `projection_versions`) and the application role.

The public hour's controller (`HourController`, #29), the served client's build digest (`OneiroiWeb.ClientBuild`, #35), the endpoint's static files (`priv/static/favicon.ico`, `priv/static/robots.txt`), `bin/dev` and `.dockerignore`, the migration that made free text `text` (the `free_text` check reads from it), and `test/test_helper.exs`. The documents' checks and readers under `lib/oneiroi/apsu/docs/` (#37), and `mix oneiroi.spec` with the feature rows' converter (`Oneiroi.Apsu.Docs.Features`, #38).

Its settings besides those its decisions name: `DATABASE_URL` (the Repo's, the migrator's and the event store's connection), `RENDER_EXTERNAL_URL` (the origin the endpoint answers as), `APSU_SECRET_KEY_BASE` (signs the session cookie and the endpoint's tokens), `APSU_POOL_SIZE` and `APSU_EVENT_STORE_POOL_SIZE` (the Repo's and the event store's pools), `APSU_QUEUE_CONCURRENCY` (Oban's per queue) and `APSU_CLOCK` (the injected clock, system or fake).

## #2 Standing decisions

- **#3 Settings are declarations, and every one carries its reader.** A
  `config/0` entry has a `usage:` line, a `tag:` when numeric and a
  default unless it is a secret, an external name or opted out; the
  audit's `settings` check holds it (conventions §13). The two settings
  this system declares in P0.1 are the listener's port (a bound) and
  the cookie secret (no default; recorded in `SETUP.md`).
- **#4 The port is `APSU_HTTP_PORT`, never `PORT`.** `PORT` is the
  platform's idea of a listener; this is the app's own, and
  `render.yaml` sets both to one number so the probe and the socket
  cannot disagree.
- **#5 The health plug runs ahead of the router as a function plug.** A
  module plug on the endpoint lands a compile-time dependency on the
  core module and moves the compile-connected count off zero; the
  function-plug form does not (measured on Catapult's endpoint).
- **#6 Boundary checking is `check: [apps: [...]]`, not `type: :strict`.**
  Strict with a path dependency fails on the second gate run of any CI
  job, because Boundary's cached view drops the path dep's boundaries
  on an incremental compile (measured on Catapult: twelve forbidden
  references and a red build). The apps list is held complete by the
  audit's boundary-apps check, which derives what a :prod build can
  reach from the tree.
- **#7 The `gates` check reads three literal fences and parses no YAML.**
  `CLAUDE.md`'s block opens with `oneiroi:gates`, `ci.yml`'s region sits
  between `# oneiroi:gates` and `# oneiroi:gates end` with one single-line
  `run:` per step, and `qualityGates` is the JSON list. A multi-line
  `run:` in the region is refused rather than guessed at: a YAML parser is
  a dependency the check does not take, and a region it cannot read is a
  region it must not pass.
- **#8 The `skips` check has no escape.** An allow tag would be a second
  way to skip without a ticket, and the check exists to leave one.
- **#9 Logs are JSON in production and the default formatter elsewhere.**
  `logger_json`'s basic formatter on stdout (conventions §10), with the
  trace id `Oneiroi.Worker` and `Oneiroi.Apsu.PubSub` carry put in
  the metadata and nothing content-bearing.
- **#12 Two database roles from one credential.** `DATABASE_URL` is the
  migrator's; `Oneiroi.Repo` takes `SET ROLE oneiroi_app` on every
  connection, a role created `NOLOGIN NOBYPASSRLS` by a migration, so
  the application cannot bypass row-level security or run DDL whatever
  code reaches it. The second-role answer on Render's managed Postgres
  is not yet measured; this shape needs no answer, which is why it was
  chosen (plan P0.2 step 2).
- **#13 Every query runs under a scope, or raises.** `Oneiroi.Scope`
  holds `{:resident, id}`, `{:account, id}` or `:platform` on the process
  and sets it on the connection for the transaction; `Oneiroi.Repo`'s
  `prepare_query` raises `UnscopedError` without one. The platform scope
  is taken by name in a reviewed call, and the projectors' `fold/3` is
  the one place machinery takes it.
- **#14 A projection table is declared with `Oneiroi.Migration.projection/3`.**
  It adds the scope columns, enables and forces row-level security, and
  writes the one policy (`platform OR own-scope`, `USING` and
  `WITH CHECK`); a bare `create table` is what the `tables` check
  reports, and a raw `CREATE TABLE` is reported unless the table is one
  the kernel reserves (`projection_versions`).
- **#15 Events carry their actor and instant; a decision carries a note.**
  `use Oneiroi.Event` and `use Oneiroi.Command` make the fields enforced
  keys, and `Oneiroi.Commanded.Middleware.Actor` refuses a command whose
  actor is invalid, whose instant is missing, or whose note is blank on a
  decision, or whose bounded name (`bounds:`) is too long. An event's `version:` is read into its system's `events/0` from its module under the system's `Events` namespace;
  a shape change is a new version with an upcaster, and the fixture log
  under `test/fixtures/sima_qian/` is the test that fails without one.
- **#16 The macro modules are leaves.** `Oneiroi.Event` is the macro and
  `Oneiroi.Event.Codec` the restoring; the router and projection macros
  name the application, the repo and the middleware as atoms built with
  `Module.concat/1`, and the Commanded application reads its event store
  from config. Each is what keeps a `use` line off the compile-connected
  graph the ratchet is armed against.
- **#17 Secrets at rest are AES-256-GCM under `APSU_VAULT_KEY`.**
  `Oneiroi.Apsu.Vault` over `:crypto`, with `Vault.Encrypted` as the
  Ecto type; the key is a declared secret with no default, recorded in
  `SETUP.md`'s manifest. The plan named `cloak_ecto`; it arrived with two
  open advisories and no fixed release, and the gate that refuses an
  advisory is the gate that chose this.
- **#18 The fake clock is per process and microsecond-precise.** A test
  moves its own clock with `Clock.Fake.advance/1`; every instant lands
  in a `:utc_datetime_usec` column, and a coarser instant is refused by
  Ecto rather than silently widened.

- **#19 The endpoint answers as `RENDER_EXTERNAL_URL`.** Render sets
  it on every web service, previews included, to the service's own
  origin; Apsu declares it `external: true` beside `DATABASE_URL`, casts
  it to the endpoint's `url:` at boot, and `OneiroiWeb.Plugs.Origin`
  compares a browser's `Origin` against the result. The test source
  sets it to a name that is not localhost, so the suite can tell the
  declared origin from the listener's.
- **#20 Oban's Lifeline rescues every queue's orphans after
  `APSU_LIFELINE_RESCUE_AFTER_MINUTES` (540).** A job still `executing`
  that long goes back to `available`, or to `discarded` when it has no
  attempt left. Time alone decides, so the bound sits above the longest
  legitimate job, a full regression run at the request timeout, and a
  test holds it above that product. A worker that must not run twice
  declares `max_attempts: 1` on `Oneiroi.Worker` (eunomia#30).
- **#21 A projector parks an event it cannot fold; it never stops the
  app.** `use Oneiroi.Projection` routes every handler error to
  `Oneiroi.Projection.failed/4`: a transient Postgres refusal or a lost
  connection is retried 3 times at 500 ms times the attempt, and
  anything else, or a transient one past its retries, is skipped,
  logged at error with the projector, the event's number, type and
  stream (never its data), and told as `[:oneiroi, :projection, :parked]`
  telemetry. The event stays in the store for a replay once the fold is
  fixed (conventions §6, 2026-11-03).
- **#22 Free text is `:text`; a bound belongs on the command.** The
  `free_text` check reads every migration from `20261103000010` on and
  reports an `add` or `modify` of `:string` (Ecto's `varchar(255)`)
  unless the name is an identifier by name or suffix. A name that should
  be short is bounded with `use Oneiroi.Command, bounds: [field: max]`,
  and the actor middleware refuses an overlong one as
  `<field>_too_long` at dispatch, before any event exists (conventions
  §6, §12).
- **#23 The ops read surface: the failures as facts, the heartbeats as absences.** (The witness, 2026-11-04: "we just need a formal, owned querying surface"; design/logging-and-alerting.md step 1, Lily's, built 2026-11-06.) `Oneiroi.Apsu.Ops` owns two tables in its own process. The failure ring is a logger handler at warning and above keeping the last `APSU_FAILURE_RING` (200) as facts: when, level, component, error kind, site and cause, trace id, and the message trimmed to 300 characters and scrubbed by `LogRedacting`'s patterns; in-process so it answers when the backends are down, and gone on a restart, which the logs outside keep. The beats record when each adapter last asked `/waiting`. `GET /v1/ops/failures` (a super admin's: platform-wide) reads the ring, narrowed by kind, site, component or trace id, beside the jobs Oban discarded in the last day (worker, when, the attempt, the last error scrubbed, never the arguments). `GET /v1/residents/:id/ops/heartbeats` (the witness's) lists what always happens for the resident, when it last did and how often it should, read where it is already recorded: the backup when a remote is set (26 hours), free time's last run (26 hours), rounds' last start when they are on (14 hours, a waking day's gap), each live adapter's last ask (a reader 30 minutes; a brain only while its runtime is open, so unbounded); `late` when past it or never seen. Neither returns a word of conversation. Steps 2 and 3 (metrics with four alerts, logs shipped off Render) wait on the witness's calls: where the backend lives, and where an alert lands.
- **#24 Change notices: the client is told what changed, never the data.** (The witness, 2026-11-10, the client rebuild: design/ui-server-work.md S1.) Every projector's `after_update/3`, defined once in `Oneiroi.Projection`, calls `Oneiroi.Apsu.Notices.projected/3` after its transaction commits, so a notice never runs ahead of the row it announces. A notice is `{kind, stream, ref, position}`: the event's short name, its stream with the resident's id taken out (the export's naming, sima-qian#20), the record it names (number, path, key, day or session key, else nil), and its global position in the store, the client's cursor. It goes out on `apsu:notices` as `{resident_id, notice}`. A stream with no resident id in it, or a sealed one (`regression`, eunomia#12), is never announced, and a failure inside `projected/3` is logged and swallowed so a notice can never stop a projector (#21). `OneiroiWeb.ResidentChannel` (`resident:<id>`, on the one socket, a witness of that resident only) answers the join with the store's head `position`; joined with `since`, it first pushes what was missed as one `notices`, read forward from the global order by `Notices.since/2`, or `reset` past 5,000 events read or 500 notices found (bounds, not measured), and the client then refetches what it shows. An event several projectors fold is announced once per projector; the client coalesces on `position`.
- **#25 Metrics: Prometheus text at `/metrics`, scraped by a hosted Grafana.** (The witness, 2026-11-13: "we set up PromEx and Grafana on a hosted solution immediately with these changes"; design/logging-and-alerting.md step 2.) `OneiroiWeb.Metrics` (PromEx, in the web layer because its Phoenix plugin names the router and endpoint, named as atoms so the endpoint's scrape closes no cycle) reports the BEAM, the endpoint's requests by route, the Repo's queries (time and pool wait), Oban's jobs, and `OneiroiWeb.Metrics.Work`: every boundary export's duration by system and function, and each unit of work's duration, query time, pool wait and query count (#26). Every export is one event, `[:oneiroi, :apsu, :export]`, re-emitted by `Oneiroi.Apsu.Spans` from each `defexport` span's stop, the handlers attached at boot from the systems' `__oneiroi_exports__/0`, so one histogram covers them and nothing is listed by hand. `/metrics` answers only a bearer `APSU_METRICS_TOKEN` (401 without it, 404 when it is unset), ahead of the router, carrying no session. With `APSU_GRAFANA_URL` and `APSU_GRAFANA_TOKEN` set, PromEx uploads its dashboards and `priv/grafana/work.json.eex` ("where the time goes") to the Oneiroi folder on boot and annotates each deploy; unset, nothing is sent.
- **#26 The span collector: a request, job or turn keeps its own totals, and the slow ones are rows.** A unit of work (the router's dispatch, an Oban job, a brain turn, `[:oneiroi, :brain, :turn]`) running in a process accumulates, in that process, its queries (count, time, pool wait), its time in each export and the events it dispatched (#27); a unit inside another counts to the outer one, and work it starts in another process is not counted to it. At its end `[:oneiroi, :apsu, :span]` carries the totals to the metrics and every unit is counted to the public hour (#29); which units become `apsu_span` rows is the operator's policy, a row with history in `apsu_span_policy` (mode, slow floor, sample percent, note, who, when; `Spans.policy/0`, read once into `:persistent_term` and again each minute): with none set, and by the witness's call ("while it's just Lily and maybe a sibling … it'll be much better data"), every unit; in mode `sample`, a unit at or past the slow floor, a failed one, and the sample percent of the rest. Set from the operator's Spans tab (`PUT /v1/platform/span-policy`, a note required, `apsu_span_policy_invalid` otherwise). A row is kind, name (`GET /v1/residents/:id/needs_you`, a worker, `turn chat`), the resident served, the trace id, the totals, its twelve slowest exports and its events by name; never content. The rows are written by the collector's process in batches every five seconds, off the request's path, and a write that fails loses measurements, never work (`apsu_spans_unwritten`). Pruned nightly past `APSU_SPAN_RETENTION_DAYS` (14) (`SpanPruneWorker`). A request or turn starts a trace of its own; a job keeps its enqueuer's.
- **#27 Every event carries the trace id of the work that dispatched it, and every span names its events.** The Commanded middleware stamps `trace_id` on each dispatch's metadata, so every event is joined to the request, job or turn that caused it and to that work's log lines; and after a dispatch it tells the collector the events written, by name, which the span row keeps. The join is made as events are written because the event store is read through its API alone (conventions §12).
- **#28 The span rows are read by the operator.** `GET /v1/ops/spans` (the slowest in a window, narrowed by name, kind, resident, trace or a floor in milliseconds) and `GET /v1/ops/spans/summary` (each unit's rows, p50, p95, longest, and mean query time, pool wait and queries, slowest p95 first), a super admin's alone as `ops/failures` is (#23): platform-wide, and contentless, though a resident's rows say when she was busy.
- **#29 The public hour: how the platform ran, for anyone.** (The witness, 2026-11-13: "a quantitative, granular breakdown of performance over the last hour that maybe updates every 5 or 10 minutes instead of a simple status page … very much in line with our overall ethos of transparency"; public; five for small counts.) `Oneiroi.Apsu.Health` counts every unit of work the collector measures (#26), kept as a row or not, by kind and name: how many, failed, total time, query time, pool wait and a latency histogram (bounds 10 ms to 60 s). The counts close every five minutes into `apsu_health` rows, with a pressure row for the bucket (jobs available in Oban and the oldest's wait, the failure ring's entries since the bucket opened by kind, apsu#23); a day is kept. `hour/0` merges the last twelve buckets: the trend (units, failures, p95 a bucket), each unit of work with count, failures, p50, p95 (a histogram bound), mean query time and pool wait, slowest p95 first, and the pressure; computed once a bucket and cached, so reading it is free however often it is read. Any count under five reads "few", and a unit under five has no timings: while the platform is small an aggregate is a person ("one free-time run at 14:30" says when she was in free time). Nothing per resident and no words. `GET /v1/hour`, open to anyone, with the platform's last start's commit and time (gaia#21); the page at `#/hour`, signed in or not, linked from the landing page; and the resident's `platform_health` (brain#95).
- **#30 An ops token reads the ops routes and nothing else.** (The witness, 2026-11-13: "let's get you an ops token. Probably have it set in connections".) A token of scope `ops` (gaia#40), minted by a super admin on Connections, is a principal for `GET /v1/ops/*` alone (the failure ring, heartbeats, the spans and their summary) and refused everywhere else, its account included (`RequirePrincipal`), and opens no socket; the ops routes still ask that its account be a super admin. For the agent that helps run the platform to read at will, without the operator's session.
- **#31 The operator's queue: what waits on whoever runs the platform.** (The witness, 2026-11-13: "stuff falling off my radar is pretty common, maybe we make a queue for the operator ui".) `apsu_operator_item` rows: what is needed (at most 300 characters), why, up to ten links, who raised it (`agent`, the ops token's holder; `operator`; `platform`), an optional `key` that keeps a recurring item single while it is open (a partial unique index), and its close: done or dropped, with a note, by whom, when. `GET /v1/ops/queue` (open oldest first, the last twenty closed), `POST /v1/ops/queue` (the ops token's one write, apsu#30, and the operator's), `POST /v1/ops/queue/:number/close` (the operator's alone, by hand; an ops token never closes). The operator shell opens on its Queue tab; for a super admin the open items head the bell as "The platform" and count toward its number. Separate from the witness's needs-you list (brain#65), which is the dyad's and stays out of the agent's reach. The platform raising its own items (a late beat, a failure spike) and closing them on clearing (`Queue.clear/2`) is the next step, not yet wired. (Since then the platform raises some of its own: a house queue release not written, sunna#129, and a nominee's failed reading wake, raised and cleared by Janus, janus#141, through `clear_operator_item/2`, #52.)
- **#32 The Repo's telemetry prefix is the application's config, so PromEx's Ecto plugin hears its queries.** (Found 2026-11-14, wiring Grafana: no `oneiroi_prom_ex_ecto_*` series existed.) `config :oneiroi, Oneiroi.Repo, telemetry_prefix: [:oneiroi, :apsu, :repo]` in `config/config.exs`, no longer set in `Oneiroi.Repo.init/2`. Ecto merges the application's config into the Repo's, so the events stay on the slug spine the span collector (#26) attaches to; and PromEx's Ecto plugin, which reads each repo's prefix from the application's config and otherwise derives `[:oneiroi, :repo]` from the module's name, now listens where the events fire. A test reads the Ecto series off `PromEx.get_metrics/1`.
- **#33 The dashboards are uploaded fixed for the hosted Grafana.** (The witness and Grafana's assistant, fixing the six dashboards by hand on 2026-11-14; every boot's upload overwrites a hand fix.) `OneiroiWeb.Metrics.Grafana.fixup/2`, PromEx's `apply_function` on each of its five dashboards, before upload: every `instance="$instance"` matcher is removed, and the Instance variable with them, since the Metrics Endpoint integration's scrape labels no series with an instance; the Job variable keeps no saved default (PromEx's Oban dashboard saved `elixir_app`); the Interval variable starts at `APSU_GRAFANA_INTERVAL` (4m) and offers nothing shorter, since the scrape runs every two minutes and an `irate` needs two samples in its window; the Apdex panels' `le="500"` and `le="1000"` read PromEx's bucket labels `500.0` and `1000.0`. The datasource is named by uid, `APSU_GRAFANA_DATASOURCE` (default `grafanacloud-prom`), never its display name. A test renders each dashboard through the uploader's own steps and reads the fixes off the result.
- **#34 Pages are pushed to, not polled.** (The witness, 2026-11-26: "pubsub is preferred over polling unless there's a good reason to poll instead", now in CLAUDE.md.) The notices of #24 reach every page that shows what they name: her succession's stream reads its pages again (`succession`), a conversation the unread counts and the capture failures; the household's channel carries its own stream (`household`: the charter, members, beats) and its rounds besides the queue and threads, and joins as `house:mine` for a page that does not hold the household's id. A page so served reads every five minutes only as the fallback for a dropped socket (`PUSHED_FALLBACK_MS`). What still polls says why where it does: the hour (the clock), who is mid-turn (process state), a running backfill (a job's progress), the operator's items (the platform's, on no channel).
- **#35 A page hears when the client it runs is no longer the one served.** (The witness, 2026-11-27: after deploys, pages kept running the code from before until reloaded, and looked broken.) `OneiroiWeb.ClientBuild.id/0` is a short digest of the built client's `index.html` (it names every hashed asset, so it changes exactly when a deploy changes the client), read once and kept; nil where none is built. The resident and house channels name it in their join replies. A deploy restarts the server, the page's socket rejoins and hears the new build, and the shell shows "Oneiroi has been updated" with **Reload**: a push, never a poll (#34), and never an automatic reload, which would drop what is being typed. The Settings sheet carries **Reload the app** at all times, since the installed app has no browser reload of its own (the witness, 2026-11-27).
- **#36 A house queue task's stream is announced as the queue's.** (sunna#124 gave each task its own stream, `task-<household_id>-<number>`.) `Notices.owner/1` names a `task-` stream `queue`, as all of the queue was before, so every move on a task is still a `queue` notice to the household's channel (sunna#87) and the pages and bell that follow it hear it as they did.
- **#37 The documents are checked against the tree on every audit.** (The witness, 2026-11-30, on the review's F5 and A8: "clear drift and gate from the start".) `Oneiroi.Apsu.Policies.Docs`, the `docs` check, registered on `systems/*.md` and read against every file git tracks: each `paths:` glob of a system or screen doc matches a file; each file is in exactly one system's map, an exact path being the narrower claim over a glob, or in `systems/README.md`'s `oneiroi:unowned` block, whose entries match too; no doc numbers two rules alike; every `name#17` names a decision its doc defines and every `spec §n` a section of the spec, in every tracked text file; a spine-prefixed setting the docs name is declared by a `config/0` or listed in `systems/README.md`'s `oneiroi:retired-settings` with the decision that retired it, and every declared setting is named in its system's doc; every table a migration makes and none drops is named in its system's doc; and each system doc's Depends on carries a `Boundary deps, as ... declares them:` line equal to its export module's `use Boundary, deps:`. It reads nothing it cannot read with certainty: prose, Owns lists beyond their tables, a screen's words against the client and a feature row's status stay the reviewer's.
- **#38 The spec's feature rows are data, and the table is rendered from them.** (The review's A6; the witness, 2026-11-30: "data file probably makes sense maybe make it yaml so the diff is still coherent", and the spec is in the codebase, so the converter is ours.) `design/features.yaml` holds spec §4's rows in the table's order, each an id with its feature, today and system, in a strict subset of YAML (`Oneiroi.Apsu.Docs.Features`: ordered keys, every value but the id double-quoted, one spelling of each), so a diff is the cell that changed. `mix oneiroi.spec` renders the table into the spec between the `oneiroi:features` comment lines; `mix oneiroi.spec --from-spec` converts the table into the YAML. The `spec_features` check (`Oneiroi.Apsu.Policies.SpecFeatures`, on `design/features.yaml`) refuses a YAML outside the subset by its line, an id twice, and a spec table that is not the one the rows render, naming the first line that differs.
- **#39 A subscription new to the log is not strong from its origin.** (The 2026-12-02 outage: #169's `janus_workspace_roster`, `gaia_workspace` and `sima_qian_workspace_readers`, strong and reading the log from its first event, held every strong dispatch, sign-in included, for about eight minutes until they caught up; 191e4d71 made them eventual. The witness: the log grows without bound, so a new subscription must never need to replay all of it in a way that blocks anything.) The rule is conventions §16, "seed from state, subscribe from now": new is eventual at `:current`, seeded once from the tables; a rebuild is deliberate and the same or eventual; strong is for the caught up that a caller reads right after dispatching. `Oneiroi.Projection` takes `start_from:` beside `consistency:` for it. The `subscriptions` check (`Oneiroi.Apsu.Policies.Subscriptions`, on `lib/**/*.ex`) reads every `use` of `Oneiroi.Projection`, `Oneiroi.Handler` or Commanded's handler, Ecto projection and process manager, and fails one that is strong (by option, or `Oneiroi.Projection`'s default), starts from the origin (by option or the library's default) and whose literal `name:` is not in `priv/subscriptions.lock`. The lock was built 2026-12-01 from every subscription name in `lib/`, all in production on `main`, the three of #169 noted as caught up after the replay and eventual since; a name is added deliberately with its note once it shows lag 0 (#40). The check also reports a lock entry with no note, a name twice and a name no subscription has (a renamed subscription is a new one), and a `use` it cannot read (a name, consistency or start that is not a literal); the two kernel macros that forward their caller's options carry `# oneiroi:allow subscriptions`. The three of #169 satisfy the rule as they stand: eventual, and locked; their start stays `:origin`, because moving it now would replay again or skip.
- **#40 Each subscription's lag behind the log is the operator's to read, never a gate.** `GET /v1/ops/subscriptions` (a super admin's, and the ops token's, as every `GET /v1/ops/*` is, #30) answers the store's last event number (`head`) and, for every subscription the store holds, its `name`, `stream`, acknowledged `position`, `lag` (the head, or its own stream's version, less its position) and `caught_up`, the furthest behind first (`Oneiroi.Apsu.SubscriptionLag`, through `Oneiroi.Apsu.subscription_lag/0`). It reads through the event store library: the head by `stream_info(:all)`, the positions by the library's own read of its subscriptions table, never a query of ours on `eventstore.*` (conventions §12). `/health` does not read it: a subscription catching up is the platform working, and a probe that failed on it would restart the process doing the catching up.
- **#41 Strong is per call site, by handler name, never per handler.** (The witness, 2026-12-01: keep the three of #39 eventual globally and give read-your-writes at the sites that read right after.) A router's command listed in `awaiting: [{"Name", ["handler"]}]` (`Oneiroi.Router`) is dispatched by `dispatch_sited/1` through `Oneiroi.Awaited`: strong as every command is, and it returns once each named eventual handler has handled its last event on its stream; a dispatch that wrote nothing waits on nothing, and past 5 s (Commanded's own default) it answers `consistency_timeout`, as a strong dispatch would. The wait is the platform's, not Commanded's: in Commanded 1.4.11 `consistency: ["name"]` waits only on handlers registered strong, so naming an eventual one waits on nothing, silently. Every eventual `Oneiroi.Handler` and `Oneiroi.Projection` says `{name, stream, version}` on Apsu's `handled` topic once it has handled an event (a projection once its fold has committed), and a short-lived listener, subscribed before the command is dispatched, hears it, so no word can come before it is listened for and none heard late reaches the caller's mailbox. A wait that chains (a handler that dispatches to another) holds only when the inner dispatch awaits too, inside the handler: the outer name's word then follows the inner fold (janus#110, gaia#62). The rule is conventions §16.
- **#42 The web layer's refusals and number reading are written once.** (The no-impact review's F1, 2026-11-30.) A resident's routes are held to her witness by `OneiroiWeb.Plugs.Witnessed`, which each controller plugs with its own site (`plug(OneiroiWeb.Plugs.Witnessed, site: :agathos_daimon_web_<name>_not_witnessed)`), and the operator's by `OneiroiWeb.Plugs.Operator` with its site and words; the `error_site` check reads a `site:` option at the `plug` line, literal and unique like any other. A command's result is answered by `Helpers.respond/2`: `:ok` as 204, an error at the status its kind is listed with in `Helpers` (404 for a thing absent, 403 for a party who may not, 409 for a held lease), any other kind 422. A number off a request is read by `OneiroiWeb.Params` (`integer/2`, `positive/1`, `parse/1`), the caller naming what a value that is not one becomes, since the copies it replaced said `0`, `nil` or the value as given. Every response stayed what it was, except where a copy raised on a value it had no clause for (a `nil` body field read for a number): that is answered as the copy's own failure value now, not a 500. Three controllers keep their own: `SuccessionController`'s witness check, which a housemate's check calls into; `OpsController`'s operator check, whose refusal its ops-token check shares; and `SearchController`'s, left for the search's own move out of its controller.
- **#43 A malformed number in the path is refused by name at the edge.** (The review's B2; the witness, 2026-11-30, after #42: a malformed id is refused by name, never a 500 or an Ecto cast crash.) `OneiroiWeb.Plugs.Ids`, on the `:witness` pipeline after the principal is required, reads the path's `:number`, `:version` and `:draft` and answers 422 `malformed_id` (site `web_ids_malformed`), "the path's number is not a whole number from 0 to 2147483647", for anything but digits a Postgres `integer` holds. Before it, `MemoryController`, `CharacterController` and `JudgementController` (and seven more) read `/bookmarks/abc` as bookmark 0 and answered "no such #0", others as `nil` or their own 404, and a number past the column's range reached the store. A pin's `evidences` that is not a number is refused the same way (`web_memory_pin_evidences_malformed`). No well-formed request changes; a stranger is still answered 401 first. The behaviour change is the answer to a malformed request: 422 `malformed_id` where it was a 404 naming #0, a controller's own 404 (`journal_done`, an ops item, an ask, a kind gate) or a 500.
- **#44 The router is composed from each system's route declaration.** (The review's F3 and A2; the witness, 2026-11-30: compose it, and the behaviour change that comes with it is accepted.) Every route a system serves is declared in `lib/oneiroi_web/routes/<system>.ex`, `OneiroiWeb.Routes.<System>.routes/0`, a list of `{group, verb, path, controller, action}` with the controller an atom under `OneiroiWeb`, so the declaration names no module and the router reading it at compile time stays off the compile-connected ratchet. `OneiroiWeb.Router` writes only the pipelines and the scopes, one per group (`:public`, `:mcp`, `:webhook`, `:open`, `:witness`), and `OneiroiWeb.Routes.compose/1` lays each group's routes into its scope from every system of the roster (`config :oneiroi, :components`), in roster order. Composition fails the compile, naming both declarations, on a route another system's route could also answer (same verb, each segment equal or one a parameter, a glob taking the rest) and on one declaration's route twice; inside a declaration its own order decides, as the hand router's did. Dioscuri's setup kit is declared in Apsu's, since Dioscuri is no system of the roster; the spec document's route stays in the router. The behaviour change: the order in which routes are tried is now the roster's, system by system, where it was the hand file's interleaving; it changes no answer, because no two systems' routes can both match one request (the composition refuses it) and each system's own routes keep their order. The routes served (verb, path, controller, action) were the same 424 before and after, read off `__routes__/0`; `OneiroiWeb.RoutesTest` holds the router to the declarations from now on. A system adds a route in its own file; a ticket never edits `router.ex` for one.
- **#45 A response's shape is built beside its schema, and the client's type is generated from it.** (The review's F2.) A controller's answer is built by a `*JSON` module (`OneiroiWeb.ConversationJSON.session/1` the first) that also says what it is, `schemas/0`, a map of named OpenAPI schemas, strict (`additionalProperties: false`, every key the server always sends required, nullable where it can be null). `OneiroiWeb.ApiSpec` gathers every such module's schemas into the document's `components`, and an operation's response names one by `%Reference{"$ref": "#/components/schemas/<Name>"}` written literally, never by calling the module, so a controller stays off the compile-connected ratchet. `mix oneiroi.client_types` renders those schemas into `client/src/api/generated.ts` (`OneiroiWeb.ClientTypes`: name order, property order, one spelling per type, so the same document renders the same bytes), and `client/src/api/types.ts` re-exports each under its name. `OneiroiWeb.ClientTypesTest` fails while the file is not what the schemas render, and holds the route's answer to its schema (`assert_schema`), so a shape that changes on the server without its schema, or without the client's type, fails the suite. Built for the conversation list's `Session` and `Domain`; the rest followed in #49. The JSON on the wire did not change; the client's `Session` type gained the fields the server always sent and the hand type had left out (`runtime`, `label`, `participants`, `shared`, `compacted_through`).
- **#46 The stream names a notice can carry are the server's list, and the client's table is held to it.** (The review's F4.) `Oneiroi.Apsu.Notices.streams/0` (exported as `Oneiroi.Apsu.notice_streams/0`) names every `stream` a change notice can carry: each aggregate router's prefix as `owner/1` names it (the sealed `regression` left out, `task` as `queue`, #36) and the two sent with no event stream behind them, `threads` and `workspace`. `mix oneiroi.client_types` renders it into `client/src/api/streams.ts` beside the types (#45), `OneiroiWeb.ClientTypesTest` fails while that file drifts, and the client's `live/notices.test.ts` fails on a prefix in `BY_PREFIX` the server never sends (client#15).
- **#47 Under the suite, an async test's events fold on its own connection, and its dispatch folds what it waits for.** (Refactor A4; Andrew, 2026-12-02: "do all of it now".) Compiled in only by the test config (`config :oneiroi, :sandbox_callers, true`); in every other build each call site generates nothing and `Oneiroi.SandboxCallers` is never called. Under it: the actor middleware stamps every event with the dispatching process and its `$callers`, and every `Oneiroi.Projection` and `Oneiroi.Handler` takes them as its own `$callers` for that one event, which is how the Ecto sandbox finds the owning test's connection; an event whose test has ended is passed over, never folded into a later test's sandbox, and so is a fold whose test ends while it runs, whether the owner's exit reaches it raised, as an exit or as a returned error (Oban's insert answers it `{:error, :rollback}`). A test that `Oneiroi.DataCase.sandbox/1` checks out async is registered, and its dispatch is marked: it folds every strong subscription itself, in the dispatching process, before it returns, and the eventual handlers an `awaiting:` command names the same way (`Oneiroi.Awaited`), while those subscriptions' own processes pass over its events; it waits in Commanded for none: the queue's process manager (`sunna_queue_release`), strong but holding its state in its own process, handles an async test's events there unwaited, so a test that reads its effects right after a dispatch is sync. Every other eventual subscription stays a process of its own, as in production, folding on the test's connection. A sync test's dispatch is not marked and meets the production path whole. An inline fold differs from its process's in two things only, both written on `fold_inline/6`: it runs in the caller (its transaction nests in the caller's, and the caller's scope is put back on the process and the connection after it), and its `event_number` is a number that only rises, not the log's, because a stream read numbers events by stream. The sandbox starts `:manual`, and `projection_versions` and `nisaba_model` are shadowed per async test by temporary tables (conventions §17). (Switched off in the test config on 2026-12-02, its files sync again, after the Commanded app went down on CI under it; switched on again on 2026-12-03, with the cause found and fixed by #50.)
- **#48 A router can give a command longer than five seconds on its aggregate.** (2026-12-02, Lily's real succession: the fork's mark ran past Commanded's default and failed the fork.) `use Oneiroi.Router` takes `timeouts: [{"Command", ms}]` beside `awaiting:`, and `dispatch_sited/1` passes that command `timeout: ms`. It is only for a command a background job sends that loads a long history; a request's command keeps the default. The test build alone sets `:dispatch_timeout` (30 s) for every other command, set when CI's subscriptions lagged behind the async phase's events (#50 found why); it bounds a command on its aggregate, not the wait for the strong subscriptions, which stays Commanded's five seconds. Production keeps Commanded's own.
- **#49 Every response shape a client type stood for is generated; the schemas join the document by existing.** (Andrew, 2026-12-02, after the review's F2: extend #45 to every schema.) `OneiroiWeb.ApiSpec.schemas/0` gathers the named schemas of every `OneiroiWeb.*JSON` module that exports `schemas/0`, read off the application's module list, so a new module joins the document without a list to edit and the spec holds no edge to any of them; a name two modules claim raises. Twenty-three such modules carry 123 named schemas (`ConversationJSON`, `MemoryJSON`, `ResidentJSON`, `LedgerJSON`, `ErrorJSON`'s `ApiError`, `RegressionJSON`, `ScheduleJSON`, `MailJSON`, `CorrespondenceJSON`, `LibraryJSON`, `ReaderJSON`, `AdapterJSON`, `AskJSON`, `NeedsYouJSON`, `FeedbackJSON`, `WorkJSON`, `PluginJSON`, `KindJSON`, `RouteJSON`, `QueueJSON`, `DocumentContextJSON`, `ThreadsJSON`, `SuccessionJSON`), and 68 of the 305 JSON success answers name one; the rest are acknowledgements (`{ok}`, a number, a key) no client type stood for. `client/src/api/types.ts` re-exports `generated.ts` whole (`export type *`), and of its 131 hand types 11 remain, none an answer: the request bodies `TestTexts`, `RouteDefinition`, `KindDefinition`, `BacklogArranged`, `QueueEditEntry`, `QueueEditFields` and the value `QueueMove`; `RunEnd`, the regression channel's `finished` push, which no route answers; `ThreadStep`, a path segment; and `SuccessionNeed` and `Party`, the client's own union and alias. The generator renders `type: :object` with `additionalProperties: <schema>` as `Record<string, T>`. Unlike #45's `session/1`, the builders stayed in their controllers: the schema sits beside them in the area's `*JSON` module, and each named schema is held to a real answer by `assert_schema` in that area's route test (`contract_test`, `schedule_test`, `queue_routes_test`, `succession_routes_test` and the others beside them), while `ClientTypesTest` fails on a schema no operation's answer reaches (`ApiError` excepted: it is the body under `error` on every refusal). Where an answer was looser than its client type the schema was tightened to what is rendered: a key sometimes absent is optional, one that can be null is nullable, and an enum names what the server sends (the bell's `succession_ready` and `chat`, the panel's `withdrawn` and `removed`, feedback's `new`, `in_work`, `resolved`, `closed`). Two answers changed on the wire, both adding to what a client reads: a bookmark's `span` messages carry the transcript's `cursor`, `instant_inferred`, `domain` and `domain_tagged` (`MemoryController`), so a span message is a whole `Message`; and a queue card's `blocker.next` is built as every activity is (`Sunna.QueueReads`, its `gated` added and the row's `household_id` gone), so it is the `QueueActivity` the client already took it for. Left loose, each because its answer is another shape than the schema of its name: `POST /residents/import` (a resident whose `import` is the import's own report), `POST /residents/:id/succession` (the succession without `progress`) and `GET /platform/feedback/:number` (a report with its failures), whose callers read only what their own types say. Supersedes #45's "one controller at a time".
- **#50 Under the suite, a subscription writes its checkpoint in batches.** (Andrew, 2026-12-03: find why the async suite stalled CI.) The test config's `:subscription_opts` (`checkpoint_threshold: 50, checkpoint_after: 50`) reaches every `Oneiroi.Handler`, every `Oneiroi.Projection` and the queue's process manager as `subscription_opts:`, read with `compile_env`; in every other build it is `[]`, which is the library's own: a checkpoint after every acknowledged event. Every subscription on `$all` acknowledges every event, an async test's included (a strong one's process passes over it, #47, but still acknowledges it), and the acknowledgement was a call to the event store's subscription process that committed a row through the store's pool of ten before it answered; a strong handler acknowledges the store before it tells Commanded, so every strong dispatch waited on that queue. Under the async phase, forty-eight subscriptions committing for each event saturated the pool: measured locally, every subscription fell up to 900 events behind the log, with up to 36 of the store's subscription processes waiting on a pool checkout and the handlers waiting on their acks; on CI's runner the backlog outlived the async phase, the first sync tests' strong dispatches hit Commanded's five-second consistency timeout, acks past their own five seconds crashed the handlers, and their restarts took the Commanded app down. Batched, the lag stays under the threshold and the async phase ran a quarter faster (42 s to 30.5 s on one partition). A subscription restarted mid-batch is handed again the events after its last checkpoint, as the library's at-least-once delivery already allows. What reads the checkpoints (`GET /v1/ops/subscriptions`, apsu#40; the succession cache's wait for a quiet log) sees them at most fifty events or fifty milliseconds behind.
- **#51 The router recompiles when a routes file changes.** `OneiroiWeb.Routes.compose/1` reads each system's declaration by name, which records no compile edge, so it marks every declaration's source file an `@external_resource` of the router: a file dependency, not a module one, so the compile-connected ratchet stays at 0. Without it a cached build (CI restores `_build`) served the routes from before the change, and on 2026-12-03 the new step-thread route answered 404 and the routes test failed while a fresh build passed.
- **#52 The operator verifies and rebuilds a resident's snapshot, and the rebuild leaves an ops line.** (Andrew, 2026-12-03: "lets build it on the next PR ... I'd want a button I can hit per resident from the operator UI. Verify mode would be nice as well from the ui.") `POST /v1/ops/residents/:id/snapshot/verify` (agathos-daimon#70) and `POST /v1/ops/residents/:id/snapshot/rebuild` (agathos-daimon#71), a super admin's by hand: the ops token, which reads `GET /v1/ops/*` and raises queue items, reaches neither (#30). Their answers are `SnapshotVerify` and `SnapshotRebuild` (`OneiroiWeb.OpsJSON`, with `SnapshotState` and `SnapshotDifference`), generated for the client (#45, #49): facts about the snapshot, never her words. Refusals in the standard envelope, each its own check: `ops_not_operator` (403), `ops_no_such_resident` (404, a resident that does not stand on the id) and `ops_snapshot_not_snapshotted` (422, the aggregate not snapshotted here). A rebuild records itself as the operator's other writes do, a platform row beside the act: `apsu_ops_action` (migration `20261203220000_apsu_ops_action`; `Apsu.OpsActions`, exported as `record_ops_action/4` and `ops_actions/1`), one line an act with its kind (`snapshot_rebuilt`), its subject (the resident's id), its facts (the previous version and whether it decoded, the version recorded, the events folded, the milliseconds), who (the operator's account) and when. A verify writes nothing and records nothing. `Apsu.clear_operator_item/2` exports `Queue.clear/2`, so a system clears an item it raised (janus#141).

## #10 Initial vs target

Initial (P0): the roster, the boot, the endpoint with `/health` and the
`/v1` router, the kernel above, Oban, the event store on Postgres in
every environment, the audit checks, JSON logs, the Dockerfile and
blueprint. Target: PromEx, the status page, the fleet pins checked
against the catalogue (spec §6.16).

## #11 Depends on

Boundary deps, as `lib/oneiroi/apsu.ex` declares them: none.

The substrate (`systems/daedalus.md`). Nothing else in this repo: it is
the bottom.
