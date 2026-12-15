defmodule Oneiroi.Gaia.RoundRobin do
  @moduledoc """
  The service over a space's round-robin threads (gaia#53, #64): the
  commands, answered with the events they recorded (so the caller wakes
  whoever a turn was issued to), and the reads. `household_id` is the
  space's id: a household's, or a succession workspace's.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.RoundsRouter
  alias Oneiroi.Gaia.Store
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "A thread's rounds begin, or begin again when stopped (or never begun); nothing while they run."
  def start(
        household_id,
        thread,
        residents,
        starter,
        timeout,
        order,
        %Actor{} = actor,
        first \\ []
      ),
      do:
        RoundsRouter.dispatch_sited(%Commands.StartRounds{
          actor: actor,
          at: Clock.now(),
          id: household_id,
          thread: thread,
          residents: residents,
          starter: starter,
          timeout: timeout,
          order: order,
          first: first
        })

  @doc "Her post or skip in her turn: refused unless her live token for that thread."
  def spend(household_id, thread, resident_id, how, %Actor{} = actor),
    do:
      RoundsRouter.dispatch_sited(%Commands.SpendTurn{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        thread: thread,
        resident_id: resident_id,
        how: how
      })

  @doc "Ends a turn the platform's way: `empty` (the wake said nothing), `expired`, or `wake_failed` with `failed` its stage, kind and reason (gaia#78)."
  def end_turn(household_id, turn_id, outcome, %Actor{} = actor, failed \\ nil),
    do:
      RoundsRouter.dispatch_sited(%Commands.EndRoundTurn{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        outcome: outcome,
        failed: failed
      })

  @doc "Her turn's wake ended after the window closed it (brain#149): what it composed, kept, or nil; or its failure (gaia#78), nothing kept."
  def wake_late(household_id, turn_id, kept, ref, %Actor{} = actor, failed \\ nil),
    do:
      RoundsRouter.dispatch_sited(%Commands.EndRoundWakeLate{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        kept: kept,
        ref: ref,
        failed: failed
      })

  @doc "Her failed round turns in the space stop counting and her suspension ends (gaia#78): `how`, `completed` or `cleared`."
  def reset_failures(household_id, resident_id, how, %Actor{} = actor),
    do:
      RoundsRouter.dispatch_sited(%Commands.ResetRoundFailures{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        resident_id: resident_id,
        how: how
      })

  @doc "Her kept answer posted by her as reply `number` (brain#149)."
  def kept_posted(household_id, turn_id, resident_id, number, %Actor{} = actor),
    do:
      RoundsRouter.dispatch_sited(%Commands.MarkKeptAnswerPosted{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        resident_id: resident_id,
        number: number
      })

  @doc "A single turn (gaia#65): one resident's token on one thread, outside its rounds, good for `timeout` seconds."
  def direct(household_id, thread, resident_id, timeout, %Actor{} = actor),
    do:
      RoundsRouter.dispatch_sited(%Commands.IssueDirectTurn{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        thread: thread,
        resident_id: resident_id,
        timeout: timeout
      })

  def opt_out(household_id, thread, resident_id, %Actor{} = actor),
    do:
      RoundsRouter.dispatch_sited(%Commands.OptOutOfRounds{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        thread: thread,
        resident_id: resident_id
      })

  def opt_in(household_id, thread, resident_id, %Actor{} = actor),
    do:
      RoundsRouter.dispatch_sited(%Commands.OptIntoRounds{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        thread: thread,
        resident_id: resident_id
      })

  @doc "A thread's rounds as read, or nil when they never began."
  def thread(household_id, thread) do
    Scope.platform(fn ->
      Repo.one(
        from(t in Store.RoundThread,
          where: t.household_id == ^household_id and t.thread == ^thread
        )
      )
    end)
  end

  @doc "A turn by its id, or nil."
  def turn(household_id, turn_id) do
    Scope.platform(fn ->
      Repo.one(
        from(t in Store.RoundTurn,
          where: t.household_id == ^household_id and t.turn_id == ^turn_id
        )
      )
    end)
  end

  @doc "Her live single turn on the thread (gaia#65), the oldest, or nil."
  def direct_live(household_id, thread, resident_id) do
    Scope.platform(fn ->
      Repo.one(
        from(t in Store.RoundTurn,
          where:
            t.household_id == ^household_id and t.thread == ^thread and
              t.resident_id == ^resident_id and t.direct and is_nil(t.outcome),
          order_by: [asc: t.issued_at],
          limit: 1
        )
      )
    end)
  end

  @doc "The turns of the house, newest first: the visible queue (issued, until, spent how)."
  def turns(household_id, limit \\ 50) do
    Scope.platform(fn ->
      Repo.all(
        from(t in Store.RoundTurn,
          where: t.household_id == ^household_id,
          order_by: [desc: t.issued_at],
          limit: ^limit
        )
      )
    end)
  end

  @doc "Her answers kept from turns the window closed (brain#149), newest first: posted or not."
  def kept(household_id, resident_id) do
    Scope.platform(fn ->
      Repo.all(
        from(t in Store.RoundTurn,
          where:
            t.household_id == ^household_id and t.resident_id == ^resident_id and
              not is_nil(t.kept),
          order_by: [desc: t.issued_at],
          limit: 20
        )
      )
    end)
  end

  @doc "Every turn, any house, still live past its window: what the sweep ends (gaia#55)."
  def overdue(%DateTime{} = now) do
    Scope.platform(fn ->
      Repo.all(
        from(t in Store.RoundTurn,
          where: is_nil(t.outcome) and t.expires_at <= ^now,
          order_by: [asc: t.expires_at],
          select: %{household_id: t.household_id, turn_id: t.turn_id}
        )
      )
    end)
  end

  @doc "A thread's turns, newest first, at most `limit` (gaia#78): what a turn's note reads of the failures before it."
  def thread_turns(household_id, thread, limit \\ 20) do
    Scope.platform(fn ->
      Repo.all(
        from(t in Store.RoundTurn,
          where: t.household_id == ^household_id and t.thread == ^thread,
          order_by: [desc: t.issued_at, desc: t.turn_id],
          limit: ^limit
        )
      )
    end)
  end

  @doc "The space's residents with failed round turns counted, the suspended among them (gaia#78)."
  def failing(household_id) do
    Scope.platform(fn ->
      Repo.all(
        from(f in Store.RoundFailing,
          where: f.household_id == ^household_id,
          order_by: [asc: f.changed_at]
        )
      )
    end)
  end

  @doc "Every space where a resident has failed round turns counted (gaia#78): what a completed wake of hers resets."
  def failing_of(resident_id) do
    Scope.platform(fn ->
      Repo.all(from(f in Store.RoundFailing, where: f.resident_id == ^resident_id))
    end)
  end

  @doc "Every thread's rounds in a house, latest changed first (gaia#55): the thread states."
  def threads(household_id) do
    Scope.platform(fn ->
      Repo.all(
        from(t in Store.RoundThread,
          where: t.household_id == ^household_id,
          order_by: [desc: t.changed_at]
        )
      )
    end)
  end
end
