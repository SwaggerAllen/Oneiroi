defmodule Oneiroi.Seshat.Journal.Aggregate do
  @moduledoc """
  The journal aggregate on `journal-<resident_id>` (spec §6.5, F29).
  Pure: it counts the entries of each day, so an entry's number is its
  position within the day and a rebuild numbers them the same, and
  holds which todos are done.
  """

  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Journal.Commands

  defstruct [:id, days: %{}]

  @kinds ~w(plan note todo wrap)
  # The summary's bound, never the entry's (seshat#30): free text stays
  # whole, and the cap belongs to the view.
  @summary_limit 2_000

  @doc "The entry kinds, in the order the day renders them."
  def kinds, do: @kinds

  def execute(%__MODULE__{days: days}, %Commands.AddJournalEntry{} = c) do
    cond do
      not day_ok?(c.day) ->
        {:error,
         Error.new(:seshat_day_invalid, :seshat_add_entry_day_invalid, day: inspect(c.day))}

      c.kind not in @kinds ->
        {:error,
         Error.new(:seshat_entry_kind_invalid, :seshat_add_entry_kind_invalid, kinds: @kinds)}

      not text_ok?(c.text) ->
        {:error, Error.new(:seshat_entry_text_invalid, :seshat_add_entry_text_invalid)}

      not summary_ok?(c.summary) ->
        {:error, Error.new(:seshat_entry_summary_invalid, :seshat_add_entry_summary_invalid)}

      not Oneiroi.Register.ok?(c.register) ->
        {:error,
         Error.new(:seshat_register_invalid, :seshat_add_entry_register_invalid,
           registers: Oneiroi.Register.all()
         )}

      repeated = repeat(days, c) ->
        {:error,
         Error.new(:seshat_entry_exists, :seshat_add_entry_exists,
           day: c.day,
           number: repeated,
           kind: c.kind
         )}

      true ->
        %{count: count} = Map.get(days, c.day, %{count: 0, todos: %{}})

        %Events.JournalEntryAdded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          day: c.day,
          number: count + 1,
          kind: c.kind,
          text: String.trim(c.text),
          register: c.register,
          summary: c.summary && String.trim(c.summary),
          session_key: c.session_key,
          turn_ref: c.turn_ref,
          labels: c.labels
        }
    end
  end

  def execute(%__MODULE__{days: days}, %Commands.MarkTodoDone{} = c) do
    case get_in(days, [c.day, :todos, c.number]) do
      nil ->
        {:error,
         Error.new(:seshat_no_such_todo, :seshat_mark_todo_no_such_todo,
           day: c.day,
           number: c.number
         )}

      true ->
        []

      false ->
        %Events.JournalTodoDone{actor: c.actor, at: c.at, id: c.id, day: c.day, number: c.number}
    end
  end

  def apply(%__MODULE__{} = j, %Events.JournalEntryAdded{} = e) do
    day = Map.get(j.days, e.day, %{count: 0, todos: %{}})
    todos = if e.kind == "todo", do: Map.put(day.todos, e.number, false), else: day.todos
    # The latest row of each words, for a repeat (seshat/journal#2): a todo
    # done and added again is answered by its new row, never the done one;
    # replayed from every row recorded, so rows from before it count too.
    seen =
      day
      |> Map.get(:seen, %{})
      |> Map.put(words(e.kind, e.text, e.register, e.summary), e.number)

    %{j | id: e.id, days: Map.put(j.days, e.day, %{count: e.number, todos: todos, seen: seen})}
  end

  def apply(%__MODULE__{} = j, %Events.JournalTodoDone{} = e),
    do: %{j | days: put_in(j.days, [e.day, :todos, e.number], true)}

  @doc """
  The number of a day's latest row with the same words (kind, text,
  register and summary, each trimmed), or nil (seshat/journal#2): a
  repeat records nothing and answers that row, unless it is a todo
  already done, which may be added again.
  """
  @spec repeat(map(), struct()) :: pos_integer() | nil
  def repeat(days, c) do
    day = Map.get(days, c.day, %{})

    case Map.get(day, :seen, %{})[words(c.kind, c.text, c.register, c.summary)] do
      nil -> nil
      n -> if c.kind == "todo" and get_in(day, [:todos, n]) == true, do: nil, else: n
    end
  end

  defp words(kind, text, register, summary) do
    trim = fn
      nil -> nil
      t when is_binary(t) -> String.trim(t)
      other -> other
    end

    :crypto.hash(:sha256, :erlang.term_to_binary({kind, trim.(text), register, trim.(summary)}))
  end

  defp day_ok?(day), do: is_binary(day) and match?({:ok, _}, Date.from_iso8601(day))

  defp text_ok?(text), do: is_binary(text) and String.trim(text) != ""

  defp summary_ok?(nil), do: true

  defp summary_ok?(summary),
    do:
      is_binary(summary) and String.trim(summary) != "" and
        String.length(summary) <= @summary_limit
end
