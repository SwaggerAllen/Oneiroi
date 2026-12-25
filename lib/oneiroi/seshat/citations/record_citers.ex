defmodule Oneiroi.Seshat.Citations.RecordCiters do
  @moduledoc """
  Records as citers (seshat#145, #148): a record nobody edits (a
  bookmark, a journal row, a scene, a soul annotation, a letter, a queue
  note or result) holds its citations as occurrences of its own, in
  `seshat_record_reference`, each bound to a lineage by the instant of
  the event that wrote it (`{:at, instant}`, #145's moment), once the
  identity rebuild has bound her scope (#149's order); before that the
  row waits unbound for the rebuild's sweep (`sweep/1`).

  Citing ahead (#148): a citation attached to such a record afterwards
  (`attach/6`) is an occurrence of its own, with who attached it, when
  and why; it must resolve when attached, is shown with the record
  (`of_record/3`), counted by cited-by (`citers/2`) and followed like
  any other, and the record's words are untouched.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Binding
  alias Oneiroi.Seshat.Citations.BindingScopes
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.CitationTable
  alias Oneiroi.Seshat.Citations.Occurrences
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.Resolution
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Tables
  # The records a citation may be attached to (#148's "citing ahead"):
  # each one nobody edits, by the kind the records port reads.
  @attachable ~w(bookmark journal scene letter transcript)

  @doc "The record kinds a citation may be attached to."
  @spec attachable() :: [String.t()]
  def attachable, do: @attachable

  @doc """
  The occurrences in a record's words, recorded as it is written: each
  distinct string one row with its count, bound at `at` once her scope
  is rebuilt. `:ok`; a record already recorded keeps its rows.
  """
  @spec record(String.t(), String.t(), String.t(), String.t() | nil, DateTime.t()) :: :ok
  def record(resident_id, record_kind, record_id, text, %DateTime{} = at)
      when is_binary(resident_id) do
    rows = rows(resident_id, record_kind, record_id, text, at)

    _ = insert(resident_id, bind(resident_id, rows, RebuildMark.done?({:resident, resident_id})))
    :ok
  end

  @doc """
  Attaches `citation` to her record (#148): `{:ok, row}`, or refused
  (`:seshat_attach_refused`) for a kind nobody attaches to, a record
  that is not there, a writer who is neither she nor her witness, no
  why, or a citation that does not resolve for its writer now.
  """
  @spec attach(String.t(), String.t(), String.t(), String.t(), Actor.t(), String.t() | nil) ::
          {:ok, map()} | {:error, Error.t()}
  def attach(resident_id, record_kind, record_id, citation, %Actor{} = actor, note) do
    record_id = to_string(record_id)

    with :ok <- not_ambiguous(citation),
         :ok <- attachable(record_kind),
         :ok <- hers(resident_id, actor),
         :ok <- why(note),
         :ok <- there(resident_id, record_kind, record_id, actor),
         {:ok, occ} <- one(citation),
         :ok <- resolves(actor, occ) do
      at = Clock.now()
      ordinal = next_ordinal(resident_id, record_kind, record_id)

      [row] =
        bind(
          resident_id,
          [
            occ
            |> Occurrences.fields()
            |> Map.merge(%{
              resident_id: resident_id,
              record_kind: record_kind,
              record_id: record_id,
              ordinal: ordinal,
              at: at,
              attached_by: "#{actor.kind}:#{actor.id}",
              note: String.trim(note)
            })
          ],
          RebuildMark.done?({:resident, resident_id})
        )

      _ = insert(resident_id, [row])

      {:ok,
       Map.take(row, [:record_kind, :record_id, :target, :binding, :at, :attached_by, :note])}
    end
  end

  @doc "One record's occurrences: its words' first, then each attached, with who attached it and why."
  @spec of_record(String.t(), String.t(), String.t()) :: [map()]
  def of_record(resident_id, record_kind, record_id),
    do:
      Scope.resident(resident_id, fn ->
        Tables.record_references(record_kind, to_string(record_id))
      end)

  @doc """
  Her records' occurrences matching a cited-by identity (`Occurrences.cited_by_match/2`),
  each shaped as a citing file's row is: `from_path` the record, as
  `<kind>/<id>`, and `record` its kind, id, who attached it and why.
  """
  @spec citers(String.t(), term()) :: [map()]
  def citers(resident_id, match) do
    resident_id
    |> Scope.resident(fn -> Tables.record_cited_by_identity(match) end)
    |> Enum.map(fn r ->
      r
      |> Map.from_struct()
      |> Map.merge(%{
        from_path: "#{r.record_kind}/#{r.record_id}",
        checked_at: nil,
        resolved: nil,
        record: %{
          kind: r.record_kind,
          id: r.record_id,
          attached_by: r.attached_by,
          note: r.note,
          at: r.at
        }
      })
    end)
  end

  @doc """
  The rebuild's sweep (#149), run by the identity rebuild for her scope:
  every bookmark, journal row and scene she holds from before this
  build recorded with its event's instant, and every row of hers not yet
  bound bound now. `{:ok, %{recorded, bound}}`.
  """
  @spec sweep(String.t()) :: {:ok, %{recorded: non_neg_integer(), bound: non_neg_integer()}}
  def sweep(resident_id) do
    recorded =
      old_records(resident_id)
      |> Enum.flat_map(fn {kind, id, text, at} -> rows(resident_id, kind, id, text, at) end)
      |> then(&insert(resident_id, &1))

    bound =
      Scope.resident(resident_id, fn ->
        Tables.all_record_references()
        |> Enum.filter(&is_nil(&1.binding))
        |> Enum.map(&Map.from_struct/1)
      end)
      |> then(&bind(resident_id, &1, true))
      |> Enum.reject(&is_nil(&1.binding))
      |> tap(&update(resident_id, &1))
      |> length()

    {:ok, %{recorded: recorded, bound: bound}}
  end

  # ---- inside ----

  defp rows(resident_id, record_kind, record_id, text, at) do
    for occ <- CitationTable.extract(text || "") do
      occ
      |> Occurrences.fields()
      |> Map.merge(%{
        resident_id: resident_id,
        record_kind: record_kind,
        record_id: to_string(record_id),
        ordinal: occ.ordinal,
        at: at
      })
    end
  end

  # The records from before this build, each with the words a citation
  # may stand in and the instant of the event that wrote it.
  defp old_records(resident_id) do
    bookmarks =
      for b <- Kumbukumbu.bookmarks(resident_id),
          do: {"bookmark", to_string(b.number), words([b.line, b.summary]), b.created_at}

    {journal, scenes} =
      Scope.resident(resident_id, fn -> {Tables.all_journal_entries(), Tables.all_scenes()} end)

    journal =
      for j <- journal,
          do: {"journal", "#{j.day}/#{j.number}", words([j.text, j.summary]), j.at}

    scenes =
      for s <- scenes,
          do: {"scene", "#{s.day}/#{s.number}", words([s.title, s.summary, s.mood]), s.at}

    Enum.filter(bookmarks ++ journal ++ scenes, fn {_k, _id, _text, at} -> not is_nil(at) end)
  end

  defp words(parts), do: parts |> Enum.reject(&is_nil/1) |> Enum.join("\n")

  # Bound at each row's instant once her scope is rebuilt; before that,
  # as written, for the sweep.
  defp bind(_resident_id, [], _now?), do: []
  defp bind(_resident_id, rows, false), do: rows

  defp bind(resident_id, rows, true) do
    repo = {:resident, resident_id}

    ctx = Binding.context(repo, BindingScopes.scopes(resident_id, rows))

    rows
    |> Enum.map(fn row ->
      {_ctx, [bound]} =
        Binding.bind_rows(ctx, fn ctx -> {ctx, []} end, [row], moment: {:at, row.at})

      bound
    end)
    |> Binding.published_only(BindingScopes.housemates(resident_id, rows))
  end

  defp insert(_resident_id, []), do: 0

  defp insert(resident_id, rows) do
    rows = Enum.map(rows, &Map.take(&1, fields()))
    Scope.resident(resident_id, fn -> Tables.insert_record_references(rows) end)
  end

  defp update(resident_id, rows) do
    Scope.resident(resident_id, fn ->
      Enum.each(rows, &Tables.update_record_reference/1)
    end)
  end

  defp fields,
    do:
      ~w(resident_id record_kind record_id ordinal target slug kind ref identity path pin anchor server count binding moment at attached_by note)a

  defp next_ordinal(resident_id, record_kind, record_id) do
    case resident_id |> of_record(record_kind, record_id) |> Enum.map(& &1.ordinal) do
      [] -> -1
      ordinals -> min(Enum.min(ordinals), 0) - 1
    end
  end

  defp attachable(kind) when kind in @attachable, do: :ok

  defp attachable(kind),
    do: {:error, Error.new(:seshat_attach_refused, :seshat_attach_kind, kind: kind)}

  defp hers(resident_id, %Actor{kind: :resident, id: resident_id}), do: :ok
  defp hers(_resident_id, %Actor{kind: :witness}), do: :ok

  defp hers(resident_id, _actor),
    do:
      {:error, Error.new(:seshat_attach_refused, :seshat_attach_not_hers, resident: resident_id)}

  defp why(note) when is_binary(note) do
    if String.trim(note) == "",
      do: {:error, Error.new(:seshat_attach_refused, :seshat_attach_no_why)},
      else: :ok
  end

  defp why(_none), do: {:error, Error.new(:seshat_attach_refused, :seshat_attach_no_note)}

  # The record is there when its own citation follows for the writer,
  # as any citation of it would.
  defp there(resident_id, kind, id, actor) do
    with {:ok, %{slug: slug}} <- AgathosDaimon.fetch(resident_id),
         [occ] <- Canonical.occurrences("#{slug}:#{kind}/#{id}"),
         {:ok, _followed} <- Resolution.follow(actor, occ, write: true) do
      :ok
    else
      _absent ->
        {:error, Error.new(:seshat_attach_refused, :seshat_attach_no_record, kind: kind, id: id)}
    end
  end

  # A bare `#<n>` is refused as ambiguous, never guessed (apsu#92), before
  # anything else is asked of it.
  defp not_ambiguous(citation) do
    case Ref.ambiguous_number(citation) do
      :ok ->
        :ok

      {:ambiguous, words} ->
        {:error,
         Error.new(:seshat_attach_refused, :seshat_attach_ambiguous_number,
           citation: String.trim(citation),
           words: words
         )}
    end
  end

  defp one(citation) when is_binary(citation) do
    trimmed = String.trim(citation)

    case Canonical.occurrences(trimmed) do
      [%{string: ^trimmed} = occ] ->
        {:ok, occ}

      _not_one ->
        {:error,
         Error.new(:seshat_attach_refused, :seshat_attach_not_citation, citation: trimmed)}
    end
  end

  defp one(_other), do: {:error, Error.new(:seshat_attach_refused, :seshat_attach_not_text)}

  defp resolves(actor, occ) do
    case Resolution.follow(actor, occ, write: true) do
      {:ok, _followed} ->
        :ok

      {:unresolved, %{reason: reason, words: words}} ->
        {:error,
         Error.new(:seshat_attach_refused, :seshat_attach_unresolved,
           citation: occ.string,
           reason: reason,
           words: words
         )}
    end
  end
end
