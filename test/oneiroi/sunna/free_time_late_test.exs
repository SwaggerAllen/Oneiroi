defmodule Oneiroi.Sunna.FreeTimeLateTest do
  @moduledoc """
  A free-time slot whose conversation is recorded late runs (task #256,
  sunna/free_time#5): the session's open is recorded and its read copy is
  behind, so the slot goes on to the wake once the row can be read, runs
  once, and is never recorded as failed. Production, 2026-12-29 to -30:
  six slots in a row read `kumbukumbu_dispatch_failed`, each open taking
  Commanded's five-second wait and its `SessionOpened` on the log.

  The timeout is forced on one command alone, by a handler on Commanded's
  dispatch telemetry, so the rest of the slot dispatches as it would.
  Commanded reads its consistency timeout from the application env at
  the wait, so these tests are not async.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversation.Commands.OpenSession
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Checkins.Firings
  alias Oneiroi.Sunna.Commands.RecordFreeTime
  alias Oneiroi.Sunna.Commands.RecordRound
  alias Oneiroi.Sunna.Commands.StartRound
  alias Oneiroi.Sunna.Store

  @zone "America/New_York"
  @day "2026-10-26"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    :ok = AgathosDaimon.set_timezone(resident.id, @zone, actor)
    :ok = Sunna.set_free_time(resident.id, ["08:00"], actor)
    Fake.clear()
    Fake.reply("Herons.", for: resident.id)
    on_exit(fn -> Application.delete_env(:commanded, :dispatch_consistency_timeout) end)
    {:ok, id: resident.id, actor: actor}
  end

  # Commanded's consistency wait forced to nothing for `command` alone:
  # the event is recorded, and the dispatch answers that its read copy
  # had not caught up.
  defp late_for(command) do
    handler = "late-#{inspect(command)}-#{System.unique_integer()}"

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:commanded, :application, :dispatch, :start],
          [:commanded, :application, :dispatch, :stop]
        ],
        &__MODULE__.forced/4,
        command
      )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def forced([_, _, _, phase], _measurements, %{execution_context: %{command: %struct{}}}, struct) do
    case phase do
      :start -> Application.put_env(:commanded, :dispatch_consistency_timeout, 0)
      :stop -> Application.delete_env(:commanded, :dispatch_consistency_timeout)
    end
  end

  def forced(_event, _measurements, _metadata, _command), do: :ok

  defp sessions(id, kind \\ "free_time"),
    do: for(%{kind: ^kind, key: k} <- Kumbukumbu.sessions({:resident, id}), do: k)

  defp runs(id), do: Scope.resident(id, fn -> Store.free_time_runs(@day) end)

  test "the session's open recorded late: the slot wakes her, runs once and is not failed", ctx do
    late_for(OpenSession)

    :ok = Sunna.tick(ctx.id)

    assert [key] = sessions(ctx.id)
    assert [%{outcome: outcome, session_key: ^key}] = runs(ctx.id)
    refute outcome =~ "failed"
    # She was woken in it: the fake's reply was spent on her turn.
    assert Kumbukumbu.turns_since(ctx.id, "free_time", ~U[2026-01-01 00:00:00Z]) >= 1

    Clock.Fake.advance(60)
    :ok = Sunna.tick(ctx.id)
    assert [^key] = sessions(ctx.id)
    assert [_once] = runs(ctx.id)
  end

  # A guard: the slot's lock already kept it from opening twice.
  test "the slot's own record recorded late: the slot runs once and is not opened again", ctx do
    late_for(RecordFreeTime)

    :ok = Sunna.tick(ctx.id)
    assert [_one] = sessions(ctx.id)

    Clock.Fake.advance(60)
    :ok = Sunna.tick(ctx.id)
    assert [_still_one] = sessions(ctx.id)
    assert [%{outcome: outcome}] = runs(ctx.id)
    refute outcome =~ "failed"
  end

  test "a round's claim recorded late: the round runs in its own conversation", ctx do
    late_for(StartRound)

    assert :ok = Firings.run_round(ctx.id, @day, "09:00", Actor.new(:job, "sunna_round"))
    assert [_round] = sessions(ctx.id, "round")
  end

  test "a round's outcome recorded late: the round answers that it ran", ctx do
    late_for(RecordRound)

    assert :ok = Firings.run_round(ctx.id, @day, "09:00", Actor.new(:job, "sunna_round"))
    assert :already = Firings.run_round(ctx.id, @day, "09:00", Actor.new(:job, "sunna_round"))
  end

  test "a round's conversation recorded late: the round runs, once", ctx do
    late_for(OpenSession)

    assert :ok = Firings.run_round(ctx.id, @day, "09:00", Actor.new(:job, "sunna_round"))
    assert [_round] = sessions(ctx.id, "round")
    assert :already = Firings.run_round(ctx.id, @day, "09:00", Actor.new(:job, "sunna_round"))
  end
end
