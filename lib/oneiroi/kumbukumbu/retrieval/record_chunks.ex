defmodule Oneiroi.Kumbukumbu.Retrieval.RecordChunks do
  @moduledoc """
  The record chunks (kumbukumbu/retrieval#4): journal rows, scenes, positions,
  open letters and noun parts, each cut at its paragraphs as turns and
  documents are (kumbukumbu#229) and embedded off the turn, so that a
  paragraph of the turn's opening reaches them by meaning (kumbukumbu#236).
  The caller names the records and their words; this module keeps their
  chunks. The rows are a cache of model output keyed by the digest of the
  words they were cut from: a record whose words are unchanged is never
  embedded again, and a record whose words changed answers only once its
  new chunks are in, never with its old ones.

  A refresh is bounded by `KUMBUKUMBU_RECORD_CHUNK_PARTS`, and its chunks
  go to the provider a group at a time, each group written in a
  transaction of its own after its call returns: no model call is made
  while a transaction is open, and a run holds one group's vectors.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Retrieval.Paragraphs
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope

  # Inputs to one embedding request, and the most chunks one written
  # group holds; a record with more is a group of its own.
  @per_call 100

  @type record :: %{ref: String.t(), kind: String.t(), words: String.t()}

  @doc "The digest a record's chunks are keyed by: of the words they are cut from."
  @spec digest(String.t()) :: String.t()
  def digest(words) when is_binary(words),
    do: :sha256 |> :crypto.hash(words) |> Base.encode16(case: :lower)

  @doc "A record's words cut as a message's are (kumbukumbu#229)."
  @spec cut(String.t()) :: [String.t()]
  def cut(words), do: Paragraphs.chunks(words, Config.fetch!(:kumbukumbu, :passage_chars))

  @doc """
  Brings the chunks to `wanted`, the records that may be embedded now:
  drops the chunks of records no longer wanted (gone, sealed, made
  private), then embeds the records missing or changed, oldest in the
  list first, while their chunks fit `KUMBUKUMBU_RECORD_CHUNK_PARTS` (the
  first always). How many, and whether more wait.
  """
  @spec refresh(String.t(), [record()], Actor.t()) ::
          {:ok,
           %{
             records: non_neg_integer(),
             chunks: non_neg_integer(),
             removed: non_neg_integer(),
             more: boolean()
           }}
          | {:error, term()}
  def refresh(resident_id, wanted, %Actor{} = actor) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    wanted =
      for r <- Enum.uniq_by(wanted, & &1.ref),
          String.trim(r.words) != "",
          do: Map.put(r, :digest, digest(r.words))

    existing =
      Scope.resident(resident_id, fn -> RetrievalStore.record_chunk_versions(resident_id) end)

    current = MapSet.new(existing, &{&1.ref, &1.digest, &1.model})
    keep = MapSet.new(wanted, & &1.ref)
    gone = for e <- existing, not MapSet.member?(keep, e.ref), do: e.ref

    if gone != [],
      do:
        Scope.resident(resident_id, fn ->
          RetrievalStore.delete_record_chunks(resident_id, gone)
        end)

    stale = Enum.reject(wanted, &MapSet.member?(current, {&1.ref, &1.digest, model}))
    taken = within_budget(stale, Config.fetch!(:kumbukumbu, :record_chunk_parts))

    taken
    |> groups()
    |> Enum.reduce_while({:ok, 0}, fn group, {:ok, n} ->
      case write_group(resident_id, group, model, actor) do
        {:ok, written} -> {:cont, {:ok, n + written}}
        failed -> {:halt, failed}
      end
    end)
    |> case do
      {:ok, chunks} ->
        {:ok,
         %{
           records: length(taken),
           chunks: chunks,
           removed: length(gone),
           more: length(taken) < length(stale)
         }}

      failed ->
        failed
    end
  end

  # The records taken while their chunks fit the budget, each with its
  # chunks, the first always, so a long record is embedded whole.
  defp within_budget(stale, budget) do
    stale
    |> Enum.reduce_while({[], 0}, fn r, {taken, n} ->
      parts = cut(r.words)

      if taken != [] and n + length(parts) > budget,
        do: {:halt, {taken, n}},
        else: {:cont, {[{r, parts} | taken], n + length(parts)}}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp groups(taken) do
    Enum.chunk_while(
      taken,
      {[], 0},
      fn {_r, parts} = entry, {group, size} ->
        if group != [] and size + length(parts) > @per_call,
          do: {:cont, Enum.reverse(group), {[entry], length(parts)}},
          else: {:cont, {[entry | group], size + length(parts)}}
      end,
      fn
        {[], _} -> {:cont, {[], 0}}
        {group, _} -> {:cont, Enum.reverse(group), {[], 0}}
      end
    )
  end

  # The call first, with no transaction open; then the group's rows in one
  # short transaction, and the vectors let go.
  defp write_group(resident_id, group, model, actor) do
    texts = for {_r, parts} <- group, part <- parts, do: part

    with {:ok, vectors} <- embed(resident_id, model, texts, actor) do
      now = Clock.now()
      fields = %{resident_id: resident_id, model: model, at: now}
      {rows, _rest} = Enum.flat_map_reduce(group, vectors, &record_rows(&1, &2, fields))
      refs = for {r, _} <- group, do: r.ref

      Scope.resident(resident_id, fn ->
        RetrievalStore.replace_record_chunks(resident_id, refs, rows)
      end)

      {:ok, length(rows)}
    end
  end

  # One record's rows from the head of the group's vectors, and the rest.
  defp record_rows({r, parts}, vectors, fields) do
    {mine, rest} = Enum.split(vectors, length(parts))

    rows =
      for {{text, vector}, ordinal} <- Enum.with_index(Enum.zip(parts, mine)) do
        Map.merge(fields, %{
          kind: r.kind,
          ref: r.ref,
          digest: r.digest,
          ordinal: ordinal,
          text: text,
          embedding: vector
        })
      end

    {rows, rest}
  end

  @doc """
  The chunks nearest `vector` among `records` (each `%{ref:, digest:}`,
  already admitted by the caller), at most `limit`, nearest first, each
  shaped as a turn's or a document's chunk hit (kumbukumbu#231). Reads
  only; no model call.
  """
  @spec nearest(String.t(), [float()], [%{ref: String.t(), digest: String.t()}], pos_integer()) ::
          [map()]
  def nearest(_id, _vector, [], _limit), do: []

  def nearest(id, vector, records, limit) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    refs = Enum.map(records, & &1.ref)
    digests = Enum.map(records, & &1.digest)

    Scope.resident(id, fn ->
      Nearest.bounded(
        fn -> RetrievalStore.nearest_record_chunks(id, vector, model, refs, digests, limit) end,
        [],
        "recall's record chunk read"
      )
    end)
    |> Enum.map(fn hit ->
      %{
        target: hit.target,
        text: hit.text,
        distance: hit.distance,
        chunk: hit.chunk,
        version: %{record: hit.target, digest: hit.digest}
      }
    end)
  end

  @doc """
  A page of her record chunks nearest `vector`, of any record
  (kumbukumbu/retrieval#6): at most `fetch`, past `cursor`, each shaped
  as `nearest/4`'s hits with the digest it was cut from but no words,
  and the cursor of the page after, nil past the last. The caller admits
  the records they name in the query that reads them, counts a chunk
  only at its record's current digest and reads the words of those it
  counts (`texts/2`). Bounded as `nearest/4` is: past the timeout the
  page is empty and last.
  """
  @spec page(String.t(), [float()], pos_integer(), term()) :: {[map()], term()}
  def page(id, vector, fetch, cursor) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    rows =
      Scope.resident(id, fn ->
        Nearest.bounded(
          fn -> RetrievalStore.record_chunk_page(id, vector, model, fetch, cursor) end,
          [],
          "recall's record chunk read"
        )
      end)

    next =
      case List.last(rows) do
        %{distance: d, chunk: o, target: ref} when length(rows) == fetch -> {d, o, ref}
        _ -> nil
      end

    hits =
      for hit <- rows,
          do: %{
            target: hit.target,
            distance: hit.distance,
            chunk: hit.chunk,
            digest: hit.digest,
            version: %{record: hit.target, digest: hit.digest}
          }

    {hits, next}
  end

  @doc """
  The words of the counted hits of a page (`page/4`), each hit given
  its `text`: read once admission let their records in
  (kumbukumbu/retrieval#6). A hit whose chunk is gone is dropped.
  """
  @spec texts(String.t(), [map()]) :: [map()]
  def texts(_id, []), do: []

  def texts(id, hits) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    keys = for h <- hits, do: {h.target, h.digest, h.chunk}
    words = Scope.resident(id, fn -> RetrievalStore.record_chunk_texts(id, model, keys) end)

    for h <- hits, text = words[{h.target, h.digest, h.chunk}], do: Map.put(h, :text, text)
  end

  defp embed(_resident_id, _model, [], _actor), do: {:ok, []}

  defp embed(resident_id, model, texts, actor) do
    width = Config.fetch!(:kumbukumbu, :embedding_width)

    texts
    |> Enum.chunk_every(@per_call)
    |> Enum.reduce_while({:ok, []}, fn chunk, {:ok, acc} ->
      case checked(Nisaba.embed(resident_id, model, chunk, actor, :embeddings), chunk, width) do
        {:ok, vectors} -> {:cont, {:ok, acc ++ vectors}}
        failed -> {:halt, failed}
      end
    end)
  end

  defp checked({:ok, %{vectors: vectors}}, chunk, width) when length(vectors) == length(chunk) do
    if Enum.all?(vectors, &(length(&1) == width)),
      do: {:ok, vectors},
      else:
        {:error,
         Error.new(:kumbukumbu_embedding_mismatch, :kumbukumbu_record_chunk_width, width: width)}
  end

  defp checked({:ok, %{vectors: vectors}}, chunk, _width),
    do:
      {:error,
       Error.new(:kumbukumbu_embedding_mismatch, :kumbukumbu_record_chunk_count,
         vectors: length(vectors),
         texts: length(chunk)
       )}

  defp checked(failed, _chunk, _width), do: failed
end
