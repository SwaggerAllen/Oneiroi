defmodule Oneiroi.Kumbukumbu.TraversalStoreTest do
  @moduledoc """
  One traversal language over the store (kumbukumbu#148 to #155,
  brain#178): the acceptance examples that need her real records (task
  #1's memory-traversal-behavior.md §9: 1, 6, 13, 14, 16, 17, 18, 21),
  the run with no open turn, and what a run counts and never teaches.
  Example 6, default context's parity, is proved against the ranking's
  arithmetic as it stood before the move, kept here as the reference.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.{Conversations, Domains, Edges, Readback, Traversal}
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Memory.Memories
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.MemoryStore.TraversalRun
  alias Oneiroi.Kumbukumbu.Retrieval.Ranking
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.Traversal.CitationArrivals
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: id) end)
    slug = Traversal.slug(id)

    for ref <- ~w(t1 t2 t3 t4), do: capture(id, key, ref, "the words of #{ref}", brain)

    {:ok,
     id: id,
     key: key,
     actor: actor,
     brain: brain,
     slug: slug,
     witness: witness,
     account: witness.id}
  end

  defp capture(id, key, ref, text, brain, opts \\ []) do
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        ref,
        at,
        [%{role: :assistant, content: text, sent_at: at, actor: brain}],
        brain,
        opts
      )
  end

  defp bookmark(ctx, key, ref, line, turns_back \\ 1) do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: key, anchor_ref: ref, line: line, summary: line, turns_back: turns_back},
        ctx.brain
      )

    n
  end

  defp learned(ctx, from, to, w) do
    Scope.resident(ctx.id, fn ->
      Repo.insert!(
        %RetrievalStore.Edge{
          resident_id: ctx.id,
          from_number: from,
          to_number: to,
          w: w,
          touched_at: Clock.now(),
          touched_count: 0
        },
        on_conflict: {:replace, [:w]},
        conflict_target: [:resident_id, :from_number, :to_number]
      )
    end)
  end

  defp turn(ctx, ref \\ "open-turn"),
    do: %{
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: ref,
      resident: ctx.brain,
      mode: nil
    }

  defp call(_ctx, args, turn),
    do: Oneiroi.Brain.Bookmarks.Traversal.call("memory_traverse", args, turn)

  defp runs(ctx),
    do: Scope.resident(ctx.id, fn -> Repo.all(from(r in TraversalRun, order_by: r.number)) end)

  defp b(ctx, n), do: "#{ctx.slug}:bookmark/#{n}"
  defp t(ctx, ref), do: "#{ctx.slug}:transcript/#{ctx.key}/#{ref}"

  describe "default context's citation arrivals" do
    test "one hop arrives despite a negative learned edge, is returned once, and reads back without a write",
         ctx do
      configure(%{
        {:kumbukumbu, :index_lines} => 1,
        {:kumbukumbu, :explore_lines} => 0,
        {:kumbukumbu, :madeleine_distance_percent} => 0
      })

      downstream = bookmark(ctx, ctx.key, "t1", "the far end of the chain")
      target = bookmark(ctx, ctx.key, "t2", "quiet orchard near #{b(ctx, downstream)}")
      line = "A black heron crossed the water. See #{b(ctx, target)}"
      source = bookmark(ctx, ctx.key, "t3", line)
      learned(ctx, source, target, -0.8)

      Fake.reply("The heron.", for: ctx.id)

      {:ok, %{turn_ref: ref}} =
        Oneiroi.Brain.turn(ctx.id, ctx.key, line <> " " <> line, ctx.actor)

      assert {:ok, sections} = Conversations.context_of({:resident, ctx.id}, ref)
      assert %{text: text} = Enum.find(sections, &(&1.label == "cited_memories"))
      assert text =~ "##{target} "
      assert text =~ "(cited by ##{source})"
      refute text =~ "the far end of the chain"

      before = runs(ctx)
      counts_before = Kumbukumbu.retrieval({:resident, ctx.id}, [])
      views = Readback.witness_runs(ctx.account, ctx.id, ref)

      assert %{hops: [%{items: [%{route: %{steps: [hop]}}]}]} =
               Enum.find(views, &(&1.row.origin == "citation_arrivals"))

      assert %{type: "citation", label: "cites", from: from, to: to} = hop
      assert {from, to} == {b(ctx, source), b(ctx, target)}
      assert runs(ctx) == before
      assert Kumbukumbu.retrieval({:resident, ctx.id}, []) == counts_before

      returns =
        Scope.resident(ctx.id, fn ->
          Repo.all(
            from(u in RetrievalStore.RetrievalUse,
              where: u.turn_ref == ^ref and u.target == ^"bookmark/#{target}",
              select: {u.stage, u.via}
            )
          )
        end)

      assert Enum.filter(returns, fn {stage, _via} -> stage == "returned" end) == [
               {"returned", "citation"}
             ]
    end

    test "a bound target stays dormant outside its current domain and arrives when it reopens",
         ctx do
      Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
      capture(ctx.id, ctx.key, "common-source", "the source before the duet", ctx.brain)
      :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "duet-target", nil, "duet", ctx.actor)
      capture(ctx.id, ctx.key, "duet-target", "the target during the duet", ctx.brain)

      target = bookmark(ctx, ctx.key, "duet-target", "our duet")
      source = bookmark(ctx, ctx.key, "common-source", "Common source cites #{b(ctx, target)}")

      assert %{refs: [^target]} = Kumbukumbu.citation_arrivals(ctx.id, ctx.key, [source], [])
      :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "back-to-common", nil, nil, ctx.actor)
      assert nil == Kumbukumbu.citation_arrivals(ctx.id, ctx.key, [source], [])
      :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "back-to-duet", nil, "duet", ctx.actor)
      assert %{refs: [^target]} = Kumbukumbu.citation_arrivals(ctx.id, ctx.key, [source], [])
    end

    test "a newly sealed anchor closes the citation door even in the same session", ctx do
      {:ok, target} =
        Kumbukumbu.add_bookmark(
          ctx.id,
          %{
            session_key: ctx.key,
            anchor_ref: "future-target",
            anchor_at: Clock.now(),
            line: "The target's words"
          },
          ctx.brain
        )

      source = bookmark(ctx, ctx.key, "t3", "Cites #{b(ctx, target)}")
      assert %{refs: [^target]} = Kumbukumbu.citation_arrivals(ctx.id, ctx.key, [source], [])

      capture(ctx.id, ctx.key, "future-target", "a sealed answer", ctx.brain,
        sealed: ["resident:#{ctx.id}"]
      )

      assert nil == Kumbukumbu.citation_arrivals(ctx.id, ctx.key, [source], [])
    end

    test "the witness's context and traversal endpoints drop a saved private target and its cut count",
         ctx do
      {:ok, private_key} =
        Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.brain,
          private: true
        )

      capture(ctx.id, private_key, "private-anchor", "private words", ctx.brain)
      private = bookmark(ctx, private_key, "private-anchor", "the private bookmark")
      public = bookmark(ctx, ctx.key, "t1", "the public source")
      visible = bookmark(ctx, ctx.key, "t2", "the public target")

      # Saved routes can predate changes in read access. Here the saved record deliberately
      # contains both edges, to exercise the replay independently of the current door.
      run =
        CitationArrivals.record(
          %{
            arrivals: [%{target: visible, line: "##{visible} the public target"}],
            routes: [%{source: private, target: visible}, %{source: public, target: visible}],
            cuts: [%{source: public, target: private}],
            diagnostics: []
          },
          ctx.slug
        )

      text =
        "# Cited memories\n##{visible} the public target (cited by ##{private} and 1 other)\n" <>
          "Left out: 1 cited by ##{public}. Use memory with action traverse from those sources to reach them."

      assert :ok =
               Kumbukumbu.record_context(
                 ctx.id,
                 ctx.key,
                 "t4",
                 [
                   %{label: "cited_memories", text: text, citation_run: run}
                 ],
                 ctx.brain
               )

      before = runs(ctx)

      assert {:ok, [%{label: "cited_memories", text: projected, digest: nil}]} =
               Conversations.context_of({:account, ctx.account}, "t4")

      assert projected == "# Cited memories\n##{visible} the public target (cited by ##{public})"

      assert [
               %{
                 hops: [%{items: [%{route_count: 1, routes: [], route: %{start: start}}]}],
                 notices: []
               }
             ] =
               Readback.witness_runs(ctx.account, ctx.id, "t4")

      assert start == b(ctx, public)
      assert runs(ctx) == before
    end
  end

  test "example 1: one call replaces a hand chain, the turns in transcript order, the run on her turn",
       ctx do
    n = bookmark(ctx, ctx.key, "t3", "three turns", 3)
    out = call(ctx, %{"expression" => "#{b(ctx, n)} | #{ctx.slug}:transcript/**"}, turn(ctx))

    lines = Regex.scan(~r/^\[(\d+)\] (\S+)/m, out, capture: :all_but_first)
    hop1 = lines |> Enum.drop(1) |> Enum.map(&List.last/1)
    assert hop1 == [t(ctx, "t1"), t(ctx, "t2"), t(ctx, "t3")]
    assert out =~ "#{b(ctx, n)} → spans 0.000 → #{t(ctx, "t1")}"

    assert [%{turn_ref: "open-turn", session_key: key, origin: "tool", refused: nil}] = runs(ctx)
    assert key == ctx.key
  end

  test "example 16: a search's citation starts an expression as it stands", ctx do
    n = bookmark(ctx, ctx.key, "t2", "the second")
    # A transcript search hit names `[<session>/<turn>]`; its citation is the start.
    out =
      call(ctx, %{"expression" => "#{t(ctx, "t2")} | {dir=in} #{ctx.slug}:bookmark/*"}, turn(ctx))

    assert out =~ "[1] #{b(ctx, n)}"
  end

  test "example 17: a refusal leaves a diagnostic and nothing else", ctx do
    out =
      call(
        ctx,
        %{"expression" => "#{b(ctx, 1)} | {memroy=0.2} #{ctx.slug}:bookmark/*"},
        turn(ctx)
      )

    assert out =~ "Not done: the expression is refused before it ran: an unknown key: memroy"
    assert [%{refused: "an unknown key: memroy" <> _, record: nil, expression: e}] = runs(ctx)
    assert e =~ "memroy"
    assert Tools.Runtime.uses("memory_traverse", Jason.encode!(%{}), out, ctx.slug) == []
  end

  test "malformed arguments are refused and named, never guessed", ctx do
    assert call(ctx, %{}, turn(ctx)) =~ "Not done: give expression"

    assert call(ctx, %{"expression" => "x", "continue" => 1}, turn(ctx)) =~
             "not expression and continue"

    assert call(ctx, %{"continue" => "3"}, turn(ctx)) =~ "continue is a run's number"
    assert call(ctx, %{"continue" => 99}, turn(ctx)) =~ "no run 99 of yours"
  end

  test "a run with no open turn answers, keeps its record without a turn, and counts nothing",
       ctx do
    n = bookmark(ctx, ctx.key, "t1", "one")
    m = bookmark(ctx, ctx.key, "t2", "two cites #{b(ctx, n)}")
    none = %{resident_id: ctx.id, session_key: nil, turn_ref: nil, resident: ctx.brain}
    out = call(ctx, %{"expression" => "#{b(ctx, m)} | #{ctx.slug}:bookmark/*"}, none)
    assert out =~ "[1] #{b(ctx, n)}"
    assert [%{turn_ref: nil, session_key: nil, refused: nil}] = runs(ctx)

    :ok = Tools.Runtime.record_uses("memory_traverse", Jason.encode!(%{}), out, none)
    assert Kumbukumbu.retrieval({:resident, ctx.id}, target: "bookmark/#{n}") == []
  end

  test "example 18 and kumbukumbu#153: what it returned is counted as returned, never used, and never learned from",
       ctx do
    a = bookmark(ctx, ctx.key, "t1", "a")
    c = bookmark(ctx, ctx.key, "t2", "c cites #{b(ctx, a)}")
    request = Jason.encode!(%{expression: "#{b(ctx, c)} | #{ctx.slug}:bookmark/*"})

    active =
      Map.merge(turn(ctx, "t9"), %{uses: [], slug: ctx.slug, reach: %{context: nil, actions: []}})

    {_, %{uses: uses}} =
      Oneiroi.ToolCallFixture.execute("memory_traverse", request, active, uses: :collect)

    assert Enum.any?(
             uses,
             &(&1.target == "bookmark/#{a}" and &1.stage == "returned" and
                 &1.via == "memory_traverse")
           )

    refute Enum.any?(uses, &(&1.stage in ["used", "considered"]))

    # The turn's index returned c ranked, its seed; her feedback used c.
    # Rule 4 steps c → each returned-and-unused down; a written traversal's
    # return is never among them.
    index = [
      %{target: "bookmark/#{c}", stage: "seed", via: "index"},
      %{target: "bookmark/#{c}", stage: "considered", via: "index"},
      %{target: "bookmark/#{c}", stage: "returned", via: "index"}
    ]

    :ok = Kumbukumbu.record_retrieval(ctx.id, ctx.key, "t9", index ++ uses, ctx.brain)
    feedback = [%{target: "bookmark/#{c}", stage: "used", via: "feedback"}]
    :ok = Kumbukumbu.record_retrieval(ctx.id, ctx.key, "t9", feedback, ctx.brain)

    edges = Scope.resident(ctx.id, fn -> RetrievalStore.edges_from([c]) end)
    refute Enum.any?(edges, &(&1.to_number == a))

    # Feedback names it by the citation it carried: the same target.
    assert [%{returned: 1, used: 0}] =
             Kumbukumbu.retrieval({:resident, ctx.id}, target: "bookmark/#{a}")
  end

  test "example 13: a continuation after the memory changed says which, returns what is valid in order, offers a fresh run",
       ctx do
    s = bookmark(ctx, ctx.key, "t1", "source")
    [x, y, z] = for r <- ~w(t2 t3 t4), do: bookmark(ctx, ctx.key, r, "target #{r}")
    learned(ctx, s, x, 0.9)
    learned(ctx, s, y, 0.6)
    learned(ctx, s, z, 0.3)

    out =
      call(ctx, %{"expression" => "#{b(ctx, s)} | {results=1} #{ctx.slug}:bookmark/*"}, turn(ctx))

    assert out =~ "[1] #{b(ctx, x)}"
    assert out =~ "Cut: results= at hop 1 held back 2."
    [%{number: run}] = runs(ctx)
    assert out =~ "Continue: memory_traverse with continue: #{run}."

    # Feedback drops y below the threshold; a new connection forms out of s.
    learned(ctx, s, y, -0.2)
    w = bookmark(ctx, ctx.key, "t1", "new")
    learned(ctx, s, w, 0.5)

    next = call(ctx, %{"continue" => run}, turn(ctx))
    assert next =~ "#{b(ctx, y)} no longer passes since run #{run}"

    assert next =~
             "The connections out of #{b(ctx, s)} have changed since run #{run} (1 new, 1 gone)"

    assert next =~ "For a fresh run: memory_traverse with expression:"
    # Of what was held back, y no longer passes and is left out; z, still
    # valid, is the next page, in the order held. Nothing re-ranked: w,
    # new since the run, is not slipped in.
    assert next =~ "[1] #{b(ctx, z)}"
    refute next =~ "[1] #{b(ctx, y)}"
    refute next =~ b(ctx, w) <> " ·"
    refute next =~ "Continue:"

    assert call(ctx, %{"continue" => run + 1}, turn(ctx)) =~ "has nothing held back"
  end

  test "example 14: no domain rule of its own: her run crosses a domain with no flag", ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
    {:ok, dkey} = Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.actor)
    :ok = Kumbukumbu.tag_domain(ctx.id, dkey, "d1", nil, "duet", ctx.actor)
    capture(ctx.id, dkey, "d1", "duet words", ctx.brain)
    d = bookmark(ctx, dkey, "d1", "in duet")
    a = bookmark(ctx, ctx.key, "t1", "common, cites #{b(ctx, d)}")
    c = bookmark(ctx, ctx.key, "t2", "common again")
    learned(ctx, d, c, 0.5)

    out =
      call(
        ctx,
        %{"expression" => "#{b(ctx, a)} | #{ctx.slug}:bookmark/* | #{ctx.slug}:bookmark/*"},
        turn(ctx)
      )

    assert out =~ "[1] #{b(ctx, d)}"
    assert out =~ "#{b(ctx, d)} → learned 0.500 → #{b(ctx, c)}"
  end

  test "example 21: the witness reads a run back under his read rights: private and sealed turns absent, counts recomputed",
       ctx do
    {:ok, pkey} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.brain,
        private: true
      )

    capture(ctx.id, pkey, "p1", "private words", ctx.brain)
    capture(ctx.id, ctx.key, "t5", "a sealed answer", ctx.brain, sealed: ["resident:#{ctx.id}"])

    shared = bookmark(ctx, ctx.key, "t2", "two shared turns", 2)
    private = bookmark(ctx, pkey, "p1", "a private moment")
    sealed = bookmark(ctx, ctx.key, "t5", "spans the sealed turn")

    expression =
      "[#{b(ctx, shared)}, #{b(ctx, private)}, #{b(ctx, sealed)}] | #{ctx.slug}:transcript/**"

    _ = call(ctx, %{"expression" => expression}, turn(ctx, "t-read"))
    [row] = Traversal.on_turn(ctx.id, "t-read")

    hers = Traversal.her_view(row)
    assert length(hd(hers.hops).items) == 4
    assert hers.reached == 4

    his = Readback.witness_view(ctx.id, row)
    items = hd(his.hops).items
    assert Enum.map(items, & &1.citation) == [t(ctx, "t1"), t(ctx, "t2")]
    assert his.reached == 2
    refute inspect(his.hops) =~ pkey
    refute inspect(his.hops) =~ "/t5"
    # The private bookmark stays at the start, marked, without its words.
    assert his.lines[b(ctx, private)] == %{line: nil, private: true}
    assert his.lines[b(ctx, shared)].line == "two shared turns"

    # The same through the route the client reads.
    json = OneiroiWeb.TraversalJSON.runs([his])
    assert [%{hops: [%{items: [_, _]}], reached: 2}] = json.runs
  end

  test "a continuation's notices are projected for the witness: one out of a private turn is absent, its offer of a fresh run with it",
       ctx do
    {:ok, pkey} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.brain,
        private: true
      )

    capture(ctx.id, pkey, "p1", "private words", ctx.brain)
    for line <- ~w(one two), do: bookmark(ctx, pkey, "p1", "spans p1 #{line}")
    p = "#{ctx.slug}:transcript/#{pkey}/p1"

    out =
      call(
        ctx,
        %{"expression" => "#{p} | {dir=in, results=1} #{ctx.slug}:bookmark/*"},
        turn(ctx)
      )

    assert out =~ "Cut: results= at hop 1 held back 1."
    [%{number: run}] = runs(ctx)

    # A new bookmark spans the private turn: the connections out of it change.
    _ = bookmark(ctx, pkey, "p1", "spans p1 three")
    next = call(ctx, %{"continue" => run}, turn(ctx))
    assert next =~ "The connections out of #{p} have changed since run #{run} (1 new, 0 gone)"

    row = Traversal.get(ctx.id, run + 1)
    hers = Traversal.her_view(row)
    assert Enum.any?(hers.notices, &(&1 =~ "The connections out of #{p}"))
    assert Enum.any?(hers.notices, &(&1 =~ "For a fresh run"))

    his = Readback.witness_view(ctx.id, row)
    assert his.notices == []
    refute inspect(Map.take(his, [:notices, :start, :hops, :cuts])) =~ pkey

    # Its expression names the private turn: withheld whole from him, hers whole.
    assert hers.expression =~ pkey
    assert his.expression == "expression withheld"
    assert Enum.all?(his.hops, &(&1.term == "term withheld"))
    [json] = OneiroiWeb.TraversalJSON.runs([his]).runs
    assert json.expression == "expression withheld"
    refute inspect(json) =~ pkey
  end

  test "past the dyad an expression naming a withheld record is withheld whole; one naming none stands",
       ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
    {:ok, dkey} = Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.actor)
    :ok = Kumbukumbu.tag_domain(ctx.id, dkey, "d1", nil, "duet", ctx.actor)
    capture(ctx.id, dkey, "d1", "duet words", ctx.brain)
    a = bookmark(ctx, ctx.key, "t1", "common")
    d = bookmark(ctx, dkey, "d1", "in duet")
    audience = Domains.audience("household", "h1", participants: ["x"])

    _ =
      call(
        ctx,
        %{"expression" => "[#{b(ctx, a)}, #{b(ctx, d)}] | #{ctx.slug}:bookmark/*"},
        turn(ctx)
      )

    _ = call(ctx, %{"expression" => "#{b(ctx, a)} | #{ctx.slug}:bookmark/*"}, turn(ctx))
    [named, plain] = runs(ctx)

    v = Readback.audience_view(ctx.id, Traversal.load(named.record), audience)
    assert v.expression == "expression withheld"
    assert Enum.all?(v.hops, &(&1.term == "term withheld"))
    refute inspect(v) =~ "bookmark/#{d}"

    v = Readback.audience_view(ctx.id, Traversal.load(plain.record), audience)
    assert v.expression == "#{b(ctx, a)} | #{ctx.slug}:bookmark/*"
  end

  test "the offer of a fresh run carries her expression to her alone: past the dyad and to the witness it names none",
       ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
    {:ok, dkey} = Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.actor)
    :ok = Kumbukumbu.tag_domain(ctx.id, dkey, "d1", nil, "duet", ctx.actor)
    capture(ctx.id, dkey, "d1", "duet words", ctx.brain)

    {:ok, pkey} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.brain,
        private: true
      )

    capture(ctx.id, pkey, "p1", "private words", ctx.brain)
    p = "#{ctx.slug}:transcript/#{pkey}/p1"
    d = bookmark(ctx, dkey, "d1", "in duet")
    s = bookmark(ctx, ctx.key, "t1", "source")
    [x, y, z] = for r <- ~w(t2 t3 t4), do: bookmark(ctx, ctx.key, r, "target #{r}")
    learned(ctx, s, x, 0.9)
    learned(ctx, s, y, 0.6)
    learned(ctx, s, z, 0.3)

    # The private turn is named as a hop's member: a hop out of a turn is refused.
    expression = "[#{b(ctx, s)}, #{b(ctx, d)}] | {results=1} [#{ctx.slug}:bookmark/*, #{p}]"
    _ = call(ctx, %{"expression" => expression}, turn(ctx))
    [%{number: run}] = runs(ctx)
    w = bookmark(ctx, ctx.key, "t1", "new")
    learned(ctx, s, w, 0.5)
    _ = call(ctx, %{"continue" => run}, turn(ctx))
    row = Traversal.get(ctx.id, run + 1)

    hers = Traversal.her_view(row)
    assert Enum.any?(hers.notices, &(&1 =~ "For a fresh run: memory_traverse with expression:"))
    assert inspect(hers.notices) =~ pkey

    his = Readback.witness_view(ctx.id, row)
    assert Enum.any?(his.notices, &(&1 =~ "The connections out of #{b(ctx, s)} have changed"))
    refute inspect(OneiroiWeb.TraversalJSON.runs([his])) =~ pkey
    assert Enum.any?(his.notices, &(&1 =~ "A fresh run is hers to call."))

    audience = Domains.audience("household", "h1", participants: ["x"])
    v = Readback.audience_view(ctx.id, Traversal.load(row.record), audience)
    refute inspect(v) =~ "bookmark/#{d}"
    assert Enum.any?(v.notices, &(&1 =~ "A fresh run is hers to call."))
  end

  test "past the dyad a record that no longer opens is withheld as unclassified", ctx do
    a = bookmark(ctx, ctx.key, "t1", "common")
    c = bookmark(ctx, ctx.key, "t2", "cites #{b(ctx, a)}")
    _ = call(ctx, %{"expression" => "#{b(ctx, c)} | #{ctx.slug}:bookmark/*"}, turn(ctx))
    [row] = runs(ctx)
    record = Traversal.load(row.record)
    audience = Domains.audience("household", "h1", participants: ["x"])

    v = Readback.audience_view(ctx.id, record, audience)
    assert Enum.map(hd(v.hops).items, & &1.citation) == [b(ctx, a)]

    Scope.resident(ctx.id, fn ->
      Repo.delete_all(from(x in MemoryStore.Bookmark, where: x.number == ^a))
    end)

    v = Readback.audience_view(ctx.id, record, audience)
    assert Enum.map(hd(v.hops).items, & &1.citation) == []
    assert [told] = v.notices
    assert told =~ "withheld_by_policy (decision "
  end

  test "a continuation's notices are projected past the dyad: a withheld record's notice absent, a change recounted without it",
       ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
    {:ok, dkey} = Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.actor)
    :ok = Kumbukumbu.tag_domain(ctx.id, dkey, "d1", nil, "duet", ctx.actor)
    capture(ctx.id, dkey, "d1", "duet words", ctx.brain)

    s = bookmark(ctx, ctx.key, "t1", "source")
    x = bookmark(ctx, ctx.key, "t2", "target t2")
    y = bookmark(ctx, dkey, "d1", "target in duet")
    z = bookmark(ctx, ctx.key, "t4", "target t4")
    learned(ctx, s, x, 0.9)
    learned(ctx, s, y, 0.6)
    learned(ctx, s, z, 0.3)

    _ =
      call(ctx, %{"expression" => "#{b(ctx, s)} | {results=1} #{ctx.slug}:bookmark/*"}, turn(ctx))

    [%{number: run}] = runs(ctx)
    learned(ctx, s, y, -0.2)
    w = bookmark(ctx, ctx.key, "t1", "new")
    learned(ctx, s, w, 0.5)
    _ = call(ctx, %{"continue" => run}, turn(ctx))

    record = Traversal.load(Traversal.get(ctx.id, run + 1).record)
    hers = Traversal.her_view(Traversal.get(ctx.id, run + 1))
    assert Enum.any?(hers.notices, &(&1 =~ "#{b(ctx, y)} no longer passes"))
    assert Enum.any?(hers.notices, &(&1 =~ "(1 new, 1 gone)"))

    audience = Domains.audience("household", "h1", participants: ["x"])
    v = Readback.audience_view(ctx.id, record, audience)

    assert [changed, fresh, told] = v.notices

    assert changed ==
             "The connections out of #{b(ctx, s)} have changed since run #{run} (1 new, 0 gone)."

    assert fresh ==
             "What is still valid is returned in the original order. A fresh run is hers to call."

    assert told =~ "withheld_by_policy (decision "
    refute inspect(v) =~ "bookmark/#{y}"
  end

  describe "example 6: default context unchanged (kumbukumbu#154)" do
    setup ctx do
      lines =
        ~w(heron weir dawn kettle stove river heron-again weir-again) |> Enum.map(&"the #{&1}")

      numbers =
        for {line, i} <- Enum.with_index(lines),
            do: bookmark(ctx, ctx.key, "t#{rem(i, 4) + 1}", line)

      # A bookmark citing two others, a document citing three, learned
      # edges of both signs, read as stored (kumbukumbu#160), among them.
      [n1, n2, n3, n4, _n5, _n6, n7, n8] = numbers
      n9 = bookmark(ctx, ctx.key, "t4", "the heron cites #{b(ctx, n1)} and #{b(ctx, n3)}")
      :ok = Kumbukumbu.record_citations(ctx.id, %{"writing/essay.md" => [n2, n4, n7]}, ctx.brain)

      for {f, to, w} <- [
            {n1, n2, 0.4},
            {n1, n4, -0.3},
            {n2, n7, 0.25},
            {n3, n1, 0.6},
            {n7, n2, -0.05},
            {n9, n8, 0.33}
          ],
          do: learned(ctx, f, to, w)

      {:ok, numbers: numbers ++ [n9]}
    end

    # The ranking's pull as it stood before the move, verbatim: the
    # learned edges and the citations read off the store, bounded per
    # seed, then summed; a learned weight as stored (kumbukumbu#160).
    defp before_pull(ctx, seeds) do
      {edges, cited} =
        Scope.resident(ctx.id, fn ->
          {RetrievalStore.edges_from(seeds), RetrievalStore.citation_edges_from(seeds)}
        end)

      seed_set = MapSet.new(seeds)
      learned = Map.new(edges, &{{&1.from_number, &1.to_number}, &1.w})

      citations = Map.new(cited, &{{&1.from_number, &1.to_number}, &1.w})

      (Map.keys(learned) ++ Map.keys(citations))
      |> Enum.uniq()
      |> Enum.filter(fn {from, to} -> MapSet.member?(seed_set, from) and from != to end)
      |> Enum.reduce(%{}, fn {_from, to} = key, acc ->
        w = Edges.combined(Map.get(learned, key, 0.0), Map.get(citations, key, 0.0))
        Map.update(acc, to, w, &(&1 + w))
      end)
    end

    test "the pull the index scores by is today's, from the run's gathered connections", ctx do
      # Every bookmark a seed and a candidate: every learned edge, of
      # either sign as stored, every citation and co-citation, and a
      # seed's pull on another seed, all in play.
      all = ctx.numbers
      run = Traversal.default_context(ctx.id, all, all)
      old_pull = before_pull(ctx, all)
      assert Ranking.pull(run.gathered, all, ctx.slug) == old_pull
      assert Enum.any?(Map.values(old_pull), &(&1 < 0))
      assert map_size(old_pull) >= 5

      # And as the index builds it for a turn: its seeds, its candidates.
      vector = Memories.memory_query(ctx.id, "the heron at the weir", ctx.brain)
      built = Memories.ranked_index(ctx.id, ctx.key, vector)
      assert built.seeds != []
      assert %{expression: expression} = built.traversal
      assert expression =~ "| {citation=all, memory=all} ["

      [_, list] = String.split(expression, "| {citation=all, memory=all} [")

      candidates =
        Regex.scan(~r/bookmark\/(\d+)/, list, capture: :all_but_first)
        |> Enum.map(fn [n] -> String.to_integer(n) end)

      run = Traversal.default_context(ctx.id, built.seeds, candidates)
      assert Ranking.pull(run.gathered, built.seeds, ctx.slug) == before_pull(ctx, built.seeds)
    end

    test "the turn's uses are today's rows exactly, the run writes none of its own, and it is on the turn's record",
         ctx do
      Fake.reply("Yes.", for: ctx.id)

      {:ok, %{turn_ref: ref}} =
        Oneiroi.Brain.turn(ctx.id, ctx.key, "the heron at the weir", ctx.actor)

      rows =
        Scope.resident(ctx.id, fn ->
          Repo.all(
            from(u in RetrievalStore.RetrievalUse,
              where: u.turn_ref == ^ref,
              select: {u.stage, u.via}
            )
          )
        end)

      refute Enum.any?(rows, fn {_stage, via} -> via == "memory_traverse" end)

      [run] = Enum.filter(Traversal.on_turn(ctx.id, ref), &(&1.origin == "default_context"))
      assert run.expression =~ "{citation=all, memory=all}"
      view = Traversal.her_view(run)
      assert view.cuts == []

      # The index's own rows, as before: what it ranked, its seeds.
      assert {"seed", "index"} in rows
      assert {"returned", "index"} in rows

      # The recording names each return a connection out of a seed brought,
      # with that path, and no other (kumbukumbu#159): the same
      # connections default context's hop gathers for its seeds.
      targets = fn stage ->
        for {^stage, "index", t} <- uses(ctx, ref), do: t
      end

      seeds = Enum.map(targets.("seed"), &String.to_integer(String.trim_leading(&1, "bookmark/")))
      returned = targets.("returned")
      run = Traversal.default_context(ctx.id, seeds, ctx.numbers)
      seed_cits = MapSet.new(seeds, &"#{ctx.slug}:bookmark/#{&1}")

      expected =
        for t <- returned,
            conns =
              Enum.filter(
                run.gathered,
                &(MapSet.member?(seed_cits, &1.from) and &1.from != &1.to and
                    &1.to == "#{ctx.slug}:#{t}")
              ),
            conns != [],
            into: %{},
            do: {t, length(conns)}

      assert [paths] =
               for(
                 %Oneiroi.Kumbukumbu.Events.RetrievalRecorded{turn_ref: ^ref, paths: p} <-
                   recorded(ctx),
                 is_map(p),
                 do: p
               )

      assert expected != %{}
      assert Map.new(paths, fn {t, ps} -> {to_string(t), length(ps)} end) == expected

      for {_t, ps} <- paths, [hop] <- ps do
        hop = Map.new(hop, fn {k, v} -> {to_string(k), v} end)
        assert "#{ctx.slug}:#{hop["from"]}" in seed_cits
      end
    end

    defp uses(ctx, ref) do
      Scope.resident(ctx.id, fn ->
        Repo.all(
          from(u in RetrievalStore.RetrievalUse,
            where: u.turn_ref == ^ref,
            select: {u.stage, u.via, u.target}
          )
        )
      end)
    end

    defp recorded(_ctx) do
      Oneiroi.EventStore.stream_all_forward()
      |> Enum.map(&Upcaster.upcast(&1.data, %{}))
    end

    test "equal scores keep the index's own order: newest first", _ctx do
      line = fn n ->
        %{number: n, line: "same", anchor_at: ~U[2026-11-01 00:00:00Z], tags: [], pinned_at: nil}
      end

      candidates = [
        %{bookmark: line.(3), distance: 0.2},
        %{bookmark: line.(7), distance: 0.2},
        %{bookmark: line.(5), distance: 0.2}
      ]

      ranked =
        Ranking.rank(candidates, %{},
          lambda: 0.3,
          lines: 3,
          explore: 0,
          seeds: [3],
          min_score: 0.0,
          budget: 1500,
          draw: []
        )

      assert Enum.map(ranked.ranked, & &1.bookmark.number) == [7, 5, 3]
    end
  end

  describe "a span is read off its own turns (kumbukumbu#45)" do
    # A long conversation with big captured turns: 400 turns of two 20 kB
    # messages, each turn one capture, and a turn `x` captured twice, its
    # first capture between u390 and u391 and its second between u398
    # and u399, so its place is its first.
    setup ctx do
      blob = String.duplicate("x", 20_000)
      base = 1_000_000
      at = ~U[2026-11-01 00:00:00.000000Z]

      message = fn ref, seq, p ->
        %{
          resident_id: ctx.id,
          account_id: ctx.account,
          session_key: ctx.key,
          sent_at: DateTime.add(at, seq, :second),
          hash: "#{ref}-#{seq}-#{p}",
          turn_ref: ref,
          sequence: seq,
          position: p,
          role: "assistant",
          content: blob
        }
      end

      rows =
        for(i <- 1..400, p <- 0..1, do: message.("u#{i}", base + 10 * i, p)) ++
          [message.("x", base + 3905, 0), message.("x", base + 3985, 0)]

      Scope.resident(ctx.id, fn ->
        rows
        |> Enum.chunk_every(200)
        |> Enum.each(&Repo.insert_all(ConversationStore.Message, &1))
      end)

      :ok
    end

    defp message_rows(fun) do
      parent = self()
      id = "span-probe-#{inspect(parent)}"

      :telemetry.attach(
        id,
        [:oneiroi, :apsu, :repo, :query],
        fn _event, _measures, meta, _config ->
          with "kumbukumbu_message" <- meta.source,
               {:ok, %{num_rows: n}} <- meta.result,
               do: send(parent, {:message_rows, n})
        end,
        nil
      )

      result = fun.()
      :telemetry.detach(id)
      {result, collect_rows(0)}
    end

    defp collect_rows(acc) do
      receive do
        {:message_rows, n} -> collect_rows(acc + n)
      after
        0 -> acc
      end
    end

    defp spans(run),
      do: for(c <- run.gathered, c.label == "spans", do: c.to)

    test "out of a bookmark: its anchor and the turns before it, in transcript order, and nothing more read",
         ctx do
      late = bookmark(ctx, ctx.key, "u400", "the last", 4)
      mid = bookmark(ctx, ctx.key, "u392", "the middle", 3)

      {run, read} = message_rows(fn -> Traversal.default_context(ctx.id, [late], [late]) end)
      assert spans(run) == Enum.map(~w(u397 u398 u399 u400), &t(ctx, &1))
      # The span's own turns, a walk's batch or two, and the targets'
      # times: never the conversation's 802 messages.
      assert read < 40

      run = Traversal.default_context(ctx.id, [mid], [mid])
      assert spans(run) == Enum.map(~w(x u391 u392), &t(ctx, &1))
    end

    test "into a turn: the bookmarks whose span holds it, and only those", ctx do
      mid = bookmark(ctx, ctx.key, "u392", "the middle", 3)
      _late = bookmark(ctx, ctx.key, "u400", "the last", 4)

      {out, read} =
        message_rows(fn ->
          call(
            ctx,
            %{"expression" => "#{t(ctx, "x")} | {dir=in} #{ctx.slug}:bookmark/*"},
            turn(ctx)
          )
        end)

      assert out =~ "[1] #{b(ctx, mid)}"
      refute out =~ "[2]"
      assert read < 60

      out =
        call(
          ctx,
          %{"expression" => "#{t(ctx, "u393")} | {dir=in} #{ctx.slug}:bookmark/*"},
          turn(ctx)
        )

      assert out =~ "Hop 1 · #{ctx.slug}:bookmark/*:\n  (nothing)"
    end
  end
end
