defmodule Oneiroi.Sunna.Checkins.Firings do
  @moduledoc """
  Firing (spec §6.7, sunna#13, #29, #61): a check-in's step at each tick,
  recorded before its wake; the misses and deferrals; a thinking round
  claimed and run; and running any of them again by hand (brain#89).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Sunna.Checkins.Claims
  alias Oneiroi.Sunna.Checkins.History
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.FreeTime
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Wake

  @doc """
  A check-in's step at this tick (sunna#61; the witness, 2026-11-14:
  "we want the checkin to fire after the digest is available"). One that
  carries the digest part asks for it at its hour and waits, deferred, up
  to `SUNNA_DIGEST_WAIT_MINUTES`, firing the moment the digest settles, so
  its note holds the digest and not the asking. A digest still open at
  the bound is fired past, and the note names the stall (seshat#73).
  """
  def checkin_step(resident_id, checkin, day, local, quiet, outcome, %Actor{} = actor) do
    late = Config.fetch!(:sunna, :late_minutes) * 60
    # Quiet hours and the digest are holds on the schedule, off unless set
    # (sunna/checkins#6): its quiet hours hold it only with that hold on.
    checkin = Map.put(checkin, :holds, holds(resident_id, checkin))
    quiet = if "quiet_hours" in checkin.holds, do: quiet

    case Oneiroi.Sunna.Clock.due(checkin, local, quiet, outcome, late) do
      :fire -> fire_after_digest(resident_id, checkin, day, local, outcome, actor)
      :miss -> Claims.resident(resident_id, checkin, day, actor, :miss)
      {:defer, until} -> defer_wake(resident_id, checkin.key, day, until, actor, "quiet")
      :wait -> digest_settled_early(resident_id, checkin, day, local, quiet, outcome, actor)
    end
  end

  @doc """
  A check-in's step for a resident who is paused (sunna/checkins#22):
  pauses are not respected, so an occurrence whose window closed while
  she was paused is recorded missed here, at the tick, and rings. Nothing
  else is done: no claim, hold or deferral, since she is not woken.
  """
  def miss_step(resident_id, checkin, day, local, outcome, %Actor{} = actor) do
    late = Config.fetch!(:sunna, :late_minutes) * 60

    case Oneiroi.Sunna.Clock.due(checkin, local, nil, outcome, late) do
      :miss -> Claims.resident(resident_id, checkin, day, actor, :miss)
      _other -> :wait
    end
  end

  defp fire_after_digest(resident_id, checkin, day, local, outcome, actor)
       when is_nil(outcome) or elem(outcome, 0) == :quiet do
    if digest?(checkin) and asked_and_pending?(resident_id) do
      until = DateTime.add(local, Config.fetch!(:sunna, :digest_wait_minutes) * 60, :second)
      defer_wake(resident_id, checkin.key, day, until, actor, "digest")
    else
      fire_checkin(resident_id, checkin, day, actor)
    end
  end

  defp fire_after_digest(resident_id, checkin, day, _local, _deferred, actor),
    do: fire_checkin(resident_id, checkin, day, actor)

  # Waiting on its digest, it fires the moment the digest settles; a wait
  # for quiet hours stays one.
  defp digest_settled_early(resident_id, checkin, day, local, quiet, {:deferred, _}, actor) do
    if digest?(checkin) and not Oneiroi.Sunna.Clock.quiet?(local, quiet) and
         not pending?(resident_id),
       do: fire_checkin(resident_id, checkin, day, actor),
       else: :wait
  end

  defp digest_settled_early(_resident_id, _checkin, _day, _local, _quiet, _outcome, _actor),
    do: :wait

  defp digest?(checkin), do: "digest" in checkin.holds

  # A schedule not yet converted holds as the check-in it was: what the
  # conversion will give it (sunna/checkins#9).
  defp holds(_resident_id, %{holds: holds}) when is_list(holds), do: holds

  defp holds(resident_id, checkin),
    do: Rules.checkin_resident_schedule(resident_id, Map.get(checkin, :parts)).holds

  # Asks through the part itself (its words are read again at the fire),
  # then reads whether the reader has it yet.
  defp asked_and_pending?(resident_id) do
    _asked = Wake.part_text(resident_id, "digest")
    pending?(resident_id)
  end

  defp pending?(resident_id) do
    wake = Config.fetch!(:sunna, :wake)
    function_exported?(wake, :digest_pending?, 1) and wake.digest_pending?(resident_id)
  end

  @doc "Fires a check-in: the firing row first, then the wake in the main session with the core's note."
  def fire_checkin(resident_id, checkin, day, %Actor{} = actor) do
    Claims.resident(resident_id, checkin, day, actor, :fire)
  end

  # ---- running again (brain#89) ----

  @doc """
  The check-in that fired just before `at` (within ten minutes), the
  one a failed turn in the main chat was, or nil: a failure records its
  conversation, not its purpose (brain#89).
  """
  @spec checkin_fired_before(String.t(), DateTime.t()) :: map() | nil
  def checkin_fired_before(resident_id, %DateTime{} = at) do
    from = DateTime.add(at, -600, :second)

    fired =
      resident_id
      |> Schedules.firings(2)
      |> Enum.filter(&fired_between?(&1, from, at))
      |> Enum.max_by(& &1.at, DateTime, fn -> nil end)

    fired && Enum.find(Schedules.checkins(resident_id), &(&1.key == fired.key))
  end

  defp fired_between?(f, from, to),
    do:
      f.outcome == "fired" and f.at != nil and DateTime.compare(f.at, from) != :lt and
        DateTime.compare(f.at, to) != :gt

  @doc "A retry names the run the bell was raised for."
  def retry_checkin(id, key, actor), do: History.retry(id, key, actor)

  @doc "Free time now, under a one-off slot of its own that no standing slot counts (brain#89)."
  def retry_free_time(resident_id, %Actor{} = actor) do
    local = Schedules.local_now(resident_id)

    FreeTime.run_free_time(
      resident_id,
      Oneiroi.Sunna.Clock.local_day(local),
      "retry-" <> stamp(local),
      actor
    )
  end

  @doc "A thinking round now, claimed under a one-off slot of its own (brain#89)."
  def retry_round(resident_id, %Actor{} = actor) do
    local = Schedules.local_now(resident_id)
    run_round(resident_id, Oneiroi.Sunna.Clock.local_day(local), "retry-" <> stamp(local), actor)
  end

  @doc "The main chat woken now with the core's note (brain#89): a failed wake that was no check-in."
  def wake_main_now(resident_id, note, %Actor{} = actor, opts \\ []),
    do: Wake.wake_main(resident_id, note, actor, opts)

  defp stamp(local),
    do: local |> DateTime.to_time() |> Time.truncate(:second) |> Time.to_iso8601()

  def miss_checkin(resident_id, key, day, %Actor{} = actor) do
    command = %Commands.MissCheckin{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      key: key,
      day: day
    }

    with {:ok, _} <- recorded(Commands.schedule_dispatch_sited(command)), do: :ok
  end

  def defer_wake(resident_id, key, day, until, %Actor{} = actor, reason \\ nil) do
    command = %Commands.DeferWake{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      key: key,
      day: day,
      reason: reason,
      until: until
    }

    with {:ok, _} <- recorded(Commands.schedule_dispatch_sited(command)), do: :ok
  end

  @doc """
  Runs one thinking round (sunna#29): claimed first, so a round runs
  once whatever the ticks; then a private conversation of its own, one
  turn, billed to the free-time line, the note saying what a round is
  and that nobody sees it unless she sends something. What she does
  with it is hers, and nothing is a real outcome.
  """
  def run_round(resident_id, day, slot, %Actor{} = actor) do
    claim = %Commands.StartRound{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      slot: slot
    }

    with {:ok, [_started]} <- claimed(Commands.schedule_dispatch_sited(claim)),
         {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <-
           Kumbukumbu.open_session(
             resident_id,
             "round",
             "brain",
             List.wrap(row.account_id),
             actor,
             private: true
           ) do
      result =
        Wake.wake(
          resident_id,
          key,
          Nisaba.render_prompt!("round", %{name: row.name, budget: rounds_words(resident_id)}),
          :rounds,
          surface_kind: :rounds
        )

      record_round(resident_id, {day, slot}, key, result, actor)
    else
      {:ok, []} -> :already
      {:error, _} = failed -> record_round(resident_id, {day, slot}, nil, failed, actor)
      other -> other
    end
  end

  # What became of the round (sunna#39), recorded once: the failure's
  # kind, never the failure, as free time's (record_free_time/5).
  defp record_round(resident_id, {day, slot}, key, result, actor) do
    reason =
      case result do
        {:ok, _} -> nil
        {:error, %{kind: kind}} -> Atom.to_string(kind)
        {:error, _} -> "unknown"
      end

    command = %Commands.RecordRound{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      slot: slot,
      session_key: key,
      reason: reason
    }

    with {:ok, _} <- recorded(Commands.schedule_dispatch_sited(command)),
         do: if(reason, do: result, else: :ok)
  end

  # A claim recorded late is a claim made (sunna/checkins#21): a claim already
  # held writes nothing and so is never late, and one given up here
  # would leave the slot claimed and the round never run.
  defp claimed({:error, %{cause: :consistency_timeout}}), do: {:ok, [:claimed_late]}
  defp claimed(other), do: other

  # A record recorded late is recorded, as free time's (sunna/checkins#21).
  defp recorded({:error, %{cause: :consistency_timeout}}), do: {:ok, []}
  defp recorded(other), do: other

  # The rounds line (sunna#39), as the round's note says it.
  defp rounds_words(resident_id) do
    case Enum.find(Nisaba.budgets(resident_id, :witness), &(&1.purpose == :rounds)) do
      %{cap_nanos: cap, spent_nanos: spent, period: period} when is_integer(cap) ->
        "Rounds have their own budget line, #{FreeTime.dollars(cap)} a #{period}, #{FreeTime.dollars(max(cap - spent, 0))} left; this round is one turn."

      _none ->
        "This round is one turn."
    end
  end
end
