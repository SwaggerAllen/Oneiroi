defmodule Oneiroi.Brain.TagApplyKindsTest do
  @moduledoc """
  `tag_apply` reaches every taggable kind of the kind table (brain#150,
  kumbukumbu#127): her journal rows, documents, scene days, positions
  among them, checked through the records port as the memory route
  checks them; each refusal names its check (the kind, the record, whose
  it is); and a tagging of a new kind reads back by target and by tag.
  Synthetic residents only.
  """
  # the async suite is off (2026-12-02)
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks.Bookmarks
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref.Kinds
  alias Oneiroi.Seshat

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    him = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, him)
    :ok = Kumbukumbu.create_tag(resident.id, "kept", him)
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(resident.id)

    turn = %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: brain
    }

    {:ok, id: resident.id, witness: witness, brain: brain, key: key, slug: slug, turn: turn}
  end

  defp tag(ctx, kind, target),
    do:
      Tools.run(
        "tag_apply",
        Jason.encode!(%{slug: "kept", target_kind: kind, target_id: target}),
        ctx.turn
      )

  test "the definition offers the table's taggable kinds, all eleven" do
    %{params: %{target_kind: %{enum: enum}}} =
      Enum.find(Bookmarks.specs(), &(&1.name == "tag_apply"))

    assert enum == Kinds.taggable()
    assert length(enum) == 11
  end

  test "a journal row, a day, a document, a scene day and a position are tagged, and read back",
       ctx do
    {:ok, 1} =
      Eunomia.take_position(
        ctx.id,
        "Bread needs time.",
        %{session_key: ctx.key, turn_ref: "t1"},
        ctx.brain
      )

    {:ok, %{day: day, number: n}} =
      Seshat.journal_add(ctx.id, "2026-10-26", "note", "The oven runs hot.", ctx.brain)

    {:ok, _} = Seshat.write(ctx.id, "writing/bread.md", "# Bread\n\nIt needs time.", ctx.brain)

    {:ok, _} =
      Seshat.scene_write(
        ctx.id,
        %{
          "day" => "2026-10-26",
          "title" => "The kitchen",
          "from_turn" => "t1",
          "to_turn" => "t2",
          "summary" => "The oven, as it went.",
          "register" => "his"
        },
        ctx.brain
      )

    assert tag(ctx, "position", "1") == "Done."
    assert tag(ctx, "journal", "#{day}/#{n}") == "Done."
    assert tag(ctx, "journal", day) == "Done."
    assert tag(ctx, "document", "writing/bread.md") == "Done."
    assert tag(ctx, "document", "scenes/2026-10-26.md") == "Done."

    # Her citation names the same records.
    assert tag(ctx, "document", "#{ctx.slug}:writing/bread") == "Done."
    assert tag(ctx, "position", "#{ctx.slug}:position/1") == "Done."

    assert [%{tag: "kept"}] = Kumbukumbu.taggings(ctx.id, "journal", "#{day}/#{n}")
    assert [%{tag: "kept"}] = Kumbukumbu.taggings(ctx.id, "document", "scenes/2026-10-26.md")

    assert [
             {"document", "scenes/2026-10-26.md"},
             {"document", "writing/bread.md"},
             {"journal", day},
             {"journal", "#{day}/#{n}"},
             {"position", "1"}
           ] ==
             ctx.id
             |> Kumbukumbu.tagged("kept")
             |> Enum.map(&{&1.target_kind, &1.target_id})
             |> Enum.sort()
  end

  test "each refusal names its check: the kind, the record, whose it is", ctx do
    # The kind: one the table lets no tag reach.
    assert tag(ctx, "letter", "1") =~ "Not done: letter is not a kind a tag reaches."
    assert tag(ctx, nil, "1") =~ "Not done: target_kind is missing."

    # The record: absent, through the records port and memory's own.
    assert tag(ctx, "position", "9") =~
             "Not done: you have no position 9. A position is named by its number"

    assert tag(ctx, "journal", "2026-10-26/9") =~ "you have no journal 2026-10-26/9"
    assert tag(ctx, "document", "writing/none.md") =~ "you have no document writing/none.md"
    assert tag(ctx, "bookmark", "7") =~ "you have no bookmark 7"

    # Whose: another resident's citation, a house's, a succession's.
    assert tag(ctx, "position", "someone-else:position/1") =~
             "Not done: someone-else:position/1 is not yours: it cites someone-else's record"

    assert tag(ctx, "document", "house/strut:doc/notes.md") =~
             "Not done: house/strut:doc/notes.md is not yours"

    assert tag(ctx, "document", "succession/lily-1:doc/c0.md") =~ "is not yours"

    # A citation of another kind than the one named.
    assert tag(ctx, "seed", "#{ctx.slug}:position/1") =~ "cites a position, not a seed"

    assert [] = Kumbukumbu.tagged(ctx.id, "kept")
  end
end
