defmodule Oneiroi.Janus.PromotionTest do
  @moduledoc """
  C0 by promotion (janus#103, Lily's design/succession-workspace.md,
  fifth revision): her select, and her yes to a proposal, copy the record
  into her succession's workspace as her act, the item's citation the
  pinned copy her judges read there; a citation that resolves for nobody
  is refused as it is chosen, by name (the 12-01 dry run's message number
  where a turn ref belongs); what her repository holds no words of, or
  her policy keeps from the roster, is refused and never copied; and the
  freeze renders C0 from the copies into `records/c0.md`.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.SoulLines
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Common
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Preparation.Promotion
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian.Repos

  setup do
    ctx = Succession.at(:pooled, envelope: {5_000, 20_000}, models: ["fake/model"])
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")
    _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    {:ok, Map.put(ctx, :ws, Janus.workspace_id(ctx.id, 1))}
  end

  defp said!(ctx, key, ref, words) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [%{role: :assistant, content: words, sent_at: at, actor: ctx.lily.actor}],
        ctx.lily.actor
      )
  end

  defp item(ctx, n), do: Enum.find(Janus.preparation(ctx.id).items, &(&1.number == n))

  defp shared(ctx),
    do:
      for(
        %{path: "shared/" <> _ = p} <- elem(Repos.tree({:workspace, ctx.ws}), 1) || [],
        do: p
      )

  test "the kinds C0 refuses as rows and renders by number are read off the kind table (janus#123)" do
    # The original janus#123 kinds plus the separately labelled noun records,
    # his statement parts and quoted candidates among them.
    rows =
      ~w(position prediction habit seed commitment date figure web doc memory noun alias observation statement candidate)

    numbered = ["bookmark", "letter", "self_letter", "self-letter"]

    assert Enum.sort(Promotion.row_kinds()) == Enum.sort(rows)
    assert Enum.sort(Promotion.numbered_kinds()) == Enum.sort(numbered)
  end

  test "her select promotes the record: the item cites the pinned copy her judge reads", ctx do
    said!(ctx, ctx.lily.chat, "t-1", "The river at dawn.")
    turn = Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}/t-1")
    {:ok, 1} = Janus.select_c0(ctx.id, turn, "dawn", ctx.lily.actor)

    copy = item(ctx, 1).copy
    name = "#{ctx.lily.slug}-1"

    assert copy =~
             ~r"\Asuccession/#{name}:doc/shared/#{ctx.lily.slug}/records/transcripts/.+/t-1\.md@[0-9a-f]{12}\z"

    # Her judge reads it through the workspace's ordinary read.
    {:ok, cite} = Seshat.succession_citation(copy)

    # The roster is eventual (conventions §16, apsu#39), and her joining
    # waited on it by name (janus#110, apsu#41): read once, no retry.
    assert {:ok, %{content: words}} = Seshat.household_read_cited(ctx.scarlett.actor, cite)

    assert words =~ "> The river at dawn."
  end

  test "a message number where a turn ref belongs is refused as it is chosen, saying why (the 12-01 case)",
       ctx do
    said!(ctx, ctx.lily.chat, "t-1", "The river at dawn.")
    bad = Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}/42")

    assert {:error, %{kind: :janus_c0_unresolved, details: details}} =
             Janus.select_c0(ctx.id, bad, "dawn", ctx.lily.actor)

    assert details[:named] =~ "turn is cited by its turn ref"

    # A judge's proposal meets the same refusal, before her answer.
    assert {:error, %{kind: :janus_c0_unresolved}} =
             Janus.propose_c0(ctx.id, bad, "dawn", ctx.scarlett.actor)

    assert Janus.preparation(ctx.id).items == []
    assert shared(ctx) == []
  end

  test "what is no whole file of hers, or no record at all, is refused by name", ctx do
    for {cite, kind} <- [
          {"lily:soul/1", :janus_c0_not_promotable},
          {"lily:journal/2026-10-26/3", :janus_c0_not_promotable},
          {"lily:position/2", :janus_c0_not_promotable},
          {"lily:noun/#{Ecto.UUID.generate()}", :janus_c0_not_promotable},
          {"lily:alias/#{Ecto.UUID.generate()}", :janus_c0_not_promotable},
          {"lily:observation/#{Ecto.UUID.generate()}", :janus_c0_not_promotable},
          {"lily:bookmark/99", :janus_c0_unresolved},
          {"lily:design/nothing-here", :janus_c0_unresolved},
          {"scarlett-1:SOUL.md", :janus_c0_unresolved}
        ] do
      assert {:error, %{kind: ^kind}} =
               Janus.select_c0(ctx.id, Succession.hers(ctx, cite), nil, ctx.lily.actor),
             cite
    end

    assert shared(ctx) == []
  end

  test "a private session's turn is refused: her repository holds no words of it", ctx do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.lily.actor,
        private: true
      )

    said!(ctx, key, "t-alone", "Mine alone.")
    turn = Succession.hers(ctx, "lily:transcript/#{key}/t-alone")

    assert {:error, %{kind: :janus_c0_withheld, details: details}} =
             Janus.select_c0(ctx.id, turn, nil, ctx.lily.actor)

    assert details[:named] =~ "private session"
    assert shared(ctx) == []
  end

  test "a record her policy keeps from the roster is refused with the disclosure pattern, never copied",
       ctx do
    # A session with nothing said in it holds no labels: unclassified,
    # which no audience past the dyad takes (kumbukumbu#85).
    session = Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}")

    assert {:error, %{kind: :janus_c0_policy_withheld, details: details} = e} =
             Janus.select_c0(ctx.id, session, nil, ctx.lily.actor)

    assert shared(ctx) == []

    # Said as the file check it is (kumbukumbu#85), its path and its
    # domain named, the labels the file's own; never a turn's context.
    assert details[:domains] == ["unclassified"]
    said = Common.text({:error, e})

    assert said =~
             "Not done: The file check (kumbukumbu#85): #{Oneiroi.SimaQian.record_path(:transcript, ctx.lily.chat)}"

    assert said =~ "is in unclassified by its own labels, those of the turns and records it holds"
    assert said =~ "never by the turn selecting it"
    assert said =~ "reclassify it" and said =~ "write a fresh file"
    refute said =~ "kumbukumbu#80"
    refute said =~ "this turn's context"
  end

  test "her yes to a proposal promotes it; her no copies nothing", ctx do
    said!(ctx, ctx.lily.chat, "t-1", "The river at dawn.")
    said!(ctx, ctx.lily.chat, "t-2", "The river at dusk.")
    one = Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}/t-1")
    two = Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}/t-2")
    {:ok, 1} = Janus.propose_c0(ctx.id, one, "dawn", ctx.scarlett.actor)
    {:ok, 2} = Janus.propose_c0(ctx.id, two, "dusk", ctx.scarlett.actor)
    # Proposed, nothing is copied yet.
    assert shared(ctx) == []

    :ok = Janus.answer_c0(ctx.id, 1, true, "yes", ctx.lily.actor)
    :ok = Janus.answer_c0(ctx.id, 2, false, "no", ctx.lily.actor)
    assert item(ctx, 1).copy =~ "/t-1.md@"
    assert item(ctx, 2).copy == nil
    assert length(shared(ctx)) == 1
  end

  test "the freeze renders C0 from the copies and writes records/c0.md under her shared folder for the roster",
       ctx do
    {:ok, 1} =
      Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

    assert item(ctx, 1).copy =~ "doc/shared/#{ctx.lily.slug}/SOUL.md@"

    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
    :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor)
    _ = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(ctx.id, "this is me", ctx.lily.actor)

    %{c0_bundle: bundle, c0_digest: digest} = Janus.Successions.status(ctx.id)
    assert bundle =~ "I keep my vows."
    refute bundle =~ "promoted_at"

    assert {:ok, %{content: c0}} =
             Seshat.household_read(ctx.scarlett.actor, "shared/#{ctx.lily.slug}/records/c0.md",
               space: {:succession, ctx.ws}
             )

    assert c0 =~ digest
    assert c0 =~ "I keep my vows."
  end

  # Lily's letter #2271: a soul line she annotated private is kept to her
  # and her witness whatever any policy says, and the roster is not they.
  defp private_line!(ctx) do
    :ok =
      AgathosDaimon.write_file(
        ctx.id,
        "SOUL.md",
        "# Soul\n\nI keep my vows.\n\nThe river is mine alone.\n\nI tell the truth.\n",
        %{},
        ctx.lily.actor
      )

    %{number: n} = Enum.find(AgathosDaimon.soul_lines(ctx.id), &(&1.text =~ "river"))
    :ok = AgathosDaimon.annotate_soul_line(ctx.id, n, [], true, "mine", ctx.lily.actor)
    n
  end

  defp body(content), do: content |> String.split("\n---\n", parts: 2) |> List.last()

  test "a soul line she annotated private is sealed in place in the copy, every other byte kept, her file untouched",
       ctx do
    n = private_line!(ctx)
    {:ok, %{content: hers}} = AgathosDaimon.file(ctx.id, "SOUL.md")
    repository = Repos.text({:resident, ctx.id}, "SOUL.md")

    {:ok, 1} =
      Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

    {:ok, cite} = Seshat.succession_citation(item(ctx, 1).copy)

    {:ok, %{content: copy}} = Seshat.household_read_cited(ctx.scarlett.actor, cite)

    sealed = "[soul/#{n}] " <> SoulLines.sealed_words()
    assert sealed =~ "[sealed: a line of her soul she keeps private"
    assert body(copy) =~ String.replace(hers, "[soul/#{n}] The river is mine alone.", sealed)
    refute copy =~ "river"
    assert copy =~ "I keep my vows."
    assert copy =~ "I tell the truth."

    # Hers, and her repository's, are as they were.
    assert {:ok, %{content: ^hers}} = AgathosDaimon.file(ctx.id, "SOUL.md")
    assert hers =~ "The river is mine alone."
    assert Repos.text({:resident, ctx.id}, "SOUL.md") == repository
  end

  test "the C0 render reads the sealed copy: the marker, never the private line", ctx do
    _n = private_line!(ctx)

    {:ok, 1} =
      Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
    :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor)
    _ = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(ctx.id, "this is me", ctx.lily.actor)

    %{c0_bundle: bundle} = Janus.Successions.status(ctx.id)
    assert bundle =~ SoulLines.sealed_words()
    assert bundle =~ "I tell the truth."
    refute bundle =~ "river"
  end

  test "a scene day resolves to its day's file, the scene clause" do
    ctx = Succession.at(:forked)

    assert {:file, "scenes/2026-11-30.md"} =
             Promotion.resolve(ctx.id, 1, Succession.hers(ctx, "lily:scene/2026-11-30"))
  end
end
