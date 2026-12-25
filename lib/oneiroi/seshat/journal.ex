defmodule Oneiroi.Seshat.Journal do
  @moduledoc """
  The journal aggregate on `journal-<resident_id>` (spec §6.5, F29).
  Pure: it counts the entries of each day, so an entry's number is its
  position within the day and a rebuild numbers them the same, and
  holds which todos are done.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Library,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      JournalRouter,
      Journals,
      Scene,
      SceneRouter,
      Scenes,
      Scenes.Ranges
    ]

  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.JournalCommands, as: Commands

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
    %{j | id: e.id, days: Map.put(j.days, e.day, %{count: e.number, todos: todos})}
  end

  def apply(%__MODULE__{} = j, %Events.JournalTodoDone{} = e),
    do: %{j | days: put_in(j.days, [e.day, :todos, e.number], true)}

  defp day_ok?(day), do: is_binary(day) and match?({:ok, _}, Date.from_iso8601(day))

  defp text_ok?(text), do: is_binary(text) and String.trim(text) != ""

  defp summary_ok?(nil), do: true

  defp summary_ok?(summary),
    do:
      is_binary(summary) and String.trim(summary) != "" and
        String.length(summary) <= @summary_limit
end
