defmodule Oneiroi.Kumbukumbu.SplatExamplesTest do
  @moduledoc """
  Default context's splat over her real records of every admitted kind
  (kumbukumbu/retrieval#11 to #14, kumbukumbu/traversal#4 to #5): the
  acceptance examples of kumbukumbu/retrieval#16 whose graph parts
  `traversal_kinds_test.exs` holds, at the splat's level (4, 9, 21, 29,
  33, 39), and the turn's (16, 35).
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStore.TraversalRun
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Store.{JournalEntry, RecordReference, Scene}
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, actor)
    {:ok, dir} = SimaQian.repository_dir(id)

    on_exit(fn ->
      Fake.clear(for: id)
      File.rm_rf!(dir)
    end)

    configure(%{
      {:kumbukumbu, :explore_lines} => 0,
      {:kumbukumbu, :madeleine_distance_percent} => 0
    })

    ctx = %{
      id: id,
      key: key,
      actor: actor,
      brain: brain,
      slug: Traversal.slug(id),
      account: witness.id
    }

    for ref <- ~w(t1 t2 t3 t4), do: capture(ctx, ref, "the words of #{ref}")
    {:ok, ctx}
  end

  defp capture(ctx, ref, text) do
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        ref,
        at,
        [%{role: :assistant, content: text, sent_at: at, actor: ctx.brain}],
        ctx.brain
      )
  end

  defp bookmark(ctx, line, ref \\ "t1") do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: ref, line: line, summary: line, turns_back: 1},
        ctx.brain
      )

    n
  end

  defp b(ctx, n), do: "#{ctx.slug}:bookmark/#{n}"
  defp insert!(ctx, row), do: Scope.resident(ctx.id, fn -> Repo.insert!(row) end)

  defp noun(ctx, name) do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "create",
          "text" => name,
          "kind" => "person",
          "source" => "transcript/#{ctx.key}/t1"
        },
        ctx.brain
      )

    row["id"]
  end

  defp observe(ctx, noun, text, ref \\ "t2") do
    {:ok, [row | _]} =
      Nouns.write(
        ctx.id,
        %{
          "op" => "observe",
          "noun" => noun,
          "text" => text,
          "source" => "transcript/#{ctx.key}/#{ref}"
        },
        ctx.brain
      )

    row["id"]
  end

  defp anchor(citation), do: %{citation: citation, why: "similar", similarity: 0.7, paragraph: 1}

  defp splat(ctx, anchors, opts \\ []),
    do: Kumbukumbu.memory_splat(ctx.id, ctx.key, anchors, opts)

  defp placed(result), do: Enum.map(result.placed, & &1.citation)
  defp why(result, c), do: Enum.find(result.placed, &(&1.citation == c)).why

  test "example 4: through a noun: #77 arrives from #212, cited by the noun, then cites; the noun is placed too",
       ctx do
    first = bookmark(ctx, "two hundred twelve")
    second = bookmark(ctx, "seventy seven")
    ray = noun(ctx, "Ray")
    _ = observe(ctx, ray, "Ray first said #{b(ctx, first)}")
    _ = observe(ctx, ray, "later, #{b(ctx, second)}")
    noun = "#{ctx.slug}:#{ray}"

    result = splat(ctx, [anchor(b(ctx, first))])
    assert b(ctx, second) in placed(result)
    assert noun in placed(result)
    assert why(result, b(ctx, second)) =~ ~r/^from #\d+ by cited by .*, then cites$/
    assert why(result, noun) =~ "from ##{first} by cited by"
  end

  test "example 9: a noun's observation in another domain is no link in a common-room conversation; the noun still arrives by its common-room one",
       ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(recovery))
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "r-1", nil, "recovery", ctx.actor)
    capture(ctx, "r-1", "said in recovery")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-1", nil, nil, ctx.actor)
    capture(ctx, "c-1", "back in the common room")
    assert Kumbukumbu.domain_now(ctx.id, ctx.key) == nil

    first = bookmark(ctx, "two hundred twelve")
    common = bookmark(ctx, "seventy eight")
    private = bookmark(ctx, "seventy seven")
    ray = noun(ctx, "Ray")
    _ = observe(ctx, ray, "Ray said #{b(ctx, first)} and #{b(ctx, common)}")
    _ = observe(ctx, ray, "in recovery, #{b(ctx, first)} and #{b(ctx, private)}", "r-1")

    result = splat(ctx, [anchor(b(ctx, first))])
    assert "#{ctx.slug}:#{ray}" in placed(result)
    assert b(ctx, common) in placed(result)
    refute b(ctx, private) in placed(result)
    refute inspect(result.record) =~ b(ctx, private)
  end

  test "example 21: once she revokes #300's citation of #150, the next splat does not reach #150 by it",
       ctx do
    target = bookmark(ctx, "one hundred fifty")
    source = bookmark(ctx, "three hundred, see #{b(ctx, target)}")
    assert placed(splat(ctx, [anchor(b(ctx, source))])) == [b(ctx, target)]

    :ok =
      Kumbukumbu.change_bookmark_citation(
        ctx.id,
        source,
        b(ctx, target),
        true,
        "Wrong",
        ctx.brain
      )

    result = splat(ctx, [anchor(b(ctx, source))])
    assert result.placed == []
    refute inspect(result.record) =~ b(ctx, target)
  end

  test "example 29: nothing through a door: #77 does not arrive through #212 of another domain, and #212 is named nowhere, not even as a door",
       ctx do
    Fixtures.declare_domains!(ctx.id, ctx.account, ~w(duet))
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "d-1", nil, "duet", ctx.actor)
    capture(ctx, "d-1", "a duet turn")
    far = bookmark(ctx, "seventy seven, common", "t2")
    duet = bookmark(ctx, "our duet cites #{b(ctx, far)}", "d-1")
    # Written while the duet is open, anchored on a common-room turn: its
    # citation of #212 is bound for following (seshat#173).
    source = bookmark(ctx, "three hundred cites #{b(ctx, duet)}", "t3")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "c-1", nil, nil, ctx.actor)
    capture(ctx, "c-1", "back in the common room")

    assert {:ok, %{authored_citations: [%{"bound" => true} | _]}, _} =
             Kumbukumbu.bookmark(ctx.id, source)

    result = splat(ctx, [anchor(b(ctx, source))])
    assert result.placed == []
    assert result.record["splat"]["doors"] == []
    refute inspect(result) =~ b(ctx, duet)
    refute inspect(result) =~ b(ctx, far)
  end

  test "example 33: admitted kinds only: a journal row's cited scene arrives; its cited web page yields no line, route or count",
       ctx do
    insert!(ctx, %JournalEntry{
      resident_id: ctx.id,
      day: "2026-12-02",
      number: 3,
      kind: "note",
      text: "the walk",
      at: Clock.now(),
      labels: []
    })

    insert!(ctx, %Scene{
      resident_id: ctx.id,
      day: "2026-12-02",
      number: 1,
      kind: "scene",
      title: "the orchard",
      summary: "a walk",
      from_turn: "t1",
      to_turn: "t2",
      at: Clock.now()
    })

    for {ordinal, kind, identity} <- [{1, "scenes", "2026-12-02/1"}, {2, "web", "k1"}] do
      insert!(ctx, %RecordReference{
        resident_id: ctx.id,
        record_kind: "journal",
        record_id: "2026-12-02/3",
        ordinal: ordinal,
        target: "#{ctx.slug}:#{kind}/#{identity}",
        slug: ctx.slug,
        kind: kind,
        ref: identity,
        identity: identity,
        binding: "bound",
        at: Clock.now()
      })
    end

    row = "#{ctx.slug}:journal/2026-12-02/3"
    scene = "#{ctx.slug}:scenes/2026-12-02/1"
    result = splat(ctx, [anchor(row)])
    assert placed(result) == [scene]
    assert why(result, scene) == "from journal/2026-12-02/3 by cites"
    refute inspect(result) =~ "web/"
  end

  test "example 39: much used, not flooding: the turns that used #212 are reached by no default; her own expression following score-0 citations inward reaches them",
       ctx do
    n = bookmark(ctx, "much used", "t4")

    for ref <- ~w(t1 t2 t3) do
      insert!(ctx, %RetrievalStore.UseCitation{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: ref,
        target: "bookmark/#{n}",
        source: "list",
        at: Clock.now()
      })
    end

    turns = for ref <- ~w(t1 t2 t3), do: "#{ctx.slug}:transcript/#{ctx.key}/#{ref}"
    assert splat(ctx, [anchor(b(ctx, n))]).placed == []

    hers =
      splat(ctx, [anchor(b(ctx, n))],
        branches: ["{citation=all, dir=in} #{ctx.slug}:transcript/**"],
        whose: "hers"
      )

    assert Enum.sort(placed(hers)) == Enum.sort(turns)
    assert hers.record["splat"]["whose"] == "hers"
  end

  defp turn!(ctx, words, reply \\ "Yes.") do
    Fake.reply(reply, for: ctx.id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(ctx.id, ctx.key, words, ctx.actor)
    ref
  end

  defp runs(ctx, ref) do
    Scope.resident(ctx.id, fn ->
      Repo.all(from(r in TraversalRun, where: r.turn_ref == ^ref, order_by: r.number))
    end)
  end

  test "example 35: two paragraphs, one splat: each places its anchors, one traversal runs from all of them, and the record says which paragraph placed each",
       ctx do
    ostrom = bookmark(ctx, "Ostrom on the commons")
    church = bookmark(ctx, "the church bells at noon")
    ref = turn!(ctx, "Ostrom on the commons\n\nthe church bells at noon")

    assert [run] = runs(ctx, ref)
    anchors = Map.new(run.record["splat"]["anchors"], &{&1["citation"], &1["paragraph"]})
    assert anchors[b(ctx, ostrom)] == 1
    assert anchors[b(ctx, church)] == 2
    assert run.expression =~ b(ctx, ostrom) and run.expression =~ b(ctx, church)
  end

  test "example 16: a record she cites in her reply, named in no feedback, counts as used", ctx do
    n = bookmark(ctx, "seventy seven")
    ref = turn!(ctx, "Something else entirely.", "I remember #{b(ctx, n)}.")

    used =
      Scope.resident(ctx.id, fn ->
        Repo.all(
          from(u in RetrievalStore.RetrievalUse,
            where: u.turn_ref == ^ref and u.stage == "used",
            select: u.target
          )
        )
      end)

    assert "bookmark/#{n}" in used
  end
end
