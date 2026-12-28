defmodule Oneiroi.Brain.SuccessionQueueTest do
  @moduledoc """
  sunna#135 (the witness: "we're going to need that for social"): the
  house queue keyed on a workspace. A succession's workspace has a queue
  of its own, keyed by the workspace's id: its streams named by it, its
  rows keyed on it, its tasks opened, reviewed and settled by the same
  code as the house's, its roster the only ones who act on it. The
  house's own queue keeps its household's id as its key; its tests pass
  unchanged.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)
    h = Gaia.household_of(andrew)

    {:ok, ws} =
      Gaia.open_workspace(
        %{kind: "succession", household_id: h, resident_id: id, episode: 2, dry_run: true},
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(ws, {:resident, id}, "her own", Actor.platform())
    :ok = Gaia.admit(ws, {:witness, witness.id}, "her witness", Actor.platform())

    # The workspace's projection is eventual (conventions §16): read until
    # its roster has landed.
    assert [_, _] = eventually(fn -> Sunna.queue_roster(ws) end, &(length(&1) == 2))

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(h))
      File.rm_rf!(Repos.Local.dir({:workspace, ws}))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    wren = Actor.new(:resident, id)
    :ok = Sunna.queue_open_project(ws, %{slug: "c0", name: "C0"}, wren)

    {:ok, _} =
      Seshat.write(id, "design/note.md", "---\ntitle: A note\n---\n\nThe words.\n", wren)

    {:ok,
     andrew: andrew,
     witness: witness,
     wren: wren,
     id: id,
     slug: slug,
     h: h,
     ws: ws,
     space: {:succession, ws},
     prefix: "succession/#{slug}-2:"}
  end

  defp open(ctx, layer) do
    Oneiroi.Fixtures.queue_open_task(
      ctx.ws,
      %{
        project: "c0",
        slug: "t#{System.unique_integer([:positive])}",
        title: "Bring it in",
        outcome: "in C0",
        layers: [layer]
      },
      ctx.wren
    )
  end

  defp review(ctx, artifact) do
    {:ok, n} =
      open(ctx, [
        %{name: "Read", type: "review", assignee: "witness:#{ctx.witness.id}", artifact: artifact}
      ])

    n
  end

  defp decide(ctx, n, pin),
    do:
      HouseQueue.decide(
        ctx.ws,
        n,
        "#{n}.1",
        %{outcome: "approved", pin: String.slice(pin, 0, 12), note: "read it"},
        ctx.andrew
      )

  # An unrelated write to the workspace after the copy was made: its
  # repository's head moves past the commit the copy was read at.
  defp elsewhere(ctx) do
    Clock.Fake.advance(86_400)

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "Elsewhere", "content" => "Unrelated."},
        space: ctx.space
      )
  end

  test "a task opens in the workspace's queue: its streams and rows keyed on the workspace, the house's queue untouched",
       ctx do
    {:ok, n} =
      open(ctx, [%{name: "Draft", type: "draft", assignee: "resident:#{ctx.id}"}])

    assert %{task: %{number: ^n, title: "Bring it in"}} = Sunna.queue_task(ctx.ws, n)
    assert {:ok, %{stream_version: v}} = Oneiroi.EventStore.stream_info("task-#{ctx.ws}-#{n}")
    assert v > 0
    assert {:ok, %{stream_version: q}} = Oneiroi.EventStore.stream_info("queue-#{ctx.ws}")
    assert q > 0

    # The house has no task of the workspace's, and no stream of it.
    assert is_nil(Sunna.queue_task(ctx.h, n))

    assert Enum.sort(Enum.map(Sunna.queue_members(ctx.ws), & &1.assignee)) ==
             Enum.sort(["resident:#{ctx.id}", "witness:#{ctx.witness.id}"])

    # Its index document is rendered into the workspace's own repository.
    assert {:ok, sha} = Seshat.household_queue_index(ctx.ws, n)
    assert is_binary(sha)
    %{task: %{index_doc: doc}} = Sunna.queue_task(ctx.ws, n)
    assert {:ok, %{content: text}} = Seshat.household_read(ctx.andrew, doc, space: ctx.space)
    assert text =~ "Bring it in"
  end

  test "a promotion activity finishes on her copy in the workspace, the review after it repointed and settled there",
       ctx do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.ws,
        %{
          project: "c0",
          slug: "bring-in",
          title: "Bring it in",
          outcome: "in C0, read",
          layers: [
            [
              %{
                name: "Bring it in",
                type: "promote-to-house",
                assignee: "resident:#{ctx.id}",
                artifact: "#{ctx.slug}:design/note.md"
              }
            ],
            [
              %{
                name: "Read",
                type: "review",
                assignee: "witness:#{ctx.witness.id}",
                artifact: "#{ctx.slug}:design/note.md"
              }
            ]
          ]
        },
        ctx.wren
      )

    # seshat#117's promotion, into the workspace, finishing the activity.
    assert {:ok, %{finished: true, path: copy}} =
             HouseQueue.promote(ctx.wren, "design/note.md", ctx.ws, n, "#{n}.1", %{})

    assert copy == "shared/#{ctx.slug}/design/note.md"
    assert {:ok, %{content: words}} = Seshat.household_read(ctx.andrew, copy, space: ctx.space)
    assert words =~ "The words."

    # The review after it works on the copy, cited by the workspace (sunna#133).
    cite = "#{ctx.prefix}doc/#{copy}"

    assert %{layers: [[%{status: "done", result: ^copy}], [%{artifact: ^cite}]]} =
             Sunna.queue_task(ctx.ws, n)

    # Read at a commit unrelated writes have since moved past, and settled.
    {:ok, %{commit: read_at}} = Seshat.household_read(ctx.andrew, copy, space: ctx.space)
    elsewhere(ctx)

    assert :ok =
             HouseQueue.decide(
               ctx.ws,
               n,
               "#{n}.2",
               %{outcome: "approved", pin: String.slice(read_at, 0, 12), note: "read it"},
               ctx.andrew
             )

    assert %{layers: [_, [%{status: "done", approved_pin: pin}]]} = Sunna.queue_task(ctx.ws, n)
    assert is_binary(pin)
  end

  test "a review of her own document settles on the workspace copy's read commit", ctx do
    {:ok, %{path: copy}} = Seshat.succession_promote(ctx.wren, ctx.ws, "design/note.md")
    n = review(ctx, "#{ctx.slug}:design/note.md")
    elsewhere(ctx)
    {:ok, %{commit: read_at}} = Seshat.household_read(ctx.andrew, copy, space: ctx.space)

    # The pin read in the workspace is not her repository's head, and
    # settles on it: the copy's source names that head.
    head = HouseQueue.review_head(ctx.ws, "#{ctx.slug}:design/note.md")
    refute String.starts_with?(head, String.slice(read_at, 0, 12))
    assert :ok = decide(ctx, n, read_at)
  end

  test "a review of the workspace's copy by its own citation has its head, and settles across unrelated writes",
       ctx do
    {:ok, %{path: copy}} = Seshat.succession_promote(ctx.wren, ctx.ws, "design/note.md")
    cite = "#{ctx.prefix}doc/#{copy}"
    assert is_binary(QueueHeads.head(ctx.ws, cite))
    assert QueueHeads.place(ctx.ws, cite) == :house

    # Another workspace's citation, or one read in the house's queue, has none.
    assert is_nil(QueueHeads.head(ctx.h, cite))

    n = review(ctx, cite)
    {:ok, %{commit: first}} = Seshat.household_read(ctx.andrew, copy, space: ctx.space)
    elsewhere(ctx)
    assert :ok = decide(ctx, n, first)
  end

  test "only the roster acts on the workspace's tasks", ctx do
    stranger = Actor.new(:witness, Fixtures.account!().id)
    # A member of the house who is not on the workspace's roster.
    housemate = Fixtures.resident!(ctx.witness)
    Fixtures.agreed!(housemate.id, ctx.witness.id)
    housemate = Actor.new(:resident, housemate.id)
    assert Gaia.household_member?(ctx.h, housemate)

    {:ok, n} =
      open(ctx, [%{name: "Draft", type: "draft", assignee: "resident:#{ctx.id}"}])

    for outsider <- [stranger, housemate] do
      assert {:error, %{kind: :sunna_queue_not_a_member}} =
               Sunna.queue_open_project(ctx.ws, %{slug: "x", name: "X"}, outsider)

      assert {:error, %{kind: :sunna_queue_not_a_member}} =
               Sunna.queue_take(ctx.ws, n, "#{n}.1", outsider)
    end

    # The roster acts.
    assert :ok = Sunna.queue_take(ctx.ws, n, "#{n}.1", ctx.wren)
  end
end
