defmodule Oneiroi.Seshat.Library.Index do
  @moduledoc """
  The index run (spec §6.5, F26): one vector index over every registered
  file of the resident's repository. Each run reads the document rows,
  hashes the files, and re-embeds only what changed, where a change is
  the body digest, paragraph cut or platform-pinned model. A run with nothing
  changed costs three statements of its own (the rows read, the delete
  of edges from the kinds that never mint, the run row) and no model
  call, and the suite budgets exactly that. Every chunk of every changed
  file goes to the provider in batches under the `embeddings` purpose,
  and the changed files are written a group at a time as each group is
  embedded (seshat#15); a provider that fails writes the failed run and
  nothing beyond the groups already written.

  Edges are minted here, from the kinds the registry says cite, and
  resolved nowhere here: resolution is the read's (`Citations`).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store.IndexRun
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  # The documents whose files one `SimaQian.repo_blobs/2` call reads.
  @read_batch 250

  @doc """
  Runs the index for a resident; returns the run's figures or the
  failure, recorded either way. One run at a time for a resident
  (seshat/library#5), whoever asks: a second waits for the first, or
  with `wait: false` answers `seshat_index_busy` at once. `cite: true`
  gives memory the bookmark citations even when nothing changed (a
  retried run, whose last try may have raised in that pass).
  """
  def run(resident_id, %Actor{} = actor, opts \\ []) do
    case exclusive(resident_id, fn -> run_held(resident_id, actor, opts) end, opts) do
      :busy -> {:error, Error.new(:seshat_index_busy, :seshat_index_run_busy)}
      result -> result
    end
  end

  @doc """
  Runs `fun` as the resident's one index run (seshat/library#5): on
  every node, under one lock a resident, so the nightly pass, a job a
  write asked for and a run in the foreground (an import, a cutover, the
  Library screen's index now) never overlap. `:busy` when another holds
  it and `wait: false` was given. Reentrant in its process.
  """
  @spec exclusive(String.t(), (-> result), keyword()) :: result | :busy when result: term()
  def exclusive(resident_id, fun, opts \\ []) when is_function(fun, 0) do
    held = Process.get({__MODULE__, :held}, [])

    if resident_id in held do
      fun.()
    else
      retries = if Keyword.get(opts, :wait, true), do: :infinity, else: 0
      Process.put({__MODULE__, :held}, [resident_id | held])

      try do
        case :global.trans(
               {{__MODULE__, resident_id}, self()},
               fun,
               [node() | Node.list()],
               retries
             ) do
          :aborted -> :busy
          result -> result
        end
      after
        Process.put({__MODULE__, :held}, held)
      end
    end
  end

  defp run_held(resident_id, actor, opts) do
    model = Config.fetch!(:seshat, :embedding_model)
    repo = {:resident, resident_id}

    # The rows before the files (seshat/library#5): a write landing
    # between the two reads leaves its row's hash newer than the one
    # read, and the run's results for that file are not put (`fresh?/2`);
    # read the other way round, the older words would pass the check.
    docs = Scope.resident(resident_id, fn -> Tables.documents() end)

    # One tree call, then the files through the blob cache (sima-qian#57),
    # read together a batch at a time (sima-qian#90): a document unchanged
    # since the last run costs no read, and those the cache does not hold
    # cost one locate a batch, not one a file. Read one by one, a library
    # of 2,400 files located its repository 2,400 times, about 32,000
    # statements and three minutes a write (2026-12-18).
    with {:ok, files} <- SimaQian.repo_snapshot(repo) do
      plan =
        docs
        |> selection(opts[:refresh])
        |> Enum.chunk_every(@read_batch)
        |> Enum.flat_map(&plan_batch(&1, repo, files, model))

      with {:ok, pinned} <- pin_changes(repo, files, plan) do
        embed_changes(resident_id, pinned, model, actor, opts)
      end
    end
  end

  defp embed_changes(resident_id, plan, model, actor, opts) do
    changed = for {:changed, doc, content} <- plan, do: {doc, content}
    # The unread floor (seshat#98): a chapter she has not read is
    # embedded nowhere, so no search can hand it to her.
    dark = dark(resident_id, changed)
    groups = groups(Enum.map(changed, &{&1, lit_chunks(&1, dark)}), group_bound())
    zero = %{embedded: 0, chunks: 0, missing: 0, refused: %{}}

    # Each group's vectors are written and let go before the next is
    # embedded (seshat#15): a re-cut of a whole library holds one group's
    # vectors, never the library's, and a failure keeps what was written.
    groups
    |> Enum.reduce_while({:ok, zero}, fn group, {:ok, figures} ->
      case embed_group(resident_id, group, model, actor) do
        {:ok, written} -> {:cont, {:ok, add_figures(figures, written)}}
        {:error, reason} -> {:halt, {:error, reason, figures}}
      end
    end)
    |> case do
      {:ok, figures} ->
        write(resident_id, plan, figures, model, actor, opts)

      {:error, reason, figures} ->
        record(
          resident_id,
          %IndexRun{
            outcome: "failed",
            reason: reason_text(reason),
            model: model,
            scanned: length(plan),
            embedded: figures.embedded,
            chunks: figures.chunks
          },
          actor
        )

        {:error,
         Error.caught(:seshat_index_failed, :seshat_index_run_failed, reason,
           reason: reason_text(reason)
         )}
    end
  end

  # The most chunks one written group holds: four requests' worth.
  defp group_bound, do: 4 * Config.fetch!(:seshat, :embed_batch_inputs)

  @doc false
  # Public for its test: the changed documents, each with its chunks, in
  # order, cut into runs of at most `bound` chunks; a document with more
  # is a group of its own, and one with none rides with its neighbours.
  @spec groups([{term(), list()}], pos_integer()) :: [[{term(), list()}]]
  def groups(entries, bound) do
    Enum.chunk_while(
      entries,
      {[], 0},
      fn {_doc, chunks} = entry, {group, size} ->
        n = length(chunks)

        if group != [] and size + n > bound,
          do: {:cont, Enum.reverse(group), {[entry], n}},
          else: {:cont, {[entry | group], size + n}}
      end,
      fn
        {[], _} -> {:cont, {[], 0}}
        {group, _} -> {:cont, Enum.reverse(group), {[], 0}}
      end
    )
  end

  defp embed_group(resident_id, group, model, actor) do
    texts = Enum.flat_map(group, &elem(&1, 1))

    with {:ok, vectors} <- embed(resident_id, model, Enum.map(texts, &elem(&1, 1)), actor) do
      by_path = texts |> Enum.zip(vectors) |> Enum.group_by(fn {{{path, _}, _}, _} -> path end)
      write_group(resident_id, group, by_path, model)
    end
  end

  # A row the store refuses rolls its group back; the group's files are
  # then written one at a time, so only the file whose row was refused is
  # left unwritten, named by its path with the refusal's code and never
  # its words, and the rest of the group and the run go on
  # (seshat/library#4).
  defp write_group(resident_id, group, by_path, model) do
    now = Clock.now()

    case written(resident_id, group, by_path, model, now) do
      {:ok, figures} ->
        {:ok, figures}

      {:refused, _error} when length(group) > 1 ->
        {:ok,
         Enum.reduce(group, empty(), fn entry, acc ->
           case written(resident_id, [entry], by_path, model, now) do
             {:ok, figures} -> add_figures(acc, figures)
             {:refused, error} -> refused(acc, entry, error)
           end
         end)}

      {:refused, error} ->
        {:ok, refused(empty(), hd(group), error)}
    end
  end

  # The group's transaction has a bound of its own (seshat/library#9):
  # under DBConnection's fifteen seconds a group of large vectors ran
  # past it while its chunks were inserted, the connection was closed,
  # and the raise, no Postgres refusal, escaped the run (2026-12-30).
  defp written(resident_id, group, by_path, model, now) do
    {:ok,
     Scope.run(
       {:resident, resident_id},
       fn ->
         Enum.reduce(group, empty(), fn {{doc, content}, _}, acc ->
           changed(resident_id, doc, content, Map.get(by_path, doc.path, []), model, now, acc)
         end)
       end,
       timeout: write_timeout()
     )}
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] ->
      {:refused,
       {code(e),
        Error.caught(:seshat_index_refused, :seshat_index_file_refused, e, code: code(e))}}
  end

  defp write_timeout, do: Config.fetch!(:seshat, :index_write_timeout_ms)

  # Only the refusal's class and code are kept (`Error.caught/4`), never
  # the refused row. A connection the store closed has no Postgres code:
  # it is named as that.

  defp code(%Postgrex.Error{postgres: %{code: code}}) when not is_nil(code), do: code
  defp code(%DBConnection.ConnectionError{}), do: :connection_closed
  defp code(_error), do: :unknown

  defp empty, do: %{embedded: 0, chunks: 0, missing: 0, refused: %{}}

  defp refused(acc, {{doc, _content}, _chunks}, {code, error}) do
    Logger.error(
      "seshat: a file's index rows were refused by the store",
      [component: "seshat", path: doc.path] ++ Oneiroi.Error.metadata(error)
    )

    %{acc | refused: Map.put(acc.refused, doc.path, to_string(code))}
  end

  defp add_figures(a, b),
    do:
      Map.merge(a, b, fn
        :refused, x, y -> Map.merge(x, y)
        _key, x, y -> x + y
      end)

  @doc "Paragraphs of admitted, current documents in the opening vector's model."
  def admitted_chunks(id, vector, docs, limit) do
    model = Config.fetch!(:seshat, :embedding_model)

    if docs != [] and model == Config.fetch!(:kumbukumbu, :embedding_model),
      do: Scope.resident(id, fn -> admitted_read(vector, model, docs, limit) end),
      else: []
  end

  # Bounded (apsu#83): past APSU_NEAREST_TIMEOUT_MS the turn goes on
  # without its document chunks.
  defp admitted_read(vector, model, docs, limit),
    do:
      Nearest.bounded(
        fn -> Tables.admitted_chunks(vector, model, docs, limit) end,
        [],
        "recall's document chunk read"
      )

  @doc """
  A page of her document chunks nearest `vector`, each with its document
  current in the opening vector's model, and the cursor of the page
  after, nil past the last (kumbukumbu/retrieval#6). Bounded as
  `admitted_chunks/4` is: past the timeout the page is empty and last.
  """
  def chunk_page(id, vector, fetch, cursor) do
    model = Config.fetch!(:seshat, :embedding_model)

    rows =
      if model == Config.fetch!(:kumbukumbu, :embedding_model),
        do: Scope.resident(id, fn -> page_read(vector, model, fetch, cursor) end),
        else: []

    next =
      case List.last(rows) do
        %{distance: d, chunk: o, path: p} when length(rows) == fetch -> {d, o, p}
        _ -> nil
      end

    {rows, next}
  end

  defp page_read(vector, model, fetch, cursor),
    do:
      Nearest.bounded(
        fn -> Tables.document_chunk_page(vector, model, fetch, cursor) end,
        [],
        "recall's document chunk read"
      )

  @doc "The query of her listed documents at the paths or of the lineages, for recall's admission to run (kumbukumbu/retrieval#5)."
  def documents_recall(resident_id, paths, lineages, registry),
    do: Tables.documents_recall(resident_id, paths, lineages, registry)

  @doc "The query of her listed documents' chunks at the pairs, for recall's admission to run (kumbukumbu/retrieval#6)."
  def document_chunks_recall(resident_id, pairs, registry),
    do: Tables.document_chunks_recall(resident_id, pairs, registry)

  # Force a fresh embedding of the selected files even when their bytes
  # already match. The annotation policy changed what goes into a chunk.
  defp selection(docs, nil), do: docs
  defp selection(docs, refresh), do: for(d <- docs, refresh.(d.path), do: %{d | indexed_at: nil})

  @doc "The latest runs."
  def runs(resident_id, limit), do: Scope.resident(resident_id, fn -> Tables.runs(limit) end)

  @doc """
  The nearest chunks to a query, its embedding billed under `purpose`,
  and how they were read (seshat#198): `:exact` within
  `SESHAT_SEARCH_TIMEOUT_MS` a statement; `:approximate` through the
  chunk index when the exact read ran past it or `approximate: true`
  asked; refused by name when the index cannot be read or the
  approximate read runs past the bound too. An empty library answers
  empty and exact with no model call.
  """
  def search(
        resident_id,
        query,
        %Actor{} = actor,
        purpose \\ :embeddings,
        supplement \\ nil,
        opts \\ []
      )
      when is_binary(query) do
    model = Config.fetch!(:seshat, :embedding_model)
    limit = Config.fetch!(:seshat, :search_limit)

    cond do
      String.trim(query) == "" ->
        {:ok, [], :exact}

      not Scope.resident(resident_id, fn -> Tables.any_chunks?() end) ->
        {:ok, [], :exact}

      true ->
        with {:ok, %{vectors: [vector]}} <-
               Nisaba.embed(resident_id, model, [query], actor, purpose),
             {:ok, hits, how} <- nearest(resident_id, vector, limit, opts) do
          {:ok, supplemented(resident_id, supplement, vector, model, hits, limit), how}
        end
    end
  end

  defp supplemented(id, supplement, vector, model, hits, limit) do
    hits = Enum.map(hits, &without_annotations(id, &1))
    if supplement, do: supplement.(vector, model, hits, limit), else: hits
  end

  defp without_annotations(id, hit),
    do: %{hit | text: Annotations.strip(id, hit.path, hit.text)}

  defp nearest(id, vector, limit, opts),
    do:
      Scope.resident(id, fn ->
        searched(limit, opts, &Tables.nearest(vector, limit, &1))
      end)

  # A search she asks for should find the best match, so it reads
  # exactly within its bound (seshat#198, apsu#83). Past it, or asked for,
  # it reads the chunk index's approximate nearest, said as such; with no
  # index to read, or past the bound again, it is refused by name.
  # `read` takes the store's options: `[]` exact, `[approximate: true]`.
  # Public for its tests, which hand it reads that run past the bound.
  @doc false
  def searched(limit, opts, read) do
    if Keyword.get(opts, :approximate) == true,
      do: approximate(limit, read),
      else: exact_first(limit, read)
  end

  defp exact_first(limit, read) do
    case bounded(fn -> Nearest.path(false, fn -> read.([]) end) end) do
      {:ok, rows} -> {:ok, rows, :exact}
      {:error, _timed_out} -> approximate(limit, read)
    end
  end

  defp approximate(limit, read) do
    case Nearest.status("seshat_chunk_hnsw") do
      :usable -> limit |> scanned(read) |> tagged()
      status -> {:error, unusable(status)}
    end
  end

  defp scanned(limit, read),
    do:
      bounded(fn ->
        Nearest.scanning(Nearest.fetch(limit), fn -> read.(approximate: true) end)
      end)

  defp tagged({:ok, rows}), do: {:ok, rows, :approximate}
  defp tagged({:error, _} = timed_out), do: timed_out

  defp unusable(:unbuilt),
    do: Error.new(:seshat_search_index_unbuilt, :seshat_search_index_unbuilt)

  defp unusable(:invalid),
    do: Error.new(:seshat_search_index_invalid, :seshat_search_index_invalid)

  defp unusable(:old_pgvector),
    do: Error.new(:seshat_search_index_unsupported, :seshat_search_index_unsupported)

  defp bounded(fun) do
    Nearest.timed(Config.fetch!(:seshat, :search_timeout_ms), fn ->
      Nearest.canceled(
        fun,
        &Error.caught(:seshat_search_timed_out, :seshat_search_read_timeout, &1)
      )
    end)
  end

  @doc """
  The nearest documents to a query in each of several path filters, the
  query embedded once (seshat#53): `filters` names each filter, `{:prefix,
  p}` or `{:except, [p]}`, and the answer is the same names to at most
  `limit` documents each, nearest first, with how they were read:
  `:approximate` when any filter's read fell back to the chunk index
  (seshat#198), refused by name as `search/6` is. A blank query or an
  empty library answers empty with no model call.
  """
  @spec search_within(String.t(), String.t(), Actor.t(), keyword(), pos_integer(), keyword()) ::
          {:ok, %{atom() => [map()]}, :exact | :approximate} | {:error, term()}
  def search_within(resident_id, query, %Actor{} = actor, filters, limit, opts \\ [])
      when is_binary(query) and is_list(filters) do
    empty = Map.new(filters, fn {name, _filter} -> {name, []} end)

    cond do
      String.trim(query) == "" or filters == [] ->
        {:ok, empty, :exact}

      not Scope.resident(resident_id, fn -> Tables.any_chunks?() end) ->
        {:ok, empty, :exact}

      true ->
        embedded_within(resident_id, query, actor, filters, limit, opts)
    end
  end

  defp embedded_within(resident_id, query, actor, filters, limit, opts) do
    model = Config.fetch!(:seshat, :embedding_model)

    with {:ok, %{vectors: [vector]}} <-
           Nisaba.embed(resident_id, model, [query], actor, :embeddings) do
      Scope.resident(resident_id, fn -> within(resident_id, vector, filters, limit, opts) end)
    end
  end

  # Each filter read as `search/6` reads, in turn; the first refusal
  # answers for all, and one approximate read makes the whole answer so.
  defp within(resident_id, vector, filters, limit, opts) do
    Enum.reduce_while(filters, {:ok, %{}, :exact}, fn {name, filter}, {:ok, acc, how} ->
      case searched(limit, opts, &Tables.nearest_documents(vector, limit, filter, &1)) do
        {:ok, rows, read} ->
          rows = Enum.map(rows, &without_annotations(resident_id, &1))
          {:cont, {:ok, Map.put(acc, name, rows), worse(how, read)}}

        {:error, _} = refused ->
          {:halt, refused}
      end
    end)
  end

  defp worse(:exact, read), do: read
  defp worse(:approximate, _read), do: :approximate

  @doc "A text in chunks of at most the bound, split on paragraphs; public so the split is testable."
  @spec chunk(String.t(), pos_integer()) :: [String.t()]
  def chunk(text, bound) when is_binary(text) and bound > 0 do
    Kumbukumbu.paragraphs_chunks(text, bound)
  end

  defdelegate batches(texts, inputs, chars), to: Oneiroi.Seshat.Library.PassageSplitter

  # ---- the plan ----

  # A batch's files read together, then each planned as `SimaQian.repo_at/3`
  # would have read it: a path the tree lacks, or a blob that could not be
  # read, is nil. Held a batch at a time, so a large library's bytes are
  # never all in memory at once.
  defp plan_batch(docs, repo, files, model) do
    shas = for doc <- docs, sha = Map.get(files, doc.path), do: sha
    read = SimaQian.repo_blobs(repo, shas)
    Enum.map(docs, &plan(&1, Map.get(read, Map.get(files, &1.path)), model))
  end

  # Only pin bytes the commit actually holds. The local adapter also
  # admits uncommitted hand edits, which have only their digest.
  defp pin_changes(repo, files, plan) do
    with true <- Enum.any?(plan, &needs_pin?/1),
         {:ok, head} when is_binary(head) <- SimaQian.repo_head(repo),
         {:ok, tree} <- SimaQian.repo_snapshot_at(repo, head) do
      {:ok, Enum.map(plan, &pin(&1, files, tree, head))}
    else
      false -> {:ok, plan}
      {:ok, nil} -> {:ok, Enum.map(plan, &pin(&1, files, %{}, nil))}
      error -> error
    end
  end

  defp needs_pin?({:changed, _, _}), do: true
  defp needs_pin?({:same, doc}), do: is_nil(doc.indexed_commit)
  defp needs_pin?(_), do: false

  defp pin({:changed, doc, text}, files, tree, head) do
    commit = if tree[doc.path] == files[doc.path], do: head
    {:changed, %{doc | indexed_commit: commit}, text}
  end

  defp pin({:same, %{indexed_commit: nil} = doc} = same, files, tree, head) do
    if head && tree[doc.path] == files[doc.path], do: {:pin, doc, head}, else: same
  end

  defp pin(other, _, _, _), do: other

  defp digest(doc, content) do
    bytes = if Kinds.text?(doc.path), do: elem(Citations.frontmatter(content), 1), else: content
    :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
  end

  defp plan(doc, nil, _model), do: {:missing, doc}

  defp plan(doc, content, model) do
    hash = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

    current =
      doc.embedded_with == model and not is_nil(doc.indexed_at) and
        is_nil(doc.missing_at) and not is_nil(doc.paragraph_digest)

    cond do
      current and hash == doc.hash -> {:same, doc}
      current and digest(doc, content) == doc.paragraph_digest -> {:metadata, doc, content}
      true -> {:changed, doc, content}
    end
  end

  # Read only when something is to be embedded: a run with nothing changed
  # stays three statements.
  defp dark(_resident_id, []), do: MapSet.new()

  defp dark(resident_id, _changed),
    do: Scope.resident(resident_id, fn -> Tables.dark_chapters() end)

  defp lit_chunks({doc, content}, dark),
    do: if(MapSet.member?(dark, doc.path), do: [], else: chunks_of(doc, content))

  # An archived document and the tombstone at its old path stay out of
  # the index (seshat#45): read at their paths, never searched or ranked.
  defp chunks_of(%{kind: kind}, _content) when kind in ["archive", "tombstone"], do: []

  defp chunks_of(doc, content) do
    if Kinds.text?(doc.path) do
      {_front, body} = Citations.frontmatter(content)

      Annotations.strip(doc.resident_id, doc.path, storable(body))
      |> chunk(Config.fetch!(:seshat, :chunk_chars))
      |> Enum.with_index(1)
      |> Enum.map(fn {text, i} -> {{doc.path, i}, text} end)
    else
      []
    end
  end

  defp embed(_resident_id, _model, [], _actor), do: {:ok, []}

  # In batches (seshat#15): one request per batch, each metered on the
  # ledger as it is made, and the run's vectors in the chunks' order. A
  # batch that fails fails the run, which then writes nothing, as one
  # failing request always did.
  defp embed(resident_id, model, texts, actor) do
    texts
    |> batches(
      Config.fetch!(:seshat, :embed_batch_inputs),
      Config.fetch!(:seshat, :embed_batch_chars)
    )
    |> Enum.reduce_while({:ok, []}, fn batch, {:ok, done} ->
      case embed_batch(resident_id, model, batch, actor) do
        {:ok, vectors} -> {:cont, {:ok, [vectors | done]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, done} -> {:ok, done |> Enum.reverse() |> Enum.concat()}
      error -> error
    end
  end

  defp embed_batch(resident_id, model, texts, actor) do
    width = Config.fetch!(:seshat, :embedding_width)

    with {:ok, %{vectors: vectors}} <- Nisaba.embed(resident_id, model, texts, actor) do
      cond do
        length(vectors) != length(texts) ->
          {:error,
           Error.new(:seshat_embedding_mismatched, :seshat_index_vector_count,
             vectors: length(vectors),
             chunks: length(texts)
           )}

        Enum.any?(vectors, &(length(&1) != width)) ->
          {:error,
           Error.new(:seshat_embedding_mismatched, :seshat_index_vector_width, width: width)}

        true ->
          {:ok, vectors}
      end
    end
  end

  @doc """
  The write's own update of its file's row (seshat/library#5): its
  title, status, hash and citations from the words just written, read
  by the witness's lists, the shelf, `cited_by` and the links a
  traversal follows without waiting for a run. A body that changed
  clears the paragraph digest, so the next run embeds the file and
  recall leaves its earlier passages out until it has; nothing is
  embedded here and no other file is read. `:absent` when the row is
  not there yet, its read copy late: the run the write asked for waits
  for it.
  """
  @spec written_row(String.t(), String.t(), binary()) :: :ok | :absent
  def written_row(resident_id, path, content) do
    Scope.resident(resident_id, fn -> own_row(resident_id, Tables.document(path), content) end)
  end

  defp own_row(_resident_id, nil, _content), do: :absent

  defp own_row(resident_id, doc, content) do
    clear = if digest(doc, content) == doc.paragraph_digest, do: [], else: [paragraph_digest: nil]
    update_metadata(resident_id, doc, content, clear)
    :ok
  end

  # ---- the write ----

  defp write(resident_id, plan, written, model, actor, opts) do
    run_id = opts[:run_id]
    now = Clock.now()
    # Each metadata-only change in its own transaction, before the run's,
    # so one the store refuses is that file's alone (seshat/library#4).
    written = Enum.reduce(for({:metadata, d, c} <- plan, do: {d, c}), written, &metadata/2)

    figures =
      Scope.resident(resident_id, fn ->
        figures = add_figures(written, fold_plan(plan, now))
        Tables.delete_references_of_kinds(Kinds.non_minting())

        run = %IndexRun{
          id: run_id,
          outcome: "ok",
          model: model,
          scanned: length(plan),
          embedded: figures.embedded,
          chunks: figures.chunks,
          missing: figures.missing,
          refused: figures.refused,
          reason: refused_reason(figures.refused)
        }

        Tables.insert_run(run_row(resident_id, actor, run))
        figures
      end)

    # A run that changed nothing changed no citation, and stays three
    # statements; a run that did gives memory the citations (#53), and
    # so does a retried run, whose last try may have raised in that pass.
    if opts[:cite] == true or Enum.any?(plan, &(elem(&1, 0) != :same)),
      do: cite(resident_id, actor)

    {:ok, Map.merge(figures, %{scanned: length(plan), model: model})}
  end

  defp refused_reason(refused) when map_size(refused) == 0, do: nil

  defp refused_reason(refused),
    do:
      "the store refused the index rows of #{map_size(refused)} file(s); the rest are indexed, and each is tried again on the next run"

  # The library's bookmark citations as they now stand, given to memory
  # whole after every run (kumbukumbu#53): the learned edges fold the
  # co-citation from it, and only a document whose set changed is
  # recorded. A failure here leaves the edges a run behind and is
  # logged, never the index's failure.
  @doc "Gives memory the library's bookmark citations as they now stand (kumbukumbu#53); a move or a removal asks for it, a run that changed something does it itself."
  def cite(resident_id, %Actor{} = actor) do
    with {:ok, %{slug: slug}} <- Oneiroi.AgathosDaimon.fetch(resident_id),
         sources = Scope.resident(resident_id, fn -> Tables.bookmark_citations(slug) end),
         :ok <- Oneiroi.Kumbukumbu.record_citations(resident_id, sources, actor) do
      :ok
    else
      {:error, reason} ->
        Logger.warning(
          "seshat: the citations were not given to memory",
          [component: "seshat"] ++ Oneiroi.Error.metadata(reason)
        )

      _other ->
        :ok
    end
  end

  # What is left once every changed group is written: the pins, the
  # metadata, the missing files.
  defp fold_plan(plan, now) do
    Enum.reduce(plan, empty(), fn
      {:same, _doc}, acc ->
        acc

      {:pin, doc, commit}, acc ->
        if fresh?(doc),
          do: Tables.update_document(doc.path, indexed_path: doc.path, indexed_commit: commit)

        acc

      {:metadata, _doc, _content}, acc ->
        acc

      {:missing, doc}, acc ->
        missing(doc, now, acc)

      {:changed, _doc, _content}, acc ->
        acc
    end)
  end

  # A metadata-only change refused by the store is that file's alone, as
  # a changed file's is (seshat/library#4).
  defp metadata({doc, content}, acc) do
    Scope.resident(doc.resident_id, fn ->
      if fresh?(doc), do: update_metadata(doc.resident_id, doc, content, [])
    end)

    acc
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] ->
      error =
        Error.caught(:seshat_index_refused, :seshat_index_metadata_refused, e, code: code(e))

      refused(acc, {{doc, content}, []}, {code(e), error})
  end

  defp missing(doc, now, acc) do
    if fresh?(doc), do: missing_now(doc, now, acc), else: acc
  end

  defp missing_now(doc, now, acc) do
    Tables.replace_chunks(doc.path, [])
    Tables.replace_references(doc.path, [])
    Tables.update_document(doc.path, missing_at: now, chunks: 0)
    %{acc | missing: acc.missing + 1}
  end

  # A write since the run read the rows moved the row's hash (its own
  # update, seshat/library#5): what the run read of that file may be the
  # older words, so nothing of it is put, and the next run, which the
  # write asked for, indexes it. The row is held until the transaction
  # ends, so the write's update waits rather than lands between.
  defp fresh?(doc), do: Tables.document_hash_held(doc.path) == {:ok, doc.hash}

  defp changed(resident_id, doc, content, chunks, model, now, acc) do
    if fresh?(doc),
      do: changed_now(resident_id, doc, content, chunks, model, now, acc),
      else: acc
  end

  defp changed_now(resident_id, doc, content, chunks, model, now, acc) do
    rows =
      Enum.map(chunks, fn {{{_path, i}, text}, vector} ->
        %{
          resident_id: resident_id,
          path: doc.path,
          ordinal: i,
          text: text,
          embedding: Pgvector.new(vector)
        }
      end)

    Tables.replace_chunks(doc.path, rows, timeout: write_timeout())

    update_metadata(resident_id, doc, content,
      paragraph_digest: digest(doc, content),
      indexed_commit: doc.indexed_commit,
      indexed_path: doc.path,
      embedded_with: model,
      chunks: length(rows),
      indexed_at: now,
      missing_at: nil
    )

    %{acc | embedded: acc.embedded + 1, chunks: acc.chunks + length(rows)}
  end

  # The words the index tables keep: the file's own, less what Postgres
  # text cannot hold (a NUL byte, a byte that is not UTF-8), so such a
  # file is indexed and searchable; the repository keeps its bytes, and
  # its hash and digest are of them (seshat/library#4).
  defp storable(text), do: text |> String.replace_invalid("") |> String.replace(<<0>>, "")

  defp update_metadata(resident_id, doc, content, fields) do
    kind = Kinds.kind_of(resident_id, doc.path)
    words = storable(content)

    Tables.replace_references(
      doc.path,
      resident_id |> reference_rows(doc, kind, words) |> bind_new(resident_id, doc)
    )

    Tables.update_document(
      doc.path,
      fields ++
        [
          hash: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower),
          title: Citations.title(doc.path, words),
          status: Citations.status(kind, words)
        ]
    )
  end

  defp reference_rows(resident_id, doc, %{cites: true, kind: from_kind}, content) do
    if Kinds.text?(doc.path) do
      # Each distinct string one occurrence, with its count, pin, anchor
      # and server, and the target's identity beside it (seshat#143); its
      # binding the identity rebuild's (seshat#145).
      content
      |> then(&Annotations.strip(resident_id, doc.path, &1))
      |> Citations.extract_hers(resident_id)
      |> Enum.map(
        &(&1
          |> Citations.occurrences_fields()
          |> Map.merge(%{
            resident_id: resident_id,
            from_path: doc.path,
            ordinal: &1.ordinal,
            from_kind: from_kind
          }))
      )
    else
      []
    end
  end

  defp reference_rows(_resident_id, _doc, _kind, _content), do: []

  # An occurrence binds when it is extracted (seshat#4 as amended by
  # #143, #145): each string new in this version, by its moment in the
  # citing lineage's history, once the identity rebuild has bound her
  # scope (seshat#149's order); a string carried unchanged keeps its
  # binding, whatever it is (`Tables.replace_references/2`).
  defp bind_new([], _resident_id, _doc), do: []

  defp bind_new(rows, resident_id, doc) do
    repo = {:resident, resident_id}

    with true <- Enum.any?(rows, &(is_binary(&1.path) or &1.kind in ["web", "doc"])),
         true <- Citations.rebuild_mark_done?(repo) do
      carried = doc.path |> Tables.references() |> MapSet.new(& &1.target)
      {fresh, kept} = Enum.split_with(rows, &(not MapSet.member?(carried, &1.target)))
      ctx = Citations.binding_context(repo, Citations.identity_rebuild_scopes(resident_id, fresh))

      {_ctx, bound} =
        Citations.identity_rebuild_bind_file(
          ctx,
          resident_id,
          &Citations.binding_resident_segments(&1, doc.lineage, doc.path),
          fresh
        )

      Enum.sort_by(bound ++ kept, & &1.ordinal)
    else
      _not_yet -> rows
    end
  end

  @doc """
  Records a run that raised as a failed run (seshat/library#5), named by
  the exception's class alone, never its message: the job that ran it
  is retried, and the Library screen's runs show the failure meanwhile.
  """
  @spec record_raised(String.t(), Exception.t(), Actor.t()) :: :ok
  def record_raised(resident_id, exception, %Actor{} = actor) do
    record(
      resident_id,
      %IndexRun{
        outcome: "failed",
        reason: "the run raised #{inspect(exception.__struct__)}; it is tried again",
        model: Config.fetch!(:seshat, :embedding_model),
        scanned: 0,
        embedded: 0,
        chunks: 0
      },
      actor
    )

    :ok
  rescue
    # The record is the run's own: a store that cannot take it leaves the
    # job's retry to say the run failed.
    exception ->
      _ = Error.caught(:seshat_after_commit_raised, :seshat_index_record_raised, exception)
      :ok
  end

  defp record(resident_id, %IndexRun{} = run, actor),
    do: Scope.resident(resident_id, fn -> Tables.insert_run(run_row(resident_id, actor, run)) end)

  defp run_row(resident_id, actor, %IndexRun{} = run) do
    %{
      run
      | resident_id: resident_id,
        id: run.id || Ecto.UUID.generate(),
        at: Clock.now(),
        by_kind: Atom.to_string(actor.kind)
    }
  end

  defp reason_text(%{meaning: meaning}), do: meaning
  defp reason_text(text) when is_binary(text), do: text
  defp reason_text(other), do: inspect(other)
end
