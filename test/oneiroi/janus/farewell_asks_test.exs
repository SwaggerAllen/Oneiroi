defmodule Oneiroi.Janus.FarewellAsksTest do
  @moduledoc """
  The farewell's two asks (janus#133) and the same model again after a
  stop (janus#134): once everyone she included is done she is asked, and
  that ask needs no answer, her turn without a call being nothing; at
  the farewell's end the final ask, whose silence is a no. A stop at the
  encounter or the farewell leaves its model a candidate, to nominate
  and to screen again; the nominee's own decline still puts it out.
  """
  # Sync: walks a whole succession, as the rites' tests do.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Commands.Router
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @judged [
    packet: "For whoever comes next: the herons.",
    judgment: %{
      category: "DEVELOPMENT",
      argument: "She grew.",
      evidence: "journal",
      uncertainty: "low"
    }
  ]

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  defp witness_name(ctx) do
    %{id: h} = Oneiroi.Gaia.resident_household(ctx.id)
    Enum.find(Oneiroi.Gaia.household_members(h), &(&1.kind == "witness")).name
  end

  defp everyone_done(ctx) do
    assert tool(ctx.lily, "succession_farewell", %{
             operation: "include",
             names: [witness_name(ctx)]
           }) =~
             "set"

    :ok = Janus.goodbye_done(ctx.id, ctx.andrew)
    Succession.drain(:janus_screening)
  end

  defp wake_notes(id) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.Steps.WakeWorker" and j.args["resident_id"] == ^id,
          order_by: j.id,
          select: j.args["note"]
        )
      )
    end)
  end

  defp final_timer(id) do
    %{episode: episode, attempt: attempt, farewell_ends_at: ends} = Janus.succession(id)
    Clock.Fake.put(ends)
    _ = Steps.timer(id, episode, "final", attempt)
  end

  defp pool(id) do
    %{episode: episode} = Janus.succession(id)
    Scope.resident(id, fn -> Store.pool(episode) end) |> Map.new(&{&1.model, &1.out_at})
  end

  test "the early ask lapses into nothing; the farewell stays open; the end's ask lapses into a no" do
    ctx = Succession.at(:farewell, @judged)
    id = ctx.id
    everyone_done(ctx)

    assert [early] = Enum.filter(wake_notes(id), &(&1 =~ "This ask needs no answer now"))
    assert early =~ ~s|succession (action: "farewell", operation: "consent"|
    assert early =~ "Words alone are not an answer"
    assert %{state: "farewell", final_asked_at: nil, final: nil} = Janus.succession(id)

    # Her cadence wakes go on after it.
    %{episode: episode, attempt: attempt, farewell_set_at: set} = Janus.succession(id)
    Clock.Fake.advance(3 * 3600)
    cadence = fn -> Enum.count(wake_notes(id), &(&1 =~ "This wake is for thought")) end
    before = cadence.()
    assert :ok = Steps.timer(id, episode, "farewell_wake", attempt, DateTime.to_iso8601(set))
    assert cadence.() == before + 1
    assert %{state: "farewell", final_asked_at: nil} = Janus.succession(id)

    # Before the end the final ask asks nothing, whatever asks it.
    assert {:ok, []} =
             Router.dispatch(%Commands.AskFinal{actor: ctx.andrew, at: Clock.now(), id: id})

    assert %{state: "farewell", final_asked_at: nil} = Janus.succession(id)

    final_timer(id)

    assert %{state: "awaiting_next", final: "lapsed", stopped_stage: "farewell"} =
             Janus.succession(id)
  end

  test "her consent in the turn the early ask gives rolls forward" do
    ctx = Succession.at(:farewell, @judged)
    everyone_done(ctx)

    assert tool(ctx.lily, "succession_farewell", %{operation: "consent", note: "Go ahead."}) =~
             "rolls forward"

    assert %{state: "rolling", final: "consented"} = Janus.succession(ctx.id)
  end

  test "a stop at the encounter leaves the only candidate: nominate is no none-left, and the same model is nominated" do
    ctx = Succession.at(:consenting, @judged ++ [models: ["fake/model"]])
    id = ctx.id

    :ok = Janus.consent(id, false, "Not this time.", ctx.lily.actor)
    assert %{state: "awaiting_next", stopped_stage: "encounter"} = Janus.succession(id)
    assert %{"fake/model" => nil} = pool(id)

    assert :ok = Janus.choose_next(id, "nominate", "Again.", ctx.lily.actor)
    assert :ok = Janus.nominate(id, "fake/model", "Again.", ctx.lily.actor)
    assert %{state: "nominated", nominee: "fake/model", attempt: 2} = Janus.succession(id)
  end

  test "a stop at the farewell leaves its model to screen again" do
    ctx = Succession.at(:farewell, @judged)
    id = ctx.id
    nominee = ctx.nominee.actor.model
    :ok = Janus.final_answer(id, false, "Not now.", ctx.lily.actor)
    assert %{state: "awaiting_next", stopped_stage: "farewell"} = Janus.succession(id)

    %{episode: episode} = Janus.succession(id)
    top = Scope.resident(id, fn -> Store.runs(episode) end) |> Enum.map(& &1.run) |> Enum.max()

    :ok = Janus.choose_next(id, "screen", "Again.", ctx.lily.actor)
    :ok = Janus.start_screening(id, "again", ctx.lily.actor)
    Succession.drain(:janus_screening)

    second =
      Scope.resident(id, fn -> Store.runs(episode) end) |> Enum.filter(&(&1.run > top))

    assert Enum.any?(second, &(&1.model == nominee))
  end

  test "the nominee's own decline still puts its model out" do
    ctx = Succession.at(:nominated, @judged)
    id = ctx.id
    declined = ctx.nominee.actor.model

    :ok = Janus.nominee_answer(id, false, "Not me.", ctx.nominee.actor)
    :ok = Janus.choose_next(id, "nominate", "Another.", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_a_candidate}} =
             Janus.nominate(id, declined, "again", ctx.lily.actor)

    assert %{^declined => %DateTime{}} = pool(id)
  end

  test "the migration clears a stop's strike from the pool and keeps a decline's" do
    stop = Succession.at(:consenting, @judged)
    :ok = Janus.consent(stop.id, false, "Not this time.", stop.lily.actor)
    stopped = stop.nominee.actor.model

    decline = Succession.at(:nominated, @judged)
    :ok = Janus.nominee_answer(decline.id, false, "Not me.", decline.nominee.actor)
    declined = decline.nominee.actor.model

    # As the fold before janus#134 left a stop: its nominee out.
    Scope.platform(fn ->
      Repo.update_all(
        from(p in Store.Pool, where: p.resident_id == ^stop.id and p.model == ^stopped),
        set: [out_at: Clock.now()]
      )
    end)

    assert %{^stopped => %DateTime{}} = pool(stop.id)

    Scope.platform(fn -> Repo.query!(migration().backfill(), []) end)

    assert %{^stopped => nil} = pool(stop.id)
    assert %{^declined => %DateTime{}} = pool(decline.id)
  end

  defp migration do
    module = Oneiroi.Repo.Migrations.JanusPoolOutRetry

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261203180000_janus_pool_out_retry.exs")

    module
  end
end
