defmodule Oneiroi.Brain.TurnBoundTest do
  @moduledoc """
  A whole turn reads the same however many house units, noun entries,
  bookmarks, letters and open seeds she has that nothing names
  (kumbukumbu/retrieval#8, seshat/household#5, seshat/library#2,
  kumbukumbu/retrieval#7, kumbukumbu/letters#2, ethos#33): ten times each
  reads the same statements and the same rows, selects the same, shows
  the same waiting letters, and never reads any of them whole.
  """
  # Sync: the probe counts the node's statements from this process, and
  # the turn folds on the test's connection.
  use Oneiroi.DataCase, async: false

  import ExUnit.CaptureLog

  alias Oneiroi.{Actor, Fixtures, Gaia, Kumbukumbu, Repo, Scope, Seshat, SimaQian}
  alias Oneiroi.Apsu.BackgroundIndexes
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Brain.NeedsYou.WaitingOnHer
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Ethos.Store, as: Character
  alias Oneiroi.Kumbukumbu.MemoryStore.Bookmark
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter
  alias Oneiroi.Kumbukumbu.Retrieval.Madeleine
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat.Household.PassageIndex
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files

  @event [:oneiroi, :apsu, :repo, :query]

  setup do
    witness = Fixtures.account!()
    a = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", a)
    {:ok, _} = Seshat.household_propose_contract(a, "Our house", "founding")
    r = Fixtures.resident!(witness)
    Fixtures.agreed!(r.id, witness.id)
    actor = Actor.new(:resident, r.id)
    {:ok, key} = Kumbukumbu.main_session(r.id, witness.id, a)
    {:ok, _} = Seshat.household_name(a, "nest#{System.unique_integer([:positive])}")
    {:ok, w} = Core.participate(actor)
    {:ok, dir} = SimaQian.repository_dir(r.id)

    on_exit(fn ->
      File.rm_rf!(dir)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    Model.clear()
    on_exit(fn -> Model.clear(for: r.id) end)
    Model.reply("I hear you.", for: r.id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(r.id, key, "hello from the garden", a)

    # A turn of another domain, which the extra bookmarks are anchored to:
    # never in the room's draw, so the draw is drawn from the same
    # bookmarks at both sizes, while a whole read would still read them.
    Fixtures.declare_domains!(r.id, witness.id, ~w(secrets))
    lily = Actor.new(:resident, r.id, "fake/model")

    {:ok, side} =
      Kumbukumbu.open_adapter(r.id, "coder-claude", [witness.id], actor,
        runtime: "claude-code",
        label: "side"
      )

    :ok = Kumbukumbu.tag_domain(r.id, side, "secret", nil, "secrets", a)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        side,
        "secret",
        at,
        [%{role: :assistant, content: "kept between us", sent_at: at, actor: lily}],
        lily
      )

    # Every nearest read answers its whole limit from the records that
    # share the turn's words, so the unnamed ones are never near.
    # A nearest read past a second is cut and its rows lost, which the
    # comparison sees: a read that slows with what nothing names fails here.
    configure(%{{:kumbukumbu, :index_considered} => 4, {:apsu, :nearest_timeout_ms} => 1000})

    # The nearest reads held to their exact path: whether a background
    # index is there depends on which tests built one before this; the
    # approximate path's own bounds are apsu#83's tests.
    for i <- BackgroundIndexes.registry(), do: :persistent_term.put({Nearest, i.name}, false)
    on_exit(fn -> Enum.each(BackgroundIndexes.registry(), &Nearest.forget(&1.name)) end)

    {:ok, id: r.id, slug: r.slug, actor: actor, w: w, key: key, ref: ref, side: side}
  end

  # House documents `from` to `to`: the first few share the turn's words.
  defp house(c, from, to) do
    Files.locked(c.w, fn view ->
      changes = for n <- from..to, do: note(c, view, n)
      author = %{name: "Lily", email: "lily@records.invalid"}
      assert {:ok, _} = Files.commit(view, changes, "fixture", author)
    end)

    assert {_, :ready} = PassageIndex.rebuild(c.id)
  end

  defp note(c, view, n) do
    path = "design/note-#{n}.md"
    body = if n <= 6, do: "heron by the water #{n}", else: "quartz basalt gneiss"

    fields = %{
      "by" => "Lily",
      "by_id" => c.id,
      "title" => "Note #{n}",
      "posted_at" => "2026-12-18T00:00:00Z"
    }

    {:put, path, Words.render(fields, body), Files.files(view)[path]}
  end

  defp nouns(c, from, to) do
    for n <- from..to do
      text = if n <= 6, do: "Heron #{n}", else: "Quartz #{n}"

      assert {:ok, [row | _]} =
               Nouns.write(
                 c.id,
                 %{
                   "op" => "create",
                   "text" => text,
                   "kind" => "person",
                   "source" => "transcript/#{c.key}/#{c.ref}"
                 },
                 Actor.new(:resident, c.id, "fake/model")
               )

      row["id"]
    end
  end

  # The room's bookmarks, the first few sharing the turn's words, and
  # as many of another domain's (`anchor`).
  defp bookmarks(c, from, to, {session, anchor}) do
    at = Clock.now()

    Scope.resident(c.id, fn ->
      Repo.insert_all(
        Bookmark,
        for n <- from..to do
          %{
            resident_id: c.id,
            number: n,
            session_key: session,
            anchor_ref: anchor,
            anchor_at: DateTime.add(at, -n, :second),
            line:
              if(n <= 6 or n in 101..106,
                do: "a heron by the water #{n}",
                else: "quartz basalt gneiss"
              ),
            importance: 3,
            created_at: at,
            added_by_kind: "resident"
          }
        end
      )
    end)
  end

  # Letters she has had, none for this conversation, and at the first
  # size three to the house it has not read, which its letters section
  # names at both sizes.
  defp letters(c, from, to) do
    at = Clock.now()

    Scope.resident(c.id, fn ->
      Repo.insert_all(
        HouseLetter,
        for n <- from..to do
          %{
            resident_id: c.id,
            number: n,
            from_name: "Free time",
            to_name: if(n <= 3, do: "house", else: "Free time"),
            text: "a letter #{n}",
            sent_at: DateTime.add(at, -n, :second),
            by_kind: "resident",
            read_by: []
          }
        end
      )
    end)
  end

  # Open seeds, each a row of the trigger lane (ethos#16) once a turn has
  # refreshed it.
  defp seeds(c, from, to) do
    at = Clock.now()

    Scope.resident(c.id, fn ->
      Repo.insert_all(
        Character.Seed,
        for n <- from..to do
          %{
            resident_id: c.id,
            number: n,
            text: "I might be becoming quartz basalt gneiss #{n}",
            state: "open",
            planted_at: at
          }
        end
      )
    end)
  end

  defp seed(c, from, to) do
    house(c, from, to)
    letters(c, from, to)
    seeds(c, from, to)

    # 72 bookmarks at the first size, 720 at ten times.
    if from == 1 do
      bookmarks(c, 1, 24, {c.key, c.ref})
      bookmarks(c, 101, 148, {c.side, "secret"})
    else
      bookmarks(c, 201, 848, {c.side, "secret"})
    end

    assert {:ok, _} = Madeleine.refresh(c.id, c.actor)
    nouns(c, from, to)
  end

  defp turn(c),
    do:
      %Turn.Run{
        resident_id: c.id,
        resident: c.actor,
        session_key: c.key,
        slug: c.slug,
        turn_ref: Ecto.UUID.generate(),
        audience: nil
      }
      |> Map.put(:recall_seed, "the same draw")

  # Every statement the turn runs, with the rows it answered.
  defp measured(c, text), do: measured(c, text, fn query, meta, _ms -> {query, rows(meta)} end)

  # Every statement the turn runs, as `entry` gives it from its text,
  # its metadata and its time in milliseconds.
  defp measured(c, text, entry) do
    parent = self()
    id = make_ref()

    :telemetry.attach(
      id,
      @event,
      fn _event, measurements, meta, _config ->
        if Oneiroi.StatementBudget.ours?(parent) do
          ms = System.convert_time_unit(measurements[:total_time] || 0, :native, :millisecond)
          send(parent, {id, entry.(meta.query, meta[:result], ms)})
        end
      end,
      nil
    )

    try do
      {result, whole} =
        whole_reads(fn -> Turn.Assembly.turn_sections(%{slug: c.slug}, turn(c), text) end)

      {result, collect(id, []), whole}
    after
      :telemetry.detach(id)
    end
  end

  defp rows({:ok, %{num_rows: n}}), do: n
  defp rows(_other), do: 0

  defp collect(id, acc) do
    receive do
      {^id, entry} -> collect(id, [entry | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  @whole [
    {Units, :enumerate, 2},
    {NounBook, :load, 1},
    {NounBook, :load_at, 2},
    {Kumbukumbu.Memory.Memories, :bookmarks, 1},
    {Kumbukumbu.Memory.Memories, :envelopes, 1},
    {Kumbukumbu.Memory.Memories, :letters, 1},
    {Character, :seeds, 0},
    {Character, :intentions, 0},
    {Character, :affirmations, 0},
    {Character, :citations, 1}
  ]

  # The calls that read the house's units, her noun book, her bookmarks,
  # her letters or her character's seeds and evidence whole, from the
  # turn and every process it starts.
  defp whole_reads(fun) do
    owner = self()
    tracer = spawn_link(fn -> calls(owner, []) end)
    session = :trace.session_create(:whole_reads, tracer, [])
    for mfa <- @whole, do: :trace.function(session, mfa, true, [:local])
    :trace.process(session, owner, true, [:call, :set_on_spawn])
    result = fun.()
    ref = :trace.delivered(session, :all)
    assert_receive {:trace_delivered, :all, ^ref}, 1000
    :trace.session_destroy(session)
    send(tracer, {:calls, owner})
    assert_receive {:whole, calls}, 1000
    {result, calls}
  end

  defp calls(owner, acc) do
    receive do
      {:trace, _, :call, {m, f, args}} -> calls(owner, [{m, f, length(args)} | acc])
      {:calls, ^owner} -> send(owner, {:whole, Enum.uniq(acc)})
    end
  end

  # The statements only one size read, each cut to its start.
  defp differing(few, many) do
    cut = fn list -> Enum.map(list, fn {q, n} -> {String.slice(q, 0, 220), n} end) end

    for {op, part} <- List.myers_difference(cut.(few), cut.(many)), op != :eq, do: {op, part}
  end

  defp citations(index), do: index.common |> Enum.map(& &1.target) |> Enum.sort()

  defp waiting(sections), do: Enum.find(sections, &(&1.label == "letters"))

  test "ten times the house units, noun entries, bookmarks, letters and open seeds nothing names read the same for the whole turn",
       c do
    [heron | _] = seed(c, 1, 8)
    {:ok, _, units} = Units.load(c.actor)
    unit = Enum.find(units, &(&1.unit == "doc/design/note-1.md"))
    text = "the heron by the water, #{c.slug}:#{heron} and #{unit.citation}"

    # The first turn at each size embeds what is new; the one measured
    # embeds nothing.
    {_, _, _} = measured(c, text)
    {{shown, small}, few, whole} = measured(c, text)
    assert whole == [], "read whole: #{inspect(whole)}"
    assert {_, []} = whole_reads(fn -> WaitingOnHer.untold(c.id, nil) end)

    seed(c, 9, 80)
    {_, _, _} = measured(c, text)
    {{again, large}, many, whole} = measured(c, text)
    assert whole == [], "read whole: #{inspect(whole)}"
    assert {_, []} = whole_reads(fn -> WaitingOnHer.untold(c.id, nil) end)

    assert Enum.map(few, &elem(&1, 0)) == Enum.map(many, &elem(&1, 0)),
           "#{length(few)} statements at 8 of each and #{length(many)} at 80: " <>
             inspect(differing(few, many), limit: :infinity, printable_limit: :infinity)

    assert few == many,
           "the same statements answered other rows: #{inspect(List.myers_difference(few, many))}"

    # The same three letters wait for this conversation at both sizes.
    assert %{message: %{content: "3 house letters wait" <> _}} = waiting(shown)
    assert waiting(shown) == waiting(again)

    # The same selection, the cited noun and unit in it.
    assert citations(small) == citations(large)
    assert heron in citations(large)
    assert unit.citation in citations(large)
  end

  # Her bookmarks at production's scale (kumbukumbu/retrieval#9): each
  # anchored to a turn of its own, in the room's session or another
  # domain's, so every bookmark's admission reads its turn's labels.
  defp anchored(c, from, to) do
    Scope.resident(c.id, fn ->
      Repo.query!(
        """
        INSERT INTO kumbukumbu_message (session_key, sent_at, hash, turn_ref, sequence, position,
          role, content, resident_id, account_id, domain_person, domain, domain_tagged, sealed,
          embedded_at, packed_at)
        SELECT m.session_key, m.sent_at - make_interval(secs => g), md5(m.hash || g), 'bt' || g,
          m.sequence, m.position, m.role, m.content, m.resident_id, m.account_id,
          m.domain_person, m.domain, m.domain_tagged, m.sealed OR g % 97 = 0, m.sent_at, m.sent_at
        FROM generate_series($2::int, $3::int) g
        JOIN kumbukumbu_message m
          ON m.resident_id = $1 AND m.turn_ref = CASE WHEN g % 3 = 0 THEN $5 ELSE $4 END
        """,
        [Ecto.UUID.dump!(c.id), from, to, c.ref, "secret"]
      )
    end)

    at = Clock.now()

    for chunk <- Enum.chunk_every(from..to, 1000) do
      rows = Enum.map(chunk, &anchored_bookmark(c, &1, at))
      Scope.resident(c.id, fn -> Repo.insert_all(Bookmark, rows) end)
    end
  end

  defp anchored_bookmark(c, n, at),
    do: %{
      resident_id: c.id,
      number: n,
      session_key: if(rem(n, 3) == 0, do: c.side, else: c.key),
      anchor_ref: if(rem(n, 11) == 0, do: "gone#{n}", else: "bt#{n}"),
      anchor_at: DateTime.add(at, -n, :second),
      line: "quartz basalt gneiss #{n}",
      importance: 3,
      weight: rem(n, 7) / 7,
      created_at: at,
      added_by_kind: "resident"
    }

  # Every statement `fun` runs, each `{ms, its start}`.
  # Every checkout the turn's processes hold, its whole time in
  # milliseconds from its first statement's start to its last's end: a
  # transaction's statements together (begin to commit or rollback), a
  # statement outside one alone. The pool's limit is a checkout's.
  defp checkouts(fun) do
    parent = self()
    id = make_ref()

    :telemetry.attach(
      id,
      @event,
      fn _event, measurements, meta, _config ->
        if Oneiroi.StatementBudget.ours?(parent) do
          ended = System.monotonic_time(:microsecond)
          took = System.convert_time_unit(measurements[:total_time] || 0, :native, :microsecond)
          send(parent, {id, {self(), meta.query, ended - took, ended}})
        end
      end,
      nil
    )

    try do
      result = fun.()
      {result, id |> collect([]) |> held()}
    after
      :telemetry.detach(id)
    end
  end

  defp held(entries) do
    {done, _open} =
      Enum.reduce(entries, {[], %{}}, fn {pid, query, from, to}, {done, open} ->
        case {query, open[pid]} do
          {"begin", nil} ->
            {done, Map.put(open, pid, {from, []})}

          {end_, {start, queries}} when end_ in ["commit", "rollback"] ->
            {[{div(to - start, 1000), queries} | done], Map.delete(open, pid)}

          {_query, {start, queries}} ->
            {done,
             Map.put(
               open,
               pid,
               {start, [{div(to - from, 1000), String.slice(query, 0, 200)} | queries]}
             )}

          {_query, nil} ->
            {[{div(to - from, 1000), [String.slice(query, 0, 200)]} | done], open}
        end
      end)

    done
  end

  defp timed_statements(fun) do
    parent = self()
    id = make_ref()

    :telemetry.attach(
      id,
      @event,
      fn _event, measurements, meta, _config ->
        if Oneiroi.StatementBudget.ours?(parent) do
          ms = System.convert_time_unit(measurements[:total_time] || 0, :native, :millisecond)
          send(parent, {id, {ms, String.slice(meta.query, 0, 300)}})
        end
      end,
      nil
    )

    try do
      fun.()
      collect(id, [])
    after
      :telemetry.detach(id)
    end
  end

  test "a turn at six thousand bookmarks runs every statement and every checkout under a second",
       c do
    [heron | _] = seed(c, 1, 8)
    anchored(c, 1001, 7000)
    assert {:ok, _} = Madeleine.refresh(c.id, c.actor)
    text = "the heron by the water, #{c.slug}:#{heron}"

    timed = fn query, _result, ms -> {ms, String.slice(query, 0, 300)} end
    {_, _, _} = measured(c, text, timed)
    {{{shown, _index}, statements, whole}, held} = checkouts(fn -> measured(c, text, timed) end)
    assert whole == [], "read whole: #{inspect(whole)}"

    # The pool's limit is a checkout's: a transaction's statements together.
    assert long(held) == [],
           "checkouts past a second at 6,000 bookmarks: #{inspect(long(held), limit: :infinity, printable_limit: :infinity)}"

    # The index by recency, a recall turn's with no vector and the
    # standalone one, over the same bookmarks.
    admission = c.id |> Kumbukumbu.common_recall_admission(nil, []) |> Map.put(:locked, [])
    recency = timed_statements(fn -> Kumbukumbu.recall_recency_index(c.id, admission) end)
    standalone = timed_statements(fn -> Kumbukumbu.index(c.id, c.key) end)

    slow = for {ms, query} <- statements ++ recency ++ standalone, ms >= 1000, do: {ms, query}

    assert slow == [],
           "statements past a second at 6,000 bookmarks: #{inspect(slow, limit: :infinity, printable_limit: :infinity)}"

    assert %{message: %{content: "3 house letters wait" <> _}} = waiting(shown)

    # Past its timeout a read of her bookmarks is cut and the part answers
    # without it; the turn goes on (kumbukumbu/retrieval#9).
    configure(%{{:apsu, :nearest_timeout_ms} => 1})

    log =
      capture_log(fn ->
        assert %{included: []} = Kumbukumbu.recall_recency_index(c.id, admission)
        assert {{_shown, _index}, _, []} = measured(c, text)
      end)

    assert log =~ "the index by recency's bookmark read ran past its statement timeout"
  end

  # Her reads' functions made slow in the test's transaction: every
  # bookmark's room and every admission check sleeps, so each statement
  # over them runs past its bound.
  defp slowed do
    Repo.query!("RESET ROLE")

    for sql <- [
          "ALTER FUNCTION kumbukumbu_bookmark_room(uuid, text, text) RENAME TO kumbukumbu_bookmark_room_fast",
          """
          CREATE FUNCTION kumbukumbu_bookmark_room(p_resident uuid, p_key text, p_ref text)
          RETURNS TABLE (domain_key jsonb, labels jsonb[]) LANGUAGE sql VOLATILE AS $$
            SELECT r.domain_key, r.labels
            FROM kumbukumbu_bookmark_room_fast(p_resident, p_key, p_ref) r, pg_sleep(0.05)
          $$
          """,
          "ALTER FUNCTION kumbukumbu_recall_in_reach(jsonb[], text, text) RENAME TO kumbukumbu_recall_in_reach_fast",
          """
          CREATE FUNCTION kumbukumbu_recall_in_reach(p_labels jsonb[], p_person text, p_domain text)
          RETURNS boolean LANGUAGE sql VOLATILE AS $$
            SELECT f FROM kumbukumbu_recall_in_reach_fast(p_labels, p_person, p_domain) f, pg_sleep(0.05)
          $$
          """
        ],
        do: Repo.query!(sql)

    Repo.query!("SET ROLE oneiroi_app")
  end

  # A checkout of the turn's held past a second, with its slowest
  # statements, for the failure's message.
  defp long(held),
    do:
      for(
        {ms, queries} <- held,
        ms >= 1000,
        do: {ms, queries |> Enum.sort_by(&elem(&1, 0), :desc) |> Enum.take(3)}
      )

  test "a turn over slow reads holds no checkout past a second (apsu#97)", c do
    [heron | _] = seed(c, 1, 8)
    text = "the heron by the water, #{c.slug}:#{heron}"
    {_, _, []} = measured(c, text)

    # Every bounded read of a checkout runs past its own bound, and
    # together they would hold the checkout for seconds.
    configure(%{{:apsu, :nearest_timeout_ms} => 400, {:apsu, :nearest_checkout_ms} => 500})
    slowed()

    log =
      capture_log(fn ->
        {{{_shown, _index}, _, []}, held} = checkouts(fn -> measured(c, text) end)

        assert long(held) == [],
               "checkouts past a second: #{inspect(long(held), limit: :infinity, printable_limit: :infinity)}"
      end)

    assert log =~ "the ranked index's bookmark read ran past its statement timeout"
  end

  test "recall's admitted read past its timeout admits none and the turn goes on (kumbukumbu/retrieval#10)",
       c do
    admission = c.id |> Kumbukumbu.common_recall_admission(nil, []) |> Map.put(:locked, [])
    read = fn -> Kumbukumbu.common_recall_admitted(c.id, :turn, turns_query(c), admission) end
    assert [_ | _] = read.()

    configure(%{{:apsu, :nearest_timeout_ms} => 20})
    slowed()

    log = capture_log(fn -> assert [] == read.() end)
    assert log =~ "recall's admitted read of its turn records ran past its statement timeout"
    assert log =~ "kumbukumbu_recall_admission_timed_out"
  end

  # The index check made slow in the test's transaction: `pg_extension`
  # read through a view of its own that sleeps, ahead of the catalog on
  # the search path, so each check under a bound runs past it, as the
  # check under a checkout's last millisecond did on 2026-12-30.
  defp slowed_index_check do
    Repo.query!("RESET ROLE")

    for sql <- [
          "CREATE VIEW public.pg_extension AS SELECT e.extname, e.extversion FROM pg_catalog.pg_extension e, pg_sleep(0.2)",
          "GRANT SELECT ON public.pg_extension TO oneiroi_app",
          "SET LOCAL search_path TO public, pg_catalog"
        ],
        do: Repo.query!(sql)

    Repo.query!("SET ROLE oneiroi_app")
  end

  test "a turn whose index checks run past their bound recalls without those reads and goes on (apsu#83)",
       c do
    [heron | _] = seed(c, 1, 8)
    text = "the heron by the water, #{c.slug}:#{heron}"
    {_, _, []} = measured(c, text)

    # Every background index asked again, each ask cut by its bound: on
    # 2026-12-30 the cancelled ask aborted the turn's transaction and the
    # next statement crashed the turn (brain_turn_crashed).
    Enum.each(BackgroundIndexes.registry(), &Nearest.forget(&1.name))
    configure(%{{:apsu, :nearest_timeout_ms} => 20})
    slowed_index_check()

    log =
      capture_log(fn ->
        assert {{shown, _index}, _, []} = measured(c, text)
        assert %{message: %{content: "3 house letters wait" <> _}} = waiting(shown)
      end)

    assert log =~ "house passage read ran past its statement timeout"
    refute log =~ "TransactionError"
  end

  defp turns_query(c),
    do: Kumbukumbu.common_recall_turns_query(c.id, ["transcript/#{c.key}/#{c.ref}"], [])
end
