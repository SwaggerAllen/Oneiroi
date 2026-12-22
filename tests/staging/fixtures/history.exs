defmodule StagingFixture.History do
  @moduledoc false
  # A resident with production's long history, written through the same
  # domain calls her own turns and passes make, never as projection rows,
  # so the projections, the files, the scene ranges and the event streams
  # are the ones the code reads (apsu#78). The sizes are production's
  # long-history resident of 2026-12-21: about 135,000 messages of about
  # 2 KB and about 1,125 scenes. Journal rows, documents, bookmarks and
  # nouns have no measured count; they are set at what 75 days of daily
  # use writes (ten journal rows a day), and the manifest records every
  # count.
  alias Oneiroi.{Actor, Kumbukumbu, Repo, Scope, Seshat}

  @sizes %{
    messages: 135_000,
    message_bytes: 2_000,
    turn_messages: 4,
    sessions: 41,
    first_session: 15_000,
    scenes: 1_125,
    days: 75,
    journal: 750,
    documents: 600,
    document_bytes: 6_000,
    bookmarks: 1_500,
    nouns: 300
  }

  @counted ~w(messages scenes journal documents bookmarks nouns sessions first_session)a

  def sizes, do: @sizes

  @doc "The sizes divided down, for a local proof only; bytes stay as they are."
  def scaled(1), do: @sizes

  def scaled(divisor) when is_integer(divisor) and divisor > 1 do
    Enum.reduce(@counted, @sizes, fn key, sizes ->
      Map.update!(sizes, key, &max(div(&1, divisor), 1))
    end)
    |> Map.update!(:sessions, &max(&1, 2))
  end

  @doc "Seeds the history; the first session's key, every key, and the counts as written."
  def seed(resident, account, sizes \\ @sizes) do
    witness = Actor.new(:witness, account)
    me = Actor.new(:resident, resident)
    layout = layout(sizes)
    start = DateTime.add(Oneiroi.Apsu.Clock.now(), -sizes.days * 86_400, :second)
    step = div(sizes.days * 86_400, max(layout.turns, 1))

    keys =
      for _ <- layout.sessions do
        {:ok, key} = Kumbukumbu.open_session(resident, "main", "claude-code", [account], witness)
        key
      end

    sessions = Enum.zip([keys, layout.sessions, layout.offsets])
    log("messages", sizes.messages)

    sessions
    |> Task.async_stream(
      fn {key, turns, offset} ->
        for n <- 1..turns do
          g = offset + n
          at = DateTime.add(start, g * step, :second)

          :ok =
            Kumbukumbu.capture(
              resident,
              key,
              ref(key, n),
              at,
              turn(g, sizes, at, witness, me),
              witness
            )
        end
      end,
      max_concurrency: 8,
      timeout: :infinity
    )
    |> Stream.run()

    # The record files the captures queued wait for the backfill at the end:
    # rendered one a turn, each a commit, they would grow the repository
    # under every write that follows.
    drop_records(resident)
    turns = for {key, count, offset} <- sessions, n <- 1..count, do: {key, n, offset + n}
    scenes = scenes(resident, me, turns, sizes, start, step)
    journal = journal(resident, me, sizes, start)
    documents = documents(resident, me, sizes)
    bookmarks = bookmarks(resident, me, turns, sizes)
    nouns = nouns(resident, me, turns, sizes)

    records(resident)

    messages =
      Scope.resident(resident, fn ->
        %{rows: [[n]]} =
          Repo.query!("SELECT count(*) FROM kumbukumbu_message", [], timeout: 600_000)

        n
      end)

    %{
      session: hd(keys),
      sessions: keys,
      counts: %{
        messages: messages,
        message_bytes: sizes.message_bytes,
        sessions: length(keys),
        first_session: hd(layout.sessions) * sizes.turn_messages,
        scenes: scenes,
        journal: journal,
        documents: documents,
        bookmarks: bookmarks,
        nouns: nouns
      }
    }
  end

  # Every capture and bookmark queued its own record file, one commit a
  # job; the resident's backfill renders the same files, a conversation's
  # turns together (sima-qian#78), so the seed swaps the waiting ones for
  # it. Same files, a fraction of the commits.
  defp records(resident) do
    drop_records(resident)

    {:ok, _} =
      Oneiroi.Apsu.Jobs.enqueue(Oneiroi.SimaQian.RecordFilesBackfillWorker, %{
        "resident_id" => resident
      })
  end

  defp drop_records(resident) do
    Scope.platform(fn ->
      Repo.query!(
        """
        DELETE FROM oban_jobs
        WHERE worker = 'Oneiroi.SimaQian.RecordFilesWorker' AND state = 'available'
          AND args->>'resident_id' = $1
        """,
        [resident],
        timeout: 600_000
      )
    end)
  end

  # The first session is the long one turn starts are timed on; the rest
  # share what is left evenly.
  defp layout(sizes) do
    first = div(sizes.first_session, sizes.turn_messages)
    rest = div(sizes.messages - sizes.first_session, sizes.turn_messages)
    others = sizes.sessions - 1
    counts = [first | List.duplicate(div(rest, others), others)]
    offsets = Enum.scan([0 | Enum.drop(counts, -1)], &(&1 + &2))
    %{sessions: counts, offsets: offsets, turns: Enum.sum(counts)}
  end

  def ref(key, n), do: "fx-" <> key <> "-" <> Integer.to_string(n)

  defp turn(g, sizes, at, witness, me) do
    for i <- 1..sizes.turn_messages do
      {role, actor} = if rem(i, 2) == 1, do: {:user, witness}, else: {:assistant, me}
      %{role: role, content: words({g, i}, sizes.message_bytes), sent_at: at, actor: actor}
    end
  end

  defp scenes(resident, me, turns, sizes, start, step) do
    log("scenes", sizes.scenes)
    per = max(div(length(turns), sizes.scenes), 1)

    # A scene is a range of one conversation's turns.
    turns
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.flat_map(&Enum.chunk_every(&1, per))
    |> Enum.take(sizes.scenes)
    |> Enum.with_index(1)
    |> Enum.map(fn {chunk, n} ->
      {key, first, g} = hd(chunk)
      {^key, last, _} = List.last(chunk)

      %{
        "title" => "Scene " <> words({:title, n}, 30),
        "day" => day(start, g * step),
        "from_turn" => ref(key, first),
        "to_turn" => ref(key, last),
        "summary" => words({:scene, n}, 600)
      }
    end)
    |> Enum.count(&match?({:ok, _}, Seshat.scene_write(resident, &1, me)))
  end

  defp journal(resident, me, sizes, start) do
    log("journal", sizes.journal)
    per_day = max(div(sizes.journal, sizes.days), 1)

    # One at a time: two writes of hers at once race in the library's index.
    Enum.count(1..sizes.journal, fn n ->
      day = day(start, div(n - 1, per_day) * 86_400)
      match?({:ok, _}, Seshat.journal_add(resident, day, "note", words({:journal, n}, 400), me))
    end)
  end

  defp documents(resident, me, sizes) do
    log("documents", sizes.documents)

    Enum.count(1..sizes.documents, fn n ->
      text = "# Fixture document #{n}\n\n" <> paragraphs({:doc, n}, sizes.document_bytes)
      match?({:ok, _}, Seshat.write(resident, document(n), text, me))
    end)
  end

  def document(n), do: "writing/fixture-#{n}.md"

  defp bookmarks(resident, me, turns, sizes) do
    log("bookmarks", sizes.bookmarks)
    every = max(div(length(turns), sizes.bookmarks), 1)

    turns
    |> Enum.take_every(every)
    |> Enum.take(sizes.bookmarks)
    |> Enum.count(fn {key, n, g} ->
      attrs = %{
        session_key: key,
        anchor_ref: ref(key, n),
        line: words({:line, g}, 80),
        summary: words({:summary, g}, 200)
      }

      match?({:ok, _}, Kumbukumbu.add_bookmark(resident, attrs, me))
    end)
  end

  defp nouns(resident, me, turns, sizes) do
    log("nouns", sizes.nouns)
    every = max(div(length(turns), sizes.nouns), 1)

    turns
    |> Enum.take_every(every)
    |> Enum.take(sizes.nouns)
    |> Enum.with_index(1)
    |> Enum.count(fn {{key, n, _g}, i} ->
      attrs = %{
        "op" => "create",
        "text" => "Name " <> words({:noun, i}, 12),
        "kind" => Enum.at(~w(person place group project idea other), rem(i, 6)),
        "source" => "transcript/" <> key <> "/" <> ref(key, n)
      }

      match?({:ok, _}, Seshat.Nouns.write(resident, attrs, me))
    end)
  end

  defp day(start, seconds),
    do: start |> DateTime.add(seconds, :second) |> DateTime.to_date() |> Date.to_iso8601()

  defp paragraphs(seed, bytes) do
    0..div(bytes, 500)
    |> Enum.map_join("\n\n", &words({seed, &1}, 480))
  end

  @syllables ~w(ka lo mi ren sa tu vel or an is em ul ter nor bri cal den fa gor hal)

  @doc "Deterministic words of about `bytes` bytes from a vocabulary of a few thousand, so a scan reads text of production's shape."
  def words(seed, bytes) do
    :rand.seed(:exsss, {:erlang.phash2(seed), 7, 11})

    Stream.repeatedly(fn ->
      for _ <- 1..(2 + :rand.uniform(2)), into: "", do: Enum.random(@syllables)
    end)
    |> Enum.reduce_while({[], 0}, fn word, {acc, size} ->
      if size >= bytes,
        do: {:halt, {acc, size}},
        else: {:cont, {[word | acc], size + byte_size(word) + 1}}
    end)
    |> elem(0)
    |> Enum.join(" ")
  end

  defp log(what, count),
    do: IO.puts("history: #{what} (#{count}) at #{Time.utc_now() |> Time.truncate(:second)}")
end
