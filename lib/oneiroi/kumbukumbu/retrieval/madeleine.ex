defmodule Oneiroi.Kumbukumbu.Retrieval.Madeleine do
  @moduledoc """
  The madeleine layer (spec §6.3, P10, Muninn: "involuntary recall, the
  way a smell drags you into a room you haven't stood in for years"):
  gated, non-repeating associative recall, adjacent but unheard, chosen
  by an embedding index, excluded from limit-adjacent material, logged
  with its reason. One bookmark a turn at most, surfaced by nearness to
  the turn's words and never by rank, in a section of its own that the
  index's scoring never sees.

  The gates, each a reason the row can say: the bookmark sits within
  `KUMBUKUMBU_MADELEINE_DISTANCE_PERCENT` of cosine distance from the
  words; it was not in the index for `KUMBUKUMBU_MADELEINE_UNHEARD_DAYS`
  (unheard); it was not recalled for `KUMBUKUMBU_MADELEINE_REPEAT_DAYS`
  (non-repeating, the injection's own log through `last_recalled_at`);
  it is not pinned (the pins are in the index already); and it is not
  within the same distance of the limits, the dyad contract's text, which
  the prefix holds and serendipity leaves alone (P2). The rows are a
  cache of model output, the character layer's lane pattern (ethos#16):
  refreshed before each read, embedding only what changed.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.Retrieval.Paragraphs
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope

  @type recall :: %{bookmark: MemoryStore.Bookmark.t(), distance: float(), reason: String.t()}

  @doc "Re-embeds the changed bookmarks and the limits, drops the gone; the figures, or the provider's failure."
  @spec refresh(String.t(), Actor.t()) ::
          {:ok, %{embedded: non_neg_integer(), removed: non_neg_integer()}} | {:error, term()}
  def refresh(resident_id, %Actor{} = actor) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    limits = AgathosDaimon.contract_text(resident_id)

    {stale, gone} = Scope.resident(resident_id, fn -> due(limits, model) end)

    with {:ok, vectors} <-
           embed(resident_id, model, Enum.map(stale, & &1.text), actor, :embeddings) do
      now = Clock.now()

      rows =
        Enum.zip_with(stale, vectors, fn row, vector ->
          Map.merge(row, %{resident_id: resident_id, model: model, embedding: vector, at: now})
        end)

      Scope.resident(resident_id, fn ->
        RetrievalStore.delete_vectors(gone)
        RetrievalStore.put_vectors(rows)
      end)

      {:ok, %{embedded: length(rows), removed: length(gone)}}
    end
  end

  @doc """
  One bookmark adjacent to the words and unheard, with its reason, or
  nil: when the words are blank, the index is empty (no model call), the
  provider fails, or every near bookmark is gated out. The query's
  embedding bills under `purpose`.
  """
  @spec recall(String.t(), String.t(), Actor.t(), (list() -> list()) | nil, atom()) ::
          recall() | nil
  def recall(resident_id, text, %Actor{} = actor, allowed \\ nil, purpose \\ :embeddings)
      when is_binary(text) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    cond do
      String.trim(text) == "" ->
        nil

      not Scope.resident(resident_id, fn ->
        RetrievalStore.any_vector?("bookmark")
      end) ->
        nil

      true ->
        case embed(resident_id, model, [text], actor, purpose) do
          {:ok, [vector]} -> choose(resident_id, vector, allowed, [])
          _failed -> nil
        end
    end
  end

  @doc """
  The turn's words as a vector, embedded once for the madeleine and the
  ranked index both (kumbukumbu#46), or nil: blank words, no bookmark
  embedded yet, or the provider's failure. Bills under `purpose`.
  """
  @spec query(String.t(), String.t(), Actor.t(), atom()) :: [float()] | nil
  # `ledger`: whose ledger the embedding bills, the resident's own unless
  # a trial says (a succession's runs on her fork bill to her, janus#13).
  def query(
        resident_id,
        text,
        %Actor{} = actor,
        purpose \\ :embeddings,
        ledger \\ nil,
        additional \\ false
      )
      when is_binary(text) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    cond do
      String.trim(text) == "" ->
        nil

      not Scope.resident(resident_id, fn -> RetrievalStore.any_vector?("bookmark") end) and
          not additional?(additional) ->
        nil

      true ->
        case embed(ledger || resident_id, model, [text], actor, purpose) do
          {:ok, [vector]} -> vector
          _failed -> nil
        end
    end
  end

  # Only check house eligibility if the bookmarks did not already
  # establish the need for the turn's single query vector.
  defp additional?(check) when is_function(check, 0), do: check.()
  defp additional?(enabled), do: enabled

  @doc """
  The madeleine for a vector already embedded (`query/4`), among those
  of her nearest bookmarks `allowed` keeps (a function of the rows read,
  its domain's, kumbukumbu#72, or nil for every one), never one of
  `exclude`: the ranked index is itself ranked by nearness now
  (kumbukumbu#46), so what it returned this turn is not unheard, and the
  madeleine reaches past it.
  """
  @spec recall_near(String.t(), [float()] | nil, (list() -> list()) | nil, [pos_integer()]) ::
          recall() | nil
  def recall_near(resident_id, vector, allowed, exclude \\ [])
  def recall_near(_resident_id, nil, _allowed, _exclude), do: nil

  def recall_near(resident_id, vector, allowed, exclude),
    do: choose(resident_id, vector, allowed, exclude)

  # `allowed` keeps the bookmarks of the current domain and the common
  # room (P23-R1 §2, kumbukumbu#72) among the rows read, or nil for every
  # one: the madeleine never crosses a domain line uninvited. Only the
  # nearest are read (kumbukumbu/retrieval#7).
  defp choose(resident_id, vector, allowed, exclude) do
    bound = Config.fetch!(:kumbukumbu, :madeleine_distance_percent) / 100
    now = Clock.now()
    unheard = DateTime.add(now, -Config.fetch!(:kumbukumbu, :madeleine_unheard_days), :day)
    repeat = DateTime.add(now, -Config.fetch!(:kumbukumbu, :madeleine_repeat_days), :day)

    Scope.resident(resident_id, fn ->
      limits = RetrievalStore.vector("limits", 0)

      near =
        fn -> RetrievalStore.nearest_vectors(vector, "bookmark", 10) end
        |> Nearest.bounded([], "the madeleine's bookmark read")
        |> Enum.filter(&(&1.distance <= bound))
        |> Enum.reject(&(&1.number in exclude))

      read = near |> Enum.map(& &1.number) |> Enum.uniq() |> MemoryStore.bookmarks_among()
      rows = if allowed, do: allowed.(read), else: read
      rows = Map.new(rows, &{&1.number, &1})

      Enum.find_value(near, fn near ->
        gate(near, rows[near.number], limits, bound, unheard, repeat, now)
      end)
    end)
  end

  # Every gate, and the reason a chosen one can say for itself.
  defp gate(_near, nil, _limits, _bound, _unheard, _repeat, _now), do: nil

  defp gate(near, b, limits, bound, unheard, repeat, now) do
    to_limits = to_limits(near, limits)

    cond do
      b.pinned_at ->
        nil

      before?(b.last_indexed_at, unheard) == false ->
        nil

      before?(b.last_recalled_at, repeat) == false ->
        nil

      to_limits && to_limits <= bound ->
        nil

      true ->
        %{bookmark: b, distance: round3(near.distance), reason: reason(b, near, to_limits, now)}
    end
  end

  # Unstated limits are no words to be adjacent to: the contract section
  # is empty then and the brain never reads them either, so the gate is
  # void and the reason says so rather than measuring against nothing.
  defp to_limits(_near, nil), do: nil

  defp to_limits(near, limits),
    do: cosine_distance(Pgvector.to_list(near.embedding), Pgvector.to_list(limits.embedding))

  defp reason(b, near, to_limits, now) do
    "adjacent and unheard: ##{b.number} at #{round3(near.distance)} from this turn's words, " <>
      "#{ago(b.last_indexed_at, now, "in the index")}, #{ago(b.last_recalled_at, now, "recalled")}, " <>
      "#{if to_limits, do: "#{round3(to_limits)} from the limits", else: "no limits stated"}, not pinned"
  end

  defp ago(nil, _now, what), do: "never #{what}"
  defp ago(at, now, what), do: "last #{what} #{DateTime.diff(now, at, :day)} days ago"

  # nil (never) is before any instant.
  defp before?(nil, _instant), do: true
  defp before?(at, instant), do: DateTime.compare(at, instant) == :lt

  @doc "The cosine distance between two vectors as lists; 1.0 when either is all zeros."
  @spec cosine_distance([number()], [number()]) :: float()
  def cosine_distance(a, b) do
    dot = a |> Enum.zip(b) |> Enum.map(fn {x, y} -> x * y end) |> Enum.sum()

    norm =
      :math.sqrt(Enum.sum(Enum.map(a, &(&1 * &1)))) *
        :math.sqrt(Enum.sum(Enum.map(b, &(&1 * &1))))

    if norm == 0, do: 1.0, else: 1 - dot / norm
  end

  # What the index should hold: every bookmark's words, and the limits as
  # kind "limits", number 0. No bookmarks means no refresh cost.
  # The opening still queries turn and document chunks (#230).
  # What a refresh embeds and drops, each found in the statement that
  # compares it (kumbukumbu/retrieval#7), never by reading every bookmark
  # and every row: the bookmarks whose words their vector does not hold,
  # the limits where they changed, and the rows nothing wants. A
  # bookmark's words are her line and summary, as `words/1` joins them.
  defp due(limits, model) do
    bookmarks =
      for b <- RetrievalStore.bookmark_vectors_stale(model), do: row("bookmark", b.number, b.text)

    keep_limits = limits not in [nil, ""] and (bookmarks != [] or RetrievalStore.any_bookmark?())

    stale_limits =
      for r <- if(keep_limits, do: [row("limits", 0, limits)], else: []),
          RetrievalStore.vector_key("limits", 0) != %{hash: r.hash, model: model},
          do: r

    {stale_limits ++ bookmarks, RetrievalStore.vectors_gone(keep_limits)}
  end

  defp row(kind, number, text),
    do: %{
      kind: kind,
      number: number,
      text: text,
      hash: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)
    }

  @doc "Embed the whole opening for the madeleine and each paragraph for common recall."
  def opening(id, text, actor, purpose, ledger) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    paragraphs = Paragraphs.split(text)
    texts = if length(paragraphs) > 1, do: [text | paragraphs], else: [text]

    batches = if paragraphs == [], do: [], else: Enum.chunk_every(texts, 100)

    vectors =
      Enum.flat_map(batches, fn batch ->
        case embed(ledger || id, model, batch, actor, purpose) do
          {:ok, vectors} -> vectors
          _failed -> List.duplicate(nil, length(batch))
        end
      end)

    queries = if length(paragraphs) > 1, do: tl(vectors), else: vectors
    %{whole: List.first(vectors), queries: Enum.zip(paragraphs, queries)}
  end

  defp embed(_resident_id, _model, [], _actor, _purpose), do: {:ok, []}

  defp embed(resident_id, model, texts, actor, purpose) do
    width = Config.fetch!(:kumbukumbu, :embedding_width)

    with {:ok, %{vectors: vectors}} <- Nisaba.embed(resident_id, model, texts, actor, purpose) do
      cond do
        length(vectors) != length(texts) ->
          {:error,
           Error.new(:kumbukumbu_embedding_mismatch, :kumbukumbu_madeleine_vector_count,
             vectors: length(vectors),
             texts: length(texts)
           )}

        Enum.any?(vectors, &(length(&1) != width)) ->
          {:error,
           Error.new(:kumbukumbu_embedding_mismatch, :kumbukumbu_madeleine_vector_width,
             width: width
           )}

        true ->
          {:ok, vectors}
      end
    end
  end

  defp round3(x), do: Float.round(x / 1, 3)
end
