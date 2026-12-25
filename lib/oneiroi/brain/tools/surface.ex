defmodule Oneiroi.Brain.Tools.Surface do
  @moduledoc """
  Her saved surface and the consented aggregate counter (brain#195–#196).
  Mutations serialize on the resident's surface row. Private counts and
  the once-per-turn marker stay in separate scoped tables; repository
  jobs carry only the public change or proposal.
  """

  require Logger

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.{Clock, Jobs}
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Brain.Tools.Selections
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Tools.SurfaceRecordWorker
  alias Oneiroi.Brain.Tools.SurfaceRows.{Change, Marker, State, Week}
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope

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
      Scope.resident(id, fn -> count_end(id, kind, families, marker, consent, opened, ended) end)
    end

    :ok
  rescue
    exception ->
      failure =
        Error.caught(:brain_surface_accounting_failed, :brain_surface_count_failed, exception)

      Logger.warning("brain: co-use accounting could not finish", Oneiroi.Error.metadata(failure))
      :ok
  end

  def turn_end(_id, _turn), do: :ok

  def execute("read", _args, %{resident_id: id}) do
    Scope.resident(id, fn ->
      history =
        Repo.all(
          from(e in Change,
            where: e.resident_id == ^id,
            order_by: [desc: e.number],
            select: e.data
          )
        )

      state(id)
      |> Map.take(~w(core core_origin overrides selections co_use))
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
          from(w in Week,
            where: w.resident_id == ^id and w.week >= ^floor,
            order_by: [desc: w.week, asc: w.kind],
            select: %{week: w.week, kind: w.kind, counts: w.data}
          )
        )
        |> Enum.flat_map(&co_use_rows/1)
      end)
    else
      {:error,
       Error.new(:brain_surface_private_required, :brain_surface_read_private,
         words: "Co-use rows require your own private solo session under the current agreement."
       )}
    end
  end

  def execute(
        action,
        args,
        %{resident_id: id, resident: %Actor{kind: :resident, id: id} = actor} = turn
      )
      when action in @actions do
    if resident_turn?(id, turn) do
      Scope.resident(id, fn -> record_change(id, actor, action, args) end)
    else
      own_turn_error()
    end
  end

  def execute(action, _args, _turn) when action in @actions, do: own_turn_error()

  def execute(_action, _args, _turn),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_unknown_action,
         words: "That surface action is unknown."
       )}

  defp count_end(id, kind, families, marker, consent, opened, ended) do
    current = locked_state(id)
    week = week_of(ended)
    floor = retention_floor(Clock.now())

    if eligible?(current, consent, opened) and Date.compare(week, floor) != :lt and
         uncounted?(id, marker, consent, week) do
      prune(id, floor)
      count_week(id, current, kind, families, week, ended)
    end
  end

  defp co_use_rows(%{week: week, kind: kind, counts: data}) do
    rows =
      for {pair, count} <- Enum.sort(data["pairs"]) do
        %{kind: kind, week: week, pair: String.split(pair, "/"), count: count}
      end

    [%{kind: kind, week: week, turns: data["turns"]} | rows]
  end

  defp record_change(id, actor, action, args) do
    current = locked_state(id)
    now = Clock.now()

    with {:ok, next, before, after_state} <- change(action, args, current, now) do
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
      Repo.insert_all(Change, [%{resident_id: id, number: number, data: event}])
      publish(id, "changes", number, event, actor)

      if action == "co_use" and before == true and after_state == false,
        do: publish_withdrawals(id, current["proposals"], next["proposals"])

      event
    end
  end

  defp own_turn_error,
    do:
      {:error,
       Error.new(:brain_surface_owner_required, :brain_surface_owner_required,
         words: "The surface is yours to change from your own turn."
       )}

  defp resident_turn?(id, turn) do
    Map.get(turn, :turn_ref) not in [nil, ""] and Map.get(turn, :session_key) not in [nil, ""] and
      Map.get(turn, :mode) not in [:trial, :preview, :oracle, :compaction] and
      SurfaceKind.kind_of(turn) not in [:runner, :oracle] and
      match?(
        {:ok, %{resident_id: ^id}},
        Kumbukumbu.visible_session({:resident, id}, Map.get(turn, :session_key))
      )
  end

  defp private_solo?(id, %{resident: %Actor{kind: :resident, id: id}} = turn) do
    agreement = AgathosDaimon.contract(id)

    SurfaceKind.kind_of(turn) == :free_time and resident_turn?(id, turn) and
      not is_nil(agreement.in_force) and agreement.solo_sessions_private and
      match?(
        {:ok, %{resident_id: ^id, kind: "free_time", private: true, shared: false}},
        Kumbukumbu.visible_session({:resident, id}, Map.get(turn, :session_key))
      )
  end

  defp private_solo?(_id, _turn), do: false

  defp change("set_core", %{"families" => names}, state, _now) do
    with {:ok, names} <- families(names) do
      next = Map.merge(state, %{"core" => names, "core_origin" => "resident_answer"})
      {:ok, next, state["core"], names}
    end
  end

  defp change("set_kind", %{"kind" => "unclassified"}, _state, _now),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_unclassified_override,
         words: "The unclassified fallback always expands your core."
       )}

  defp change("set_kind", %{"kind" => kind} = args, state, _now) do
    with true <- Selections.known_kind?(kind),
         {:ok, next} <- override(args) do
      overrides = state["overrides"]

      updated =
        if is_nil(next), do: Map.delete(overrides, kind), else: Map.put(overrides, kind, next)

      {:ok, %{state | "overrides" => updated}, overrides[kind], next}
    else
      false ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_unknown_kind,
           words: "That surface kind is unknown."
         )}

      {:error, _} = error ->
        error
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
      {nil, _} ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_remove_missing,
           words: "That is not one of your custom or adopted selections."
         )}

      {selection, rest} ->
        {:ok, %{state | "selections" => rest}, selection, nil}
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
      true ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_adopt_taken,
           words: "That selection name is already in use."
         )}

      {:error, _} = error ->
        error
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
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_action_args,
         words: "Give the arguments named in surface help."
       )}

  defp override(%{"clear" => true} = args) when not is_map_key(args, "families"), do: {:ok, nil}

  defp override(%{"families" => names} = args) when not is_map_key(args, "clear"),
    do: families(names)

  defp override(_),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_override_args,
         words: "Give families or clear the kind, one at a time."
       )}

  defp open_proposal(state, number) when is_integer(number) do
    case state["proposals"][to_string(number)] do
      %{"status" => "open"} = proposal ->
        {:ok, proposal}

      _ ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_proposal_closed,
           words: "That proposal is not open."
         )}
    end
  end

  defp open_proposal(_state, _number),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_proposal_number,
         words: "Name the proposal by number."
       )}

  defp valid_name(name) when is_binary(name) do
    if String.trim(name) == name and name not in [""] and byte_size(name) <= 120 and
         not Map.has_key?(Selections.shipped(), name) and
         not Enum.any?(Toolkit.action_all(), &(&1.family == name)),
       do: :ok,
       else:
         {:error,
          Error.new(:brain_surface_invalid, :brain_surface_reserved_name,
            words: "Choose a name outside the family and shipped selection names."
          )}
  end

  defp valid_name(_),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_selection_name,
         words: "Choose a selection name."
       )}

  defp rename_allowed(_existing, name, name), do: :ok

  defp rename_allowed(existing, previous, name) do
    cond do
      not Map.has_key?(existing, previous) ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_rename_missing,
           words: "The selection to rename is not yours."
         )}

      Map.has_key?(existing, name) ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_rename_taken,
           words: "That selection name is already in use."
         )}

      true ->
        :ok
    end
  end

  defp families(names) when is_list(names) do
    known = Toolkit.action_all() |> Enum.map(& &1.family) |> MapSet.new()

    case Enum.reject(names, &MapSet.member?(known, &1)) do
      [] -> {:ok, Enum.uniq(names)}
      [name | _] -> invalid_family(name)
    end
  end

  defp families(_),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_families_list,
         words: "Use a list of whole family names."
       )}

  defp invalid_family(name) when is_binary(name) do
    case Toolkit.action_previous(name) do
      %{family: family} ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_action_in_family_list,
           words: "Use the whole family #{family}."
         )}

      _ ->
        {:error,
         Error.new(:brain_surface_invalid, :brain_surface_invalid_family_name,
           words: "Use whole family names from surface help."
         )}
    end
  end

  defp invalid_family(_),
    do:
      {:error,
       Error.new(:brain_surface_invalid, :brain_surface_invalid_family_input,
         words: "Use whole family names from surface help."
       )}

  defp state(id) do
    Repo.one(from(s in State, where: s.resident_id == ^id, select: s.state)) ||
      @empty
  end

  defp locked_state(id) do
    Repo.insert_all(State, [%{resident_id: id, state: @empty}], on_conflict: :nothing)

    Repo.one!(
      from(s in State,
        where: s.resident_id == ^id,
        lock: "FOR UPDATE",
        select: s.state
      )
    )
  end

  defp persist(id, state) do
    Repo.update_all(from(s in State, where: s.resident_id == ^id),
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

  defp uncounted?(id, marker, consent, week) do
    digest =
      :crypto.hash(:sha256, [Integer.to_string(consent), "\0", marker])
      |> Base.encode16(case: :lower)

    {count, _} =
      Repo.insert_all(Marker, [%{resident_id: id, marker: digest, week: week}],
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
      Week,
      [%{resident_id: id, kind: kind, week: week, data: updated}],
      on_conflict: {:replace, [:data]},
      conflict_target: [:resident_id, :week, :kind]
    )

    previous_week = Date.add(week, -7)

    if Date.compare(previous_week, retention_floor(Clock.now())) != :lt do
      previous = week_counts(id, kind, previous_week)
      next = propose(id, state, kind, previous_week, week, previous, updated, now)
      if next != state, do: persist(id, next)
    end
  end

  defp propose(id, state, kind, previous_week, week, previous, current, now) do
    minimum = Config.fetch!(:brain, :co_use_min_pair_turns)
    share = Config.fetch!(:brain, :co_use_min_share_percent)
    turns = previous["turns"] + current["turns"]

    previous["pairs"]
    |> Map.merge(current["pairs"], fn _pair, earlier, later -> earlier + later end)
    |> Enum.sort()
    |> Enum.reduce(state, fn {pair, together}, acc ->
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
      from(w in Week,
        where: w.resident_id == ^id and w.kind == ^kind and w.week == ^week,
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
      # oneiroi:allow tenant_predicate: the platform prune of every resident's expired rows
      Repo.delete_all(from(w in Week, where: w.week < ^floor))
      # oneiroi:allow tenant_predicate: the platform prune of every resident's expired rows
      Repo.delete_all(from(m in Marker, where: m.week < ^floor))
    end)

    :ok
  end

  defp prune(id, floor) do
    Repo.delete_all(from(w in Week, where: w.resident_id == ^id and w.week < ^floor))

    Repo.delete_all(from(m in Marker, where: m.resident_id == ^id and m.week < ^floor))
  end

  defp delete_counts(id) do
    Repo.delete_all(from(w in Week, where: w.resident_id == ^id))
    Repo.delete_all(from(m in Marker, where: m.resident_id == ^id))
  end

  defp publish_withdrawals(id, before, after_state) do
    for {number, %{"status" => "open"}} <- before do
      proposal = after_state[number]
      publish(id, "withdrawals", proposal["number"], proposal, Actor.platform())
    end
  end

  defp publish(id, folder, number, record, actor) do
    {:ok, _job} =
      Jobs.enqueue(SurfaceRecordWorker, %{
        "resident_id" => id,
        "path" => "surface/#{folder}/#{number}.json",
        "record" => record,
        "actor" => Jason.decode!(Jason.encode!(actor))
      })
  end
end
