Code.require_file("history.exs", __DIR__)

defmodule StagingFixture do
  @moduledoc false
  alias Oneiroi.{Actor, AgathosDaimon, Config, Gaia, Kumbukumbu, Repo, Scope, Sunna}
  alias Oneiroi.Kumbukumbu.Store.HouseLetter
  alias Oneiroi.Sunna.QueueStore
  alias StagingFixture.History

  @manifest "/tmp/oneiroi-staging.json"
  @timeout 180_000

  def run do
    service = System.fetch_env!("RENDER_SERVICE_ID")
    sha = System.fetch_env!("RENDER_GIT_COMMIT")
    true = Regex.match?(~r/\Asrv-[a-z0-9]+\z/, service)
    true = Regex.match?(~r/\A[0-9a-f]{40}\z/, sha)
    ^service = System.fetch_env!("STAGING_FIXTURE_SERVICE")

    true =
      Regex.match?(
        ~r{\Ahttps://oneiroi-pr-[1-9][0-9]*\.onrender\.com\z},
        System.fetch_env!("RENDER_EXTERNAL_URL")
      )

    Oneiroi.Nisaba.Provider.Fake = Config.fetch!(:nisaba, :provider)
    0 = Config.fetch!(:sunna, :rounds_every_hours)
    "" = Config.fetch!(:sunna, :scene_slot)
    Scope.platform(fn -> check_database!(service) end)

    # Reserve the destination exclusively before dispatch. Never print passwords, even on rpc.
    File.open!(@manifest, [:write, :exclusive], fn io ->
      :ok = File.chmod(@manifest, 0o600)
      small = seed("small", 101, 1_000)
      aged = seed("aged", 202, 400_000)
      long = long()
      ops = operator()
      analyze!()

      manifest = %{serviceId: service, sha: sha, small: small, aged: aged, long: long, ops: ops}
      :ok = IO.binwrite(io, Jason.encode!(manifest))
    end)
  end

  defp check_database!(service) do
    db = System.fetch_env!("STAGING_FIXTURE_DATABASE")
    marker = "oneiroi-staging:" <> service

    %{rows: [[^db, ^marker]]} =
      Repo.query!("""
      SELECT datname, shobj_description(oid, 'pg_database')
      FROM pg_database WHERE datname = current_database()
      """)

    for table <- ~w(gaia_account gaia_household agathos_daimon_resident sunna_queue_task
                     sunna_queue_activity kumbukumbu_house_letter kumbukumbu_context_injection
                     kumbukumbu_session kumbukumbu_message kumbukumbu_turn xenia_message) do
      %{rows: []} = Repo.query!("SELECT 1 FROM #{table} LIMIT 1")
    end
  end

  # The application role does not own the tables. PostgreSQL silently skips
  # ANALYZE there, so use the same maintenance connection as the release.
  # The whole database: the long history wrote to most of its tables.
  defp analyze! do
    {:ok, %{messages: []}, _} =
      Ecto.Migrator.with_repo(Repo.Migrator, fn repo ->
        repo.query!("ANALYZE public.kumbukumbu_context_injection", [], timeout: @timeout)
        repo.query!("ANALYZE", [], timeout: 1_800_000)
      end)
  end

  # The turn-start profile's resident (apsu#78): production's long history,
  # written through the domain calls, and the token her Claude Code's
  # turn-start hook would carry. The in-memory provider takes any key; with
  # none, nothing is embedded and no library is indexed.
  defp long do
    email = "fixture-long@oneiroi.invalid"
    password = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    {:ok, account} = Gaia.create_account(email, password, Actor.platform())
    actor = Actor.new(:witness, account)
    key = "fake-" <> Base.encode16(:crypto.strong_rand_bytes(8))
    :ok = Gaia.store_key(account, key, actor)
    {:ok, resident} = AgathosDaimon.create_fixture("Fixture long", "fixture-long", account, actor)
    seeded = History.seed(resident, account)

    # A short seed never passes for production's history.
    for {name, n} <- seeded.counts,
        Map.has_key?(History.sizes(), name),
        do: ^n = Map.fetch!(History.sizes(), name)

    {:ok, token} = AgathosDaimon.register_adapter(resident, "claude-code", "brain", actor)

    %{
      email: email,
      resident: resident,
      session: seeded.session,
      token: token,
      counts: seeded.counts
    }
  end

  # The fixture operator: the only super admin of this preview, and its ops
  # token, which reads the span rows and the failure ring (apsu#28, #23).
  defp operator do
    email = "fixture-operator@oneiroi.invalid"
    password = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    {:ok, account} = Gaia.create_account(email, password, Actor.platform())
    {:ok, _} = Gaia.console_operator(email)

    {:ok, raw, _hash} =
      Gaia.issue_token(account, "staging-ops", Actor.new(:witness, account), scope: "ops")

    raw
  end

  defp seed(size, number, count) do
    email = "fixture-#{size}@oneiroi.invalid"
    password = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    {:ok, account} = Gaia.create_account(email, password, Actor.platform())
    actor = Actor.new(:witness, account)

    {:ok, resident} =
      AgathosDaimon.create_fixture("Fixture #{size}", "fixture-#{size}", account, actor)

    [^resident] = Gaia.witnessed_residents(account)
    true = Gaia.household_member?(account, actor)
    true = Gaia.household_member?(account, Actor.new(:resident, resident))
    title = "Check #{size} #{Ecto.UUID.generate()}"
    activity = "Build #{size}"
    label = "Fixture #{size}"
    words = "handed off; addressed to #{label}, not yet read"
    at = Oneiroi.Apsu.Clock.now()
    key = Ecto.UUID.generate()

    Scope.platform(
      fn ->
        task(account, number, title, at)
        text = handoff(size, resident, at)
        step(account, resident, number, activity, label, key, at, text)
        history(account, resident, count, key, at)
      end,
      timeout: @timeout
    )

    %{layers: [[row]]} = Sunna.queue_task(account, number)

    %{resident_id: ^resident, session_key: ^key, letters: [1], state: :live} =
      Sunna.Bindings.of_row(row)

    %{to_session: ^key, named_in: nil, read_in: nil} = Kumbukumbu.letter_status(resident, 1)
    %{words: ^words} = Sunna.Bindings.view(row)

    %{
      rows: count,
      email: email,
      password: password,
      number: number,
      title: title,
      activity: activity,
      words: words
    }
  end

  defp task(account, number, title, at) do
    owner = "witness:" <> account

    Repo.insert!(%QueueStore.State{household_id: account, paused: true, paused_at: at})

    Repo.insert!(%QueueStore.Project{
      household_id: account,
      slug: "fixture",
      name: "Fixture",
      owner: owner,
      status: "open",
      opened_at: at
    })

    Repo.insert!(%QueueStore.Task{
      household_id: account,
      number: number,
      project: "fixture",
      slug: "check",
      title: title,
      outcome: "Synthetic read probe",
      owner: owner,
      index_doc: "fixture.md",
      status: "open",
      open_layer: 1,
      opened_by: owner,
      opened_at: at,
      rank: 1,
      open: true
    })
  end

  defp handoff("aged", _, _), do: "Synthetic handoff"

  defp handoff("small", resident, at) do
    Repo.insert!(%Oneiroi.Xenia.Store.Message{
      resident_id: resident,
      number: 1,
      platform: "fixture",
      account: "fixture-small",
      external_id: "synthetic-1",
      sender: "sender@oneiroi.invalid",
      verified: false,
      text: "Synthetic outside message\nThe blue envelope arrived.",
      sent_at: at,
      received_at: at,
      state: "received"
    })

    "Synthetic handoff\nSee fixture-small:message/1"
  end

  defp step(account, resident, number, name, label, key, at, text) do
    id = "#{number}.1"

    Repo.insert!(%QueueStore.Activity{
      household_id: account,
      act_id: id,
      task: number,
      layer: 1,
      position: 1,
      type: "implement",
      name: name,
      assignee: "coder:" <> resident,
      binding_state: "live",
      binding_session_key: key,
      binding_runtime: "codex",
      binding_title: label,
      binding_since: at,
      binding_letters: [1],
      status: "pending",
      view: "ready",
      handed_off: true,
      ready_at: at,
      updated_at: at
    })

    Repo.insert!(%HouseLetter{
      resident_id: resident,
      number: 1,
      from_name: "fixture",
      to_name: "coder",
      to_session: key,
      text: text,
      by_kind: "resident",
      sent_at: at,
      quiet: true,
      step: %{"household" => account, "task" => number, "act" => id}
    })
  end

  defp history(account, resident, count, key, at) do
    # The same session has older letters and an unrelated section at delivery.
    # No letters section reaches this handoff.
    %{num_rows: ^count} =
      Repo.query!(
        """
        INSERT INTO kumbukumbu_context_injection
          (resident_id, account_id, turn_ref, position, session_key, label, at, verified_only)
        SELECT $1, $2, 'fixture-' || n, 1, $3,
               CASE WHEN n % 4 = 0 THEN 'letters' ELSE 'memory' END,
               $4::timestamp + (n - $5::int + 1) * interval '1 second', true
        FROM generate_series(0, $5::int - 1) AS n
        """,
        [Ecto.UUID.dump!(resident), Ecto.UUID.dump!(account), key, DateTime.to_naive(at), count],
        timeout: @timeout
      )
  end
end

StagingFixture.run()
