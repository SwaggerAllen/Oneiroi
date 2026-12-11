defmodule Oneiroi.Ethos.Intentions do
  @moduledoc """
  Change intentions (ethos#26): her wish to change something that
  already exists (an open seed, a habit, a live soul line, a position),
  recorded in her words with its origin turn, aimed at a target that
  must resolve, and closed once, by her alone: `acted`, naming the
  change made through the target's own control, or `dropped`, with a
  note. A record of its own and never a seed: it takes no citation,
  counts no day, never graduates, is never embedded in the lane and
  never edits its target. Nothing closes one by inference.

  A position is judgement's row, and judgement reads this system rather
  than the reverse (ethos#4), so a position target, and a position named
  as the change that acted on one, are resolved by the brain before it
  calls here (brain#176); every other kind is resolved here.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Ethos.Commands
  alias Oneiroi.Ethos.Edge
  alias Oneiroi.Ethos.Error
  alias Oneiroi.Ethos.Store
  alias Oneiroi.Scope

  @doc """
  Records a change intention: `target_kind` and `target_id`, her words,
  and the turn in flight as its origin (`%{session, turn}` or nil).
  The target is resolved before a number is minted, so a refusal writes
  nothing and burns no number. Returns its number.
  """
  @spec record(String.t(), String.t(), term(), String.t(), Actor.t(), map() | nil) ::
          {:ok, pos_integer()} | {:error, term()}
  def record(resident_id, target_kind, target_id, text, %Actor{} = actor, origin \\ nil) do
    with :ok <- resident_only(actor),
         :ok <- text_present(text),
         {:ok, id} <- target(resident_id, target_kind, target_id),
         {:ok, number} <- AgathosDaimon.mint_id(resident_id, "intention", actor) do
      command = %Commands.RecordIntention{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        text: text,
        target_kind: target_kind,
        target_id: id,
        origin: Edge.origin(origin)
      }

      with {:ok, _} <- Edge.dispatch(command), do: {:ok, number}
    end
  end

  @doc """
  Closes an open intention as acted: `acted_id` names the change, of the
  target's own kind, found here (a position's by the brain first). For a
  seed or a soul line target it may be nil, meaning the target itself.
  `note` is optional.
  """
  @spec act(String.t(), integer(), term(), String.t() | nil, Actor.t()) :: :ok | {:error, term()}
  def act(resident_id, number, acted_id, note, %Actor{} = actor) do
    with :ok <- resident_only(actor),
         {:ok, intention} <- fetch(resident_id, number),
         :ok <- still_open(intention),
         {:ok, id} <- change(resident_id, intention, acted_id) do
      command = %Commands.ActIntention{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        acted_kind: intention.target_kind,
        acted_id: id,
        note: blank_to_nil(note)
      }

      with {:ok, _} <- Edge.dispatch(command), do: :ok
    end
  end

  @doc "Closes an open intention as dropped, with a note; a blank note is refused by name."
  @spec drop(String.t(), integer(), String.t() | nil, Actor.t()) :: :ok | {:error, term()}
  def drop(resident_id, number, note, %Actor{} = actor) do
    with :ok <- resident_only(actor),
         :ok <- note_present(note) do
      command = %Commands.DropIntention{
        actor: actor,
        at: Clock.now(),
        note: note,
        id: resident_id,
        number: number
      }

      with {:ok, _} <- Edge.dispatch(command), do: :ok
    end
  end

  @doc "Every change intention of hers, by number."
  @spec all(String.t()) :: [Store.Intention.t()]
  def all(resident_id), do: Scope.resident(resident_id, fn -> Store.intentions() end)

  @doc "The open intentions among `rows` aimed at one target, by number: what is shown beside it."
  @spec open_on([Store.Intention.t()], String.t(), integer()) :: [Store.Intention.t()]
  def open_on(rows, kind, number) when is_list(rows) do
    id = to_string(number)
    Enum.filter(rows, &(&1.state == "open" and &1.target_kind == kind and &1.target_id == id))
  end

  @doc "One intention by number, or refused by name."
  @spec fetch(String.t(), integer()) :: {:ok, Store.Intention.t()} | {:error, term()}
  def fetch(resident_id, number) do
    case Enum.find(all(resident_id), &(&1.number == number)) do
      nil ->
        {:error, Error.new(:ethos_no_such_intention, :ethos_intentions_absent, number: number)}

      intention ->
        {:ok, intention}
    end
  end

  # A closed one is named closed before its change is looked for, so the
  # refusal says what fired; the aggregate refuses it again regardless.
  defp still_open(%{state: "open"}), do: :ok

  defp still_open(%{number: number}),
    do: {:error, Error.new(:ethos_intention_closed, :ethos_intentions_closed, number: number)}

  # ---- the target (ethos#26) ----

  # The target as its id's text, or the refusal naming it.
  defp target(resident_id, "seed", id) do
    with {:ok, n} <- number(id),
         %{state: "open"} <- Scope.resident(resident_id, fn -> find(Store.seeds(), n) end) do
      {:ok, to_string(n)}
    else
      _absent_or_closed ->
        {:error,
         Error.new(
           :ethos_intention_target_absent,
           :ethos_intentions_seed_not_open,
           absent("seed", id)
         )}
    end
  end

  defp target(resident_id, "habit", id) do
    with {:ok, n} <- number(id),
         %{} <- Scope.resident(resident_id, fn -> find(Store.habits(), n) end) do
      {:ok, to_string(n)}
    else
      _absent ->
        {:error,
         Error.new(
           :ethos_intention_target_absent,
           :ethos_intentions_habit_absent,
           absent("habit", id)
         )}
    end
  end

  defp target(resident_id, "soul", id) do
    with {:ok, n} <- number(id),
         %{} <- find(AgathosDaimon.soul_lines(resident_id), n) do
      {:ok, to_string(n)}
    else
      _absent ->
        {:error,
         Error.new(
           :ethos_intention_target_absent,
           :ethos_intentions_soul_line_absent,
           absent("soul", id)
         )}
    end
  end

  # Resolved by the brain before the call (brain#176): a position is
  # judgement's row, out of this system's reach.
  defp target(_resident_id, "position", id) do
    case number(id) do
      {:ok, n} ->
        {:ok, to_string(n)}

      :error ->
        {:error,
         Error.new(
           :ethos_intention_target_absent,
           :ethos_intentions_position_absent,
           absent("position", id)
         )}
    end
  end

  defp target(_resident_id, kind, id),
    do:
      {:error,
       Error.new(:ethos_intention_target_absent, :ethos_intentions_kind_unknown, absent(kind, id))}

  # ---- the change that acted on it (ethos#26) ----

  # The target seed itself, wilted or graduated since the intention.
  defp change(resident_id, %{target_kind: "seed"} = i, acted_id) do
    with {:ok, n} <- number(acted_id || i.target_id),
         true <- to_string(n) == i.target_id,
         %{state: state, closed_at: %DateTime{} = at} when state != "open" <-
           Scope.resident(resident_id, fn -> find(Store.seeds(), n) end),
         true <- since?(at, i.recorded_at) do
      {:ok, to_string(n)}
    else
      _not_found ->
        {:error,
         Error.new(
           :ethos_intention_change_absent,
           :ethos_intentions_seed_change_absent,
           unfound("seed", acted_id || i.target_id)
         )}
    end
  end

  # A habit defined or revised since the intention: the target's revision
  # or a new habit_define in its place.
  defp change(resident_id, %{target_kind: "habit"} = i, acted_id) do
    with {:ok, n} <- number(acted_id),
         %{} = h <- Scope.resident(resident_id, fn -> find(Store.habits(), n) end),
         true <- since?(h.defined_at, i.recorded_at) or since?(h.revised_at, i.recorded_at) do
      {:ok, to_string(n)}
    else
      _not_found ->
        {:error,
         Error.new(
           :ethos_intention_change_absent,
           :ethos_intentions_habit_change_absent,
           unfound("habit", acted_id)
         )}
    end
  end

  # A soul edit since the intention: a live line written or reworded
  # since, or the target line itself retired (it was live when recorded).
  defp change(resident_id, %{target_kind: "soul"} = i, acted_id) do
    lines = AgathosDaimon.soul_lines(resident_id)

    with {:ok, n} <- number(acted_id || i.target_id),
         true <- soul_changed?(find(lines, n), n, i) do
      {:ok, to_string(n)}
    else
      _not_found ->
        {:error,
         Error.new(
           :ethos_intention_change_absent,
           :ethos_intentions_soul_change_absent,
           unfound("soul", acted_id || i.target_id)
         )}
    end
  end

  # Found by the brain before the call (brain#176).
  defp change(_resident_id, %{target_kind: "position"}, acted_id) do
    case number(acted_id) do
      {:ok, n} ->
        {:ok, to_string(n)}

      :error ->
        {:error,
         Error.new(
           :ethos_intention_change_absent,
           :ethos_intentions_position_change_absent,
           unfound("position", acted_id)
         )}
    end
  end

  defp soul_changed?(nil, n, i), do: to_string(n) == i.target_id

  defp soul_changed?(line, _n, i),
    do: since?(line.written_at, i.recorded_at) or since?(line.reworded_at, i.recorded_at)

  defp since?(%DateTime{} = at, %DateTime{} = recorded), do: DateTime.compare(at, recorded) != :lt
  defp since?(_at, _recorded), do: false

  defp find(rows, n), do: Enum.find(rows, &(&1.number == n))

  defp number(n) when is_integer(n) and n > 0, do: {:ok, n}

  defp number(s) when is_binary(s) do
    case Integer.parse(String.trim(s)) do
      {n, ""} when n > 0 -> {:ok, n}
      _other -> :error
    end
  end

  defp number(_other), do: :error

  defp absent(kind, id),
    do: [kind: kind, id: id, named: "#{kind} #{inspect_id(id)} does not resolve"]

  defp unfound(kind, id),
    do: [
      kind: kind,
      id: id,
      named: "no change to #{kind} #{inspect_id(id)} since the intention was recorded"
    ]

  defp inspect_id(id) when is_binary(id) or is_integer(id), do: "##{id}"
  defp inspect_id(nil), do: "(none named)"
  defp inspect_id(id), do: inspect(id)

  defp resident_only(%Actor{kind: :resident}), do: :ok

  defp resident_only(%Actor{}),
    do: {:error, Error.new(:ethos_not_the_resident, :ethos_intentions_resident_only)}

  defp text_present(text) when is_binary(text) do
    if String.trim(text) == "",
      do: {:error, Error.new(:ethos_intention_invalid, :ethos_intentions_text_blank)},
      else: :ok
  end

  defp text_present(_other),
    do: {:error, Error.new(:ethos_intention_invalid, :ethos_intentions_text_not_a_string)}

  defp note_present(note) when is_binary(note) do
    if String.trim(note) == "",
      do: {:error, Error.new(:ethos_intention_note_blank, :ethos_intentions_drop_note_blank)},
      else: :ok
  end

  defp note_present(_other),
    do: {:error, Error.new(:ethos_intention_note_blank, :ethos_intentions_drop_note_missing)}

  defp blank_to_nil(note) when is_binary(note),
    do: if(String.trim(note) == "", do: nil, else: note)

  defp blank_to_nil(_other), do: nil
end
