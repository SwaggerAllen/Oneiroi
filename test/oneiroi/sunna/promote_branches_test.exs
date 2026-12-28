defmodule Oneiroi.Sunna.PromoteBranchesTest do
  @moduledoc """
  The platform's promote, step by step (sunna#130 as it stands, retained
  by sunna#149): each branch of the resolution its own test, each
  refusal asserted by its kind, its site and what it names as data
  (`details[:shown]`), never by its words alone; the revision by the
  citation's pin, by an earlier approval, or none (her latest draft);
  and a citation naming another resident's slug read as hers at the
  same path, as before (the foreign slug, left for the witness to
  decide).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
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

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == id))

  defp write!(ctx, path, words),
    do: {:ok, _} = Seshat.write(ctx.id, path, "---\ntitle: T\n---\n\n#{words}\n", ctx.wren)

  # A promote alone, naming its document as given.
  defp promote(ctx, artifact) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "b#{System.unique_integer([:positive])}",
          title: "Share it",
          outcome: "in the house",
          layers: [
            [
              %{
                type: "promote-to-house",
                assignee: "resident:#{ctx.id}",
                artifact: artifact,
                destination: "house"
              }
            ]
          ]
        },
        ctx.wren
      )

    n
  end

  defp run(ctx, n), do: HouseQueue.promote_activity(ctx.id, ctx.h, n, "#{n}.1")

  test "a house document is skipped by the platform, saying it is in the house already", ctx do
    n = promote(ctx, "house/x:doc/notes/a.md")
    _ = Loop.check(ctx.id)

    assert %{status: "skipped", note: "the document is already in the house; nothing to share"} =
             act(ctx, n, "#{n}.1")
  end

  test "a citation is used as given, and its pin is the revision", ctx do
    write!(ctx, "design/pinned.md", "First words.")
    first = QueueHeads.head(ctx.h, "#{ctx.slug}:design/pinned.md")
    assert is_binary(first)
    write!(ctx, "design/pinned.md", "Second words.")

    n = promote(ctx, "#{ctx.slug}:design/pinned.md@#{first}")
    assert :ok = run(ctx, n)

    {:ok, %{content: copy}} =
      Seshat.household_read(ctx.andrew, "shared/#{ctx.slug}/design/pinned.md")

    assert copy =~ "First words."
  end

  test "a bare word with no attached document is refused, listing none", ctx do
    n = promote(ctx, "design")

    assert {:error, %{kind: :sunna_queue_promote_unresolved, site: site, details: d}} =
             run(ctx, n)

    assert site == :sunna_queue_promote_unresolved
    assert d[:shown] == %{task: n, act: "#{n}.1", word: "design", attached: []}
    assert d[:named] =~ "(none)"
  end

  test "a bare word with several attached and none in that role is refused, listing them", ctx do
    n = promote(ctx, "design")
    :ok = Sunna.queue_attach_document(ctx.h, n, "#{ctx.slug}:design/a.md", "source", ctx.wren)
    :ok = Sunna.queue_attach_document(ctx.h, n, "#{ctx.slug}:design/b.md", "notes", ctx.wren)

    assert {:error, %{kind: :sunna_queue_promote_unresolved, details: d}} = run(ctx, n)

    assert Enum.sort_by(d[:shown].attached, & &1.role) == [
             %{citation: "#{ctx.slug}:design/b.md", role: "notes"},
             %{citation: "#{ctx.slug}:design/a.md", role: "source"}
           ]
  end

  test "a word resolving to a house document is not hers to promote", ctx do
    n = promote(ctx, "design")
    :ok = Sunna.queue_attach_document(ctx.h, n, "house/x:doc/shared/a.md", "design", ctx.wren)

    assert {:error,
            %{kind: :sunna_queue_promote_unresolved, site: :sunna_queue_promote_not_hers} = e} =
             run(ctx, n)

    assert e.details[:shown] == %{task: n, act: "#{n}.1", citation: "house/x:doc/shared/a.md"}
  end

  # The platform leaves it be (sunna#107); it is still hers to work, so
  # her line may take it as her own step.
  test "an unfilled template slot is never the platform's: never blocked by it", ctx do
    :ok =
      Sunna.queue_define_template(
        ctx.h,
        "share",
        %{
          title: "Share",
          layers: [
            [
              %{
                name: "Share",
                type: "promote-to-house",
                assignee: "resident:#{ctx.id}",
                artifact: "design"
              }
            ]
          ]
        },
        ctx.andrew
      )

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{project: "p", slug: "slot", title: "Slot", outcome: "x", template: "share"},
        ctx.wren
      )

    assert %{artifact: "slot:design"} = act(ctx, n, "#{n}.1")
    _ = Loop.check(ctx.id)
    assert %{status: status, reason: nil} = act(ctx, n, "#{n}.1")
    assert status in ["pending", "active"]

    assert {:error, %{kind: :sunna_queue_slot_open, details: d}} = run(ctx, n)
    assert d[:shown] == %{task: n, act: "#{n}.1", slot: "design"}
  end

  # The foreign slug (the witness's to decide): today a citation naming
  # another resident's document is read at the same path in hers.
  test "a citation naming another resident's slug is promoted from her own file at that path",
       ctx do
    write!(ctx, "design/same.md", "Her own words.")
    n = promote(ctx, "someone-else:design/same.md")
    assert :ok = run(ctx, n)

    {:ok, %{content: copy}} =
      Seshat.household_read(ctx.andrew, "shared/#{ctx.slug}/design/same.md")

    assert copy =~ "Her own words."
  end
end
