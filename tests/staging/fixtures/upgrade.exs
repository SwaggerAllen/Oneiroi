# The upgrade rehearsal (apsu#78): a production build on a disposable
# local database, never a deployed one. `before` runs on the previous
# release's checkout and seeds the long-history resident, divided down
# by the given divisor (the workflow's is ten), through the domain
# calls, then waits for every job the seed queued, so the library
# is indexed as production's is. The candidate's migrations then run on
# their own, timed by the caller, as the image's start runs them.
# `after` runs on the candidate's checkout: the first writes a deploy
# meets, then turn starts, then the jobs they and the migrations queued,
# while the node's memory, the pool's waits and the failure ring are
# watched. It writes one bounded JSON report: counts, timings and kinds,
# never a word of the fixture or a credential.
import Plug.Conn
import Plug.Test

defmodule StagingFixture.Upgrade do
  @moduledoc false
  alias Oneiroi.{Actor, AgathosDaimon, Config, Gaia, Kumbukumbu, Repo, Scope, Seshat}
  alias StagingFixture.History

  @turns 10
  @settle_ms 1_800_000

  # A production build answers only on a disposable local database with
  # the in-memory provider: never a deployed service, never a real key.
  def guard! do
    :prod = Mix.env()
    "1" = System.fetch_env!("STAGING_UPGRADE")
    nil = System.get_env("RENDER_SERVICE_ID")

    %URI{host: host, path: "/oneiroi_upgrade_" <> _} =
      URI.parse(System.fetch_env!("DATABASE_URL"))

    true = host in ["localhost", "127.0.0.1"]
    Oneiroi.Nisaba.Provider.Fake = Config.fetch!(:nisaba, :provider)
    0 = Config.fetch!(:sunna, :rounds_every_hours)
    "" = Config.fetch!(:sunna, :scene_slot)
  end

  def before(path, divisor) do
    email = "fixture-upgrade@oneiroi.invalid"
    password = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    {:ok, account} = Gaia.create_account(email, password, Actor.platform())
    witness = Actor.new(:witness, account)

    # The in-memory provider takes any key; without one no call is metered
    # and the library is never indexed, as no witness's would be.
    :ok = store_key(account, witness)

    {:ok, resident} =
      AgathosDaimon.create_fixture("Fixture upgrade", "fixture-upgrade", account, witness)

    seeded = History.seed(resident, account, History.scaled(divisor))
    {:ok, token} = AgathosDaimon.register_adapter(resident, "claude-code", "brain", witness)
    {settle_ms, left} = :timer.tc(&settle/0, :millisecond)

    state = %{
      account: account,
      resident: resident,
      session: seeded.session,
      token: token,
      divisor: divisor,
      counts: seeded.counts,
      embed_tokens: embedded(resident),
      seed_jobs: %{ms: settle_ms, left: left}
    }

    File.write!(path, Jason.encode!(state))
    File.chmod!(path, 0o600)
  end

  defp store_key(account, witness),
    do: Gaia.store_key(account, "fake-" <> Base.encode16(:crypto.strong_rand_bytes(8)), witness)

  def after_(path) do
    state = path |> File.read!() |> Jason.decode!()
    %{"resident" => resident, "account" => account, "session" => key} = state
    me = Actor.new(:resident, resident)
    witness = Actor.new(:witness, account)
    started = DateTime.utc_now()
    baseline = :erlang.memory(:total)
    watch = watch()

    writes =
      for {name, write} <- writes(resident, key, me, witness), do: step(name, resident, write)

    turns = turns(resident, key, state["token"])
    before = embedded(resident)
    {settle_ms, left} = :timer.tc(&settle/0, :millisecond)
    db = stop(watch)

    ring =
      for row <- Oneiroi.Apsu.Ops.failures(), DateTime.compare(row.at, started) != :lt do
        row
        |> Map.take([:level, :component, :error_kind, :error_site])
        |> Map.merge(%{
          memory_watch: String.starts_with?(row.message || "", "memory watch"),
          pool: pool?(row)
        })
      end

    %{
      divisor: state["divisor"],
      counts: state["counts"],
      seed: %{embed_tokens: state["embed_tokens"], jobs: state["seed_jobs"]},
      writes: writes,
      turns: turns,
      jobs: %{ms: settle_ms, left: left, embed_tokens: embedded(resident) - before},
      memory: %{baseline_mb: mb(baseline), peak_mb: mb(db.peak)},
      db: %{max_queue_ms: db.queue_ms, max_query_ms: db.query_ms},
      ring: ring
    }
  end

  defp writes(resident, key, me, witness) do
    text = History.words({:upgrade, 1}, 6_000)

    [
      {"document_edit",
       fn -> Seshat.write(resident, History.document(1), "# Changed\n\n" <> text, me) end},
      {"document_new",
       fn -> Seshat.write(resident, "writing/upgrade-new.md", "# New\n\n" <> text, me) end},
      {"journal",
       fn -> Seshat.journal_add(resident, nil, "note", History.words({:upgrade, 2}, 400), me) end},
      {"digest", fn -> digest(resident, key, witness) end},
      {"bookmark",
       fn ->
         attrs = %{
           session_key: key,
           anchor_ref: History.ref(key, 1),
           line: "Upgrade",
           summary: "upgrade"
         }

         Kumbukumbu.add_bookmark(resident, attrs, me)
       end}
    ]
  end

  defp digest(resident, key, witness) do
    item = %{"title" => "Upgrade", "summary" => History.words({:upgrade, 3}, 200)}

    with {:ok, number, _} <- Seshat.ask_digest(resident, key, witness),
         do: Seshat.answer_digest(resident, number, %{"items" => [item]}, witness)
  end

  # A write's own time, outcome and the embedding tokens metered while it
  # ran: a write that re-embeds what it did not change shows here.
  defp step(name, resident, write) do
    before = embedded(resident)

    {ms, result} =
      :timer.tc(
        fn ->
          try do
            write.()
          rescue
            _ -> :raised
          end
        end,
        :millisecond
      )

    %{name: name, ms: ms, ok: match?({:ok, _}, result), embed_tokens: embedded(resident) - before}
  end

  defp embedded(resident) do
    Scope.resident(resident, fn ->
      %{rows: [[n]]} =
        Repo.query!(
          "SELECT coalesce(sum(prompt_tokens), 0)::bigint FROM nisaba_usage WHERE purpose = 'embeddings'"
        )

      n
    end)
  end

  # In order, stopping at the first that fails: one past the hook's
  # bound says what the rest would.
  defp turns(resident, key, token) do
    Enum.reduce_while(1..@turns, [], fn i, done ->
      %{status: status} = row = turn(resident, key, token, i)
      if status in 200..299, do: {:cont, [row | done]}, else: {:halt, [row | done]}
    end)
    |> Enum.reverse()
  end

  # A request that raises is what the adapter would have seen as a 500.
  defp turn(resident, key, token, i) do
    body = Jason.encode!(%{session_key: key, text: History.words({:ask, i}, 300)})

    {ms, status} =
      :timer.tc(
        fn ->
          try do
            conn(:post, "/v1/residents/#{resident}/turn-start", body)
            |> put_req_header("content-type", "application/json")
            |> put_req_header("authorization", "Bearer " <> token)
            |> OneiroiWeb.Endpoint.call([])
            |> Map.fetch!(:status)
          rescue
            _ -> 500
          catch
            :exit, _ -> 500
          end
        end,
        :millisecond
      )

    %{status: status, ms: ms}
  end

  # Until no job is waiting, due or running, for five quiet seconds, or
  # the bound passes: the jobs still left.
  defp settle(deadline \\ nil, quiet \\ 0) do
    deadline = deadline || System.monotonic_time(:millisecond) + @settle_ms
    left = pending()

    cond do
      left == 0 and quiet >= 5 -> 0
      System.monotonic_time(:millisecond) > deadline -> left
      true -> Process.sleep(1_000) && settle(deadline, if(left == 0, do: quiet + 1, else: 0))
    end
  end

  defp pending do
    Scope.platform(fn ->
      %{rows: [[n]]} =
        Repo.query!("""
        SELECT count(*) FROM oban_jobs
        WHERE state IN ('available', 'executing', 'retryable')
           OR (state = 'scheduled' AND scheduled_at <= now() + interval '1 minute')
        """)

      n
    end)
  end

  # A pool or checkout failure, by its kind, its site or its message.
  defp pool?(row),
    do:
      Enum.any?(
        [row.error_kind, row.error_site, row.message],
        &(is_binary(&1) and &1 =~ ~r/DBConnection|connection not available|checkout|pool/i)
      )

  # The node's peak memory, sampled every 100 ms, and the longest pool
  # wait and query any Repo query reported.
  defp watch do
    :ets.new(:upgrade_watch, [:named_table, :public])
    :ets.insert(:upgrade_watch, [{:queue, 0}, {:query, 0}])

    :telemetry.attach(
      "upgrade-watch",
      [:oneiroi, :apsu, :repo, :query],
      fn _event, measurements, _meta, _config ->
        record(:queue, measurements[:queue_time])
        record(:query, measurements[:total_time])
      end,
      nil
    )

    spawn_link(fn -> sample(:erlang.memory(:total)) end)
  end

  defp record(_key, nil), do: :ok

  defp record(key, native) do
    ms = System.convert_time_unit(native, :native, :millisecond)
    [{^key, old}] = :ets.lookup(:upgrade_watch, key)
    if ms > old, do: :ets.insert(:upgrade_watch, {key, ms})
    :ok
  end

  defp sample(peak) do
    receive do
      {:stop, from} -> send(from, {:peak, peak})
    after
      100 -> sample(max(peak, :erlang.memory(:total)))
    end
  end

  defp stop(sampler) do
    send(sampler, {:stop, self()})
    peak = receive do: ({:peak, peak} -> peak)
    :telemetry.detach("upgrade-watch")
    [{:queue, queue}] = :ets.lookup(:upgrade_watch, :queue)
    [{:query, query}] = :ets.lookup(:upgrade_watch, :query)
    %{peak: peak, queue_ms: queue, query_ms: query}
  end

  defp mb(bytes), do: div(bytes, 1_048_576)
end

Code.require_file("history.exs", __DIR__)
StagingFixture.Upgrade.guard!()

case System.argv() do
  ["before", path | rest] ->
    StagingFixture.Upgrade.before(path, String.to_integer(List.first(rest) || "10"))

  ["after", path, out] ->
    File.write!(out, Jason.encode!(StagingFixture.Upgrade.after_(path)))
end
