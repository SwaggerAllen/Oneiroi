defmodule Oneiroi.Kumbukumbu.Retrieval.RecallBatches do
  @moduledoc """
  A recall batch's reads, held by key (kumbukumbu#252): for each of the
  batch's paragraphs, the hits its own reads found (her transcript
  passages, record chunks and library chunks nearest it), so a later turn
  recalling by the same words reads none of them again. The key is the
  reader's (`Oneiroi.Brain.Plugins.Recall`): a digest of the batch's words and of
  everything its reads depend on but her records. A held batch is as of
  when it was read. Derived rows, never exported: a batch with none is
  read afresh.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.RetrievalStore.RecallBatch
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "The held batches of `keys`, `%{key => %{paragraphs: [...], at: at}}`; one statement, an unreadable body left out."
  @spec fetch(String.t(), [String.t()]) :: %{String.t() => map()}
  def fetch(resident_id, keys) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(b in RecallBatch,
          where: b.resident_id == ^resident_id and b.key in ^keys,
          select: {b.key, b.body, b.at}
        )
      )
    end)
    |> Enum.flat_map(fn {key, body, at} ->
      case decode(body) do
        {:ok, paragraphs} -> [{key, %{paragraphs: paragraphs, at: at}}]
        :error -> []
      end
    end)
    |> Map.new()
  end

  @doc "Holds a batch's paragraphs under `key`, insert-or-nothing; a write that fails is logged and nothing else."
  @spec put(String.t(), String.t(), [map()]) :: :ok
  def put(resident_id, key, paragraphs) do
    row = %{
      resident_id: resident_id,
      key: key,
      body: Jason.encode!(paragraphs),
      at: Clock.now()
    }

    Scope.resident(resident_id, fn ->
      Repo.insert_all(RecallBatch, [row],
        on_conflict: :nothing,
        conflict_target: [:resident_id, :key]
      )
    end)

    :ok
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      failure = Error.caught(:kumbukumbu_recall_batch_unheld, :kumbukumbu_recall_batch_put, error)

      Logger.warning(
        "kumbukumbu: a recall batch (Oneiroi.Kumbukumbu.Retrieval.RecallBatches.put/3) was not held; the next turn reads it afresh",
        [resident_id: resident_id] ++ Oneiroi.Error.metadata(failure)
      )

      :ok
  end

  # The hits' own fields and their versions', the only names a body
  # holds: a body naming any other is left out and its batch read afresh.
  @hit ~w(target text distance chunk version)a
  @version ~w(turn record digest lineage path commit)a

  defp decode(body) do
    with {:ok, paragraphs} when is_list(paragraphs) <- Jason.decode(body),
         {:ok, paragraphs} <- all(paragraphs, &paragraph/1) do
      {:ok, paragraphs}
    else
      _unreadable -> :error
    end
  end

  defp paragraph(%{"hits" => hits}) when is_list(hits) do
    with {:ok, hits} <- all(hits, &hit/1), do: {:ok, %{hits: hits}}
  end

  defp paragraph(_other), do: :error

  defp hit(%{"version" => version} = hit) when is_map(version) do
    with {:ok, hit} <- named(hit, @hit),
         {:ok, version} <- named(version, @version),
         do: {:ok, %{hit | version: version}}
  end

  defp hit(_other), do: :error

  defp named(map, names) do
    known = Map.new(names, &{Atom.to_string(&1), &1})

    if Enum.all?(Map.keys(map), &Map.has_key?(known, &1)),
      do: {:ok, Map.new(map, fn {k, v} -> {known[k], v} end)},
      else: :error
  end

  defp all(items, fun) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      :error -> :error
    end
  end
end
