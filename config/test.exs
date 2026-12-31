import Config

# The suite reads its values from the static seed below (conventions §9:
# no test reads the environment through the config layer), through
# `Oneiroi.Test.ConfigSource`, which adds the one exception: `DATABASE_URL`,
# built at boot from `PGUSER`, `PGPASSWORD`, `PGHOST` and `PGDATABASE`
# (apsu#59). It is not in the seed: `Oneiroi.Boot` compiles the seed in,
# so a database named here would make every change of database a build.
# Every declared value is loaded at boot whether or not a test exercises it.

# Her model on a rehearsal run on OpenRouter (janus#27); the fake's
# otherwise, an empty value included.
rehearse_model =
  case System.get_env("REHEARSE_CHAT_MODEL") do
    model when model in [nil, ""] -> "fake/model"
    model -> model
  end

# Activity plugins only the suite has, read by `Oneiroi.Sunna.Rules.Plugins`
# at compile time; production names none (sunna/queue#43): the gates'
# fixtures (`Oneiroi.Sunna.Rules.Plugins.TestFixtures`), a unit with
# preconditions, settings and holders the built-ins have none of
# (`Oneiroi.Test.ActivityPlugins`), and the runs' plugin, its manifests
# resolving by their own verbs (sunna/work#9, #10; sunna/queue#35 to #40).
config :oneiroi, Oneiroi.Sunna.Rules.Plugins,
  sources: [
    Oneiroi.Sunna.Rules.Plugins.TestFixtures,
    Oneiroi.Test.ActivityPlugins,
    Oneiroi.Test.RunsPlugin
  ]

config :oneiroi,
       :config_source,
       {Oneiroi.Test.ConfigSource,
        %{
          "APSU_HTTP_PORT" => "4002",
          # Not localhost, on purpose: the contract test proves the Origin
          # check reads this value and not the listener's name, and a
          # localhost value could not tell the two apart. That is how
          # production shipped answering as localhost with a green suite.
          "RENDER_EXTERNAL_URL" => "https://oneiroi.test",
          "APSU_SECRET_KEY_BASE" =>
            "test-secret-key-base-test-secret-key-base-test-secret-key-base-64",
          "APSU_VAULT_KEY" => "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
          # The sandbox checks out a connection per async test process, and
          # the projectors fold on them, so the pools are sized for the
          # suite (24 cases at once), not for the deployment.
          "APSU_POOL_SIZE" => "40",
          "APSU_EVENT_STORE_POOL_SIZE" => "10",
          "APSU_CLOCK" => "fake",
          # Derived state's memory layer off for the suite (apsu#79), so a
          # held copy can never hide a missing fold; its own tests turn
          # it on through configure/1.
          "APSU_DERIVED_CACHE_BYTES" => "0",
          # Rounds are drawn from the resident's id, which every test mints
          # anew, so a tick in any test could land on one: off for the
          # suite, and the rounds' own tests pass their window (sunna#29).
          "SUNNA_ROUNDS_EVERY_HOURS" => "0",
          # The bedtime scene pass (sunna#34) off for the suite, so the
          # free-time tests run their slots inline; its own tests set it.
          "SUNNA_SCENE_SLOT" => "",
          # The in-memory provider: no test crosses the network (conventions §9).
          # The succession's rehearsal alone (janus#27), a cadence never a
          # gate, may run on OpenRouter: its workflow sets REHEARSE_PROVIDER
          # and the model, and `mix test` never does.
          "NISABA_PROVIDER" =>
            if(System.get_env("REHEARSE_PROVIDER") == "openrouter",
              do: "openrouter",
              else: "fake"
            ),
          "BRAIN_CHAT_MODEL" => rehearse_model,
          "BRAIN_DRAFT_MODEL" => rehearse_model,
          # Low enough for one captured turn to cross it, high enough that
          # no other brain test (at most two turns, four messages) does.
          "BRAIN_COMPACT_AFTER_MESSAGES" => "8",
          # Compaction is off in production (brain#60); the suite keeps it on
          # so the compaction tests hold, and the truncation tests turn it off.
          "BRAIN_COMPACTION" => "on",
          # The runner's board is swept by hand under the suite, on the
          # test's own clock (brain#157).
          "BRAIN_RUNNER_SWEEP_MS" => "0",
          # The suite's starts are not the platform's (gaia#21).
          "GAIA_RECORD_BOOTS" => "off",
          # Small enough that one identity file near its 64,000-byte bound
          # trips the capacity alarm, large enough that no other test does.
          "BRAIN_CONTEXT_TOKENS" => "16000",
          # The judge answers from the same fake, under a model of its own
          # so a script can tell the judge's call from the resident's; the
          # live-check bound is short so a timed-out check is a quick test.
          "EUNOMIA_JUDGE_MODEL" => "fake/judge",
          # The in-memory push service, and a VAPID key minted for the
          # suite alone (gaia#15); production's is GAIA_VAPID_PRIVATE_KEY.
          "GAIA_PUSH_CLIENT" => "fake",
          "BRAIN_PULLS_CLIENT" => "fake",
          "XENIA_SUBSTACK_CLIENT" => "fake",
          # The in-memory payment provider, and a webhook secret for the
          # suite alone (nisaba#23).
          "NISABA_BILLING_CLIENT" => "fake",
          # The in-memory repositories' server, on (sima-qian#55).
          "SIMA_QIAN_GITEA_CLIENT" => "fake",
          # The in-memory remote check (sima-qian#65): no GitHub in test.
          "SIMA_QIAN_REMOTE_CHECK_CLIENT" => "fake",
          # Every repository on the records disk, in test (sima-qian#57).
          "SIMA_QIAN_REPOS" => "local",
          "NISABA_STRIPE_WEBHOOK_SECRET" => "whsec_test_suite",
          "SIMA_QIAN_GITEA_WEBHOOK_SECRET" => "gitea_test_suite",
          "GAIA_VAPID_PRIVATE_KEY" => "PqvkdKHPz6XqjjvJw34EwXC230cSVIj4OGJPDEWp9x8",
          "EUNOMIA_LIVE_CHECK_MS" => "300",
          "SIMA_QIAN_ROOT" => "tmp/sima_qian_test",
          # The fork's pause between batches (sima-qian#71, #81) is the
          # deployment's; the suite copies without waiting.
          "SIMA_QIAN_TRANSPLANT_PAUSE_MS" => "0",
          "SIMA_QIAN_FORK_PAUSE_MS" => "0",
          # Forks are held in production until the copy is redesigned
          # (janus#34); the suite makes them.
          "JANUS_FORKS" => "on",
          # Two chunks a request, so any index of three chunks or more is
          # batched and the order of the batches' vectors is tested.
          "SESHAT_EMBED_BATCH_INPUTS" => "2",
          # Two days of citations is enough to see the fork refuse and then allow.
          "ETHOS_PROMOTION_CONFIRMATIONS" => "2",
          # The suite imports from local bare repositories as file URLs;
          # a bare path stays refused, which is the guard under test.
          "SIMA_QIAN_IMPORT_SCHEMES" => "https,file",
          # The suite's one investigator account, created by the governance tests.
          "GLITNIR_INVESTIGATORS" => "investigator@example.org"
        }}

