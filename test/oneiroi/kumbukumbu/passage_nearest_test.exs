defmodule Oneiroi.Kumbukumbu.PassageNearestTest do
  @moduledoc """
  Recall's transcript read is bounded (kumbukumbu#247): the nearest
  passages first from the passage table alone, the doors and ordinals
  after for those alone, a page of them at a time, under a statement
  timeout. On 2026-12-23 the one statement that joined every passage of
  hers to its message and session, numbered every one and sorted them
  all failed every turn of the longest history at fifteen seconds.
  """
  # Sync: the timeout test holds a lock on the passage table from a
  # second connection, which no other test may wait behind.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2, subquery: 1]
  import Oneiroi.StatementBudget
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.{Actor, Config, Fixtures, Kumbukumbu, Repo, Scope, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Kumbukumbu.ConversationStore.{Message, Session}
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.Passage

  @width 1536

  setup do
    witness = Fixtures.account!()
    row = Fixtures.resident!(witness)

    {:ok,
     id: row.id,
     row: row,
     witness: witness.id,
     model: Config.fetch!(:kumbukumbu, :embedding_model)}
  end

  # A unit vector at `angle` in the first plane: its cosine distance to
  # the query (angle 0) is 1 - cos(angle), and equal angles tie exactly.
  defp at(angle), do: [:math.cos(angle), :math.sin(angle)] ++ List.duplicate(0.0, @width - 2)

  defp query, do: Pgvector.new(at(0.0))

  # Sessions, messages and passages seeded straight into the tables:
  # every door the read has (a private session, a sealed message, a
  # role that is neither side, a message of
  # no turn, a passage of another model or not a paragraph), several
  # parts a message and messages a turn, and ties within a turn and
  # across turns.
  defp seed(c) do
    t0 = ~U[2026-01-01 00:00:00.000000Z]

    Scope.resident(c.id, fn ->
      Repo.insert_all(Session, [
        session(c, "open", false, t0),
        session(c, "other/open", false, t0),
        session(c, "secret", true, t0)
      ])

      specs = [
        # {session, turn, sequence, position, role, sealed, angles}
        {"open", "t1", 1, 0, "user", false, [0.30, 0.10, 0.50]},
        {"open", "t1", 1, 1, "assistant", false, [0.20, 0.10]},
        {"open", "t2", 2, 0, "user", true, [0.05]},
        {"open", "t2", 2, 1, "assistant", false, [0.40, 0.15]},
        {"open", "t3", 3, 0, "user", true, [0.06]},
        {"open", "t3", 3, 1, "assistant", false, [0.25]},
        {"open", "t4", 4, 0, "system", false, [0.07]},
        {"open", "t4", 4, 1, "assistant", false, [0.10, 0.60]},
        {"open", "t8", 5, 0, "user", true, [0.08]},
        {"other/open", "t5", 1, 0, "user", false, [0.10, 0.20]},
        {"other/open", "t6", 2, 0, "assistant", false, [0.20, 0.20, 0.35]},
        {"secret", "t7", 1, 0, "user", false, [0.01, 0.10]}
      ]

      {messages, passages} =
        specs
        |> Enum.with_index()
        |> Enum.map(fn {spec, n} -> rows(c, spec, DateTime.add(t0, n, :second)) end)
        |> Enum.unzip()

      Repo.insert_all(Message, messages)
      Repo.insert_all(Passage, List.flatten(passages))

      # Not the model's, and not a paragraph: never read.
      [m | _] = messages

      Repo.insert_all(Passage, [
        passage(c, m, 90, 0.0, model: "another/model"),
        passage(c, m, 91, 0.0, paragraph: false)
      ])
    end)
  end

  defp session(c, key, private, at),
    do: %{
      resident_id: c.id,
      key: key,
      account_id: c.witness,
      kind: "main",
      private: private,
      opened_at: at
    }

  defp rows(c, {key, ref, seq, pos, role, sealed, angles}, sent) do
    message = %{
      resident_id: c.id,
      session_key: key,
      sent_at: sent,
      hash: "h-#{key}-#{seq}-#{pos}",
      account_id: c.witness,
      turn_ref: ref,
      sequence: seq,
      position: pos,
      role: role,
      content: "words",
      sealed: sealed
    }

    parts = for {angle, part} <- Enum.with_index(angles), do: passage(c, message, part, angle)
    {message, parts}
  end

  defp passage(c, m, part, angle, opts \\ []) do
    %{
      resident_id: c.id,
      session_key: m.session_key,
      sent_at: m.sent_at,
      hash: m.hash,
      part: part,
      turn_ref: m.turn_ref,
      role: m.role,
      text: "#{m.hash}/#{part}",
      model: Keyword.get(opts, :model, c.model),
      paragraph: Keyword.get(opts, :paragraph, true),
      embedding: Pgvector.new(at(angle)),
      at: m.sent_at
    }
  end

  # The read before kumbukumbu#244, kept here as the oracle: every
  # passage of hers joined to its doors, numbered, sorted, paged.
  defp old_page(id, vector, model, limit, offset) do
    ranked =
      from(p in Passage,
        where: p.resident_id == ^id,
        join: m in Message,
        on:
          m.resident_id == p.resident_id and m.session_key == p.session_key and
            m.sent_at == p.sent_at and m.hash == p.hash,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where: p.paragraph and p.model == ^model and not is_nil(m.turn_ref),
        where: not s.private and not m.sealed and not is_nil(m.account_id),
        where: m.role in ["user", "assistant"],
        windows: [
          source: [
            partition_by: [m.session_key, m.turn_ref],
            order_by: [m.sequence, m.position, p.part]
          ]
        ],
        select: %{
          session: m.session_key,
          ref: m.turn_ref,
          ordinal: over(row_number(), :source),
          hash: m.hash,
          text: p.text,
          distance: cosine_distance(p.embedding, ^vector)
        }
      )

    Scope.resident(id, fn ->
      Repo.all(
        from(r in subquery(ranked),
          order_by: [
            r.distance,
            r.ordinal,
            fragment("concat('transcript/', ?, '/', ?)", r.session, r.ref)
          ],
          limit: ^limit,
          offset: ^offset
        )
      )
    end)
  end

  defp all_pages(c, fetch, approximate, cursor \\ :start, acc \\ []) do
    from = if cursor == :start, do: nil, else: cursor

    {rows, next} =
      Scope.resident(c.id, fn ->
        RetrievalStore.passage_page(c.id, query(), c.model, fetch, from, approximate)
      end)

    acc = acc ++ rows
    if next, do: all_pages(c, fetch, approximate, next, acc), else: acc
  end

  test "every page together is the old read's whole list, in its order, doors and ties alike",
       c do
    seed(c)
    old = old_page(c.id, query(), c.model, 1000, 0)

    # The doors held: nothing private, sealed, of no turn,
    # of another role, model or grain.
    refute Enum.any?(
             old,
             &(&1.session == "secret" or
                 (&1.ref in ["t2", "t3", "t4"] and
                    &1.hash in ["h-open-2-0", "h-open-3-0", "h-open-4-0"]))
           )

    assert length(old) == 15
    # Ties: the same distance in two turns and twice in one.
    assert old |> Enum.frequencies_by(& &1.distance) |> Map.values() |> Enum.max() == 4

    # A fetch past the largest tie among the candidates (four, a door's
    # included) gives the old order exactly.
    for fetch <- [5, 6, 7, 11, 16, 40] do
      assert all_pages(c, fetch, false) == old, "fetch #{fetch}"
    end

    # A fetch every passage of which ties keeps every passage, in order
    # of distance.
    small = all_pages(c, 1, false)
    assert Enum.sort(small) == Enum.sort(old)
    assert Enum.map(small, & &1.distance) == Enum.map(old, & &1.distance)
  end

  test "the approximate read answers the same list on a small history", c do
    seed(c)
    old = old_page(c.id, query(), c.model, 1000, 0)
    assert all_pages(c, 40, true) == old
  end

  test "a page is two statements, and its candidates are read from the passage table alone", c do
    seed(c)

    {{rows, next}, statements} =
      statements(fn -> CommonRecall.passage_page(c.id, query(), 3, nil, false) end)

    assert rows != [] and next != nil
    assert [candidates, doors] = statements
    assert candidates =~ "kumbukumbu_passage"
    refute candidates =~ "kumbukumbu_message"
    refute candidates =~ "kumbukumbu_session"
    refute candidates =~ "OFFSET"
    assert doors =~ "kumbukumbu_message" and doors =~ "kumbukumbu_session"
  end

  test "a paragraph's whole read is bounded by its page cap", c do
    seed(c)
    # Every page turned away by the room still costs a page; at the cap
    # the read stops however many passages are left.
    configure(%{{:kumbukumbu, :index_considered} => 1, {:kumbukumbu, :passage_overfetch} => 1})
    # The index check is read once a node; read it before counting.
    Scope.platform(fn -> RetrievalStore.passage_index?() end)

    {{:ok, pages}, statements} =
      statements(fn ->
        CommonRecall.bounded_passages(c.id, 1, fn ->
          {:ok,
           Enum.reduce_while(1..3, {nil, 0}, fn _, {cursor, n} ->
             {_, next} = CommonRecall.passage_page(c.id, query(), 1, cursor, false)
             if next, do: {:cont, {next, n + 1}}, else: {:halt, {next, n + 1}}
           end)}
        end)
      end)

    assert {_, 3} = pages
    # Two a page, and the bound's savepoint and its release (apsu#83;
    # the timeout's own set and reset are not listed).
    assert length(statements) == 3 * 2 + 2
    assert ["SAVEPOINT apsu_nearest_bound" | _] = statements
    assert List.last(statements) == "RELEASE SAVEPOINT apsu_nearest_bound"
  end

  test "a statement past the timeout gives an error and leaves the transaction usable", c do
    configure(%{{:kumbukumbu, :passage_timeout_ms} => 20})

    Scope.resident(c.id, fn ->
      assert {:error, %{kind: :kumbukumbu_passages_timed_out}} =
               CommonRecall.bounded_passages(c.id, 1, fn ->
                 RetrievalStore.canceled(fn ->
                   Repo.query!("SELECT pg_sleep(1)", [], mode: :savepoint)
                 end)
               end)

      assert %{rows: [["0"]]} = Repo.query!("SELECT current_setting('statement_timeout')")
      assert {:ok, 1} = CommonRecall.bounded_passages(c.id, 1, fn -> {:ok, 1} end)
      assert %{rows: [["0"]]} = Repo.query!("SELECT current_setting('statement_timeout')")
    end)
  end

  test "the read uses the index only where it is built and valid, and pgvector has iterative scans" do
    # No migration builds it: the background build does, after a deploy
    # (apsu#82, Oneiroi.Apsu.BackgroundIndexesTest builds it and drops it
    # again), so a deploy never waits on it; the read is exact until then.
    %{rows: [[valid]]} =
      Repo.query!(
        "SELECT coalesce(bool_and(i.indisvalid), false) FROM pg_index i " <>
          "JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = 'kumbukumbu_passage_paragraph_hnsw'"
      )

    refute valid
    refute Scope.platform(fn -> RetrievalStore.passage_index?() end)

    refute Nearest.iterative_scans?("0.7.4")
    assert Nearest.iterative_scans?("0.8.0")
    assert Nearest.iterative_scans?("0.10.1")
    refute Nearest.iterative_scans?("not a version")
  end

  describe "a turn's recall" do
    setup c do
      actor = Actor.new(:resident, c.id, "fake/model")
      user = Actor.new(:witness, c.witness)
      :ok = Oneiroi.Gaia.store_key(c.witness, "sk-or-test", user)
      {:ok, key} = Kumbukumbu.main_session(c.id, c.witness, user)
      {:ok, dir} = SimaQian.repository_dir(c.id)
      on_exit(fn -> File.rm_rf!(dir) end)

      turn = %{
        resident_id: c.id,
        slug: c.row.slug,
        resident: actor,
        session_key: "receiving",
        turn_ref: "now"
      }

      {:ok, actor: actor, user: user, key: key, turn: turn}
    end

    test "finds a past paragraph by its passage", c do
      at = Clock.now()
      message = %{role: :user, content: "alpha\n\nbeta", sent_at: at, actor: c.user}
      :ok = Kumbukumbu.capture(c.id, c.key, "older", at, [message], c.actor)
      {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.actor)
      opening = Kumbukumbu.memory_query(c.id, "beta", c.actor, paragraphs: true)
      index = Recall.assemble(c.turn, c.row.slug, "beta", opening, [])
      assert Enum.any?(index.common, &(&1.target == "transcript/#{c.key}/older"))
      refute Enum.any?(index.retrieval_run.paragraphs, &Map.has_key?(&1, :passages))
    end

    test "past the timeout recalls without passages, says so, and does not fail", c do
      configure(%{{:kumbukumbu, :passage_timeout_ms} => 200})
      opening = Kumbukumbu.memory_query(c.id, "beta", c.actor, paragraphs: true)
      release = lock_passages()

      try do
        index = Recall.assemble(c.turn, c.row.slug, "beta", opening, [])
        refute Enum.any?(index.common, &String.starts_with?(&1.target, "transcript/"))
        assert [%{passages: "timed_out"}] = index.retrieval_run.paragraphs
      after
        release.()
      end
    end
  end

  # The passage table locked from a connection of its own, so the read
  # waits on it until its statement timeout.
  defp lock_passages do
    parent = self()

    pid =
      spawn(fn ->
        :ok = Sandbox.checkout(Repo)
        Repo.query!("LOCK TABLE kumbukumbu_passage IN ACCESS EXCLUSIVE MODE")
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
