defmodule Oneiroi.Seshat.Journal.Journals do
  @moduledoc """
  The journal (spec §6.5, F29): rows as the queryable spine, the day's
  file as the narrative rendered from them, the plan-versus-actuals
  delta the audits read. The day row is the schedule's (sunna#9): the
  journal asks the schedule to open a day it reaches first, so a day
  written before any check-in is a row too (seshat#21). Every entry
  re-renders `journal/<day>.md` into the repository through the
  library's core write, so the day is a registered, indexed document
  whose citations are edges and which `<slug>:journal/<day>` resolves to.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Journal.Aggregate
  alias Oneiroi.Seshat.Journal.Commands
  alias Oneiroi.Seshat.Journal.JournalRouter, as: Router
  alias Oneiroi.Seshat.Journal.RenderWorker
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.Sunna

  # A day's file is rendered from its rows (`Oneiroi.SimaQian.RowsFile`).
  @behaviour Oneiroi.SimaQian.RowsFile

  # Nothing writes unclassified (kumbukumbu#134): a row with no turn to
  # label from (the witness's, the platform's, an import's, or hers with
  # none given) is the common room; a resident's tool gives its turn's.
  @common_room [%{"kind" => "common_room"}]

  @headings %{"plan" => "Plan", "note" => "Notes", "todo" => "To do", "wrap" => "Wrap"}

  @doc "Adds an entry to a day (today in the resident's zone when nil); opens the day row if the schedule has not; renders the day's file."
  def add(resident_id, day, kind, text, %Actor{} = actor),
    do: add(resident_id, day, kind, text, nil, actor)

  @doc """
  Adds an entry with its register (correction, praise, instruction, play
  or nil; spec §6.13, P8) and, in `opts`, a `summary:` of at most 2,000
  characters for an entry longer than the turn's view shows (seshat#30).
  """
  def add(resident_id, day, kind, text, register, %Actor{} = actor, opts \\ []) do
    day = day || today(resident_id)

    # Each citation new in the row resolves for its writer, or nothing
    # is written; a short form is stored canonical (seshat#148).
    with {:ok, %{text: text, summary: summary}, rewrites} <-
           Citations.at_write_check_fields(actor, %{text: text, summary: opts[:summary]}, [
             :text,
             :summary
           ]),
         :ok <- open_day(resident_id, day, actor) do
      command = %Commands.AddJournalEntry{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        day: day,
        kind: kind,
        text: text,
        register: register,
        summary: blank_to_nil(summary),
        session_key: opts[:provenance][:session_key],
        turn_ref: opts[:provenance][:turn_ref],
        labels: opts[:provenance][:labels] || @common_room
      }

      with {:ok, done} <- added(resident_id, command, actor) do
        {:ok, Map.merge(%{day: day, kind: kind, rewrites: rewrites}, done)}
      end
    end
  end

  # The row's dispatch, as recorded: its number, and the day's file
  # rendered; a repeat of a row the day holds, that row's number and
  # nothing recorded (seshat/journal#2), the day's file rendered so it
  # holds the row; recorded with the read copy late (seshat/journal#3),
  # its number from the aggregate's own state when it can be had, and the
  # day's file rendered once the copy holds the row, here or by a retried
  # job, never from rows that lack it. Once the row is recorded the answer
  # says so whatever the render does: a failed render is logged and left
  # to the job.
  defp added(resident_id, command, actor) do
    case Router.dispatch_sited(command) do
      {:ok, [event]} ->
        :ok = cite_row(resident_id, command, event.number, event.at)
        _rendered = rendered(resident_id, command.day, :now, actor)
        {:ok, %{number: event.number}}

      {:error, %{kind: :seshat_entry_exists} = e} ->
        number = Keyword.fetch!(e.details, :number)
        _rendered = rendered(resident_id, command.day, {:row, number}, actor)
        {:ok, %{number: number, already: true}}

      {:error, %{cause: :consistency_timeout}} ->
        number = recorded_number(resident_id, command)
        _rendered = rendered(resident_id, command.day, {:row, number}, actor)
        if number, do: :ok = cite_row(resident_id, command, number, command.at)
        {:ok, %{number: number, late: true}}

      other ->
        other
    end
  end

  defp rendered(resident_id, day, wait, actor),
    do: RenderWorker.rendered(resident_id, "journal", day, wait, actor)

  # The row holds its citations as a record nobody edits (seshat#145).
  defp cite_row(resident_id, command, number, at) do
    Citations.record_citers_record(
      resident_id,
      "journal",
      "#{command.day}/#{number}",
      Enum.join(Enum.reject([command.text, command.summary], &is_nil/1), "\n"),
      at
    )
  end

  @doc "How many rows the aggregate holds for a day, the read copy aside (seshat/journal#3)."
  @spec recorded_count(String.t(), String.t()) :: non_neg_integer()
  def recorded_count(resident_id, day),
    do:
      resident_id
      |> state()
      |> Map.get(:days, %{})
      |> Map.get(day, %{count: 0})
      |> Map.get(:count)

  defp state(resident_id),
    do:
      Commanded.aggregate_state(
        Module.concat([Oneiroi, Commanded]),
        Aggregate,
        Router.__stream_prefix__() <> resident_id
      )

  # The row's number as the aggregate holds it, the read copy aside:
  # the day's row with these words, which is the one just recorded.
  defp recorded_number(resident_id, command) do
    Aggregate.repeat(state(resident_id).days, command)
  rescue
    # Unknown, then: the render waits on the day's count instead.
    exception ->
      _ = Error.caught(:seshat_day_rows_late, :seshat_journal_number_unread, exception)
      nil
  end

  @doc "Whether the read copy holds a day's row `number`."
  @spec held?(String.t(), String.t(), pos_integer()) :: boolean()
  def held?(resident_id, day, number),
    do:
      Enum.any?(
        Scope.resident(resident_id, fn -> Tables.journal_entries(day) end),
        &(&1.number == number)
      )

  @doc "Whether the read copy holds a day's todo `number` marked done (seshat/journal#3)."
  @spec done_held?(String.t(), String.t(), pos_integer()) :: boolean()
  def done_held?(resident_id, day, number),
    do:
      Enum.any?(
        Scope.resident(resident_id, fn -> Tables.journal_entries(day) end),
        &(&1.number == number and not is_nil(&1.done_at))
      )

  @doc """
  Adds entries an import carried from another platform's notes (seshat
  #26): each `%{day, kind, text}` in order, held to its shape and not
  the length limit, then each day's file rendered once, so a day of two
  hundred notes is one write and one index rather than two hundred.
  Returns how many were added.
  """
  def import_entries(resident_id, entries, %Actor{} = actor) when is_list(entries) do
    days = entries |> Enum.map(& &1.day) |> Enum.uniq()

    with :ok <- each(days, &open_day(resident_id, &1, actor)),
         {:ok, added} <- import_each(resident_id, entries, actor) do
      # Recorded, so the import's answer stands whatever a render does
      # (seshat/journal#3): each day renders once the copy holds its count.
      Enum.each(days, &rendered(resident_id, &1, {:row, nil}, actor))
      {:ok, added}
    end
  end

  # How many rows were added: one recorded with its read copy late is
  # added; one whose words the day already holds is the row there
  # (seshat/journal#2), so the import goes on past it.
  defp import_each(resident_id, entries, actor) do
    Enum.reduce_while(entries, {:ok, 0}, fn entry, {:ok, n} ->
      case import_entry(resident_id, entry, actor) do
        {:ok, _} -> {:cont, {:ok, n + 1}}
        {:error, %{cause: :consistency_timeout}} -> {:cont, {:ok, n + 1}}
        {:error, %{kind: :seshat_entry_exists}} -> {:cont, {:ok, n}}
        other -> {:halt, other}
      end
    end)
  end

  defp import_entry(resident_id, entry, actor) do
    command = %Commands.AddJournalEntry{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: entry.day,
      kind: entry.kind,
      text: entry.text,
      register: nil,
      imported: true,
      # Nothing writes unclassified (kumbukumbu#134): no turn of hers
      # wrote it, and she or her witness classifies it after.
      labels: @common_room
    }

    Router.dispatch_sited(command)
  end

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        other -> {:halt, other}
      end
    end)
  end

  @doc "The entries written since an instant, oldest first."
  def entries_since(resident_id, %DateTime{} = since),
    do: Scope.resident(resident_id, fn -> Tables.journal_entries_since(since) end)

  @doc """
  The query of her journal rows at the `{day, number}` pairs recall may
  show (kumbukumbu/retrieval#5), for its admission to run; nil for none.
  """
  def recall(resident_id, pairs, today, locked),
    do: Tables.journal_recall(resident_id, pairs, today, locked)

  @doc "The query of her scenes at the `{day, number}` pairs up to `today`, for recall's admission to run; nil for none."
  def scenes_recall(resident_id, pairs, today),
    do: Tables.scenes_recall(resident_id, pairs, today)

  @doc "Marks a todo done; renders the day's file once the read copy holds it done."
  def done(resident_id, day, number, %Actor{} = actor) do
    command = %Commands.MarkTodoDone{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      number: number
    }

    case Router.dispatch_sited(command) do
      # Done now or before: the day's file is rendered to hold it.
      {:ok, _} ->
        _rendered = rendered(resident_id, day, {:done, number}, actor)
        :ok

      # Recorded with the read copy late (seshat/journal#3): the day's
      # file is rendered once the copy holds the todo done, by the job.
      {:error, %{cause: :consistency_timeout}} ->
        _rendered = rendered(resident_id, day, {:done, number}, actor)
        :ok

      other ->
        other
    end
  end

  @doc "A day: its row, its entries in order, and the delta; nil when the schedule never opened it."
  def day(resident_id, day) do
    case Sunna.day(resident_id, day) do
      nil ->
        nil

      row ->
        # Each row's labels as derived again where they were (kumbukumbu#101).
        entries =
          Oneiroi.Kumbukumbu.with_derived(
            resident_id,
            "journal",
            Scope.resident(resident_id, fn -> Tables.journal_entries(day) end),
            &"#{&1.day}/#{&1.number}"
          )

        %{day: day, opened_at: row.opened_at, entries: entries, delta: delta(entries)}
    end
  end

  @doc "The written versions and journal rows in `[from, to)`, as kept (kumbukumbu#101's derivation)."
  def written_between(resident_id, from_at, to_at),
    do:
      Scope.resident(resident_id, fn ->
        %{
          versions: Tables.written_between(from_at, to_at),
          journal: Tables.journal_written_between(from_at, to_at)
        }
      end)

  @doc "The latest days with their deltas, newest first."
  def days(resident_id, limit) do
    rows = Sunna.days(resident_id, limit)
    keys = Enum.map(rows, & &1.day)
    counts = Scope.resident(resident_id, fn -> Tables.journal_counts(keys) end)

    Enum.map(rows, fn row ->
      %{
        day: row.day,
        opened_at: row.opened_at,
        delta: delta_of_counts(Map.get(counts, row.day, %{}))
      }
    end)
  end

  @doc """
  The marks of the listed days she wrote in (sunna#48): day to its delta,
  counted in one statement; a day with no entry is left out. Counts only,
  never words.
  """
  def marks(_resident_id, []), do: %{}

  def marks(resident_id, days) do
    resident_id
    |> Scope.resident(fn -> Tables.journal_counts(days) end)
    |> Map.new(fn {day, counts} -> {day, delta_of_counts(counts)} end)
  end

  @doc """
  The plan-versus-actuals delta of a day's entries: how many of each
  kind, how many todos are done, and whether the day was planned and
  never wrapped, which is what the audit counts (huginn-muninn#15).
  """
  def delta(entries) do
    counts =
      entries
      |> Enum.group_by(& &1.kind)
      |> Map.new(fn {kind, rows} -> {kind, length(rows)} end)

    done = Enum.count(entries, &(&1.kind == "todo" and not is_nil(&1.done_at)))
    delta_of_counts(Map.put(counts, "done", done))
  end

  defp delta_of_counts(counts) do
    plan = Map.get(counts, "plan", 0)
    wrap = Map.get(counts, "wrap", 0)

    %{
      plan: plan,
      note: Map.get(counts, "note", 0),
      todo: Map.get(counts, "todo", 0),
      done: Map.get(counts, "done", 0),
      wrap: wrap,
      unwrapped: plan > 0 and wrap == 0
    }
  end

  @doc "Days before today, among the last `days` opened, that were planned and never wrapped: the delta the audit reads."
  def unwrapped_days(resident_id, days) do
    today = today(resident_id)

    resident_id
    |> days(days + 1)
    |> Enum.reject(&(&1.day == today))
    |> Enum.take(days)
    |> Enum.filter(& &1.delta.unwrapped)
    |> Enum.map(& &1.day)
  end

  @doc """
  Today's journal as the timeline reads it (brain#67): the day and each
  row as an event line, its number, kind, instant, opening line and
  whether a todo is done; never the whole row.
  """
  def lines(resident_id) do
    day = today(resident_id)

    entries =
      for e <- derived_entries(resident_id, day) do
        %{
          number: e.number,
          ref: Ref.target("journal", [day, e.number]),
          kind: e.kind,
          at: e.at,
          first: first_line(Map.get(e, :summary) || e.text),
          done: not is_nil(e.done_at),
          # Its labels as they stand (kumbukumbu#84, #101), for whoever shows it.
          labels: Map.get(e, :labels)
        }
      end

    {day, entries}
  end

  defp first_line(text) do
    line = text |> String.split("\n") |> Enum.find("", &(String.trim(&1) != "")) |> String.trim()
    if String.length(line) > 140, do: String.slice(line, 0, 139) <> "…", else: line
  end

  # A day's rows, each with its labels as they stand: derived again
  # where they were (kumbukumbu#101), else as kept.
  defp derived_entries(resident_id, day),
    do:
      Oneiroi.Kumbukumbu.with_derived(
        resident_id,
        "journal",
        Scope.resident(resident_id, fn -> Tables.journal_entries(day) end),
        &"#{&1.day}/#{&1.number}"
      )

  @doc """
  Today's journal as the brain reads it, with its rows as pieces
  (kumbukumbu/domains#12): `{text, [%{ref, labels, text}]}`, each piece's words
  the exact line the row renders to, its labels the row's as they stand.
  """
  @spec text_pieces(String.t()) :: {String.t(), [map()]}
  def text_pieces(resident_id) do
    day = today(resident_id)

    case derived_entries(resident_id, day) do
      [] ->
        {"", []}

      entries ->
        viewed = Enum.map(entries, &viewed/1)

        pieces =
          for e <- viewed,
              do: %{
                ref: Ref.target("journal", [day, e.number]),
                labels: Map.get(e, :labels),
                text: line(e)
              }

        {render(day, viewed), pieces}
    end
  end

  @doc """
  A day's rows with their labels as they stand (kumbukumbu#101, #111),
  for a check made row by row (janus#109): `[%{number, labels}]`, nil
  labels where a row kept none.
  """
  @spec day_labels(String.t(), String.t()) :: [map()]
  def day_labels(resident_id, day),
    do:
      for(
        e <- derived_entries(resident_id, day),
        do: %{number: e.number, labels: Map.get(e, :labels)}
      )

  @doc """
  A day's file words with the rows `held` names replaced in place
  (janus#109): `held` maps a row's number to the words that stand for
  it, every other row as the day's file renders it.
  """
  @spec day_held_out(String.t(), String.t(), %{pos_integer() => String.t()}) :: String.t()
  def day_held_out(resident_id, day, held) do
    entries = Scope.resident(resident_id, fn -> Tables.journal_entries(day) end)

    render(
      day,
      Enum.map(entries, fn e ->
        case Map.fetch(held, e.number) do
          {:ok, words} -> %{e | text: words}
          :error -> e
        end
      end)
    )
  end

  @doc "Today's journal as the section the brain reads; empty when the day has no entry."
  @spec text(String.t()) :: String.t()
  def text(resident_id) do
    day = today(resident_id)

    case Scope.resident(resident_id, fn -> Tables.journal_entries(day) end) do
      [] -> ""
      entries -> render(day, Enum.map(entries, &viewed/1))
    end
  end

  # What the turn's journal section shows of an entry (seshat#30): the
  # whole of one under the view's bound; of a longer one, its summary, or
  # its opening cut at a line or a sentence when it has none, saying in
  # either case how long the whole is and where it reads. The row and the
  # day's file keep every word: the cap belongs to the view.
  @view_chars 2_000
  defp viewed(%{text: text} = e) do
    length = String.length(text)

    cond do
      length <= @view_chars ->
        e

      summary = Map.get(e, :summary) ->
        %{
          e
          | text:
              "#{summary}\n(summary; the whole entry is #{length} characters, in journal_read)"
        }

      true ->
        %{
          e
          | text:
              "#{opening(text)} …\n(the opening; the whole entry is #{length} characters, in journal_read)"
        }
    end
  end

  # The longest opening under the bound that ends at a line, else at a
  # sentence (keeping its full stop), else at a word, else the bound.
  defp opening(text) do
    cut = String.slice(text, 0, @view_chars)

    end_at =
      last_match(cut, "\n", 0) || last_match(cut, ". ", 1) || last_match(cut, " ", 0) ||
        byte_size(cut)

    cut |> binary_part(0, end_at) |> String.trim_trailing()
  end

  # The byte offset after which to cut: the last match of `mark`, plus
  # `keep` bytes of it.
  defp last_match(text, mark, keep) do
    case :binary.matches(text, mark) do
      [] -> nil
      found -> found |> List.last() |> elem(0) |> Kernel.+(keep)
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(text),
    do: if(String.trim(to_string(text)) == "", do: nil, else: to_string(text))

  @doc "The day's narrative, rendered from its rows: a heading per kind in the journal's order, todos with their state."
  @spec render(String.t(), [map()]) :: String.t()
  @impl Oneiroi.SimaQian.RowsFile
  def render(day, entries), do: render_titled(day, entries, "")

  @doc "Where a day's file is: `journal/<day>.md`, its first part when it is split."
  @spec path(String.t()) :: String.t()
  @impl Oneiroi.SimaQian.RowsFile
  def path(day), do: part_path(day, 1)

  @doc "The day's files, `{path, content}`: one, or its parts past the library's bound (seshat#26)."
  @spec files(String.t(), [map()]) :: [{String.t(), String.t()}]
  @impl Oneiroi.SimaQian.RowsFile
  def files(day, entries), do: files(day, entries, Config.fetch!(:seshat, :document_bytes))

  @doc "Row boundaries from the same renderer as the day file, including split days."
  def parts(resident_id, day, entries), do: layout(day, annotate(resident_id, day, entries), "")

  def file_parts(resident_id, day, path) do
    entries = annotate(resident_id, day, derived_entries(resident_id, day))
    bound = Config.fetch!(:seshat, :document_bytes)

    parts =
      if byte_size(render(day, entries)) <= bound, do: [entries], else: split(entries, bound)

    parts
    |> Enum.with_index(1)
    |> Enum.find_value(fn {part, n} ->
      if path == part_path(day, n), do: layout(day, part, tail(day, n, length(parts)))
    end)
  end

  defp render_titled(day, entries, tail) do
    Enum.map_join(layout(day, entries, tail), fn
      {_, words} -> words
      text -> text
    end)
  end

  defp layout(day, entries, tail) do
    sections =
      Aggregate.kinds()
      |> Enum.map(fn kind -> {kind, Enum.filter(entries, &(&1.kind == kind))} end)
      |> Enum.reject(fn {_kind, rows} -> rows == [] end)
      |> Enum.map(fn {kind, rows} ->
        ["## " <> @headings[kind] <> "\n\n", Enum.map_intersperse(rows, "\n", &row_parts/1)]
      end)
      |> Enum.intersperse("\n\n")

    List.flatten(["# " <> day <> "\n\n", sections, "\n", tail])
  end

  defp row_parts(e) do
    box = if e.kind == "todo", do: if(e.done_at, do: "[x] ", else: "[ ] "), else: ""
    ["- #{box}(#{e.number}) ", {e, indented(e.text) <> annotated(e)}]
  end

  defp line(e) do
    [prefix, {_, words}] = row_parts(e)
    prefix <> words
  end

  # A row corrected through the memory door (seshat#22, #136): the row's
  # words unchanged, each correction annotated beneath it.
  defp annotated(%{annotations: [_ | _] = notes}),
    do: Enum.map_join(notes, "", &"\n  - _Annotated: #{Annotations.rendered(&1)}_")

  defp annotated(_e), do: ""

  # An entry of several lines stays one item of the list: an imported
  # note is often paragraphs (seshat#26), and an unindented second
  # line would end the list in any Markdown reader.
  defp indented(text) do
    [first | rest] = String.split(text, "\n")
    Enum.join([first | Enum.map(rest, &if(&1 == "", do: "", else: "  " <> &1))], "\n")
  end

  # The file follows the rows: written through the library's core write
  # (the journal kind is the platform's, seshat#13), registered and
  # indexed like any document.
  defp render_day(resident_id, day, actor) do
    entries = Scope.resident(resident_id, fn -> Tables.journal_entries(day) end)

    Library.rows_files_write(
      __MODULE__,
      resident_id,
      day,
      annotate(resident_id, day, entries),
      actor
    )
  end

  @doc "A day's narrative as its file reads, each corrected row with its annotations beneath it (seshat#22, #136)."
  @spec render_annotated(String.t(), String.t(), [map()]) :: String.t()
  def render_annotated(resident_id, day, entries),
    do: render(day, annotate(resident_id, day, entries))

  defp annotate(resident_id, day, entries) do
    notes = Annotations.under(resident_id, "journal/#{day}#")

    Enum.map(entries, fn e ->
      case Map.get(notes, "journal/#{day}##{e.number}") do
        nil -> e
        rows -> e |> Map.delete(:__struct__) |> Map.put(:annotations, rows)
      end
    end)
  end

  @doc "Renders a day's file again from its rows and their annotations (seshat#22, #136)."
  @spec rerender(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def rerender(resident_id, day, %Actor{} = actor), do: render_day(resident_id, day, actor)

  # A day is one file while it fits the library's bound. One that does
  # not is split into parts, `journal/<day>.md` then `<day>-2.md` and
  # on, each saying where the day goes on (seshat#26): Lily's import
  # put 196 of David's notes on one day, 344 KB against a 256 KB bound,
  # and the whole import failed on that one write. A live day, at two
  # thousand characters an entry, has never come near it.
  defp files(day, entries, bound) do
    whole = render(day, entries)

    if byte_size(whole) <= bound do
      [{Ref.document_path("journal", day), whole}]
    else
      parts = split(entries, bound)
      count = length(parts)

      parts
      |> Enum.with_index(1)
      |> Enum.map(fn {part, n} ->
        {part_path(day, n), render_titled(day, part, tail(day, n, count))}
      end)
    end
  end

  defp tail(_day, count, count), do: ""
  defp tail(day, n, _count), do: "\nThe day goes on in `#{part_path(day, n + 1)}`.\n"

  @doc "The day a journal day file (or one of its parts) holds, `{:ok, day}`, or `:error` for any other path."
  @spec day_of(String.t()) :: {:ok, String.t()} | :error
  def day_of(path) do
    case Regex.run(~r"\Ajournal/(\d{4}-\d{2}-\d{2})(?:-\d+)?\.md\z", to_string(path)) do
      [_, day] -> {:ok, day}
      _other -> :error
    end
  end

  @doc """
  A day file's labels as a kept ledger (kumbukumbu#134): the union of its
  rows' labels as they stand (her classification, else the labels
  pass's, else as kept), read at the check, so a row reclassified
  reclassifies its day; a row with none is unclassified, and an empty
  day the common room. The file holds their words, so it holds theirs.
  """
  @spec day_ledger(String.t(), String.t()) :: [map()]
  def day_ledger(resident_id, day) do
    labels =
      resident_id
      |> Oneiroi.Kumbukumbu.with_derived(
        "journal",
        Scope.resident(resident_id, fn -> Tables.journal_entries(day) end),
        &"#{&1.day}/#{&1.number}"
      )
      |> Enum.flat_map(fn e ->
        case e.labels do
          [_ | _] = labels -> labels
          _none -> [%{"kind" => "unclassified"}]
        end
      end)
      |> Enum.uniq()

    Oneiroi.Kumbukumbu.labels_ledger(if labels == [], do: @common_room, else: labels)
  end

  defp part_path(day, 1), do: Ref.document_path("journal", day)
  defp part_path(day, n), do: "journal/#{day}-#{n}.md"

  # Greedy, in the day's order, under the bound less room for the
  # headings and the line that says where the day goes on. An entry
  # larger than that alone is a part of its own, which the write then
  # refuses by name.
  @part_room 1_024
  defp split(entries, bound) do
    budget = bound - @part_room

    entries
    |> Enum.chunk_while(
      {[], 0},
      fn e, {acc, size} ->
        bytes = byte_size(line(e)) + 1

        if acc != [] and size + bytes > budget,
          do: {:cont, Enum.reverse(acc), {[e], bytes}},
          else: {:cont, {[e | acc], size + bytes}}
      end,
      fn
        {[], _size} -> {:cont, {[], 0}}
        {acc, _size} -> {:cont, Enum.reverse(acc), {[], 0}}
      end
    )
  end

  defp today(resident_id), do: Sunna.today(resident_id).day

  # The schedule's day row, in the schedule's words; a day it rejects is
  # named here in this system's.
  defp open_day(resident_id, day, actor) do
    case Sunna.open_day(resident_id, day, actor) do
      :ok ->
        :ok

      {:error, %{kind: :sunna_day_invalid} = refused} ->
        {:error,
         Error.caught(:seshat_day_invalid, :seshat_journals_open_day_invalid, refused,
           day: inspect(day)
         )}

      other ->
        other
    end
  end
end
