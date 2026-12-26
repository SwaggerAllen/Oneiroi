defmodule Oneiroi.Kumbukumbu.PassagesTest do
  @moduledoc """
  The transcripts by meaning (kumbukumbu#49, the resident's letter
  #26): messages cut into passages and embedded once, the nearest found
  by what they say rather than their exact words, through
  transcript_search beside the phrase hits.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Kumbukumbu.RetrievalStore.Passage
  alias Oneiroi.Kumbukumbu.Search.Passages
  alias Oneiroi.Kumbukumbu.Search.PassageWorker
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.LogCopy

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: resident.id) end)

    say = fn ref, role, content ->
      at = Clock.now()
      Clock.Fake.advance(1)
      who = if role == :user, do: actor, else: brain

      :ok =
        Kumbukumbu.capture(
          resident.id,
          key,
          ref,
          at,
          [%{role: role, content: content, sent_at: at, actor: who}],
          brain
        )
    end

    {:ok, id: resident.id, key: key, actor: actor, brain: brain, say: say}
  end

  test "a long message is cut on paragraphs within the bound, and a long paragraph at it" do
    bound = Oneiroi.Config.fetch!(:kumbukumbu, :passage_chars)
    short = "One.\n\nTwo."
    assert Passages.cut(short) == ["One.", "Two."]

    long = Enum.map_join(1..6, "\n\n", fn i -> String.duplicate("w#{i} ", div(bound, 8)) end)
    parts = Passages.cut(long)
    assert length(parts) > 1
    assert Enum.all?(parts, &(byte_size(&1) <= bound))

    huge = String.duplicate("x", bound * 2 + 10)
    assert [a, b, c] = Passages.cut(huge)
    assert String.length(a) == bound and String.length(b) == bound and String.length(c) == 10
  end

  test "the worker replaces a packed index once, keeping it intact across failure", ctx do
    ctx.say.("old", :user, "One.\r\n  \r\nTwo.")
    assert {:ok, %{passages: 2}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    Scope.resident(ctx.id, fn ->
      Repo.update_all(Passage, set: [paragraph: false, text: "packed"])
    end)

    unmark(ctx.id)
    Fake.embed_fail(:transport)
    assert {:error, _} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
    assert Scope.resident(ctx.id, fn -> Enum.all?(Repo.all(Passage), &(&1.text == "packed")) end)
    Fake.clear()
    assert {:ok, %{passages: 2}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
    assert {:ok, %{passages: 0}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    assert Scope.resident(ctx.id, fn -> Enum.sort(Enum.map(Repo.all(Passage), & &1.text)) end) ==
             ["One.", "Two."]
  end

  test "each message is embedded once, and transcript_search finds a turn by what it says", ctx do
    ctx.say.("t-heron", :user, "We stood by the weir at dawn and a heron fished.")
    ctx.say.("t-taxes", :assistant, "The quarterly estimate is due on the fifteenth.")

    assert {:ok, %{messages: 2, passages: 2, more: false}} =
             Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    assert {:ok, %{messages: 0, passages: 0}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    turn = %{resident_id: ctx.id, session_key: ctx.key, turn_ref: "t-ask", resident: ctx.brain}

    # No message holds the phrase; the heron turn is nearest the meaning.
    {out, %{uses: facts}} =
      Tools.execute(
        "transcript",
        Jason.encode!(%{action: "search", q: "heron fishing at the weir"}),
        Map.merge(turn, %{slug: "lily", uses: [], reach: %{actions: []}}),
        uses: :collect
      )

    assert out =~ "By phrase:\nNo message holds that phrase."
    [_, meaning] = String.split(out, "By meaning:\n")
    assert ["Page 1, nearest first unless sorted:", first | _] = String.split(meaning, "\n")
    assert first =~ "[#{ctx.key}/t-heron] user, "
    assert first =~ "a heron fished."

    # Retrieval counts a meaning hit as it counts a phrase hit.
    assert Enum.any?(
             facts,
             &(&1.target == "transcript/#{ctx.key}/t-heron" and &1.stage == "returned")
           )

    # A phrase hit is not repeated by meaning; `by` narrows.
    both = Tools.run("transcript_search", Jason.encode!(%{q: "quarterly estimate"}), turn)
    [phrase_part, meaning_part] = String.split(both, "By meaning:\n")
    assert phrase_part =~ "t-taxes"
    refute meaning_part =~ "t-taxes"

    only = Tools.run("transcript_search", Jason.encode!(%{q: "weir", by: "phrase"}), turn)
    refute only =~ "By meaning"
    assert only =~ "t-heron"
  end

  test "new messages after a run are embedded by the next, and a batch says more waits", ctx do
    ctx.say.("t-1", :user, "first words")
    {:ok, %{messages: 1}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
    ctx.say.("t-2", :assistant, "second words")
    assert {:ok, %{messages: 1, more: false}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
  end

  defp setting(key, value) do
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:kumbukumbu, key}, value))
  end

  defp meaning(ctx, args) do
    turn = %{resident_id: ctx.id, session_key: ctx.key, turn_ref: "t-ask", resident: ctx.brain}
    Tools.run("transcript_search", Jason.encode!(Map.merge(%{by: "meaning"}, args)), turn)
  end

  defp hits(out),
    do:
      out
      |> String.split("\n")
      |> Enum.filter(
        &(String.starts_with?(&1, "[") and not String.starts_with?(&1, "[transcript search ·"))
      )

  # kumbukumbu#96 (the witness, 2026-11-21): a meaning search answers ten
  # a page while any are embedded, each with its score and where its turn
  # opens; a low rank reads as low, never as absent.
  test "ten a page, each scored and placed; the rest on the next page", ctx do
    for n <- 1..12, do: ctx.say.("t-#{n}", :user, "Unrelated note number #{n} about something.")
    {:ok, _} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    first = meaning(ctx, %{q: "a heron at the weir"})
    assert length(hits(first)) == 10

    assert Enum.all?(
             hits(first),
             &(&1 =~ ~r/score -?\d\.\d\d; transcript with action: read, from: \d+ reads on/)
           )

    assert first =~ "next_page: 2]"
    assert first =~ "page: 2.)"

    second = meaning(ctx, %{q: "a heron at the weir", page: 2})
    assert length(hits(second)) == 2
    refute second =~ "Not the end"
  end

  test "the meaning leg narrows by whose words and by days, as the phrase leg does", ctx do
    ctx.say.("t-his", :user, "His words about the garden.")
    ctx.say.("t-hers", :assistant, "Her words about the garden.")
    Clock.Fake.advance(3 * 86_400)
    ctx.say.("t-later", :assistant, "Later words about the garden.")
    {:ok, _} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    mine = meaning(ctx, %{q: "the garden", whose: "mine"})
    assert Enum.all?(hits(mine), &(&1 =~ "assistant"))
    assert mine =~ "t-hers" and mine =~ "t-later"
    refute mine =~ "t-his"

    day = Oneiroi.Sunna.today(ctx.id).day
    today = meaning(ctx, %{q: "the garden", from: day, to: day})
    assert today =~ "t-later"
    refute today =~ "t-hers"

    assert meaning(ctx, %{q: "x", whose: "everyone"}) =~ "whose is mine or theirs"
  end

  # kumbukumbu#96 (the witness: "what is the reason that we even need the
  # cap"): every part of a long message is embedded; a run is bounded by
  # parts, the first message always taken whole.
  test "a long message is embedded whole, and a run is bounded by parts", ctx do
    long =
      Enum.map_join(1..25, "\n\n", fn n ->
        "Paragraph #{n}. " <> String.duplicate("word ", 250)
      end)

    ctx.say.("t-long", :user, long)
    ctx.say.("t-short", :assistant, "A short one.")
    setting(:passage_parts, 10)

    # The long one alone, every part of it; the short one waits.
    assert {:ok, %{messages: 1, passages: 25, more: true}} =
             Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

    assert {:ok, %{messages: 1, passages: 1, more: false}} =
             Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
  end

  # kumbukumbu#131: a message marks itself embedded, and the worker reads
  # the unmarked alone, never every message against every passage.
  describe "the embedded mark" do
    test "the worker takes only the unmarked, and a refresh marks what it embedded", ctx do
      ctx.say.("t-old", :user, "Already embedded words.")
      ctx.say.("t-new", :assistant, "Words still waiting.")

      Scope.resident(ctx.id, fn ->
        ConversationStore.mark_embedded(ctx.id, turn(ctx.id, "t-old"), Clock.now())
      end)

      assert [%{turn_ref: "t-new"}] = unmarked(ctx.id)

      assert :ok = PassageWorker.run(%{})
      assert marks(ctx.id) == [{"t-old", true}, {"t-new", true}]
      # The marked one was never embedded: only the waiting one's passage.
      assert passages(ctx.id) == 1
      assert [] = unmarked(ctx.id)
      assert {:ok, %{messages: 0, passages: 0}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
    end

    test "a failed embed marks nothing, and the messages wait for the next run", ctx do
      ctx.say.("t-1", :user, "Words that wait for a working provider.")
      :ok = Fake.embed_fail(:transport)
      assert {:error, _} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
      assert marks(ctx.id) == [{"t-1", false}]
      assert passages(ctx.id) == 0

      Fake.clear()
      assert {:ok, %{messages: 1, passages: 1}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
      assert marks(ctx.id) == [{"t-1", true}]
    end

    test "empty words are never embedded nor marked; words that cut to nothing are marked", ctx do
      ctx.say.("t-empty", :user, "")
      ctx.say.("t-blank", :assistant, "\n\n  \n\n")
      ctx.say.("t-words", :user, "Real words.")

      assert {:ok, %{messages: 2, passages: 1, more: false}} =
               Kumbukumbu.refresh_passages(ctx.id, ctx.actor)

      assert marks(ctx.id) == [{"t-empty", false}, {"t-blank", true}, {"t-words", true}]
      assert {:ok, %{messages: 0}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
    end

    test "a message whose passages are already put is marked, never embedded again", ctx do
      ctx.say.("t-1", :user, "Embedded before its mark was lost.")
      {:ok, %{messages: 1}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
      # As a projection rebuilt from the log would leave it.
      unmark(ctx.id)
      :ok = Fake.embed_fail(:transport)

      # No embedding is asked for, so the failing provider is never reached.
      assert {:ok, %{messages: 0, passages: 0}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
      assert marks(ctx.id) == [{"t-1", true}]
    end

    test "the backfill marks every message whose first passage is put", ctx do
      for n <- 1..3, do: ctx.say.("t-#{n}", :user, "Words number #{n}.")
      {:ok, %{messages: 3}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
      ctx.say.("t-4", :assistant, "Never embedded.")
      unmark(ctx.id)

      # A batch of one passage at a time, so the cursor walks.
      assert Scope.platform(fn -> migration().backfill(Repo, 1) end) >= 3

      assert marks(ctx.id) == [{"t-1", true}, {"t-2", true}, {"t-3", true}, {"t-4", false}]

      # Run again, it marks nothing new.
      before = marks(ctx.id)
      Scope.platform(fn -> migration().backfill(Repo) end)
      assert marks(ctx.id) == before
    end

    test "a copy of her rows keeps the marks with the passages they came with", ctx do
      ctx.say.("t-1", :user, "Embedded and copied.")
      {:ok, %{messages: 1}} = Kumbukumbu.refresh_passages(ctx.id, ctx.actor)
      ctx.say.("t-2", :assistant, "Waiting and copied.")
      tables = ["kumbukumbu_message", "kumbukumbu_passage"]

      # A cutover's copy, table by table.
      copy = Ecto.UUID.generate()
      :ok = LogCopy.rows(ctx.id, copy, tables, %{}, {:all, copy})
      assert marks(copy) == [{"t-1", true}, {"t-2", false}]
      assert passages(copy) == 1
      assert [%{turn_ref: "t-2"}] = unmarked(copy)

      # A fork's, a row at a time.
      chunked = Ecto.UUID.generate()

      for table <- tables do
        Enum.reduce_while(Stream.cycle([nil]), nil, fn _, cursor ->
          result =
            LogCopy.table_chunk(table, ctx.id, chunked, %{}, {:all, chunked}, %{
              cursor: cursor,
              size: 1,
              landed: fn _ -> :ok end
            })

          if result["done"], do: {:halt, :ok}, else: {:cont, result["cursor"]}
        end)
      end

      assert marks(chunked) == marks(ctx.id)
      assert passages(chunked) == 1
    end
  end

  defp marks(id) do
    Scope.platform(fn ->
      Repo.all(
        from(m in Message,
          where: m.resident_id == ^id,
          order_by: m.sent_at,
          select: {m.turn_ref, not is_nil(m.embedded_at)}
        )
      )
    end)
  end

  defp unmarked(id),
    do: Scope.resident(id, fn -> ConversationStore.unembedded_messages(id, 10) end)

  defp turn(id, ref) do
    Scope.platform(fn ->
      Repo.all(from(m in Message, where: m.resident_id == ^id and m.turn_ref == ^ref))
    end)
  end

  defp unmark(id) do
    Scope.platform(fn ->
      Repo.update_all(from(m in Message, where: m.resident_id == ^id), set: [embedded_at: nil])
    end)
  end

  defp passages(id) do
    Scope.platform(fn ->
      Repo.aggregate(from(p in Passage, where: p.resident_id == ^id), :count)
    end)
  end

  defp migration do
    module = Oneiroi.Repo.Migrations.KumbukumbuMessageEmbeddedAt

    unless Code.ensure_loaded?(module),
      do:
        Code.require_file(
          "priv/repo/migrations/20261204040000_kumbukumbu_message_embedded_at.exs"
        )

    module
  end
end
