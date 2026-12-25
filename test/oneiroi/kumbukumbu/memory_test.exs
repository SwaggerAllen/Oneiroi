defmodule Oneiroi.Kumbukumbu.MemoryTest do
  @moduledoc "The memory aggregate, pure: numbers once, spans that only grow, a closed tag set, taggings as a set."
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events
  alias Oneiroi.Kumbukumbu.MemoryStream
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: Commands

  @at ~U[2026-10-29 12:00:00.000000Z]
  @resident Actor.new(:resident, "r1", "fake/model")
  @witness Actor.new(:witness, "a1")

  defp add(number, extra \\ []) do
    struct!(
      Commands.AddBookmark,
      Keyword.merge(
        [
          actor: @resident,
          at: @at,
          id: "r1",
          number: number,
          session_key: "s1",
          anchor_ref: "t1",
          anchor_at: @at,
          turns_back: 1,
          line: "the first time she said it back",
          summary: "a longer note"
        ],
        extra
      )
    )
  end

  defp fold(commands) do
    Enum.reduce(commands, %MemoryStream{}, fn c, m ->
      m |> MemoryStream.execute(c) |> List.wrap() |> Enum.reduce(m, &MemoryStream.apply(&2, &1))
    end)
  end

  test "a bookmark is added once per number; a blank or long line is refused" do
    assert %Events.BookmarkAdded{number: 1, turns_back: 1} =
             MemoryStream.execute(%MemoryStream{}, add(1))

    assert [] = MemoryStream.execute(fold([add(1)]), add(1))

    assert {:error,
            %Error{kind: :kumbukumbu_line_invalid, site: :kumbukumbu_memory_add_line_invalid}} =
             MemoryStream.execute(%MemoryStream{}, add(2, line: "   "))

    assert {:error,
            %Error{kind: :kumbukumbu_line_invalid, site: :kumbukumbu_memory_add_line_invalid}} =
             MemoryStream.execute(%MemoryStream{}, add(2, line: String.duplicate("x", 121)))

    assert {:error,
            %Error{kind: :kumbukumbu_span_not_grown, site: :kumbukumbu_memory_add_span_invalid}} =
             MemoryStream.execute(%MemoryStream{}, add(2, turns_back: 0))

    assert {:error,
            %Error{
              kind: :kumbukumbu_register_invalid,
              site: :kumbukumbu_memory_add_register_invalid
            }} = MemoryStream.execute(%MemoryStream{}, add(2, register: "mood"))

    assert %Events.BookmarkAdded{register: "praise"} =
             MemoryStream.execute(%MemoryStream{}, add(2, register: "praise"))
  end

  test "a span only grows, and a pin is a decision made once" do
    m = fold([add(1)])

    extend = %Commands.ExtendBookmark{
      actor: @resident,
      at: @at,
      id: "r1",
      number: 1,
      turns_back: 3
    }

    assert %Events.BookmarkExtended{turns_back: 3} = MemoryStream.execute(m, extend)
    m = fold([add(1), extend])

    assert {:error,
            %Error{
              kind: :kumbukumbu_span_not_grown,
              site: :kumbukumbu_memory_extend_span_not_grown
            }} = MemoryStream.execute(m, %{extend | turns_back: 2})

    assert {:error,
            %Error{
              kind: :kumbukumbu_no_such_bookmark,
              site: :kumbukumbu_memory_extend_bookmark_absent
            }} = MemoryStream.execute(m, %{extend | number: 9})

    pin = %Commands.PinBookmark{actor: @witness, at: @at, id: "r1", number: 1}
    assert %Events.BookmarkPinned{number: 1, actor: @witness} = MemoryStream.execute(m, pin)
    assert [] = MemoryStream.execute(fold([add(1), pin]), pin)

    unpin = %Commands.UnpinBookmark{actor: @witness, at: @at, id: "r1", number: 1}
    assert [] = MemoryStream.execute(m, unpin)
    assert %Events.BookmarkUnpinned{} = MemoryStream.execute(fold([add(1), pin]), unpin)
  end

  test "a proposal is accepted by a bookmark that names it, and records who proposed" do
    propose = %Commands.ProposeBookmark{
      actor: @witness,
      at: @at,
      note: "you lit up here",
      id: "r1",
      ref: "p1",
      session_key: "s1",
      anchor_ref: "t1",
      line: "a suggested line"
    }

    assert %Events.BookmarkProposed{ref: "p1"} = MemoryStream.execute(%MemoryStream{}, propose)
    m = fold([propose])

    assert %Events.BookmarkAdded{proposal_ref: "p1", proposed_by: %{kind: "witness", id: "a1"}} =
             MemoryStream.execute(m, add(1, proposal_ref: "p1"))

    assert {:error,
            %Error{
              kind: :kumbukumbu_no_such_proposal,
              site: :kumbukumbu_memory_add_proposal_absent
            }} = MemoryStream.execute(m, add(1, proposal_ref: "nope"))

    accepted = fold([propose, add(1, proposal_ref: "p1")])

    assert {:error,
            %Error{
              kind: :kumbukumbu_no_such_proposal,
              site: :kumbukumbu_memory_add_proposal_absent
            }} = MemoryStream.execute(accepted, add(2, proposal_ref: "p1"))

    decline = %Commands.DeclineBookmarkProposal{
      actor: @resident,
      at: @at,
      note: "no",
      id: "r1",
      ref: "p1"
    }

    assert %Events.BookmarkProposalDeclined{} = MemoryStream.execute(m, decline)

    assert {:error,
            %Error{
              kind: :kumbukumbu_no_such_proposal,
              site: :kumbukumbu_memory_decline_proposal_absent
            }} = MemoryStream.execute(accepted, decline)
  end

  test "the tag set is closed: proposed, approved or created, retired; slugs only" do
    propose = %Commands.ProposeTag{
      actor: @resident,
      at: @at,
      note: "why",
      id: "r1",
      slug: "haven"
    }

    assert %Events.TagProposed{slug: "haven"} = MemoryStream.execute(%MemoryStream{}, propose)

    assert {:error,
            %Error{
              kind: :kumbukumbu_slug_invalid,
              site: :kumbukumbu_memory_propose_tag_slug_invalid
            }} = MemoryStream.execute(%MemoryStream{}, %{propose | slug: "Not A Slug"})

    proposed = fold([propose])
    assert [] = MemoryStream.execute(proposed, propose)

    approve = %Commands.ApproveTag{actor: @witness, at: @at, note: "yes", id: "r1", slug: "haven"}

    assert {:error,
            %Error{
              kind: :kumbukumbu_no_such_proposal,
              site: :kumbukumbu_memory_approve_tag_proposal_absent
            }} = MemoryStream.execute(%MemoryStream{}, approve)

    assert %Events.TagApproved{} = MemoryStream.execute(proposed, approve)
    active = fold([propose, approve])

    assert {:error,
            %Error{kind: :kumbukumbu_tag_exists, site: :kumbukumbu_memory_propose_tag_exists}} =
             MemoryStream.execute(active, propose)

    create = %Commands.CreateTag{actor: @witness, at: @at, id: "r1", slug: "haven"}
    assert [] = MemoryStream.execute(active, create)

    assert {:error,
            %Error{kind: :kumbukumbu_tag_exists, site: :kumbukumbu_memory_create_tag_proposed}} =
             MemoryStream.execute(proposed, create)

    assert %Events.TagCreated{} = MemoryStream.execute(%MemoryStream{}, create)

    retire = %Commands.RetireTag{actor: @witness, at: @at, id: "r1", slug: "haven"}
    assert %Events.TagRetired{} = MemoryStream.execute(active, retire)

    assert {:error,
            %Error{kind: :kumbukumbu_no_such_tag, site: :kumbukumbu_memory_retire_tag_absent}} =
             MemoryStream.execute(proposed, retire)

    reject = %Commands.RejectTag{actor: @witness, at: @at, note: "no", id: "r1", slug: "haven"}
    assert %Events.TagRejected{} = MemoryStream.execute(proposed, reject)
    assert %Events.TagProposed{} = MemoryStream.execute(fold([propose, reject]), propose)
  end

  test "a tagging needs an active tag and a known target kind, and is a set" do
    create = %Commands.CreateTag{actor: @witness, at: @at, id: "r1", slug: "haven"}
    m = fold([create, add(1)])

    apply_tag = %Commands.ApplyTag{
      actor: @resident,
      at: @at,
      id: "r1",
      slug: "haven",
      target_kind: "bookmark",
      target_id: "1"
    }

    assert %Events.TagApplied{target_id: "1"} = MemoryStream.execute(m, apply_tag)
    assert [] = MemoryStream.execute(fold([create, add(1), apply_tag]), apply_tag)

    assert {:error,
            %Error{
              kind: :kumbukumbu_tag_not_active,
              site: :kumbukumbu_memory_apply_tag_not_active
            }} = MemoryStream.execute(m, %{apply_tag | slug: "other"})

    assert {:error,
            %Error{
              kind: :kumbukumbu_target_invalid,
              site: :kumbukumbu_memory_apply_target_kind_invalid
            }} = MemoryStream.execute(m, %{apply_tag | target_kind: "planet"})

    assert {:error,
            %Error{
              kind: :kumbukumbu_target_invalid,
              site: :kumbukumbu_memory_apply_target_bookmark_absent
            }} = MemoryStream.execute(m, %{apply_tag | target_id: "7"})

    retired =
      fold([
        create,
        add(1),
        apply_tag,
        %Commands.RetireTag{actor: @witness, at: @at, id: "r1", slug: "haven"}
      ])

    assert {:error,
            %Error{
              kind: :kumbukumbu_tag_not_active,
              site: :kumbukumbu_memory_apply_tag_not_active
            }} = MemoryStream.execute(retired, %{apply_tag | target_id: "2"})

    remove = %Commands.RemoveTagging{
      actor: @resident,
      at: @at,
      id: "r1",
      slug: "haven",
      target_kind: "bookmark",
      target_id: "1"
    }

    assert [] = MemoryStream.execute(m, remove)

    assert %Events.TaggingRemoved{} =
             MemoryStream.execute(fold([create, add(1), apply_tag]), remove)
  end

  test "a pin names the soul line it evidences; the same pin again is nothing, a different line is a new pin, and unpinning clears it" do
    m = fold([add(1)])
    pin = %Commands.PinBookmark{actor: @witness, at: @at, id: "r1", number: 1, evidences: 3}
    assert %Events.BookmarkPinned{number: 1, evidences: 3} = MemoryStream.execute(m, pin)

    assert {:error,
            %Error{
              kind: :kumbukumbu_evidence_invalid,
              site: :kumbukumbu_memory_pin_evidence_invalid
            }} = MemoryStream.execute(m, %{pin | evidences: 0})

    assert {:error,
            %Error{
              kind: :kumbukumbu_evidence_invalid,
              site: :kumbukumbu_memory_pin_evidence_invalid
            }} = MemoryStream.execute(m, %{pin | evidences: "3"})

    assert {:error,
            %Error{
              kind: :kumbukumbu_no_such_bookmark,
              site: :kumbukumbu_memory_pin_bookmark_absent
            }} = MemoryStream.execute(m, %{pin | number: 2})

    pinned = fold([add(1), pin])
    assert [] = MemoryStream.execute(pinned, pin)

    assert %Events.BookmarkPinned{evidences: 4} =
             MemoryStream.execute(pinned, %{pin | evidences: 4})

    assert %Events.BookmarkPinned{evidences: nil} =
             MemoryStream.execute(pinned, %{pin | evidences: nil})

    unpin = %Commands.UnpinBookmark{actor: @witness, at: @at, id: "r1", number: 1}
    assert %{bookmarks: %{1 => %{pinned: false, evidences: nil}}} = fold([add(1), pin, unpin])
  end
end
