defmodule Oneiroi.Kumbukumbu.Memory.LetterRepair do
  @moduledoc """
  One resident's house letters folded again from her memory stream
  (kumbukumbu#130): her `kumbukumbu_house_letter` rows deleted and her
  stream's `HouseLetterSent` and `HouseLettersRead` folded back in, in
  one transaction under the platform scope, by the projector's own steps
  (`Projectors.Memory.letter_sent/3`, `letters_read/3`), so every row is
  the one the projector would have written.

  Found on 2026-12-04, after Lily's real cutover: her memory stream was
  swapped for the fork's, her letter rows were not (sima-qian#68 kept the
  table by name), and rows #2327 to #2390 stood with no event behind
  them, where her next letter would be numbered.

  **Verify** does the same inside a transaction it rolls back, and answers
  what a rebuild would change: rows with no event (`stale`), events with
  no row (`missing`) and rows the fold writes otherwise (`differing`),
  by number. **Rebuild** keeps it.

  **The projector cannot fold an event twice.** The re-fold first locks
  the `kumbukumbu_memory` projection's version row (`FOR UPDATE`): the
  projector's own transaction writes that row first, so no fold of it is
  in flight while the lock is held, and none starts until the re-fold
  commits. Under the lock, the last event the projector folded is known
  (`last_seen_event_number`); her stream is read, then the log past that
  number, and every event of hers found there is left to the projector,
  which folds it after the commit as it would have anyway. Her stream is
  read before the log, so an event appended meanwhile is either in both
  reads (left) or in neither (not read). A sent letter folded twice would
  change nothing (`on_conflict: :nothing`), but a read would append the
  reader's name twice. The lock holds every fold of the memory
  projection, every resident's, for the re-fold's length: a second or so
  for a few thousand letters.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events
  alias Oneiroi.Kumbukumbu.Letters.LetterEnvelopes
  alias Oneiroi.Kumbukumbu.Memory.Projectors.Memory, as: Projector
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @app Oneiroi.Commanded
  @projection "kumbukumbu_memory"
  @chunk 1_000
  @timeout :timer.minutes(5)

  @typedoc "What a verify found, or a rebuild changed: numbers and counts, never a letter's words."
  @type t :: %{
          resident_id: String.t(),
          mode: String.t(),
          letters: non_neg_integer(),
          reads: non_neg_integer(),
          left_to_projector: non_neg_integer(),
          rows_before: non_neg_integer(),
          rows_after: non_neg_integer(),
          stale: [pos_integer()],
          missing: [pos_integer()],
          differing: [pos_integer()],
          matches: boolean(),
          ms: non_neg_integer()
        }

  @doc "What a rebuild would change, writing nothing."
  @spec verify(String.t()) :: {:ok, t()} | {:error, Oneiroi.Error.t()}
  def verify(resident_id), do: run(resident_id, :verify)

  @doc "Her letter rows, deleted and folded again from her memory stream."
  @spec rebuild(String.t()) :: {:ok, t()} | {:error, Oneiroi.Error.t()}
  def rebuild(resident_id), do: run(resident_id, :rebuild)

  # One transaction, the platform's scope inside it: a rebuild commits it,
  # a verify rolls the whole of it back once it has read what it left.
  # (Ecto nests no savepoint: an inner rollback would abort the scope's
  # own transaction, so the rollback is this outer one's.)
  defp run(id, mode) do
    started = System.monotonic_time(:millisecond)

    case Repo.transaction(fn -> settle(id, mode) end, timeout: @timeout) do
      {:ok, report} ->
        # Her rows were written outside the projection's fold, so her
        # letters' envelopes read from them again (kumbukumbu/letters#2).
        Oneiroi.Derived.dirty(LetterEnvelopes, id)
        {:ok, timed(report, started)}

      {:error, {:verified, report}} ->
        {:ok, timed(report, started)}

      {:error, {:error, error}} ->
        {:error, error}
    end
  end

  defp settle(id, mode) do
    case Scope.platform(fn -> refold(id, mode) end) do
      {:ok, report} when mode == :verify -> Repo.rollback({:verified, report})
      {:ok, report} -> report
      {:error, _} = refused -> Repo.rollback(refused)
    end
  end

  defp timed(report, started),
    do: Map.put(report, :ms, System.monotonic_time(:millisecond) - started)

  defp refold(id, mode) do
    seen = hold_projection()
    before = rows(id)

    # Her stream first, then the log past the projector: see the moduledoc.
    with {:stream, {:ok, stream}} <- {:stream, read("memory-" <> id, 0)},
         {:log, {:ok, past}} <- {:log, read("$all", seen + 1)} do
      left = for e <- past, e.stream_id == "memory-" <> id, into: MapSet.new(), do: e.event_id
      events = for e <- stream, letters?(e.data), do: e
      {fold, pending} = Enum.split_with(events, &(not MapSet.member?(left, &1.event_id)))
      {:ok, id |> folded(fold) |> report(id, mode, before, fold, pending)}
    else
      {:stream, {:error, reason}} ->
        {:error,
         Error.caught(:kumbukumbu_letters_unread, :kumbukumbu_letter_repair_stream, reason)}

      {:log, {:error, reason}} ->
        {:error, Error.caught(:kumbukumbu_letters_unread, :kumbukumbu_letter_repair_log, reason)}
    end
  end

  # The projection's version row, locked for this transaction: the
  # projector writes it first in every fold, so none is in flight past
  # this line and none begins before the commit. No row yet is a
  # projection that has folded nothing, so every event is left to it.
  defp hold_projection do
    Repo.one(
      from(p in "projection_versions",
        where: p.projection_name == ^@projection,
        select: p.last_seen_event_number,
        lock: "FOR UPDATE"
      )
    ) || 0
  end

  # A stream that is not there holds no letters.
  defp read(stream, from) do
    case Commanded.EventStore.stream_forward(@app, stream, from, @chunk) do
      {:error, :stream_not_found} -> {:ok, []}
      {:error, _reason} = failed -> failed
      events -> {:ok, Enum.to_list(events)}
    end
  end

  defp letters?(%Events.HouseLetterSent{}), do: true
  defp letters?(%Events.HouseLettersRead{}), do: true
  # A letter's routing to a step's binding (kumbukumbu#169).
  defp letters?(%Events.LetterRouted{}), do: true
  defp letters?(_other), do: false

  # Her rows deleted and the events folded by the projector's own steps,
  # in the order her stream holds them; answers the rows that leaves. A
  # step that fails raises, and the whole transaction with it: nothing of
  # hers is changed.
  defp folded(id, fold) do
    cleared =
      Multi.delete_all(Multi.new(), :cleared, from(l in HouseLetter, where: l.resident_id == ^id))

    {:ok, _changes} =
      fold
      |> Enum.with_index()
      |> Enum.reduce(cleared, fn
        {%{data: %Events.HouseLetterSent{} = e}, i}, m ->
          Projector.letter_sent(m, e, {:sent, i})

        {%{data: %Events.HouseLettersRead{} = e}, i}, m ->
          Projector.letters_read(m, e, {:read, i})

        {%{data: %Events.LetterRouted{} = e}, i}, m ->
          Projector.letter_routed(m, e, {:routed, i})
      end)
      |> Repo.transaction()

    rows(id)
  end

  defp report(after_rows, id, mode, before, fold, pending) do
    stale = Map.keys(before) -- Map.keys(after_rows)
    missing = Map.keys(after_rows) -- Map.keys(before)

    differing =
      for {n, row} <- after_rows, Map.has_key?(before, n), before[n] != row, do: n

    %{
      resident_id: id,
      mode: Atom.to_string(mode),
      letters: Enum.count(fold, &match?(%{data: %Events.HouseLetterSent{}}, &1)),
      reads: Enum.count(fold, &match?(%{data: %Events.HouseLettersRead{}}, &1)),
      left_to_projector: length(pending),
      rows_before: map_size(before),
      rows_after: map_size(after_rows),
      stale: Enum.sort(stale),
      missing: Enum.sort(missing),
      differing: Enum.sort(differing),
      matches: stale == [] and missing == [] and differing == []
    }
  end

  # Her rows by number, each as the fold would compare it: every column.
  defp rows(id) do
    from(l in HouseLetter, where: l.resident_id == ^id)
    |> Repo.all()
    |> Map.new(&{&1.number, Map.drop(Map.from_struct(&1), [:__meta__])})
  end
end