# The endpoint process runs (Phoenix.ConnTest needs it) and binds no socket.
config :oneiroi, serve: false

# The sandbox pool is a harness switch, not a connection parameter.
config :oneiroi, Oneiroi.Repo, pool: Ecto.Adapters.SQL.Sandbox

# Oban in manual testing mode: no queues run; jobs assert via Oban.Testing.
config :oneiroi, Oban, testing: :manual

# A write's index run is made at its request under the suite
# (seshat/library#5): the files written before the job assert on search
# right after a write. A test of the queued run opts out per process.
config :oneiroi, Oneiroi.Seshat.Library.IndexWorker, inline: true

config :logger, level: :warning

# An `{:error, _}` leaving an export without a site raises under the
# suite, so a path a test exercises cannot ship one
# (`Oneiroi.Component.API.returned/3`); elsewhere it is a warning.
config :oneiroi_daedalus, unsited_errors: :raise

# A test changes a setting for itself and the processes working for it
# (`Oneiroi.DataCase.configure/1`, conventions §17), never for the tests
# running beside it.
config :oneiroi_daedalus, config_overrides: true

# The facades' test-only exports (`defexport ..., test: true`,
# daedalus#16) exist in this build alone; a production caller fails to
# compile everywhere else.
config :oneiroi_daedalus, test_exports: true

config :phoenix, :plug_init_mode, :runtime

# Snapshots every few events under the suite (sunna#123, agathos-daimon#68),
# so every queue, resident and conversation test writes them and an aggregate restarted mid-test loads through one.
config :oneiroi, Oneiroi.Commanded,
  snapshotting: %{
    Oneiroi.Sunna.Queue.Household => [snapshot_every: 3, snapshot_version: 10],
    Oneiroi.Sunna.Queue.Task => [snapshot_every: 3, snapshot_version: 4],
    Oneiroi.Nisaba.Ledger => [snapshot_every: 3, snapshot_version: 1],
    Oneiroi.AgathosDaimon.Resident => [snapshot_every: 3, snapshot_version: 1],
    Oneiroi.Seshat.HouseFiles => [snapshot_every: 3, snapshot_version: 2],
    Oneiroi.Kumbukumbu.Conversation => [snapshot_every: 3, snapshot_version: 1],
    Oneiroi.Kumbukumbu.TraversalLog => [snapshot_every: 3, snapshot_version: 1]
  }

# Every event carries its dispatching test's pids, an async test's
# dispatch folds its strong subscriptions itself, and every other fold
# lands on that test's sandboxed connection (`Oneiroi.SandboxCallers`,
# conventions §17, apsu#47), so a test that drives them can run async.
# Off for a day (2026-12-02) after the shared subscriptions stalled on CI;
# on again since their checkpoints are batched (apsu#50).
config :oneiroi, :sandbox_callers, true

# Each subscription writes its checkpoint every 50 events, or once 50 ms
# pass without one, not after every event (apsu#50): forty-eight
# subscriptions each committing a row for every event the async tests
# wrote held the event store's pool, and every strong dispatch queued
# behind them. Production keeps the library's own, after every event.
config :oneiroi, :subscription_opts, checkpoint_threshold: 50, checkpoint_after: 50

# A command's bound on its aggregate under the suite (apsu#48), set when
# the subscriptions lagged behind the async phase on CI and a strong
# handler's own dispatch waited on a busy aggregate past five seconds.
# It bounds the aggregate alone: the wait for the strong subscriptions is
# Commanded's consistency timeout, five seconds, untouched (apsu#50).
# Production keeps Commanded's own.
config :oneiroi, :dispatch_timeout, 30_000

# Kvasir runs its prefetch inline under the suite (kvasir#34); the
# queued path is not under test.
config :oneiroi, kvasir_inline_prefetch: true

# No component pools under the suite (kvasir#17): its sandbox is one
# transaction a test, so a component takes its role on the test's own
# connection instead.
config :oneiroi, kvasir_pools: false
