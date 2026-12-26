defmodule Oneiroi.Kumbukumbu.BookmarkPageTest do
  @moduledoc """
  Paging back past the index (kumbukumbu#39) and what the index holds
  now (kumbukumbu#38): newest first under the page bound, each filter
  alone and combined, the pins alone, the room's line held, and the
  Memory screen's index read from the build, not from a turn's marks.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Memory

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.declare_domains!(resident.id, witness.id, ~w(intimate))
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, actor)

    {:ok, ikey} = Kumbukumbu.open_session(id, "free_time", "brain", [witness.id], actor)
    # Her free time named intimate (kumbukumbu#72): its turns are hers.
    :ok = Kumbukumbu.tag_domain(id, ikey, "t-intimate", nil, "intimate", actor)

    at = Clock.now()

    for {k, ref} <- [{key, "t-main"}, {ikey, "t-intimate"}] do
      :ok =
        Kumbukumbu.capture(
          id,
          k,
          ref,
          at,
          [%{role: :assistant, content: "a moment", sent_at: at, actor: brain}],
          brain
        )
    end

    {:ok, id: id, actor: actor, brain: brain, key: key, ikey: ikey, at: at}
  end

  defp add(ctx, n, opts \\ []) do
    {key, ref} =
      if opts[:intimate], do: {ctx.ikey, "t-intimate"}, else: {ctx.key, "t-main"}

    attrs = %{
      session_key: key,
      anchor_ref: ref,
      line: Keyword.get(opts, :line, "moment #{n}"),
      anchor_at: Keyword.get(opts, :at, ctx.at)
    }

    {:ok, ^n} = Kumbukumbu.add_bookmark(ctx.id, attrs, ctx.brain)
    if opts[:pinned], do: :ok = Kumbukumbu.pin_bookmark(ctx.id, n, ctx.actor)
    n
  end

  defp numbers(%{rows: rows}), do: Enum.map(rows, & &1.number)

  test "pages newest first under the bound and says how many lie further back", ctx do
    size = Config.fetch!(:kumbukumbu, :page_bookmarks)
    total = size + 5
    for n <- 1..total, do: add(ctx, n)

    first = Kumbukumbu.bookmark_page(ctx.id, ctx.key, [])
    assert numbers(first) == Enum.to_list(total..(total - size + 1)//-1)
    assert first.further == 5

    last = Kumbukumbu.bookmark_page(ctx.id, ctx.key, before: List.last(first.rows).number)
    assert numbers(last) == [5, 4, 3, 2, 1]
    assert last.further == 0
  end

  test "each filter narrows, and they combine", ctx do
    :ok = Kumbukumbu.create_tag(ctx.id, "haven", ctx.actor)
    add(ctx, 1, line: "the heron at dawn", at: ~U[2026-10-01 08:00:00.000000Z])
    add(ctx, 2, line: "the kettle", at: ~U[2026-10-10 08:00:00.000000Z], pinned: true)
    add(ctx, 3, line: "the Heron again", at: ~U[2026-10-20 08:00:00.000000Z], pinned: true)
    add(ctx, 4, line: "the heron, later", at: ~U[2026-10-21 08:00:00.000000Z])
    :ok = Kumbukumbu.apply_tag(ctx.id, "haven", "bookmark", "3", ctx.actor)
    :ok = Kumbukumbu.apply_tag(ctx.id, "haven", "bookmark", "4", ctx.actor)

    page = &numbers(Kumbukumbu.bookmark_page(ctx.id, ctx.key, &1))

    assert page.(text: "HERON") == [4, 3, 1]
    assert page.(tag: "haven") == [4, 3]
    assert page.(pinned: true) == [3, 2]
    assert page.(from: ~D[2026-10-10], to: ~D[2026-10-20]) == [3, 2]
    assert page.(before: 3) == [2, 1]
    assert page.(pinned: true, tag: "haven") == [3]
    assert page.(pinned: true, text: "kettle") == [2]
    assert page.(pinned: true, text: "heron", tag: "haven") == [3]
    assert page.(pinned: false) == [4, 3, 2, 1]
  end

  test "the pins page alone, every one; the pins are the prefix's, never the index's",
       ctx do
    size = Config.fetch!(:kumbukumbu, :page_bookmarks)
    # About 33 tokens a line: the pins' half of the budget holds fewer
    # than these.
    long = String.duplicate("a pinned moment worth keeping ", 3) <> "and more words"
    pins = size + 8
    for n <- 1..pins, do: add(ctx, n, line: "#{n} " <> long, pinned: true)
    add(ctx, pins + 1, line: "not pinned")

    # The pins are in the stable prefix (kumbukumbu#45), every one, and
    # never in the ranked index.
    index = Kumbukumbu.index(ctx.id, ctx.key)
    assert Enum.all?(1..pins, &(&1 not in index.included))
    assert Enum.map(Kumbukumbu.pins(ctx.id, ctx.key), & &1.number) == Enum.to_list(1..pins)
    left = Enum.to_list(1..pins)

    first = Kumbukumbu.bookmark_page(ctx.id, ctx.key, pinned: true)
    assert numbers(first) == Enum.to_list(pins..(pins - size + 1)//-1)
    assert first.further == 8

    rest =
      Kumbukumbu.bookmark_page(ctx.id, ctx.key,
        pinned: true,
        before: List.last(first.rows).number
      )

    assert numbers(rest) == Enum.to_list(8..1//-1)
    assert Enum.all?(left, &(&1 in (numbers(first) ++ numbers(rest))))
  end

  test "the pins read alone are the pins of every bookmark read with its domain (kumbukumbu#243)",
       ctx do
    for n <- 1..6, do: add(ctx, n, pinned: rem(n, 2) == 0, intimate: n == 4)

    for key <- [ctx.key, ctx.ikey, nil] do
      alone = Kumbukumbu.pins(ctx.id, key)
      whole = Enum.filter(Memory.with_domains(ctx.id), & &1.pinned_at)
      assert Enum.map(alone, & &1.number) -- Enum.map(whole, & &1.number) == []
      assert Enum.all?(alone, & &1.pinned_at)
    end

    assert Enum.map(Kumbukumbu.pins(ctx.id, ctx.ikey), & &1.number) == [2, 4, 6]
  end

  test "the domain's line holds: a bookmark of another domain is listed only across domains",
       ctx do
    add(ctx, 1)
    add(ctx, 2, intimate: true, pinned: true)
    add(ctx, 3)

    assert numbers(Kumbukumbu.bookmark_page(ctx.id, ctx.key, [])) == [3, 1]
    assert numbers(Kumbukumbu.bookmark_page(ctx.id, ctx.key, pinned: true)) == []
    assert numbers(Kumbukumbu.bookmark_page(ctx.id, ctx.ikey, [])) == [3, 2, 1]
    assert numbers(Kumbukumbu.bookmark_page(ctx.id, ctx.ikey, pinned: true)) == [2]
    # Her deliberate cross (P23-R1 §2) lists every domain.
    assert numbers(Kumbukumbu.bookmark_page(ctx.id, ctx.key, across_domains: true)) == [3, 2, 1]
  end

  test "what is in front of every turn now: the pins, and the rest said to be ranked", ctx do
    add(ctx, 1, pinned: true)
    add(ctx, 2)
    add(ctx, 3, intimate: true)

    # Nothing has marked a bookmark: no turn has run.
    assert Enum.all?(Kumbukumbu.bookmarks(ctx.id), &is_nil(&1.last_indexed_at))

    budget = Config.fetch!(:kumbukumbu, :index_tokens)

    # Ranked against each turn's words (kumbukumbu#46): what is in front
    # of every turn is the pins; the rest are ranked turn by turn.
    assert %{listed: [1], left_out: 1, elsewhere: 1, budget: ^budget, description: text} =
             Kumbukumbu.index_now(ctx.id)

    assert text =~ "1 pin in front of every turn, in the stable prefix."
    assert text =~ "The other 1 are ranked against each turn's words"

    assert text =~
             "1 bookmark in a named domain is ranked only where the conversation is in that domain, and named as a door elsewhere."
  end
end
