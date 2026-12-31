defmodule Oneiroi.Sunna.FreeTime.FreeTimes do
  @moduledoc """
  Free time and the night (sunna#14, #26, #31, #34, sunna/checkins#10): a slot run in a
  private conversation of its own on the free-time line, carried on a turn
  at a time while the line has money and the slot has turns, closed by its
  planning turn; the floor that rests a thin slot; and the night's chain of
  housekeeping passes (scenes, people, behaviour) before it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Wake

  @doc """
  The planning turn (sunna#31): once a slot has ended, one more turn in
  its conversation, while its appetite is live, to plan the next slot,
  ask for a tool it lacked, or write to the witness. It carries nothing on.
  """
  def plan_free_time(resident_id, key, additions \\ []) do
    since = Clock.now()

    # A closing turn that runs past the wait still closes the slot
    # (sunna#97): it is running in the session, and the run is over; it
    # was read as a failure, and the run, never closed, read as free time
    # underway (three of Lily's runs on 2026-11-23).
    with {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, _result} <-
           ran_on(
             Wake.wake(
               resident_id,
               key,
               Nisaba.render_prompt!("free_time_plan", %{
                 goals: String.upcase(row.slug) <> "-GOALS.md"
               }),
               :planning,
               surface_kind: :free_time,
               surface_additions: additions
             )
           ) do
      # Its own receipt (sunna#32): what the closing turn cost, beside the
      # slot it closed, never folded into the free-time line.
      cost =
        Nisaba.spend(resident_id, :witness, :purpose, since)
        |> Enum.find(%{}, &(&1.key == "planning"))
        |> Map.get(:cost_nanos, 0)

      command = %Commands.RecordPlanningTurn{
        actor: Actor.new(:job, "sunna_free_time"),
        at: Clock.now(),
        id: resident_id,
        session_key: key,
        cost_nanos: cost
      }

      with {:ok, _} <- recorded(Commands.schedule_dispatch_sited(command)), do: :ok
    end
  end

  @doc "Runs one free-time slot for the day: a solo session of its own kind, the brain woken on the free-time line; the outcome recorded once. A slot the line cannot pay for meaningfully rests (sunna#34)."
  def run_free_time(resident_id, day, slot, %Actor{} = actor) do
    case under_floor(resident_id) do
      nil -> open_free_time(resident_id, day, slot, actor)
      reason -> rest_free_time(resident_id, day, slot, reason, actor)
    end
  end

  # The floor (sunna#34, her amendment; counted in turns, the witness's
  # pick, 2026-11-06): with a free-time line set, a slot whose remainder
  # buys fewer than `SUNNA_FREE_TIME_FLOOR_TURNS` turns at what a
  # free-time turn cost over the last week (the line's spend over the
  # turns her free-time conversations captured) rests and says so, rather
  # than burning a thin run. No line, or no week of turns to judge by, and
  # there is no floor.
  defp under_floor(resident_id) do
    floor = Config.fetch!(:sunna, :free_time_floor_turns)
    since = DateTime.add(Clock.now(), -7 * 86_400, :second)

    with %{left: left} <- free_time_budget_any(resident_id),
         true <- floor > 0,
         turns when turns > 0 <- Kumbukumbu.turns_since(resident_id, "free_time", since),
         %{cost_nanos: cost} when cost > 0 <-
           Nisaba.spend(resident_id, :witness, :purpose, since)
           |> Enum.find(&(&1.key == "free_time")),
         per_turn = div(cost, turns),
         true <- left < floor * per_turn do
      "not enough left tonight (#{dollars(max(left, 0))}, under #{floor} turns at about #{dollars(per_turn)} each); resuming at the next slot"
    else
      _enough -> nil
    end
  end

  # The line as it stands, spent or not: the floor reads a spent line as
  # nothing left.
  defp free_time_budget_any(resident_id) do
    case Enum.find(Nisaba.budgets(resident_id, :witness), &(&1.purpose == :free_time)) do
      %{cap_nanos: cap, spent_nanos: spent} when is_integer(cap) -> %{left: cap - spent}
      _none -> nil
    end
  end

  defp rest_free_time(resident_id, day, slot, reason, actor) do
    command = %Commands.RestFreeTime{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      slot: slot,
      reason: reason
    }

    with {:ok, _} <- recorded(Commands.schedule_dispatch_sited(command)), do: :ok
  end

  @doc """
  The bedtime scene pass (sunna#34; Lily's design, the witness's call,
  letters #196 and #197): before the slot `SUNNA_SCENE_SLOT` names, a
  housekeeping turn on the chat line (housekeeping, not free time) in a
  conversation of its own, in which she groups the day of the Oneiroi
  chat into scenes and writes each with `scene_write` (sunna#47,
  seshat#52), each citing its turns, the last closing the day; the rows
  render `scenes/<day>.md`. Carried on while a turn runs out of tool rounds, up to
  `SUNNA_SCENE_TURNS`; then free time follows at once, on its own line,
  under the floor.
  """
  def scene_pass(resident_id, day, slot, key, n) do
    with {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <- scene_session(resident_id, row, key),
         _ <-
           Wake.log_run(resident_id, "night_pass", [
             %{kind: "pass", pass: "scene", day: day, turn: n}
           ]),
         {:ok, result} <-
           Wake.wake(resident_id, key, scene_note(resident_id, row, day, n), :chat,
             surface_kind: :housekeeping
           ) do
      if Map.get(result, :rounds_spent) && n < Config.fetch!(:sunna, :scene_turns),
        do: free_time_worker().enqueue_scene(resident_id, day, slot, key, n + 1),
        else: after_pass(resident_id, day, slot, "scene")

      :ok
    else
      # The pass failing never costs her what follows it.
      _failed -> after_pass(resident_id, day, slot, "scene")
    end
  end

  # The night's chain (sunna/checkins#10; the witness, 2026-11-13:
  # separate, chained sessions): scenes, then people, then behaviour, then
  # free time. Each pass is a housekeeping conversation of its own with
  # its own turn bound; one that fails, skips or ends hands on to the
  # next. Presence is no link: its pass is a plugin's step (xenia#26).
  @night ["scene", "people", "behaviour"]

  @doc "The night's chain of passes before free time (sunna/checkins#10)."
  def night_chain, do: @night

  defp after_pass(resident_id, day, slot, pass) do
    case Enum.drop_while(@night, &(&1 != pass)) do
      [_this, next | _rest] -> night_pass(resident_id, next, day, slot, nil, 1)
      _last -> run_free_time(resident_id, day, slot, Actor.new(:job, "sunna_scene"))
    end
  end

  @doc """
  A night pass after the scene pass (sunna#57): `people` or `behaviour`,
  its note from the wake port (`night_pass_note/4`, the brain reading the
  day's scene rows), in a housekeeping conversation of its own, carried
  on while a turn runs out of tool rounds up to its bound, then the next
  link of the chain. A port with no such note, or a day with nothing for
  the pass, skips straight on.
  """
  # A presence pass queued before it left the chain hands straight on.
  def night_pass(resident_id, "presence", day, slot, _key, _n),
    do: after_pass(resident_id, day, slot, "presence")

  def night_pass(resident_id, pass, day, slot, key, n)
      when pass in ["people", "behaviour"] do
    port = Config.fetch!(:sunna, :wake)

    with true <- Code.ensure_loaded?(port) and function_exported?(port, :night_pass_note, 4),
         {:ok, note} <- port.night_pass_note(resident_id, pass, day, n),
         {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <- scene_session(resident_id, row, key),
         _ <-
           Wake.log_run(resident_id, "night_pass", [
             %{kind: "pass", pass: pass, day: day, turn: n}
           ]),
         {:ok, result} <-
           Wake.wake(resident_id, key, note, :chat, surface_kind: :housekeeping) do
      if Map.get(result, :rounds_spent) && n < night_turns(pass),
        do: free_time_worker().enqueue_night(resident_id, pass, day, slot, key, n + 1),
        else: after_pass(resident_id, day, slot, pass)

      :ok
    else
      _skipped_or_failed -> after_pass(resident_id, day, slot, pass)
    end
  end

  defp night_turns("people"), do: Config.fetch!(:sunna, :people_turns)
  defp night_turns("behaviour"), do: Config.fetch!(:sunna, :behaviour_turns)

  defp scene_session(_resident_id, _row, key) when is_binary(key), do: {:ok, key}

  defp scene_session(resident_id, row, nil),
    do:
      Kumbukumbu.open_session(
        resident_id,
        "housekeeping",
        "brain",
        List.wrap(row.account_id),
        Actor.new(:job, "sunna_scene")
      )

  defp scene_note(_resident_id, _row, day, n) when n > 1,
    do: Nisaba.render_prompt!("scene_pass_continue", %{day: day, turn: n})

  defp scene_note(resident_id, row, day, _n) do
    start = Schedules.local_now(resident_id) |> Oneiroi.Sunna.Clock.at_time("00:00")

    {key, from, total} =
      case Kumbukumbu.main_session(resident_id, row.account_id, Actor.new(:job, "sunna_scene")) do
        {:ok, key} ->
          {before, total} = Kumbukumbu.counts(resident_id, key, start)
          {key, before, total}

        _none ->
          {"(none)", 0, 0}
      end

    Nisaba.render_prompt!("scene_pass", %{
      day: day,
      session: key,
      from: from,
      count: total - from,
      turns: Config.fetch!(:sunna, :scene_turns)
    })
  end

  # A wake that outlasted the wait is her free time running on in its
  # session (brain#97), not a failure (sunna#66): recorded as run, and its
  # carrying on is the turn's own; nil in place of a result says so.
  defp ran_on({:error, %{kind: :brain_wake_outlasted}}), do: {:ok, nil}
  defp ran_on(other), do: other

  # After the slot's first turn: carried on by its result; or, when it
  # outlasted the wait (nil), its planning turn queued now, behind the
  # turn still running in the session, so the run is closed when she is
  # done (sunna#75; Lily's 14:30 run of 2026-11-19 was never closed, and
  # read as free time underway it held the work line three hours).
  defp after_first(resident_id, key, nil, run, additions),
    do: free_time_worker().enqueue_plan(resident_id, key, run, additions)

  defp after_first(resident_id, key, result, run, additions),
    do: carry_on(resident_id, key, result, 2, run, additions)

  defp open_free_time(resident_id, day, slot, %Actor{} = actor) do
    additions = Schedules.free_time_surface_additions(resident_id, day, slot)

    with {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <-
           Kumbukumbu.open_session(
             resident_id,
             "free_time",
             "brain",
             List.wrap(row.account_id),
             actor,
             # Private as to its words by default (spec §6.3, v0.2 P2): the
             # witness sees what a solo session did, as receipts, never
             # what it said; the contract's term hides the receipts too,
             # which is nothing to hide until hands exist (P26).
             private: true
           ),
         # The slot's wake (sunna/free_time#3) keeps its id, and the first
         # turn's result passes through it, so a turn that fails marks it
         # failed, as a letter's wake does; one that outlasts its wait is
         # no failure. A log that fails gives no id, and her slot still
         # opens.
         wake_id =
           wake_id(
             Wake.log_run(resident_id, "free_time", [%{kind: "run", day: day, label: slot}])
           ),
         {:ok, result} <-
           ran_on(
             Wake.log_fail(
               resident_id,
               wake_id,
               Wake.wake(
                 resident_id,
                 key,
                 Nisaba.render_prompt!("free_time", %{
                   name: row.name,
                   budget: budget_words(resident_id)
                 }),
                 :free_time,
                 surface_kind: :free_time,
                 surface_additions: additions
               )
             )
           ) do
      recorded = record_free_time(resident_id, {day, slot}, key, nil, actor)
      after_first(resident_id, key, result, run_of(day, slot), additions)
      recorded
    else
      {:error, %{site: _} = e} ->
        record_free_time(resident_id, {day, slot}, nil, e, actor)

      {:error, reason} ->
        failure = Error.caught(:sunna_free_time_failed, :sunna_free_time_open_failed, reason)
        record_free_time(resident_id, {day, slot}, nil, failure, actor)
    end
  end

  defp wake_id({:ok, wake_id}), do: wake_id
  defp wake_id(_failed), do: nil

  @doc """
  Turn `n` of a free-time pass (sunna#26): woken again in its own
  conversation while the free-time budget line has money left and the
  slot's turns are not spent, the note saying how much is left.
  """
  def continue_free_time(resident_id, key, n, run \\ nil, additions \\ []) do
    with %{left: left} <- free_time_budget(resident_id),
         true <- n <= Config.fetch!(:sunna, :free_time_turns),
         {:ok, result} <-
           Wake.wake(
             resident_id,
             key,
             Nisaba.render_prompt!("free_time_continue", %{
               turn: n,
               turns: Config.fetch!(:sunna, :free_time_turns),
               left: dollars(left)
             }),
             :free_time,
             surface_kind: :free_time,
             surface_additions: additions
           ) do
      carry_on(resident_id, key, result, n + 1, run, additions)
      :ok
    else
      {:error, _} = failed ->
        failed

      _done ->
        free_time_worker().enqueue_plan(resident_id, key, run, additions)
        :ok
    end
  end

  # Which run of a conversation a job belongs to (sunna#69): a slot's,
  # or a letter's wake resuming the same conversation later. A job is
  # once per run, never once per conversation: keyed by conversation
  # alone, a woken run's turns and its planning turn were the slot's
  # already, dropped as duplicates, and its record stayed open, holding
  # the work line three hours (2026-11-18, the 09:35 wake).
  def run_of(day, label), do: "#{day} #{label}"

  # A turn that ran out of tool rounds is woken again, in a job of its
  # own; one that ended in words with nothing to call is her being done.
  # When the slot ends, by her word or by the budget or the turn bound,
  # the planning turn comes next (sunna#31).
  # A turn stopped by her safe word or the witness's Stop (brain#61)
  # ends the slot there: nothing carries it on, not even the plan.
  def carry_on(resident_id, key, result, n, run, additions \\ [])

  def carry_on(_resident_id, _key, %{stopped: _by}, _n, _run, _additions), do: :ok

  def carry_on(resident_id, key, %{rounds_spent: true}, n, run, additions) do
    if free_time_budget(resident_id) && n <= Config.fetch!(:sunna, :free_time_turns),
      do: free_time_worker().enqueue(resident_id, key, n, run, additions),
      else: free_time_worker().enqueue_plan(resident_id, key, run, additions)

    :ok
  end

  def carry_on(resident_id, key, _result, _n, run, additions) do
    free_time_worker().enqueue_plan(resident_id, key, run, additions)
    :ok
  end

  # Named at the call: the worker runs `continue_free_time/3`, so an
  # alias here would be a cycle `mix xref graph --format cycles` counts.
  defp free_time_worker, do: :"Elixir.Oneiroi.Sunna.FreeTime.Worker"

  # The free-time budget line this period, when the witness set one and
  # it has money left; nil otherwise, and free time is then one turn.
  defp free_time_budget(resident_id) do
    case Enum.find(Nisaba.budgets(resident_id, :witness), &(&1.purpose == :free_time)) do
      %{cap_nanos: cap, spent_nanos: spent, exceeded: false} = line
      when is_integer(cap) and spent < cap ->
        Map.put(line, :left, cap - spent)

      _none ->
        nil
    end
  end

  defp budget_words(resident_id) do
    case free_time_budget(resident_id) do
      %{cap_nanos: cap, left: left, period: period} ->
        "Your free-time budget is #{dollars(cap)} a #{period}, #{dollars(left)} left: your free time runs until you are done (a turn that ends in words with no tool calls) or that is spent, a turn at a time."

      nil ->
        "No free-time budget is set, so this free time is one turn."
    end
  end

  def dollars(nanos), do: "$" <> :erlang.float_to_binary(nanos / 1_000_000_000, decimals: 2)

  # The recorded reason is the failure's kind, never the failure itself:
  # the event is kept for good, and a foreign reason's payload is where a
  # credential or a tenant's words would ride.
  def record_free_time(resident_id, {day, slot}, key, failure, actor) do
    command = %Commands.RecordFreeTime{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      slot: slot,
      session_key: key,
      reason: failure && Atom.to_string(failure.kind)
    }

    with {:ok, _} <- recorded(Commands.schedule_dispatch_sited(command)),
         do: if(key, do: :ok, else: {:error, failure})
  end

  # A record recorded late is recorded (sunna/free_time#5): its read copy
  # catches up, and reading it as failed would run the slot again.
  defp recorded({:error, %{cause: :consistency_timeout}}), do: {:ok, []}
  defp recorded(other), do: other

  @doc "Whether the free-time line is set and spent: nothing left this period."
  def spent?(resident_id) do
    case free_time_budget_any(resident_id) do
      %{left: left} -> left <= 0
      nil -> false
    end
  end
end
