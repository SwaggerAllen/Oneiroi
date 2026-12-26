defmodule OneiroiWeb.TraversalsTest do
  @moduledoc """
  The witness reads a turn's traversal runs back (kumbukumbu#155,
  brain#178, screen:next-chat "On her replies"): default context's run
  beside the index, each run she wrote in the turn, under his read
  rights (kumbukumbu/traversal#3), a private session's turn absent.
  """
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Nisaba.Provider.Fake, as: Model

  setup do
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)
    resident = Fixtures.resident!(account)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Gaia.store_key(account.id, "sk-or-test", witness)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, witness)
    on_exit(fn -> Model.clear(for: resident.id) end)

    {:ok,
     conn: login(account),
     account: account,
     witness: witness,
     id: resident.id,
     key: key,
     brain: brain}
  end

  defp capture(ctx, key, ref, text, opts \\ []) do
    at = Clock.now()
    Clock.Fake.advance(1)
    msg = %{role: :assistant, content: text, sent_at: at, actor: ctx.brain}
    :ok = Kumbukumbu.capture(ctx.id, key, ref, at, [msg], ctx.brain, opts)
  end

  defp bookmark(ctx, key, ref, line, back) do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: key, anchor_ref: ref, line: line, summary: line, turns_back: back},
        ctx.brain
      )

    n
  end

  test "his readback of a turn's runs: default context's and hers, a private turn absent, counts his",
       ctx do
    slug = Traversal.slug(ctx.id)
    for ref <- ~w(t1 t2), do: capture(ctx, ctx.key, ref, "words of #{ref}")

    {:ok, pkey} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.brain,
        private: true
      )

    capture(ctx, pkey, "p1", "private words")
    shared = bookmark(ctx, ctx.key, "t2", "two shared turns", 2)
    private = bookmark(ctx, pkey, "p1", "alone", 1)

    Model.reply("Yes.", for: ctx.id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(ctx.id, ctx.key, "the shared turns", ctx.witness)

    turn = %{resident_id: ctx.id, session_key: ctx.key, turn_ref: ref, resident: ctx.brain}

    _ =
      Oneiroi.Brain.Bookmarks.Traversal.call(
        "memory_traverse",
        %{
          "expression" =>
            "[#{slug}:bookmark/#{shared}, #{slug}:bookmark/#{private}] | #{slug}:transcript/**"
        },
        turn
      )

    body =
      ctx.conn |> get("/v1/residents/#{ctx.id}/turns/#{ref}/traversals") |> json_response(200)

    origins = Enum.map(body["runs"], & &1["origin"])
    assert "tool" in origins

    run = Enum.find(body["runs"], &(&1["origin"] == "tool"))
    [hop] = run["hops"]
    cits = Enum.map(hop["items"], & &1["citation"])
    assert length(cits) == 2
    refute Enum.any?(cits, &String.contains?(&1, pkey))
    # Her record reaches the private turn too; his count leaves it out,
    # and keeps what he can open (the turns and any connection between
    # the two bookmarks the turn's index taught).
    [row] = Enum.filter(Traversal.on_turn(ctx.id, ref), &(&1.origin == "tool"))
    assert run["reached"] == Traversal.her_view(row).reached - 1
    assert Enum.all?(hop["items"], &(&1["private"] == false))
  end

  defp traverse(ctx, key, ref) do
    slug = Traversal.slug(ctx.id)
    turn = %{resident_id: ctx.id, session_key: key, turn_ref: ref, resident: ctx.brain}

    out =
      Oneiroi.Brain.Bookmarks.Traversal.call(
        "memory_traverse",
        %{"expression" => "#{slug}:bookmark/1"},
        turn
      )

    assert [_run] = Traversal.on_turn(ctx.id, ref)
    out
  end

  defp runs(ctx, ref),
    do: ctx.conn |> get("/v1/residents/#{ctx.id}/turns/#{ref}/traversals") |> json_response(200)

  test "a run on a turn of her unshared private session answers him no runs, as a turn with none does",
       ctx do
    {:ok, pkey} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.brain,
        private: true
      )

    capture(ctx, pkey, "p1", "private words")
    _ = bookmark(ctx, pkey, "p1", "alone", 1)
    _ = traverse(ctx, pkey, "p1")

    assert runs(ctx, "p1") == runs(ctx, "no-such-turn")
    assert runs(ctx, "p1") == %{"runs" => []}
  end

  test "a run on a sealed turn answers him no runs", ctx do
    capture(ctx, ctx.key, "s1", "a sealed answer", sealed: ["resident:#{ctx.id}"])
    _ = bookmark(ctx, ctx.key, "s1", "sealed", 1)
    _ = traverse(ctx, ctx.key, "s1")

    assert runs(ctx, "s1") == %{"runs" => []}

    # A turn he can open still answers its run.
    capture(ctx, ctx.key, "t1", "open words")
    _ = traverse(ctx, ctx.key, "t1")
    assert [_] = runs(ctx, "t1")["runs"]
  end
end
