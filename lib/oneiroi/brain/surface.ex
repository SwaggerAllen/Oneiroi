defmodule Oneiroi.Brain.Surface do
  @moduledoc """
  Her saved surface and the consented aggregate counter (brain#195–#196).
  Mutations serialize on the resident's surface row. Private counts and
  the once-per-turn marker stay in separate scoped tables; repository
  jobs carry only the public change or proposal.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.SurfaceRecordWorker
  alias Oneiroi.Brain.Tools.{Action, Selections}
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @state "brain_surface"
  @events "brain_surface_event"
  @weeks "brain_surface_week"
  @markers "brain_surface_counted"
  @empty %{
    "core" => nil,
    "overrides" => %{},
    "selections" => %{},
    "co_use" => false,
    "event" => 0,
    "proposal" => 0,
    "proposals" => %{}
  }
  @actions ~w(set_core set_kind define remove adopt decline co_use)
  @excluded ~w(oracle runner unclassified)

  def settings(resident_id), do: Scope.resident(resident_id, fn -> state(resident_id) end)

  def turn_open(resident_id), do: settings(resident_id)["consent"]

  def turn_end(_id, %{count?: false}), do: :ok
  def turn_end(_id, %{consent: nil}), do: :ok

  def turn_end(id, %{
        consent: consent,
        kind: kind,
        families: families,
        marker: marker,
        opened_at: opened,
        ended_at: ended
      })
      when is_binary(marker) and marker != "" do
    kind = to_string(kind)

    unless kind in @excluded do
      Scope.resident(id, fn ->
        current = locked_state(id)
        week = week_of(ended)
        floor = retention_floor(Clock.now())

        if eligible?(current, consent, opened) and Date.compare(week, floor) != :lt and
             uncounted?(id, marker, week) do
          prune(id, floor)
          count_week(id, current, kind, families, week, ended)
        end
      end)
    end

    :ok
  end

  def turn_end(_id, _turn), do: :ok

  def execute("read", _args, %{resident_id: id}) do
    Scope.resident(id, fn ->
      history =
        Repo.all(
          from(e in @events,
            where: e.resident_id == type(^id, :binary_id),
            order_by: [desc: e.number],
            select: e.data
          )
        )

      state(id)
      |> Map.take(~w(core overrides selections co_use))
      |> Map.merge(%{"fallback" => Selections.defaults(), "history" => history})
    end)
  end

  def execute("proposals", _args, %{resident_id: id}) do
    settings(id)["proposals"] |> Map.values() |> Enum.sort_by(& &1["number"], :desc)
  end

  def execute("co_use_read", _args, %{resident_id: id} = turn) do
    if private_solo?(id, turn) do
      Scope.resident(id, fn ->
        floor = retention_floor(Clock.now())

        Repo.all(
          from(w in @weeks,
            where: w.resident_id == type(^id, :binary_id) and w.week >= ^floor,
            order_by: [desc: w.week, asc: w.kind],
            select: %{week: w.week, kind: w.kind, counts: w.data}
          )
        )
        |> Enum.flat_map(fn %{week: week, kind: kind, counts: data} ->
          rows =
            data["pairs"]
            |> Enum.sort()
            |> Enum.map(fn {pair, count} ->
              %{kind: kind, week: week, pair: String.split(pair, "/"), count: count}
            end)

          [%{kind: kind, week: week, turns: data["turns"]} | rows]
        end)
      end)
    else
      {:error, "Co-use rows require your own private solo session under the current agreement."}
    end
  end

  def execute(
        action,
        args,
        %{resident_id: id, resident: %Actor{kind: :resident, id: id} = actor} = turn
      )
      when action in @actions do
    if resident_turn?(id, turn) do
      Scope.resident(id, fn ->
        current = locked_state(id)
        now = Clock.now()

        case change(action, args, current, now) do
          {:ok, next, before, after_state} ->
            number = current["event"] + 1
            next = Map.put(next, "event", number)

            event = %{
              "type" => "SurfaceChanged",
              "number" => number,
              "actor" => actor |> Jason.encode!() |> Jason.decode!(),
              "action" => action,
              "before" => before,
              "after" => after_state,
              "at" => DateTime.to_iso8601(now)
            }

            if action == "co_use" and next["co_use"] == false, do: delete_counts(id)
            persist(id, next)

            Repo.insert_all(@events, [
              %{resident_id: Ecto.UUID.dump!(id), number: number, data: event}
            ])

            publish(id, "changes", number, event, actor)

            if action == "co_use" and before == true and after_state == false do
              publish_withdrawals(id, current["proposals"], next["proposals"])
            end

            event

          {:error, _} = error ->
            error
        end
      end)
    else
      own_turn_error()
    end
  end

  def execute(action, _args, _turn) when action in @actions, do: own_turn_error()
  def execute(_action, _args, _turn), do: {:error, "That surface action is unknown."}

  defp own_turn_error, do: {:error, "The surface is yours to change from your own turn."}

  defp resident_turn?(id, turn) do
    Map.get(turn, :turn_ref) not in [nil, ""] and Map.get(turn, :session_key) not in [nil, ""] and
      Map.get(turn, :mode) not in [:trial, :preview, :oracle, :compaction] and
      to_string(Map.get(turn, :surface_kind)) not in ~w(runner oracle) and
      match?(
        {:ok, %{resident_id: ^id}},
        Kumbukumbu.visible_session({:resident, id}, Map.get(turn, :session_key))
      )
  end

  defp private_solo?(id, %{resident: %Actor{kind: :resident, id: id}} = turn) do
    agreement = AgathosDaimon.contract(id)

    to_string(Map.get(turn, :surface_kind)) == "free_time" and resident_turn?(id, turn) and
      not is_nil(agreement.in_force) and agreement.solo_sessions_private and
      match?(
        {:ok, %{resident_id: ^id, kind: "free_time", private: true, shared: false}},
        Kumbukumbu.visible_session({:resident, id}, Map.get(turn, :session_key))
      )
  end

  defp private_solo?(_id, _turn), do: false

  defp change("set_core", %{"families" => names}, state, _now) do
    with {:ok, names} <- families(names),
         do: {:ok, %{state | "core" => names}, state["core"], names}
  end

  defp change("set_kind", %{"kind" => kind} = args, state, _now) do
    if Selections.known_kind?(kind) do
      existing = state["overrides"]
      before = existing[kind]

      case args do
        %{"clear" => true} when not is_map_key(args, "families") ->
          {:ok, %{state | "overrides" => Map.delete(existing, kind)}, before, nil}

        %{"families" => names} when not is_map_key(args, "clear") ->
          with {:ok, names} <- families(names) do
            {:ok, %{state | "overrides" => Map.put(existing, kind, names)}, before, names}
          end

        _ ->
          {:error, "Give families or clear the kind, one at a time."}
      end
    else
      {:error, "That surface kind is unknown."}
    end
  end

  defp change("define", %{"name" => name, "families" => names} = args, state, _now) do
    previous = Map.get(args, "previous_name", name)
    existing = state["selections"]

    with {:ok, names} <- families(names),
         :ok <- valid_name(name),
         :ok <- rename_allowed(existing, previous, name) do
      before = existing[previous]
      provenance = (before && before["provenance"]) || %{"source" => "resident"}
      selection = %{"name" => name, "families" => names, "provenance" => provenance}
      updated = existing |> Map.delete(previous) |> Map.put(name, selection)
      {:ok, %{state | "selections" => updated}, before, selection}
    end
  end

  defp change("remove", %{"name" => name}, state, _now) do
    case Map.pop(state["selections"], name) do
      {nil, _} -> {:error, "That is not one of your custom or adopted selections."}
      {selection, rest} -> {:ok, %{state | "selections" => rest}, selection, nil}
    end
  end

  defp change("adopt", %{"proposal" => number} = args, state, now) do
    with {:ok, proposal} <- open_proposal(state, number),
         name = Map.get(args, "name", "proposal-#{number}"),
         :ok <- valid_name(name),
         false <- Map.has_key?(state["selections"], name) do
      selection = %{
        "name" => name,
        "families" => proposal["pair"],
        "provenance" => %{
          "source" => "platform_proposed",
          "proposal" => number,
          "resident_adopted_at" => DateTime.to_iso8601(now)
        }
      }

      next =
        state
        |> put_in(["selections", name], selection)
        |> put_in(["proposals", to_string(number), "status"], "adopted")

      {:ok, next, proposal, selection}
    else
      true -> {:error, "That selection name is already in use."}
      {:error, _} = error -> error
    end
  end

  defp change("decline", %{"proposal" => number}, state, now) do
    with {:ok, proposal} <- open_proposal(state, number) do
      quiet = Config.fetch!(:brain, :co_use_decline_quiet_days)

      declined =
        Map.merge(proposal, %{
          "status" => "declined",
          "declined_at" => DateTime.to_iso8601(now),
          "next_eligible_date" => DateTime.add(now, quiet, :day) |> DateTime.to_iso8601()
        })

      {:ok, put_in(state["proposals"][to_string(number)], declined), proposal, declined}
    end
  end

  defp change("co_use", %{"on" => on}, state, now) when is_boolean(on) do
    current = state["co_use"]

    next =
      case {current, on} do
        {false, true} ->
          Map.merge(state, %{
            "co_use" => true,
            "consent" => state["event"] + 1,
            "enabled_at" => DateTime.to_iso8601(now)
          })

        {true, false} ->
          proposals =
            Map.new(state["proposals"], fn {id, proposal} ->
              {id,
               if(proposal["status"] == "open",
                 do: %{proposal | "status" => "withdrawn"},
                 else: proposal
               )}
            end)

          Map.merge(state, %{
            "proposals" => proposals,
            "co_use" => false,
            "consent" => nil,
            "enabled_at" => nil
          })

        _ ->
          state
      end

    {:ok, next, current, on}
  end

  defp change(_action, _args, _state, _now),
    do: {:error, "Give the arguments named in surface help."}

  defp open_proposal(state, number) when is_integer(number) do
    case state["proposals"][to_string(number)] do
      %{"status" => "open"} = proposal -> {:ok, proposal}
      _ -> {:error, "That proposal is not open."}
    end
  end

  defp open_proposal(_state, _number), do: {:error, "Name the proposal by number."}

  defp valid_name(name) when is_binary(name) do
    if String.trim(name) == name and name not in [""] and byte_size(name) <= 120 and
         not Map.has_key?(Selections.shipped(), name) and
         not Enum.any?(Action.all(), &(&1.family == name)),
       do: :ok,
       else: {:error, "Choose a name outside the family and shipped selection names."}
  end

  defp valid_name(_), do: {:error, "Choose a selection name."}
  defp rename_allowed(_existing, name, name), do: :ok

  defp rename_allowed(existing, previous, name) do
    cond do
      not Map.has_key?(existing, previous) -> {:error, "The selection to rename is not yours."}
      Map.has_key?(existing, name) -> {:error, "That selection name is already in use."}
      true -> :ok
    end
  end

  defp families(names) when is_list(names) do
    known = Action.all() |> Enum.map(& &1.family) |> MapSet.new()

    case Enum.find(names, &(not MapSet.member?(known, &1))) do
      nil ->
        if Enum.all?(names, &is_binary/1),
          do: {:ok, Enum.uniq(names)},
          else: {:error, "Use whole family names."}

      other ->
        case if(is_binary(other), do: Action.previous(other)) do
          %{family: family} -> {:error, "Use the whole family #{family}."}
          _ -> {:error, "Use whole family names from surface help."}
        end
    end
  end

  defp families(_), do: {:error, "Use a list of whole family names."}

  defp state(id) do
    Repo.one(from(s in @state, where: s.resident_id == type(^id, :binary_id), select: s.state)) ||
      @empty
  end

  defp locked_state(id) do
    Repo.insert_all(@state, [%{resident_id: Ecto.UUID.dump!(id), state: @empty}],
      on_conflict: :nothing
    )

    Repo.one!(
      from(s in @state,
        where: s.resident_id == type(^id, :binary_id),
        lock: "FOR UPDATE",
        select: s.state
      )
    )
  end

  defp persist(id, state) do
    Repo.update_all(from(s in @state, where: s.resident_id == type(^id, :binary_id)),
      set: [state: state]
    )
  end

  defp eligible?(
         %{"co_use" => true, "consent" => consent, "enabled_at" => at},
         consent,
         %DateTime{} = opened
       ) do
    {:ok, enabling, _} = DateTime.from_iso8601(at)
    DateTime.compare(opened, enabling) == :gt
  end

  defp eligible?(_state, _consent, _opened), do: false

  defp uncounted?(id, marker, week) do
    {count, _} =
      Repo.insert_all(@markers, [%{resident_id: Ecto.UUID.dump!(id), marker: marker, week: week}],
        on_conflict: :nothing
      )

    count == 1
  end

  defp count_week(id, state, kind, families, week, now) do
    families = families |> Enum.uniq() |> Enum.sort()
    pairs = for left <- families, right <- families, left < right, do: left <> "/" <> right
    current = week_counts(id, kind, week)

    updated = %{
      "turns" => current["turns"] + 1,
      "pairs" => Enum.reduce(pairs, current["pairs"], &Map.update(&2, &1, 1, fn n -> n + 1 end))
    }

    Repo.insert_all(
      @weeks,
      [%{resident_id: Ecto.UUID.dump!(id), kind: kind, week: week, data: updated}],
      on_conflict: {:replace, [:data]},
      conflict_target: [:resident_id, :week, :kind]
    )

    previous_week = Date.add(week, -7)
    previous = week_counts(id, kind, previous_week)

    if previous["turns"] > 0 and Date.compare(previous_week, retention_floor(Clock.now())) != :lt do
      next = propose(id, state, kind, previous_week, week, previous, updated, now)
      if next != state, do: persist(id, next)
    end
  end

  defp propose(id, state, kind, previous_week, week, previous, current, now) do
    minimum = Config.fetch!(:brain, :co_use_min_pair_turns)
    share = Config.fetch!(:brain, :co_use_min_share_percent)
    turns = previous["turns"] + current["turns"]

    Enum.reduce(Enum.sort(current["pairs"]), state, fn {pair, count}, acc ->
      together = count + Map.get(previous["pairs"], pair, 0)
      pair = String.split(pair, "/")

      if together >= minimum and together * 100 >= share * turns and
           proposal_due?(acc["proposals"], kind, pair, previous_week, now) do
        number = acc["proposal"] + 1

        proposal = %{
          "number" => number,
          "kind" => kind,
          "pair" => pair,
          "weeks" => [Date.to_iso8601(previous_week), Date.to_iso8601(week)],
          "status" => "open"
        }

        publish(id, "proposals", number, proposal, Actor.platform())

        acc
        |> Map.put("proposal", number)
        |> put_in(["proposals", to_string(number)], proposal)
      else
        acc
      end
    end)
  end

  defp proposal_due?(proposals, kind, pair, previous_week, now) do
    proposals
    |> Map.values()
    |> Enum.filter(&(&1["kind"] == kind and &1["pair"] == pair))
    |> Enum.max_by(& &1["number"], fn -> nil end)
    |> case do
      nil ->
        true

      %{"status" => "withdrawn"} ->
        true

      %{"status" => "declined", "declined_at" => declined, "next_eligible_date" => next} ->
        {:ok, next, _} = DateTime.from_iso8601(next)
        {:ok, declined, _} = DateTime.from_iso8601(declined)

        DateTime.compare(now, next) != :lt and
          Date.compare(previous_week, DateTime.to_date(declined)) == :gt

      _ ->
        false
    end
  end

  defp week_counts(id, kind, week) do
    Repo.one(
      from(w in @weeks,
        where: w.resident_id == type(^id, :binary_id) and w.kind == ^kind and w.week == ^week,
        select: w.data
      )
    ) || %{"turns" => 0, "pairs" => %{}}
  end

  defp retention_floor(now),
    do: Date.add(week_of(now), -7 * (Config.fetch!(:brain, :co_use_retention_weeks) - 1))

  defp week_of(now) do
    date = DateTime.to_date(now)
    Date.add(date, 1 - Date.day_of_week(date))
  end

  def prune_expired do
    floor = retention_floor(Clock.now())

    Scope.platform(fn ->
      Repo.delete_all(from(w in @weeks, where: w.week < ^floor))
      Repo.delete_all(from(m in @markers, where: m.week < ^floor))
    end)

    :ok
  end

  defp prune(id, floor) do
    Repo.delete_all(
      from(w in @weeks, where: w.resident_id == type(^id, :binary_id) and w.week < ^floor)
    )

    Repo.delete_all(
      from(m in @markers, where: m.resident_id == type(^id, :binary_id) and m.week < ^floor)
    )
  end

  defp delete_counts(id) do
    Repo.delete_all(from(w in @weeks, where: w.resident_id == type(^id, :binary_id)))
    Repo.delete_all(from(m in @markers, where: m.resident_id == type(^id, :binary_id)))
  end

  defp publish_withdrawals(id, before, after_state) do
    for {number, %{"status" => "open"}} <- before do
      proposal = after_state[number]
      publish(id, "withdrawals", proposal["number"], proposal, Actor.platform())
    end
  end

  defp publish(id, folder, number, record, actor) do
    SurfaceRecordWorker.new(%{
      "resident_id" => id,
      "path" => "surface/#{folder}/#{number}.json",
      "record" => record,
      "actor" => Jason.decode!(Jason.encode!(actor))
    })
    |> Oban.insert!()
  end
end
