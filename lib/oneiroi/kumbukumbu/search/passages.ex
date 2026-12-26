defmodule Oneiroi.Kumbukumbu.Search.Passages do
  @moduledoc """
  The transcripts by meaning (kumbukumbu#49, the resident's letter #26).
  Phrase search finds what she can word exactly; these find what she can
  only describe. Each user and assistant message is cut into passages of
  at most `KUMBUKUMBU_PASSAGE_CHARS` on paragraph lines and embedded at
  the library's width; a search embeds the words once and answers the
  nearest passages within the conversations her phrase search may read
  (the room's, spec §6.3, P23). The rows are a cache of model output,
  derived from the messages and rebuilt from them, as the madeleine's
  are; a message's words never change, so a message embedded is done,
  and marked so on its own row (`embedded_at`, kumbukumbu#131).
  """
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope

  # Inputs to one embedding request.
  @per_call 100

  @doc "Embeds the next messages not yet marked embedded, oldest first, up to `KUMBUKUMBU_PASSAGE_BATCH`; how many, and whether more wait."
  @spec refresh(String.t(), Actor.t()) ::
          {:ok, %{messages: non_neg_integer(), passages: non_neg_integer(), more: boolean()}}
          | {:error, term()}
  def refresh(resident_id, %Actor{} = actor) do
    batch = Config.fetch!(:kumbukumbu, :passage_batch)
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    now = Clock.now()

    # The unmarked messages (kumbukumbu#131). One whose first passage is
    # already put (a projection rebuilt, a copy taken mid-run) is marked
    # here and never embedded again.
    {read, waiting} =
      Scope.resident(resident_id, fn ->
        unmarked = ConversationStore.unembedded_messages(resident_id, batch)
        passaged = RetrievalStore.passaged(resident_id, unmarked)
        {done, waiting} = Enum.split_with(unmarked, &MapSet.member?(passaged, key(&1)))
        ConversationStore.mark_embedded(resident_id, done, now)
        {length(unmarked), waiting}
      end)

    # Every part of a message is embedded, however long (kumbukumbu#96;
    # the witness, 2026-11-21: "what is the reason that we even need the
    # cap"). A run is bounded by parts instead: messages are taken while
    # their parts fit `KUMBUKUMBU_PASSAGE_PARTS`, the first always, so a
    # long one is embedded whole in a run of its own and the rest wait.
    {messages, parts} = within_budget(waiting, Config.fetch!(:kumbukumbu, :passage_parts))

    with {:ok, vectors} <- embed(resident_id, model, Enum.map(parts, &elem(&1, 2)), actor) do
      rows =
        Enum.zip_with(parts, vectors, fn {m, part, text}, vector ->
          %{
            resident_id: resident_id,
            session_key: m.session_key,
            sent_at: m.sent_at,
            hash: m.hash,
            part: part,
            paragraph: true,
            turn_ref: m.turn_ref,
            role: m.role,
            text: text,
            model: model,
            embedding: vector,
            at: now
          }
        end)

      # The passages and the marks in one transaction: a message is marked
      # only with its passages put, and every message taken is marked,
      # one whose words cut to no passage too, so it never holds a place
      # at the head of the batch again. A failed embed puts and marks
      # nothing, and they wait for the next run.
      Scope.resident(resident_id, fn ->
        RetrievalStore.replace_passages(resident_id, messages, rows)
        ConversationStore.mark_embedded(resident_id, messages, now)
      end)

      {:ok,
       %{
         messages: length(messages),
         passages: length(rows),
         more: length(messages) < length(waiting) or read == batch
       }}
    end
  end

  defp key(m), do: {m.session_key, m.sent_at, m.hash}

  defp within_budget(waiting, budget) do
    waiting
    |> Enum.reduce_while({[], [], 0}, fn m, {taken, parts, n} ->
      cut = for {text, part} <- m.content |> cut() |> Enum.with_index(), do: {m, part, text}

      if taken != [] and n + length(cut) > budget,
        do: {:halt, {taken, parts, n}},
        else: {:cont, {[m | taken], [cut | parts], n + length(cut)}}
    end)
    |> then(fn {taken, parts, _n} ->
      {Enum.reverse(taken), parts |> Enum.reverse() |> Enum.concat()}
    end)
  end

  @doc """
  The passages nearest `text` in the current domain of `session_key`
  and the common room, or in every domain with `across_domains: true`
  (P23-R1 §2), nearest first, and how they were read (kumbukumbu#245):
  `:exact`, every distance computed, under `KUMBUKUMBU_SEARCH_TIMEOUT_MS`
  a statement; `:approximate`, through the passage index (the recall
  read's, kumbukumbu#247), when the exact search ran past that bound or
  `approximate: true` asked for it. Refused by name when the index the
  fallback needs cannot be read (the check named) or the approximate read
  also ran past the bound. Empty and exact, with no model call, for blank
  words or when nothing is embedded there. The query bills under
  `embeddings`.
  """
  @spec search(String.t(), String.t() | nil, String.t(), pos_integer(), Actor.t(), keyword()) ::
          {:ok, [map()], :exact | :approximate} | {:error, term()}
  def search(resident_id, session_key, text, limit, %Actor{} = actor, opts \\ []) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    within =
      Conversations.within(resident_id, session_key, Keyword.get(opts, :across_domains) == true)

    if String.trim(text) == "",
      do: {:ok, [], :exact},
      else:
        searched(
          resident_id,
          embed(resident_id, model, [text], actor),
          {model, within, limit},
          opts
        )
  end

  defp searched(resident_id, {:ok, [vector]}, {model, within, limit}, opts) do
    query = {Pgvector.new(vector), model, within, limit}
    asked? = Keyword.get(opts, :approximate) == true
    opts = Keyword.drop(opts, [:across_domains, :approximate])
    Scope.resident(resident_id, fn -> read(query, opts, asked?) end)
  end

  defp searched(_resident_id, failed, _query, _opts), do: failed

  # A search she asks for should find the best match, so it reads
  # exactly, under its own bound (kumbukumbu#245, apsu#83). Past it, or
  # asked for, it reads the passage index's approximate nearest, said as
  # such; with no index to read, or past the bound again, it is refused
  # by name, the check that fired named.
  defp read(query, opts, true), do: approximate(query, opts)

  defp read(query, opts, false) do
    case exact(query, opts) do
      {:ok, rows} -> {:ok, rows, :exact}
      {:error, _timed_out} -> approximate(query, opts)
    end
  end

  defp exact({vector, model, within, limit}, opts),
    do:
      bounded(fn ->
        Nearest.path(false, fn ->
          RetrievalStore.nearest_passages(vector, model, within, limit, opts)
        end)
      end)

  defp approximate(query, opts) do
    case RetrievalStore.passage_index_status() do
      :usable -> query |> scanned(opts) |> tagged()
      status -> {:error, unusable(status)}
    end
  end

  defp scanned({vector, model, within, limit}, opts) do
    fetch = limit * Config.fetch!(:kumbukumbu, :passage_overfetch)
    opts = [approximate: true] ++ opts
    scan = fn -> RetrievalStore.nearest_passages(vector, model, within, limit, opts) end
    bounded(fn -> Nearest.scanning(fetch, scan) end)
  end

  defp tagged({:ok, rows}), do: {:ok, rows, :approximate}
  defp tagged({:error, _} = timed_out), do: timed_out

  defp unusable(:unbuilt),
    do: Error.new(:kumbukumbu_search_index_unbuilt, :kumbukumbu_search_index_unbuilt)

  defp unusable(:invalid),
    do: Error.new(:kumbukumbu_search_index_invalid, :kumbukumbu_search_index_invalid)

  defp unusable(:old_pgvector),
    do: Error.new(:kumbukumbu_search_index_unsupported, :kumbukumbu_search_index_unsupported)

  defp bounded(fun) do
    Nearest.timed(Config.fetch!(:kumbukumbu, :search_timeout_ms), fn ->
      Nearest.canceled(
        fun,
        &Error.caught(:kumbukumbu_search_timed_out, :kumbukumbu_search_read_timeout, &1)
      )
    end)
  end

  @doc "A message's words cut into passages of at most the bound, on paragraph lines where it can and at the bound where a paragraph is longer."
  @spec cut(String.t()) :: [String.t()]
  def cut(content) when is_binary(content) do
    Retrieval.paragraphs_chunks(content, Config.fetch!(:kumbukumbu, :passage_chars))
  end

  defp checked({:ok, %{vectors: vectors}}, chunk, width) when length(vectors) == length(chunk) do
    if Enum.all?(vectors, &(length(&1) == width)),
      do: {:ok, vectors},
      else:
        {:error,
         Error.new(:kumbukumbu_embedding_mismatch, :kumbukumbu_passage_vector_width, width: width)}
  end

  defp checked({:ok, %{vectors: vectors}}, chunk, _width),
    do:
      {:error,
       Error.new(:kumbukumbu_embedding_mismatch, :kumbukumbu_passage_vector_count,
         vectors: length(vectors),
         texts: length(chunk)
       )}

  defp checked({:error, _} = failed, _chunk, _width), do: failed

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
end
