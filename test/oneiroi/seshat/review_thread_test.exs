defmodule Oneiroi.Seshat.ReviewThreadTest do
  @moduledoc """
  A document has one thread in the house too (seshat#109), and a house
  queue review's decision is posted into its task's thread alone
  (seshat#131, amending #110). The in-memory provider; no network.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.LegacyDocToPr
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.ReviewThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    wren = Actor.new(:resident, id)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok, andrew: andrew, wren: wren, id: id, slug: slug, h: Gaia.household_of(andrew)}
  end

  test "a post on a house document that has its thread answers that thread", ctx do
    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => "human/andrew/plan.md",
        "title" => "The plan",
        "content" => "Draft one."
      })

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.andrew, %{
        "doc" => "human/andrew/plan.md",
        "content" => "Thoughts?"
      })

    # The next beat (a member's once to a thread a beat), the same post.
    Clock.Fake.advance(86_400)

    assert {:ok, %{path: ^thread, existing: true}} =
             Seshat.household_post(ctx.andrew, %{
               "doc" => "human/andrew/plan.md",
               "content" => "Shorter."
             })

    assert {:ok, %{replies: [%{body: "Shorter." <> _}]}} =
             Seshat.household_read(ctx.andrew, thread)
  end

  # sunna#98 (the witness, 2026-11-23: Scarlett's peer review of task #12
  # refused on an unchanged house document): a house read pins the
  # house's commit, not the file's; a decision on what she read records
  # while the document's words are the same.
  test "a review of a house document records on the pin the house read gave", ctx do
    {:ok, _} = Seshat.household_name(ctx.andrew, "nest#{System.unique_integer([:positive])}")

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => "human/andrew/plan.md",
        "title" => "The plan",
        "content" => "Draft one."
      })

    house = Gaia.household_slug(ctx.h)
    cite = "house/#{house}:doc/human/andrew/plan.md"
    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "plan",
          title: "The plan",
          outcome: "read",
          layers: [
            [
              %{
                name: "Read it",
                type: "review",
                assignee: "witness:#{ctx.andrew.id}",
                artifact: cite
              }
            ]
          ]
        },
        ctx.andrew
      )

    # Another write to the house after the document's last change.
    Clock.Fake.advance(86_400)

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "Elsewhere", "content" => "Unrelated."})

    {:ok, %{commit: read_at}} = Seshat.household_read(ctx.andrew, "human/andrew/plan.md")

    assert :ok =
             HouseQueue.decide(
               ctx.h,
               n,
               "#{n}.1",
               %{outcome: "approved", pin: String.slice(read_at, 0, 12), note: "read it"},
               ctx.andrew
             )

    # sunna#99 (2026-11-24): a pinned document's review approved with no
    # pin given is of the revision its citation names.
    pinned = cite <> "@" <> String.slice(read_at, 0, 12)

    {:ok, m} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "pinned",
          title: "Pinned",
          outcome: "read",
          layers: [
            [
              %{
                name: "Read it",
                type: "review",
                assignee: "witness:#{ctx.andrew.id}",
                artifact: pinned
              }
            ]
          ]
        },
        ctx.andrew
      )

    assert :ok =
             HouseQueue.decide(
               ctx.h,
               m,
               "#{m}.1",
               %{outcome: "approved", note: "fine"},
               ctx.andrew
             )

    assert [[%{approved_pin: pin}]] = Reads.task(ctx.h, m).layers
    assert pin == String.slice(read_at, 0, 12)
  end

  test "a house queue review's decision is posted into its task's thread alone", ctx do
    {:ok, _} = Seshat.write(ctx.id, "design/plan.md", "A plan.", ctx.wren)

    :ok =
      Service.define_template(
        ctx.h,
        "doc-to-pr",
        LegacyDocToPr.attrs(),
        ctx.andrew
      )

    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.wren)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "plan",
          title: "The plan",
          outcome: "built",
          template: "doc-to-pr",
          slots: %{"design" => "#{ctx.slug}:design/plan.md"}
        },
        ctx.wren
      )

    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.wren)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.wren)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "changes", pin: "4e1c9a2", note: "Name the window case."},
        ctx.andrew
      )

    :ok =
      ReviewThreadWorker.run(%{
        "household_id" => ctx.h,
        "task" => n,
        "act" => "#{n}.2",
        "outcome" => "changes",
        "pin" => "4e1c9a2",
        "note" => "Name the window case.",
        "actor_kind" => "witness",
        "actor_id" => ctx.andrew.id
      })

    # A house queue task's decision goes in its task's thread alone
    # (seshat#131), never her own threads' thread on the document.
    assert {:ok, nil} = Seshat.thread_for_document(ctx.andrew, ctx.id, "design/plan.md")

    {:ok, t} = Seshat.household_read(ctx.andrew, Seshat.task_thread_path(n))
    text = Enum.map_join(t.replies, "\n", & &1.body)
    assert text =~ "Witness review: changes asked on @4e1c9a2, by Andrew."
    assert text =~ "Name the window case."
  end
end
