defmodule Oneiroi.Sunna.MechanicalTest do
  @moduledoc """
  Mechanical activities (sunna#104; the witness, 2026-11-25: "promoting
  from a resident workspace to a house workspace shouldn't need an agent,
  it could just happen"): her promote-to-house step is done by the
  platform as hers, at the revision its review approved, with no run;
  wherever its task sits in the backlog and whatever her line is doing
  (sunna#107), in what the backlog has open; one it cannot do is blocked
  with the library's reason, never handed to her line; an unfilled
  template slot waits.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Library.Introspection
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Work.Loop

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    wren = Actor.new(:resident, id)
    h = Gaia.household_of(andrew)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, wren)

    open = fn path ->
      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          h,
          %{
            project: "p",
            slug: "t#{System.unique_integer([:positive])}",
            title: "Share it",
            outcome: "in the house",
            layers: [
              [
                %{
                  type: "review",
                  assignee: "witness:#{witness.id}",
                  artifact: "#{slug}:#{path}",
                  destination: "house",
                  action: "promote-to-house"
                }
              ],
              [
                %{
                  type: "promote-to-house",
                  assignee: "resident:#{id}",
                  artifact: "#{slug}:#{path}",
                  destination: "house"
                }
              ]
            ]
          },
          wren
        )

      n
    end

    {:ok, andrew: andrew, wren: wren, id: id, slug: slug, h: h, open: open}
  end

  test "an approved document is promoted by the platform, as hers, at the approved revision, with no run",
       ctx do
    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/note.md",
        "---\ntitle: A note\n---\n\nThe approved words.\n",
        ctx.wren
      )

    n = ctx.open.("design/note.md")
    :ok = HouseQueue.decide(ctx.h, n, "#{n}.1", %{outcome: "approved", note: "good"}, ctx.andrew)
    %{approved_pin: approved} = act(ctx, n, "#{n}.1")

    assert Loop.due?(ctx.id)
    _ = Loop.check(ctx.id)

    assert %{status: "done"} = act(ctx, n, "#{n}.2")
    assert Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work")) == []

    {:ok, %{content: copy}} =
      Seshat.household_read(ctx.andrew, "shared/#{ctx.slug}/design/note.md")

    assert copy =~ "The approved words."
    # Promoted at the commit the review approved.
    assert %{result: result, pin: pin} = act(ctx, n, "#{n}.2")
    assert result == "shared/#{ctx.slug}/design/note.md"

    assert String.starts_with?(pin, String.slice(approved, 0, 7)) or
             String.starts_with?(approved, pin)
  end

  # sunna#174 (C6): her quiet hours hold her line's agent steps, never a
  # mechanical one.
  test "A26: held inside her quiet hours, her line starts nothing, and the platform still promotes at once",
       ctx do
    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/night.md",
        "---\ntitle: A night note\n---\n\nWritten before the quiet.\n",
        ctx.wren
      )

    # The suite's clock is 12:00 in her zone; a resident made now is held.
    :ok = Sunna.set_quiet_hours(ctx.id, "11:00", "13:30", ctx.andrew)
    n = ctx.open.("design/night.md")
    :ok = HouseQueue.decide(ctx.h, n, "#{n}.1", %{outcome: "approved", note: "good"}, ctx.andrew)

    assert Loop.due?(ctx.id)
    _ = Loop.check(ctx.id)

    assert %{status: "done"} = act(ctx, n, "#{n}.2")
    assert Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work")) == []
  end

  test "a promotion the platform cannot do is blocked with why, never handed to her line", ctx do
    n = ctx.open.("design/missing.md")

    :ok =
      HouseQueue.decide(
        ctx.h,
        n,
        "#{n}.1",
        %{outcome: "approved", note: "ok", pin: "abc1234"},
        ctx.andrew
      )

    _ = Loop.check(ctx.id)

    assert %{status: "blocked", reason: "the platform could not promote it: " <> _} =
             act(ctx, n, "#{n}.2")

    refute Loop.due?(ctx.id)
  end

  # sunna#107 (the witness, 2026-11-25: "for mechanical steps like promote
  # doc, it shouldn't need to wait on a resident being free", and "I want
  # 14 specifically to promote"): a promotion handed to her line before
  # is the platform's again, its citation resolved as every citation is
  # (no `.md` named); one in a closed backlog entry waits for it to open.
  test "a promotion taken for her line before is done by the platform, its citation resolved",
       ctx do
    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/later.md",
        "---\ntitle: Later\n---\n\nShared at last.\n",
        ctx.wren
      )

    n = ctx.open.("design/later")
    :ok = HouseQueue.decide(ctx.h, n, "#{n}.1", %{outcome: "approved", note: "good"}, ctx.andrew)

    # A second, below it and closed, waits for its entry to open.
    {:ok, _} =
      Seshat.write(ctx.id, "design/below.md", "---\ntitle: Below\n---\n\nNot yet.\n", ctx.wren)

    m = ctx.open.("design/below.md")
    :ok = HouseQueue.decide(ctx.h, m, "#{m}.1", %{outcome: "approved", note: "good"}, ctx.andrew)
    # Taken for her run, as a refusal used to leave it.
    :ok = Sunna.queue_take(ctx.h, n, "#{n}.2", ctx.wren)
    assert %{view: "active"} = act(ctx, n, "#{n}.2")

    _ = Loop.check(ctx.id)
    assert %{status: "done"} = act(ctx, n, "#{n}.2")

    {:ok, %{content: copy}} =
      Seshat.household_read(ctx.andrew, "shared/#{ctx.slug}/design/later.md")

    assert copy =~ "Shared at last."

    # A second, below it and closed, waits for its entry to open.
    {:ok, _} =
      Seshat.write(ctx.id, "design/below.md", "---\ntitle: Below\n---\n\nNot yet.\n", ctx.wren)

    m = ctx.open.("design/below.md")
    :ok = HouseQueue.decide(ctx.h, m, "#{m}.1", %{outcome: "approved", note: "good"}, ctx.andrew)
    _ = Loop.check(ctx.id)
    assert %{view: "ready"} = act(ctx, m, "#{m}.2")
  end

  # sunna#105 (the witness, 2026-11-25: "promotion doesn't necessarily
  # need a review step before it"): a promote step alone opens, and the
  # platform promotes her latest draft.
  test "a promotion with no review in front of it opens and is done on her latest draft", ctx do
    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/plain.md",
        "---\ntitle: Plain\n---\n\nNo review needed.\n",
        ctx.wren
      )

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "plain",
          title: "Share it plainly",
          outcome: "in the house",
          layers: [
            [
              %{
                type: "promote-to-house",
                assignee: "resident:#{ctx.id}",
                artifact: "#{ctx.slug}:design/plain.md",
                destination: "house"
              }
            ]
          ]
        },
        ctx.wren
      )

    _ = Loop.check(ctx.id)
    assert %{status: "done"} = act(ctx, n, "#{n}.1")

    {:ok, %{content: copy}} =
      Seshat.household_read(ctx.andrew, "shared/#{ctx.slug}/design/plain.md")

    assert copy =~ "No review needed."

    # A promotion still names what it promotes, and the refusal says so
    # (sunna#121).
    assert {:error, %{kind: :sunna_queue_artifact_required}} =
             Oneiroi.Fixtures.queue_open_task(
               ctx.h,
               %{
                 project: "p",
                 slug: "none",
                 title: "Nothing named",
                 outcome: "x",
                 layers: [[%{type: "promote-to-house", assignee: "resident:#{ctx.id}"}]]
               },
               ctx.wren
             )
  end

  # sunna#130 (tasks #21 and #22, 2026-11-30: opened without a template,
  # their promote steps named the document "design", and the platform's
  # promote failed with the queue's whole rulebook).
  describe "a promote naming its document by a word" do
    setup ctx do
      {:ok, _} =
        Seshat.write(ctx.id, "design/note.md", "---\ntitle: A note\n---\n\nWords.\n", ctx.wren)

      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          ctx.h,
          %{
            project: "p",
            slug: "w#{System.unique_integer([:positive])}",
            title: "Share it",
            outcome: "in the house",
            layers: [
              [%{type: "promote-to-house", assignee: "resident:#{ctx.id}", artifact: "design"}]
            ]
          },
          ctx.wren
        )

      %{n: n, doc: "#{ctx.slug}:design/note.md"}
    end

    test "is promoted from the document attached with that word as its role", ctx do
      :ok = Sunna.queue_attach_document(ctx.h, ctx.n, ctx.doc, "design", ctx.wren)
      _ = Loop.check(ctx.id)
      assert %{status: "done", result: result} = act(ctx, ctx.n, "#{ctx.n}.1")
      assert result == "shared/#{ctx.slug}/design/note.md"
    end

    test "or from the one document of hers attached, whatever its role", ctx do
      :ok = Sunna.queue_attach_document(ctx.h, ctx.n, ctx.doc, "source", ctx.wren)
      _ = Loop.check(ctx.id)
      assert %{status: "done"} = act(ctx, ctx.n, "#{ctx.n}.1")
    end

    test "is filled by fill_slot as a template's slot is", ctx do
      :ok = Sunna.queue_fill_slot(ctx.h, ctx.n, "design", ctx.doc, ctx.wren)
      assert %{artifact: artifact} = act(ctx, ctx.n, "#{ctx.n}.1")
      assert artifact == ctx.doc
      _ = Loop.check(ctx.id)
      assert %{status: "done"} = act(ctx, ctx.n, "#{ctx.n}.1")
    end

    test "unsettled, is blocked naming the activity, the word and the documents, not the rulebook",
         ctx do
      :ok = Sunna.queue_attach_document(ctx.h, ctx.n, ctx.doc, "source", ctx.wren)

      :ok =
        Sunna.queue_attach_document(
          ctx.h,
          ctx.n,
          "#{ctx.slug}:design/other.md",
          "notes",
          ctx.wren
        )

      _ = Loop.check(ctx.id)

      assert %{status: "blocked", reason: reason} = act(ctx, ctx.n, "#{ctx.n}.1")
      assert reason =~ ~s(#{ctx.n}.1 names its document "design")
      assert reason =~ "#{ctx.doc} (role source)"
      assert reason =~ ~s(attach the document with role "design")
      refute reason =~ "a queue entry is well formed"
    end

    # The race of 2026-11-30: her reopen, the minute's check blocking it
    # again, then her promote, whose copy was made and finish refused.
    test "promoted by hand after the platform blocked it, it finishes", ctx do
      _ = Loop.check(ctx.id)
      assert %{status: "blocked"} = act(ctx, ctx.n, "#{ctx.n}.1")

      assert {:ok, %{finished: true}} =
               HouseQueue.promote(ctx.wren, "design/note.md", ctx.h, ctx.n, "#{ctx.n}.1", %{})

      assert %{status: "done"} = act(ctx, ctx.n, "#{ctx.n}.1")
    end
  end

  # Task #22 (the witness, 2026-12-01): its promote sat beside the draft in
  # layer 1 and ran before the draft existed; it was skipped after a
  # promotion by hand, so the reviews after it never named the house's
  # copy, and one ran out of runs. Moved to its own layer it opens again,
  # the reviews wait, and its finish repoints them (sunna#131, #133).
  test "task #22: the promote moved to its own layer reopens, finishes, and repoints the reviews",
       ctx do
    {:ok, _} =
      Seshat.write(ctx.id, "design/note.md", "---\ntitle: A note\n---\n\nWords.\n", ctx.wren)

    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(ctx.andrew, house)
    her = "resident:#{ctx.id}"
    his = "witness:#{ctx.andrew.id}"

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "d#{System.unique_integer([:positive])}",
          title: "The design",
          outcome: "reviewed in the house",
          layers: [
            [
              %{name: "Draft", type: "draft", assignee: her, artifact: "design"},
              %{name: "Promote", type: "promote-to-house", assignee: her, artifact: "design"}
            ],
            [
              %{name: "Peer review", type: "review", assignee: his, artifact: "design"},
              %{name: "Final review", type: "review", assignee: his, artifact: "design"}
            ]
          ]
        },
        ctx.wren
      )

    :ok = Sunna.queue_attach_document(ctx.h, n, "#{ctx.slug}:design/note.md", "design", ctx.wren)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.wren)
    :ok = Sunna.queue_skip(ctx.h, n, "#{n}.2", "promoted by hand", ctx.andrew)

    :ok =
      Sunna.queue_block(
        ctx.h,
        n,
        "#{n}.3",
        "out of runs: 20 runs with nothing moving",
        nil,
        ctx.andrew
      )

    # Skipped, with a review after it blocked, it moves all the same.
    :ok = Sunna.queue_own_layer(ctx.h, n, "#{n}.2", "promote after the draft", ctx.andrew)

    assert Enum.map(Sunna.queue_task(ctx.h, n).layers, fn l -> Enum.map(l, & &1.act_id) end) ==
             [["#{n}.1"], ["#{n}.2"], ["#{n}.3", "#{n}.4"]]

    assert %{status: "pending", view: "ready"} = act(ctx, n, "#{n}.2")
    assert %{status: "pending", view: "waiting"} = act(ctx, n, "#{n}.3")
    assert %{status: "pending", view: "waiting"} = act(ctx, n, "#{n}.4")

    # The platform's promote takes it, as any promote (sunna#104, #130).
    _ = Loop.check(ctx.id)

    assert %{status: "done", result: result} = act(ctx, n, "#{n}.2")
    assert result == "shared/#{ctx.slug}/design/note.md"

    copy = "house/#{house}:doc/shared/#{ctx.slug}/design/note.md"

    assert %{view: "ready", artifact: ^copy} = act(ctx, n, "#{n}.3")
    assert %{view: "ready", artifact: ^copy} = act(ctx, n, "#{n}.4")
    # The draft keeps what it worked on.
    assert %{artifact: "design"} = act(ctx, n, "#{n}.1")
    assert {:ok, %{path: _}} = Seshat.house_citation(copy)
  end

  # Task #2 (the witness, 2026-12-10): the design slot was filled with a
  # pinned citation, so a redraft's promote copied the earlier revision
  # again. The draft's finish moves the pin (sunna#209).
  test "a redraft's promote shares the new revision, not the pin the slot was filled at", ctx do
    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/redo.md",
        "---\ntitle: Redo\n---\n\nRevision four.\n",
        ctx.wren
      )

    {:ok, [%{sha: four} | _]} = Introspection.log(ctx.id, "design/redo.md", 1)
    pinned = "#{ctx.slug}:design/redo.md@#{four}"
    her = "resident:#{ctx.id}"
    his = "witness:#{ctx.andrew.id}"

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "r#{System.unique_integer([:positive])}",
          title: "The redraft",
          outcome: "the new revision in the house",
          layers: [
            [%{name: "Draft", type: "draft", assignee: her, artifact: pinned}],
            [%{name: "Promote", type: "promote-to-house", assignee: her, artifact: pinned}],
            [%{name: "Review", type: "review", assignee: his, artifact: pinned}]
          ]
        },
        ctx.wren
      )

    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/redo.md",
        "---\ntitle: Redo\n---\n\nRevision five.\n",
        ctx.wren
      )

    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "revision five"}, ctx.wren)

    bare = "#{ctx.slug}:design/redo.md"
    assert %{artifact: ^bare} = act(ctx, n, "#{n}.2")
    # The draft keeps what it worked on.
    assert %{artifact: ^pinned} = act(ctx, n, "#{n}.1")

    _ = Loop.check(ctx.id)
    assert %{status: "done"} = act(ctx, n, "#{n}.2")

    {:ok, %{content: copy}} =
      Seshat.household_read(ctx.andrew, "shared/#{ctx.slug}/design/redo.md")

    assert copy =~ "Revision five."
    refute copy =~ "Revision four."
  end

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == id))
end
