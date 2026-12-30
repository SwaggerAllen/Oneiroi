defmodule Oneiroi.Apsu.NearestTest do
  @moduledoc """
  The nearest reads over the embedding tables (apsu#83): each ranks on
  its embedding table alone, through its background index where it may
  or exactly, and answers what the read before it answered, in order,
  its doors and tenants alike.
  """
  # Sync: the index test builds each background index concurrently from
  # a migrator connection, which waits on every transaction that wrote to
  # its table, and the timeout tests hold a table lock.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.{Actor, Config, Fixtures, Gaia, Kumbukumbu, Repo, Scope}
  alias Oneiroi.Apsu.{BackgroundIndexes, Nearest}
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Ethos.Store, as: Ethos
  alias Oneiroi.Kumbukumbu.ConversationStore.{Message, Session}
  alias Oneiroi.Kumbukumbu.MemoryStore.Bookmark
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.{Passage, RecordChunk, Vector}
  alias Oneiroi.Repo.Migrator
  alias Oneiroi.Seshat.Library.Index, as: Library
  alias Oneiroi.Seshat.Store.Chunk
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.Seshat.Tables.Service, as: Seshat

  @width 1536
  @t0 ~U[2026-01-01 00:00:00.000000Z]

  setup_all do
    on_exit(&drop_ours/0)
  end

  setup do
    witness = Fixtures.account!()
    row = Fixtures.resident!(witness)
    other = Fixtures.resident!(witness)

    {:ok,
     id: row.id,
     other: other.id,
     witness: witness.id,
     model: Config.fetch!(:kumbukumbu, :embedding_model)}
  end

  # A unit vector at `angle` in the first plane: its cosine distance to
  # the query (angle 0) is 1 - cos(angle), and equal angles tie exactly.
  defp at(angle),
    do: Pgvector.new([:math.cos(angle), :math.sin(angle)] ++ List.duplicate(0.0, @width - 2))

  defp query, do: at(0.0)
  defp uuid(id), do: Ecto.UUID.dump!(id)

  ## The record chunks (kumbukumbu/retrieval#4)

  defp seed_record_chunks(c) do
    chunk = fn id, ref, ordinal, digest, angle, model ->
      %{
        resident_id: uuid(id),
        kind: "journal",
        ref: ref,
        digest: digest,
        ordinal: ordinal,
        text: "#{ref}/#{ordinal}/#{digest}",
        model: model,
        embedding: at(angle),
        at: @t0
      }
    end

    Repo.insert_all("kumbukumbu_record_chunk", [
      chunk.(c.id, "journal/1", 0, "d1", 0.30, c.model),
      chunk.(c.id, "journal/1", 1, "d1", 0.10, c.model),
      # A tie with journal/1's first chunk, at another record.
      chunk.(c.id, "journal/3", 0, "d3", 0.30, c.model),
      chunk.(c.id, "journal/3", 1, "d3", 0.45, c.model),
      # Old words of journal/2: its digest is no longer current.
      chunk.(c.id, "journal/2", 0, "old", 0.01, c.model),
      chunk.(c.id, "journal/2", 1, "d2", 0.20, c.model),
      chunk.(c.id, "journal/4", 0, "d4", 0.02, c.model),
      chunk.(c.id, "journal/5", 0, "d5", 0.03, "another/model"),
      chunk.(c.other, "journal/1", 0, "d1", 0.0, c.model)
    ])

    # journal/4 is not admitted; journal/5 is of another model.
    {["journal/1", "journal/2", "journal/3", "journal/5"], ["d1", "d2", "d3", "d5"]}
  end

  # The read before apsu#83, kept as the oracle.
  defp old_record_chunks(id, vector, model, refs, digests, limit) do
    Scope.resident(id, fn ->
      Repo.all(
        from(c in RecordChunk,
          join:
            a in fragment(
              "SELECT * FROM unnest(?::text[], ?::text[]) AS a(ref, digest)",
              ^refs,
              ^digests
            ),
          on: c.ref == a.ref and c.digest == a.digest,
          where: c.resident_id == ^id and c.model == ^model,
          order_by: [cosine_distance(c.embedding, ^vector), c.ordinal, c.ref],
          limit: ^limit,
          select: %{
            target: c.ref,
            chunk: c.ordinal,
            text: c.text,
            digest: c.digest,
            distance: cosine_distance(c.embedding, ^vector)
          }
        )
      )
    end)
  end

  test "the record chunks: exact and through the index, the old read's list, doors, ties and tenants alike",
       c do
    {refs, digests} = seed_record_chunks(c)
    old = old_record_chunks(c.id, query(), c.model, refs, digests, 100)

    assert Enum.map(old, &{&1.target, &1.chunk}) == [
             {"journal/1", 1},
             {"journal/2", 1},
             {"journal/1", 0},
             {"journal/3", 0},
             {"journal/3", 1}
           ]

    for limit <- [1, 2, 3, 4, 5, 10] do
      want = Enum.take(old, limit)

      assert Scope.resident(c.id, fn ->
               RetrievalStore.record_chunks(c.id, query(), c.model, {refs, digests}, limit, false)
             end) == want

      assert Scope.resident(c.id, fn ->
               RetrievalStore.nearest_record_chunks(c.id, query(), c.model, refs, digests, limit)
             end) == want
    end

    assert Scope.resident(c.id, fn ->
             RetrievalStore.record_chunks(c.id, query(), c.model, {refs, digests}, 10, true)
           end) == old
  end

  ## The madeleine's vectors (kumbukumbu#34, #46)

  defp seed_vectors(c) do
    vector = fn id, kind, number, text, angle, model ->
      %{
        resident_id: uuid(id),
        kind: kind,
        number: number,
        text: text,
        hash: "h",
        model: model,
        embedding: at(angle),
        at: @t0
      }
    end

    bookmark = fn number, line ->
      %{
        resident_id: uuid(c.id),
        number: number,
        session_key: "s",
        anchor_ref: "t",
        anchor_at: @t0,
        line: line,
        summary: "",
        created_at: @t0
      }
    end

    Repo.insert_all("kumbukumbu_bookmark", for(n <- 1..6, do: bookmark.(n, "line #{n}")))

    Repo.insert_all("kumbukumbu_vector", [
      vector.(c.id, "limits", 0, "limits", 0.0, c.model),
      vector.(c.id, "bookmark", 1, "line 1", 0.40, c.model),
      vector.(c.id, "bookmark", 2, "line 2", 0.10, c.model),
      # Its bookmark's words have changed since: never admitted.
      vector.(c.id, "bookmark", 3, "old words", 0.05, c.model),
      vector.(c.id, "bookmark", 4, "line 4", 0.20, c.model),
      # A tie with 4.
      vector.(c.id, "bookmark", 5, "line 5", 0.20, c.model),
      vector.(c.id, "bookmark", 6, "line 6", 0.07, "another/model"),
      vector.(c.other, "bookmark", 1, "line 1", 0.0, c.model)
    ])
  end

  defp old_nearest_vectors(id, vector, kind, limit) do
    Scope.resident(id, fn ->
      Repo.all(
        from(v in Vector,
          where: v.resident_id == ^id,
          where: v.kind == ^kind,
          order_by: [cosine_distance(v.embedding, ^vector), v.number],
          limit: ^limit,
          select: %{
            number: v.number,
            text: v.text,
            embedding: v.embedding,
            distance: cosine_distance(v.embedding, ^vector)
          }
        )
      )
    end)
  end

  defp old_admitted_vectors(id, vector, numbers, model, limit) do
    Scope.resident(id, fn ->
      Repo.all(
        from(v in Vector,
          join: b in Bookmark,
          on: b.resident_id == v.resident_id and b.number == v.number,
          where: v.resident_id == ^id,
          where: v.kind == "bookmark" and v.number in ^numbers and v.model == ^model,
          where:
            v.text ==
              fragment("concat_ws(' ', nullif(?, ''), nullif(?, ''))", b.line, b.summary),
          order_by: [asc: cosine_distance(v.embedding, ^vector), asc: v.number],
          limit: ^limit,
          select: %{number: v.number, distance: cosine_distance(v.embedding, ^vector)}
        )
      )
    end)
  end

  test "the madeleine's vectors: exact and through the index, the old reads' lists", c do
    seed_vectors(c)
    old = old_nearest_vectors(c.id, query(), "bookmark", 100)
    assert Enum.map(old, & &1.number) == [3, 6, 2, 4, 5, 1]

    for limit <- [1, 3, 4, 5, 10], approximate <- [false, true] do
      assert Scope.resident(c.id, fn ->
               RetrievalStore.vectors(query(), "bookmark", limit, approximate)
             end) == Enum.take(old, limit),
             "limit #{limit}, approximate #{approximate}"
    end

    assert Scope.resident(c.id, fn -> RetrievalStore.nearest_vectors(query(), "bookmark", 4) end) ==
             Enum.take(old, 4)

    numbers = [1, 2, 3, 4, 5, 6]
    admitted = old_admitted_vectors(c.id, query(), numbers, c.model, 100)
    assert Enum.map(admitted, & &1.number) == [2, 4, 5, 1]

    for limit <- [1, 2, 3, 4, 10] do
      want = Enum.take(admitted, limit)

      assert Scope.resident(c.id, fn ->
               RetrievalStore.admitted(query(), numbers, c.model, limit, false)
             end) == want

      assert Scope.resident(c.id, fn ->
               RetrievalStore.admitted_vectors(query(), numbers, c.model, limit)
             end) == want
    end

    # Through the index, the stale row among its candidates read again
    # exactly when it leaves the read short; on a small table its
    # candidates hold every row.
    assert Scope.resident(c.id, fn ->
             RetrievalStore.admitted(query(), numbers, c.model, 4, true)
           end) ==
             admitted
  end

  ## The library's chunks (seshat#198, seshat#53)

  defp seed_library(c) do
    doc = fn id, path, kind, opts ->
      %{
        resident_id: uuid(id),
        path: path,
        kind: kind,
        origin: "written",
        hash: Keyword.get(opts, :hash, "h-" <> path),
        embedded_with: Keyword.get(opts, :model, c.model),
        paragraph_digest: "p-" <> path,
        missing_at: Keyword.get(opts, :missing_at),
        registered_at: @t0
      }
    end

    chunk = fn id, path, ordinal, angle ->
      %{
        resident_id: uuid(id),
        path: path,
        ordinal: ordinal,
        text: "#{path}/#{ordinal}",
        embedding: at(angle)
      }
    end

    Repo.insert_all("seshat_document", [
      doc.(c.id, "writing/a.md", "writing", []),
      doc.(c.id, "writing/b.md", "writing", missing_at: @t0),
      doc.(c.id, "writing/c.md", "writing", model: "another/model"),
      doc.(c.id, "notes/d.md", "note", []),
      doc.(c.id, "notes/e.md", "note", []),
      doc.(c.other, "writing/a.md", "writing", [])
    ])

    Repo.insert_all("seshat_chunk", [
      chunk.(c.id, "writing/a.md", 0, 0.30),
      chunk.(c.id, "writing/a.md", 1, 0.12),
      chunk.(c.id, "writing/b.md", 0, 0.01),
      chunk.(c.id, "writing/c.md", 0, 0.02),
      chunk.(c.id, "notes/d.md", 0, 0.25),
      chunk.(c.id, "notes/d.md", 1, 0.50),
      chunk.(c.id, "notes/e.md", 0, 0.40),
      chunk.(c.other, "writing/a.md", 0, 0.0)
    ])

    [
      %{path: "writing/a.md", revision: "h-writing/a.md", citation: "writing/a"},
      %{path: "writing/b.md", revision: "h-writing/b.md", citation: "writing/b"},
      %{path: "writing/c.md", revision: "h-writing/c.md", citation: "writing/c"},
      # Admitted at a revision it no longer holds.
      %{path: "notes/d.md", revision: "stale", citation: "notes/d"},
      %{path: "notes/e.md", revision: "h-notes/e.md", citation: "notes/e"}
    ]
  end

  defp old_admitted_chunks(id, vector, model, docs, limit) do
    paths = Enum.map(docs, & &1.path)
    hashes = Enum.map(docs, & &1.revision)
    citations = Enum.map(docs, & &1.citation)

    Scope.resident(id, fn ->
      Repo.all(
        from(c in Chunk,
          join: d in Document,
          on: d.resident_id == c.resident_id and d.path == c.path,
          join:
            a in fragment(
              "SELECT * FROM unnest(?::text[], ?::text[], ?::text[]) AS a(path, hash, citation)",
              ^paths,
              ^hashes,
              ^citations
            ),
          on: d.path == a.path and d.hash == a.hash,
          where: c.resident_id == ^id,
          where:
            d.embedded_with == ^model and not is_nil(d.paragraph_digest) and
              is_nil(d.missing_at),
          order_by: [cosine_distance(c.embedding, ^vector), c.ordinal, a.citation],
          limit: ^limit,
          select: %{
            target: a.citation,
            chunk: c.ordinal,
            text: c.text,
            distance: cosine_distance(c.embedding, ^vector),
            version: %{
              lineage: d.lineage,
              path: d.indexed_path,
              commit: d.indexed_commit,
              digest: d.paragraph_digest
            }
          }
        )
      )
    end)
  end

  defp old_library_nearest(id, vector, limit, prefix) do
    Scope.resident(id, fn ->
      Repo.all(
        from(c in Chunk,
          where: c.resident_id == ^id,
          where: like(c.path, ^(prefix <> "%")),
          join: d in Document,
          on: d.resident_id == c.resident_id and d.path == c.path,
          order_by: cosine_distance(c.embedding, ^vector),
          limit: ^limit,
          select: %{path: c.path, ordinal: c.ordinal, kind: d.kind}
        )
      )
    end)
  end

  test "the library's chunks: a turn's admitted read exact and through the index, its searches exact",
       c do
    docs = seed_library(c)
    old = old_admitted_chunks(c.id, query(), c.model, docs, 100)

    assert Enum.map(old, &{&1.target, &1.chunk}) == [
             {"writing/a", 1},
             {"writing/a", 0},
             {"notes/e", 0}
           ]

    paths = Enum.map(docs, & &1.path)

    for limit <- [1, 2, 3, 10] do
      want = Enum.take(old, limit)

      assert Scope.resident(c.id, fn -> Seshat.admitted_chunks(query(), c.model, docs, limit) end) ==
               want

      assert Scope.resident(c.id, fn ->
               Seshat.admitted(query(), c.model, docs, paths, limit, false)
             end) == want
    end

    assert Scope.resident(c.id, fn -> Seshat.admitted(query(), c.model, docs, paths, 10, true) end) ==
             old

    # The search: every chunk of hers with its document, nearest first.
    searched = old_library_nearest(c.id, query(), 100, "")

    for limit <- [1, 3, 7, 10] do
      assert c.id
             |> Scope.resident(fn -> Seshat.nearest(query(), limit) end)
             |> Enum.map(&%{path: &1.path, ordinal: &1.ordinal, kind: &1.kind}) ==
               Enum.take(searched, limit)
    end

    # The one search: within a filter, one a document; narrowed by kind.
    within = c.id |> old_library_nearest(query(), 100, "writing/") |> Enum.uniq_by(& &1.path)

    assert c.id
           |> Scope.resident(fn ->
             Seshat.nearest_documents(query(), 10, {:prefix, "writing/"})
           end)
           |> Enum.map(&%{path: &1.path, ordinal: &1.ordinal, kind: &1.kind}) == within

    notes =
      Scope.resident(c.id, fn ->
        Seshat.nearest_documents(
          query(),
          1,
          {:narrow, {:except, ["writing/"]}, [kinds: ["note"]]}
        )
      end)

    assert Enum.map(notes, &{&1.path, &1.ordinal}) == [{"notes/d.md", 0}]
  end

  ## The trigger lane (ethos#16, #28)

  test "the trigger lane: exact and through the index, by kind, hers alone", c do
    row = fn id, kind, number, angle ->
      %{
        resident_id: uuid(id),
        kind: kind,
        number: number,
        text: "#{kind} #{number}",
        hash: "h",
        model: c.model,
        embedding: at(angle),
        at: @t0
      }
    end

    Repo.insert_all("ethos_vector", [
      row.(c.id, "habit", 1, 0.30),
      row.(c.id, "habit", 2, 0.10),
      row.(c.id, "habit", 3, 0.10),
      row.(c.id, "seed", 1, 0.05),
      row.(c.id, "seed", 2, 0.50),
      row.(c.other, "habit", 9, 0.0)
    ])

    old = fn kind, limit ->
      Scope.resident(c.id, fn ->
        Repo.all(
          from(v in Oneiroi.Ethos.Store.Vector,
            where: v.resident_id == ^c.id and v.kind == ^kind,
            order_by: [cosine_distance(v.embedding, ^query()), v.number],
            limit: ^limit,
            select: %{
              number: v.number,
              text: v.text,
              distance: cosine_distance(v.embedding, ^query())
            }
          )
        )
      end)
    end

    assert Enum.map(old.("habit", 10), & &1.number) == [2, 3, 1]

    for kind <- ["habit", "seed"], limit <- [1, 2, 3, 10], approximate <- [false, true] do
      assert Scope.resident(c.id, fn -> Ethos.vectors(query(), kind, limit, approximate) end) ==
               old.(kind, limit)
    end

    assert Scope.resident(c.id, fn -> Ethos.nearest_vectors(query(), "habit", 2) end) ==
             old.("habit", 2)
  end

  ## The transcript search (kumbukumbu#245)

  defp seed_transcripts(c) do
    session = fn key, private ->
      %{
        resident_id: c.id,
        key: key,
        account_id: c.witness,
        kind: "main",
        private: private,
        opened_at: @t0
      }
    end

    # {session, domain, sealed, role, angles}
    specs = [
      {"open", nil, false, "user", [0.30, 0.10]},
      {"open", nil, false, "assistant", [0.20]},
      {"open", nil, true, "user", [0.02]},
      {"elsewhere", "work", false, "user", [0.03, 0.04]},
      {"secret", nil, false, "user", [0.01]},
      {"open", nil, false, "assistant", [0.40, 0.55]},
      {"open", nil, false, "user", [0.05]}
    ]

    Scope.resident(c.id, fn ->
      Repo.insert_all(Session, [
        session.("open", false),
        session.("elsewhere", false),
        session.("secret", true)
      ])

      {messages, passages} =
        specs
        |> Enum.with_index()
        |> Enum.map(fn {{key, domain, sealed, role, angles}, n} ->
          sent = DateTime.add(@t0, n, :second)

          message = %{
            resident_id: c.id,
            session_key: key,
            sent_at: sent,
            hash: "h#{n}",
            account_id: c.witness,
            turn_ref: "t#{n}",
            sequence: n,
            position: 0,
            role: role,
            content: "words",
            sealed: sealed,
            domain: domain,
            domain_person: if(domain, do: "someone")
          }

          parts = passage_parts(c, {key, sent, n, role}, angles)

          {message, parts}
        end)
        |> Enum.unzip()

      Repo.insert_all(Message, messages)
      Repo.insert_all(Passage, List.flatten(passages))

      [m | _] = messages

      Repo.insert_all(Passage, [
        %{
          resident_id: c.id,
          session_key: m.session_key,
          sent_at: m.sent_at,
          hash: m.hash,
          part: 9,
          turn_ref: m.turn_ref,
          role: m.role,
          text: "another model",
          model: "another/model",
          paragraph: true,
          embedding: at(0.0),
          at: m.sent_at
        }
      ])
    end)
  end

  # A message's passages, one an angle; its first a paragraph passage.
  defp old_within(query, :any), do: query
  defp old_within(query, {:domain, nil}), do: from([_p, m] in query, where: is_nil(m.domain))

  defp old_witness(query, true),
    do:
      from([_p, m] in query,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where: (s.private == false or s.shared == true) and m.sealed == false
      )

  defp old_witness(query, _), do: query

  defp old_role(query, nil), do: query
  defp old_role(query, role), do: from([p, _m] in query, where: p.role == ^role)

  defp passage_parts(c, {key, sent, n, role}, angles) do
    for {angle, part} <- Enum.with_index(angles),
        do: %{
          resident_id: c.id,
          session_key: key,
          sent_at: sent,
          hash: "h#{n}",
          part: part,
          turn_ref: "t#{n}",
          role: role,
          text: "h#{n}/#{part}",
          model: c.model,
          paragraph: part == 0,
          embedding: at(angle),
          at: sent
        }
  end

  # The search before kumbukumbu#245 (the model named, which it was not),
  # kept as the oracle: every passage of hers joined to its doors.
  defp old_search(c, within, limit, opts) do
    Scope.resident(c.id, fn ->
      query =
        from(p in Passage,
          join: m in Message,
          on:
            m.resident_id == p.resident_id and m.session_key == p.session_key and
              m.sent_at == p.sent_at and m.hash == p.hash,
          where: p.resident_id == ^c.id and p.model == ^c.model,
          order_by: [
            cosine_distance(p.embedding, ^query()),
            p.session_key,
            p.sent_at,
            p.hash,
            p.part
          ],
          limit: ^limit,
          select: %{
            session_key: p.session_key,
            turn_ref: p.turn_ref,
            sent_at: p.sent_at,
            role: p.role,
            text: p.text,
            hash: p.hash,
            distance: cosine_distance(p.embedding, ^query())
          }
        )

      query
      |> old_within(within)
      |> old_witness(opts[:witness])
      |> old_role(opts[:role])
      |> Repo.all()
    end)
  end

  test "the transcript search ranks exactly on the passages alone and answers the old list, doors and rounds alike",
       c do
    seed_transcripts(c)
    configure(%{{:kumbukumbu, :passage_overfetch} => 1})

    for within <- [:any, {:domain, nil}],
        opts <- [[], [witness: true], [witness: true, role: "user"]],
        limit <- [1, 2, 3, 5, 20] do
      old = old_search(c, within, limit, opts)

      {new, statements} =
        Oneiroi.StatementBudget.statements(fn ->
          Scope.resident(c.id, fn ->
            RetrievalStore.nearest_passages(query(), c.model, within, limit, opts)
          end)
        end)

      assert new == old, "#{inspect(within)} #{inspect(opts)} limit #{limit}"

      # Each round's ranking reads the passage table alone.
      for s <- statements, s =~ "<=>" do
        refute s =~ "kumbukumbu_message"
        refute s =~ "kumbukumbu_session"
      end
    end
  end

  # The search's four paths (kumbukumbu#245): exact within its bound;
  # past it, the passage index's approximate read, said as such; refused
  # by name when the index cannot be read or the approximate read runs
  # past the bound too; approximate outright when asked.
  describe "the transcript search's paths" do
    setup c do
      # No index left by an earlier test; dropped before this test's
      # transaction touches the passages (a drop waits on its locks).
      drop_ours()
      actor = Actor.new(:resident, c.id, "fake/model")
      user = Actor.new(:witness, c.witness)
      :ok = Gaia.store_key(c.witness, "sk-or-test", user)
      configure(%{{:kumbukumbu, :search_timeout_ms} => 400})
      {:ok, actor: actor, iterative: Nearest.iterative_scans?(pgvector())}
    end

    # The fallback's refusal when the index is not built: its check, or
    # the older pgvector's.
    defp unbuilt(c),
      do:
        if(c.iterative,
          do: :kumbukumbu_search_index_unbuilt,
          else: :kumbukumbu_search_index_unsupported
        )

    test "1. exact within its bound, said as exact", c do
      seed_transcripts(c)
      assert {:ok, [_ | _], :exact} = Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor)
    end

    test "2. past its bound, the passage index's approximate read, said as such", c do
      if c.iterative do
        # Built before the test's transaction touches the table, which a
        # concurrent build would wait on.
        assert [{_, :built}] = elem(BackgroundIndexes.build(passage_index()), 1)

        # The exact read waits on the lock past its bound; the lock lets
        # go before the approximate read's bound runs out.
        lock_for("kumbukumbu_passage", 600)

        assert {:ok, _, :approximate} = Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor)
      end
    end

    test "3. refused by name when the index cannot be read, or past the bound again", c do
      release = lock("kumbukumbu_passage")

      try do
        kind = unbuilt(c)

        assert {:error, %{kind: ^kind}} =
                 Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor)
      after
        release.()
      end

      # The transaction it joined is usable after.
      assert {:ok, [], :exact} = Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor)
    end

    test "3. refused by name when the approximate read also runs past the bound", c do
      if c.iterative do
        assert [{_, :built}] = elem(BackgroundIndexes.build(passage_index()), 1)
        release = lock("kumbukumbu_passage")

        try do
          assert {:error, %{kind: :kumbukumbu_search_timed_out}} =
                   Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor)
        after
          release.()
        end
      end
    end

    test "4. approximate when asked, refused by name with no index to read", c do
      kind = unbuilt(c)

      assert {:error, %{kind: ^kind}} =
               Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor, approximate: true)

      if c.iterative do
        assert [{_, :built}] = elem(BackgroundIndexes.build(passage_index()), 1)

        assert {:ok, _, :approximate} =
                 Kumbukumbu.search_meaning(c.id, nil, "beta", 10, c.actor, approximate: true)
      end
    end
  end

  test "the tool says how its meaning leg was read, and names the check that refused it", c do
    actor = Actor.new(:resident, c.id, "fake/model")
    :ok = Gaia.store_key(c.witness, "sk-or-test", Actor.new(:witness, c.witness))
    turn = %{resident_id: c.id, session_key: nil, turn_ref: "t-live", resident: actor}
    asked = ~s({"q":"beta","by":"meaning","approximate":true})
    iterative = Nearest.iterative_scans?(pgvector())
    drop_ours()

    refused = Tools.run("transcript_search", asked, turn)
    assert refused =~ "Not searched by meaning"

    assert refused =~
             if(iterative,
               do: "kumbukumbu_search_index_unbuilt",
               else: "kumbukumbu_search_index_unsupported"
             )

    exact = Tools.run("transcript_search", ~s({"q":"beta","by":"meaning"}), turn)
    refute exact =~ "Approximate"

    if iterative do
      assert [{_, :built}] = elem(BackgroundIndexes.build(passage_index()), 1)
      assert Tools.run("transcript_search", asked, turn) =~ "Approximate, as asked"
    end
  end

  test "the transcript search's approximate read answers the exact list on a small table", c do
    seed_transcripts(c)
    configure(%{{:kumbukumbu, :passage_overfetch} => 1})

    for within <- [:any, {:domain, nil}],
        opts <- [[], [witness: true], [witness: true, role: "user"]],
        limit <- [1, 2, 5, 20] do
      # The index holds paragraph passages alone (kumbukumbu#247).
      exact =
        Scope.resident(c.id, fn ->
          RetrievalStore.nearest_passages(query(), c.model, within, 100, opts)
        end)
        |> Enum.filter(&String.ends_with?(&1.text, "/0"))
        |> Enum.take(limit)

      approximate =
        Scope.resident(c.id, fn ->
          Nearest.scanning(10, fn ->
            RetrievalStore.nearest_passages(
              query(),
              c.model,
              within,
              limit,
              [approximate: true] ++ opts
            )
          end)
        end)

      assert approximate == exact, "#{inspect(within)} #{inspect(opts)} limit #{limit}"
    end
  end

  defp passage_index,
    do: Enum.filter(BackgroundIndexes.registry(), &(&1.table == "kumbukumbu_passage"))

  # The library search's four paths (seshat#198), through its read
  # handed reads of its own: the exact one past the bound sleeps.
  describe "the library search's paths" do
    setup c do
      drop_ours()
      configure(%{{:seshat, :search_timeout_ms} => 200})
      {:ok, iterative: Nearest.iterative_scans?(pgvector())}
    end

    defp chunk_index, do: Enum.filter(BackgroundIndexes.registry(), &(&1.table == "seshat_chunk"))

    # The exact read sleeps past the bound when `slow` holds it; each
    # read says which it was.
    defp reads(slow) do
      parent = self()

      fn
        [] ->
          send(parent, :exact)
          if :exact in slow, do: Repo.query!("SELECT pg_sleep(1)", [], Nearest.savepoint())
          [:exact_row]

        [approximate: true] ->
          send(parent, :approximate)
          if :approximate in slow, do: Repo.query!("SELECT pg_sleep(1)", [], Nearest.savepoint())
          [:approximate_row]
      end
    end

    defp searched(c, opts, slow),
      do: Scope.resident(c.id, fn -> Library.searched(5, opts, reads(slow)) end)

    defp unbuilt_kind(c),
      do:
        if(c.iterative, do: :seshat_search_index_unbuilt, else: :seshat_search_index_unsupported)

    test "1. exact within its bound, said as exact", c do
      assert {:ok, [:exact_row], :exact} = searched(c, [], [])
      refute_received :approximate
    end

    test "2. past its bound, the chunk index's approximate read, said as such", c do
      if c.iterative do
        assert [{_, :built}] = elem(BackgroundIndexes.build(chunk_index()), 1)
        assert {:ok, [:approximate_row], :approximate} = searched(c, [], [:exact])
      end
    end

    test "3. refused by name when the index cannot be read, or past the bound again", c do
      kind = unbuilt_kind(c)
      assert {:error, %{kind: ^kind}} = searched(c, [], [:exact])

      if c.iterative do
        assert [{_, :built}] = elem(BackgroundIndexes.build(chunk_index()), 1)

        assert {:error, %{kind: :seshat_search_timed_out}} =
                 searched(c, [], [:exact, :approximate])
      end
    end

    test "4. approximate when asked, never the exact read first; refused with no index", c do
      kind = unbuilt_kind(c)
      assert {:error, %{kind: ^kind}} = searched(c, [approximate: true], [])

      if c.iterative do
        assert [{_, :built}] = elem(BackgroundIndexes.build(chunk_index()), 1)
        assert {:ok, [:approximate_row], :approximate} = searched(c, [approximate: true], [])
        refute_received :exact
      end
    end

    test "the tool says how it was read, and names the check that refused it", c do
      actor = Actor.new(:resident, c.id, "fake/model")
      :ok = Gaia.store_key(c.witness, "sk-or-test", Actor.new(:witness, c.witness))
      turn = %{resident_id: c.id, session_key: nil, turn_ref: "t-live", resident: actor}
      asked = ~s({"q":"beta","approximate":true})

      # Built, if it can be, before the test's transaction writes a chunk,
      # which a concurrent build would wait on.
      if c.iterative, do: assert([{_, :built}] = elem(BackgroundIndexes.build(chunk_index()), 1))
      seed_library(c)

      if c.iterative do
        assert Tools.run("library_search", asked, turn) =~ "Approximate, as asked"
      else
        assert Tools.run("library_search", asked, turn) =~ "seshat_search_index_unsupported"
      end

      refute Tools.run("library_search", ~s({"q":"beta"}), turn) =~ "Approximate"
    end

    test "the tool names an unbuilt index when approximate is asked", c do
      actor = Actor.new(:resident, c.id, "fake/model")
      :ok = Gaia.store_key(c.witness, "sk-or-test", Actor.new(:witness, c.witness))
      turn = %{resident_id: c.id, session_key: nil, turn_ref: "t-live", resident: actor}
      seed_library(c)

      assert Tools.run("library_search", ~s({"q":"beta","approximate":true}), turn) =~
               Atom.to_string(unbuilt_kind(c))
    end
  end

  test "the library search's approximate read answers the exact list on a small table", c do
    seed_library(c)

    for limit <- [1, 3, 7, 10] do
      exact = Scope.resident(c.id, fn -> Seshat.nearest(query(), limit) end)

      approximate =
        Scope.resident(c.id, fn ->
          Nearest.scanning(20, fn -> Seshat.nearest(query(), limit, approximate: true) end)
        end)

      assert approximate == exact, "limit #{limit}"
    end
  end

  ## A turn's reads past their timeout (apsu#83)

  # Locked before the test's own transaction has touched the tables (a
  # lock waits on the sandbox's), so the tables are empty: what is held
  # is that the read is cancelled, logged by name, answers nothing, and
  # leaves the transaction it joined usable.
  test "a turn's record and document chunk reads past their timeout answer nothing", c do
    records = [%{ref: "journal/1", digest: "d1"}]
    docs = [%{path: "writing/a.md", revision: "h", citation: "writing/a"}]
    configure(%{{:apsu, :nearest_timeout_ms} => 200})

    for {table, what, read} <- [
          {"kumbukumbu_record_chunk", "recall's record chunk read",
           fn -> RecordChunks.nearest(c.id, query(), records, 5) end},
          {"seshat_chunk", "recall's document chunk read",
           fn -> Library.admitted_chunks(c.id, query(), docs, 5) end}
        ] do
      release = lock(table)

      log =
        try do
          ExUnit.CaptureLog.capture_log(fn -> assert read.() == [], table end)
        after
          release.()
        end

      assert log =~ what
      assert log =~ "apsu_nearest_timed_out"
      assert read.() == []
    end
  end

  ## The shared helpers

  test "a per-turn read past its timeout answers nothing and leaves the transaction usable" do
    configure(%{{:apsu, :nearest_timeout_ms} => 20})

    Scope.platform(fn ->
      assert [] ==
               Nearest.bounded(
                 fn -> Repo.query!("SELECT pg_sleep(1)", [], Nearest.savepoint()) end,
                 [],
                 "a test's read"
               )

      assert %{rows: [["0"]]} = Repo.query!("SELECT current_setting('statement_timeout')")
      assert [:read] == Nearest.bounded(fn -> [:read] end, [], "a test's read")
    end)
  end

  # 2026-12-30: a statement cancelled outside a savepoint of its own (the
  # index check, `status/1`, under a checkout's last millisecond) aborted
  # the turn's transaction, and putting the bound's settings back raised
  # `DBConnection.TransactionError`, crashing the turn (apsu#83).
  test "a bounded read cancelled outside a savepoint of its own leaves the transaction usable" do
    configure(%{{:apsu, :nearest_timeout_ms} => 20})
    bare = fn -> Repo.query!("SELECT pg_sleep(1)") end

    Scope.platform(fn ->
      # pgvector's own default (off before 1.0, strict_order from it).
      %{rows: [[before]]} =
        Repo.query!("SELECT coalesce(current_setting('hnsw.iterative_scan', true), 'off')")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert [] == Nearest.bounded(bare, [], "a test's read")
          # Under the index's scan settings too, put back inside the bound.
          assert [] ==
                   Nearest.bounded(fn -> Nearest.scanning(10, bare) end, [], "a test's scan")
        end)

      assert log =~ "a test's read ran past its statement timeout"
      assert log =~ "a test's scan ran past its statement timeout"
      assert log =~ "apsu_nearest_transaction_aborted"

      assert %{rows: [["0", ^before]]} =
               Repo.query!(
                 "SELECT current_setting('statement_timeout'), " <>
                   "coalesce(nullif(current_setting('hnsw.iterative_scan', true), ''), 'off')"
               )

      assert [:read] == Nearest.bounded(fn -> [:read] end, [], "a test's read")
    end)
  end

  test "a checkout's bounded reads end by APSU_NEAREST_CHECKOUT_MS from its start (apsu#97)" do
    configure(%{{:apsu, :nearest_timeout_ms} => 300, {:apsu, :nearest_checkout_ms} => 500})
    slow = fn -> Repo.query!("SELECT pg_sleep(1)", [], Nearest.savepoint()) end

    {us, answers} =
      :timer.tc(fn ->
        Scope.platform(fn -> for _ <- 1..5, do: Nearest.bounded(slow) end)
      end)

    # Each alone would run its 300 ms: five, a second and a half.
    assert Enum.all?(answers, &match?({:error, %{kind: :apsu_nearest_timed_out}}, &1))
    assert div(us, 1000) < 900, "the checkout ran #{div(us, 1000)} ms"

    # A new checkout counts from its own start.
    assert {:ok, [:read]} == Scope.platform(fn -> Nearest.bounded(fn -> [:read] end) end)
  end

  test "a short answer's exact read runs under what is left of its bound (apsu#97)" do
    name = "apsu_nearest_test_short_index"
    configure(%{{:apsu, :nearest_timeout_ms} => 2000, {:apsu, :nearest_checkout_ms} => 400})

    read = fn
      true -> Repo.query!("SELECT pg_sleep(0.3)", [], Nearest.savepoint()) && []
      false -> Repo.query!("SELECT pg_sleep(2)", [], Nearest.savepoint()) && [:exact]
    end

    try do
      :persistent_term.put({Nearest, name}, true)

      {us, answer} =
        :timer.tc(fn ->
          Scope.platform(fn -> Nearest.bounded(fn -> Nearest.nearest(name, 1, read) end) end)
        end)

      assert {:error, %{kind: :apsu_nearest_timed_out}} = answer
      # The exact read given a whole timeout again would end past 700 ms.
      assert div(us, 1000) < 600, "the read ran #{div(us, 1000)} ms"
    after
      Nearest.forget(name)
    end
  end

  test "through the index only where usable and the set is large; a short answer is read again exactly" do
    name = "apsu_nearest_test_index"
    read = fn approximate -> if approximate, do: [:near], else: [:exact, :exact] end

    try do
      :persistent_term.put({Nearest, name}, false)
      assert Nearest.nearest(name, 1, read) == [:exact, :exact]

      :persistent_term.put({Nearest, name}, true)

      Scope.platform(fn ->
        # pgvector's own default (off before 1.0, strict_order from it).
        %{rows: [[before]]} =
          Repo.query!("SELECT coalesce(current_setting('hnsw.iterative_scan', true), 'off')")

        assert Nearest.nearest(name, 1, read) == [:near]
        # Short of its limit: read again exactly.
        assert Nearest.nearest(name, 2, read) == [:exact, :exact]
        # A small admitted set is exact; a large one is not.
        assert Nearest.nearest(name, 1, read, set: 3) == [:exact, :exact]
        assert Nearest.nearest(name, 1, read, set: 10_000) == [:near]
        # The scan's settings are put back after.
        assert %{rows: [[^before]]} =
                 Repo.query!(
                   "SELECT coalesce(current_setting('hnsw.iterative_scan', true), 'off')"
                 )
      end)
    after
      Nearest.forget(name)
    end

    refute Nearest.iterative_scans?("0.7.4")
    assert Nearest.iterative_scans?("0.8.0")
    refute Nearest.iterative_scans?("not a version")
  end

  test "an index's status names the check that keeps it from use" do
    status = Scope.platform(fn -> Nearest.status("apsu_nearest_test_no_such_index") end)

    if Nearest.iterative_scans?(pgvector()),
      do: assert(status == :unbuilt),
      else: assert(status == :old_pgvector)

    refute Scope.platform(fn -> Nearest.usable?("apsu_nearest_test_no_such_index") end)
    Nearest.forget("apsu_nearest_test_no_such_index")
  end

  ## The indexes

  defp ours, do: Enum.reject(BackgroundIndexes.registry(), &(&1.table == "kumbukumbu_passage"))

  defp drop_ours do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      for i <- BackgroundIndexes.registry(),
          do: Migrator.query("DROP INDEX IF EXISTS #{i.name}", [])
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end

    Enum.each(BackgroundIndexes.registry(), &Nearest.forget(&1.name))
  end

  defp pgvector do
    %{rows: [[version]]} =
      Repo.query!("SELECT extversion FROM pg_extension WHERE extname = 'vector'")

    version
  end

  # The read's own candidate statement, explained with sequential scans
  # priced out: the first statement it runs that orders by the index's
  # expression, with its parameters.
  defp plan(id, fun) do
    parent = self()
    ref = make_ref()

    :telemetry.attach(
      {__MODULE__, ref},
      [:oneiroi, :apsu, :repo, :query],
      fn _, _, %{query: q, params: p}, _ ->
        if self() == parent and q =~ "halfvec", do: send(parent, {ref, q, p})
      end,
      nil
    )

    try do
      Scope.resident(id, fn ->
        Repo.query!("SELECT set_config('enable_seqscan', 'off', true)")
        # On a near-empty table a key index and a sort cost less than any
        # graph scan; priced out too, the planner names the index it would
        # read on a table of production's size.
        Repo.query!("SELECT set_config('enable_sort', 'off', true)")
        fun.()

        receive do
          {^ref, q, p} ->
            %{rows: rows} = Repo.query!("EXPLAIN " <> q, p)
            Enum.map_join(rows, "\n", &hd/1)
        after
          0 -> flunk("the read ran no statement ordered by the index's expression")
        end
      end)
    after
      :telemetry.detach({__MODULE__, ref})
    end
  end

  describe "the background indexes" do
    # Dropped before each test and after the module's last (setup_all
    # below), once its sandbox has let go of the tables: a drop in the
    # test's own on_exit runs before the sandbox's and waits on its locks
    # (as background_indexes_test).
    setup do
      drop_ours()
    end

    test "the build makes each one, and each read's candidates are read from it", c do
      outcomes = Map.new(elem(BackgroundIndexes.build(ours()), 1))

      if Nearest.iterative_scans?(pgvector()) do
        for i <- ours() do
          assert outcomes[i.name] == :built, i.name
          assert Scope.platform(fn -> Nearest.usable?(i.name) end), i.name
        end

        refs = Enum.map(1..600, &"journal/#{&1}")
        numbers = Enum.to_list(1..600)
        docs = for n <- 1..600, do: %{path: "p#{n}.md", revision: "h", citation: "p#{n}"}

        assert plan(c.id, fn ->
                 RetrievalStore.record_chunks(c.id, query(), c.model, {refs, refs}, 5, true)
               end) =~ "kumbukumbu_record_chunk_hnsw"

        assert plan(c.id, fn -> RetrievalStore.vectors(query(), "bookmark", 5, true) end) =~
                 "kumbukumbu_vector_hnsw"

        assert plan(c.id, fn -> RetrievalStore.admitted(query(), numbers, c.model, 5, true) end) =~
                 "kumbukumbu_vector_hnsw"

        assert plan(c.id, fn -> Ethos.vectors(query(), "habit", 5, true) end) =~
                 "ethos_vector_hnsw"

        # The turn's document chunks, through the export that reads them.
        assert plan(c.id, fn ->
                 Nearest.scanning(10, fn -> Seshat.admitted_chunks(query(), c.model, docs, 5) end)
               end) =~ "seshat_chunk_hnsw"
      else
        for i <- ours(), do: assert(match?({:skipped, _}, outcomes[i.name]))
      end
    end
  end

  # `table` locked for `ms` from a connection of its own, then let go.
  defp lock_for(table, ms) do
    parent = self()

    spawn(fn ->
      :ok = Sandbox.checkout(Repo)
      Repo.query!("LOCK TABLE #{table} IN ACCESS EXCLUSIVE MODE")
      send(parent, :locked)
      Process.sleep(ms)
      Sandbox.checkin(Repo)
    end)

    assert_receive :locked, 5_000
    :ok
  end

  # `table` locked from a connection of its own, so a read waits on it
  # until its statement timeout.
  defp lock(table) do
    parent = self()

    pid =
      spawn(fn ->
        :ok = Sandbox.checkout(Repo)
        Repo.query!("LOCK TABLE #{table} IN ACCESS EXCLUSIVE MODE")
        send(parent, :locked)

        receive do
          :release -> Sandbox.checkin(Repo)
        end

        send(parent, :released)
      end)

    assert_receive :locked, 5_000

    fn ->
      send(pid, :release)
      assert_receive :released, 5_000
    end
  end
end
