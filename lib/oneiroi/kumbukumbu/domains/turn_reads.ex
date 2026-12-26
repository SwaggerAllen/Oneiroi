defmodule Oneiroi.Kumbukumbu.Domains.TurnReads do
  @moduledoc """
  What a turn read deliberately, by its resident and turn (kumbukumbu/domains#14): a bookmark
  opened, a transcript read, each with its labels, so the turn's input
  ledger knows what reached the model beyond what was assembled. In ETS,
  owned by this process: a restart forgets them, which a restart's ending
  of every turn makes right; an entry older than two hours is dropped
  the next time any turn writes.
  """
  use GenServer

  @table :kumbukumbu_turn_reads
  @keep_seconds 7_200

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: :kumbukumbu_turn_reads)

  @impl GenServer
  def init(_opts) do
    # Coder stops live until capture or session end, never aged out with reads.
    :ets.new(:kumbukumbu_coder_stops, [:named_table, :public, :set])
    table = :ets.new(@table, [:named_table, :public, :bag, read_concurrency: true])
    {:ok, table}
  end

  @doc "A resident's turn read these inputs."
  def note(resident_id, turn_ref, inputs) when is_binary(turn_ref) and is_list(inputs) do
    now = now()

    safely(fn ->
      sweep(now)
      for i <- inputs, do: :ets.insert(@table, {{resident_id, turn_ref}, i, now})
    end)

    :ok
  end

  def note(_resident_id, _turn_ref, _inputs), do: :ok

  @doc """
  A page of a record a resident's turn was shown (brain#177): `ref` names
  the record and its version (`file:<path>@<hash>` for a document, the
  record's target for the rest), `text` the exact words shown and `from`
  where they start in the record, in characters. The memory door reads
  them to refuse a correction of words the turn did not read whole.
  """
  def shown(resident_id, turn_ref, ref, text, from)
      when is_binary(turn_ref) and is_binary(ref) and is_binary(text) do
    now = now()

    safely(fn ->
      sweep(now)
      :ets.insert(@table, {{resident_id, turn_ref, :shown}, {ref, text, from || 0}, now})
    end)

    :ok
  end

  def shown(_resident_id, _turn_ref, _ref, _text, _from), do: :ok

  @doc "What a resident's turn was shown, `[{ref, text, from}]`, oldest first."
  def shown_of(resident_id, turn_ref) when is_binary(turn_ref),
    do:
      safely(fn ->
        for {_, page, _} <- :ets.lookup(@table, {resident_id, turn_ref, :shown}), do: page
      end) || []

  def shown_of(_resident_id, _turn_ref), do: []

  @doc "What a resident's turn was assembled from, when composed for a named audience on purpose (kumbukumbu/domains#16): replaces the raw window in its ledger."
  def assembled(resident_id, turn_ref, inputs) when is_binary(turn_ref) and is_list(inputs) do
    now = now()

    safely(fn ->
      sweep(now)
      :ets.delete(@table, {resident_id, turn_ref, :assembled})
      :ets.insert(@table, {{resident_id, turn_ref, :assembled}, inputs, now})
    end)

    :ok
  end

  def assembled(_resident_id, _turn_ref, _inputs), do: :ok

  @doc """
  The words of a turn's sections that may hold restricted material,
  `%{name => text}` (kumbukumbu#82): what the disclosure judge is shown
  when one of them held back a delivery. Kept as long as the reads.
  """
  def sections(resident_id, turn_ref, texts) when is_binary(turn_ref) and is_map(texts) do
    now = now()

    safely(fn ->
      sweep(now)
      :ets.delete(@table, {resident_id, turn_ref, :sections})
      :ets.insert(@table, {{resident_id, turn_ref, :sections}, texts, now})
    end)

    :ok
  end

  def sections(_resident_id, _turn_ref, _texts), do: :ok

  @doc "A turn's section words, `%{}` when none were kept."
  def sections_of(resident_id, turn_ref) when is_binary(turn_ref) do
    safely(fn ->
      case :ets.lookup(@table, {resident_id, turn_ref, :sections}) do
        [{_, texts, _}] -> texts
        [] -> %{}
      end
    end) || %{}
  end

  def sections_of(_resident_id, _turn_ref), do: %{}

  @doc "What a resident's turn was assembled from, or nil when nothing was recorded."
  def assembled_of(resident_id, turn_ref) when is_binary(turn_ref) do
    safely(fn ->
      case :ets.lookup(@table, {resident_id, turn_ref, :assembled}) do
        [{_, inputs, _}] -> inputs
        [] -> nil
      end
    end)
  end

  def assembled_of(_resident_id, _turn_ref), do: nil

  @doc "What a resident's turn read, oldest first."
  def of(resident_id, turn_ref) when is_binary(turn_ref),
    do:
      safely(fn -> for {_, i, _} <- :ets.lookup(@table, {resident_id, turn_ref}), do: i end) || []

  def of(_resident_id, _turn_ref), do: []

  # How long an entry is kept is the cache's own lifetime, not an instant
  # of her life, so it runs on the node's monotonic clock, which every
  # process shares. Read off `Oneiroi.Apsu.Clock`, it was the writing
  # process's: under the suite each test's fake clock is its own, and a
  # test whose clock stood days ahead swept every other test's entries
  # (a disclosure test's planted sections, 2026-12-03).
  defp now, do: System.monotonic_time(:second)

  defp sweep(now) do
    cutoff = now - @keep_seconds

    for {ref, _i, at} <- :ets.tab2list(@table),
        at < cutoff,
        uniq: true,
        do: :ets.delete(@table, ref)
  end

  # Absent before the process starts (a script, a test without the app).
  defp safely(fun), do: if(:ets.whereis(@table) == :undefined, do: nil, else: fun.())
end
