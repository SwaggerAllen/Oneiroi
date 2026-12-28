defmodule Oneiroi.Brain.PromoteCopySuccessionTest do
  @moduledoc """
  sunna#214 in a succession workspace's queue (seshat#117): the copy is
  made at her repository's head and takes no commit, so its source names
  that head. The same identity checks, draft head and skip on a match
  hold; otherwise it is refreshed only when her file's last commit is the
  draft head, and done when the commit its source then names holds her
  file exactly as the draft head does; else it blocks, naming her file's
  last commit. The work line's doors read the house's queue, so the
  decision and the refresh are asked here directly.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Queue.HouseCopy
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  @path "design/note.md"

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
    assert [_, _] = eventually(fn -> Sunna.queue_roster(ws) end, &(length(&1) == 2))

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(h))
      File.rm_rf!(Repos.Local.dir({:workspace, ws}))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    wren = Actor.new(:resident, id)
    :ok = Sunna.queue_open_project(ws, %{slug: "c0", name: "C0"}, wren)

    {:ok,
     wren: wren,
     id: id,
     slug: slug,
     ws: ws,
     space: {:succession, ws},
     cite: "succession/#{slug}-2:doc/shared/#{slug}/#{@path}"}
  end

  defp write!(ctx, words, path \\ @path) do
    {:ok, _} = Seshat.write(ctx.id, path, "---\ntitle: A note\n---\n\n#{words}\n", ctx.wren)
    {:ok, [%{sha: short} | _]} = SimaQian.repo_log({:resident, ctx.id}, path, 1)
    {:ok, full} = SimaQian.repo_resolve({:resident, ctx.id}, short)
    full
  end

  defp promote!(ctx), do: {:ok, _} = Seshat.succession_promote(ctx.wren, ctx.ws, @path)

  defp task!(ctx, layers) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.ws,
        %{
          project: "c0",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Bring it in",
          outcome: "in C0",
          layers: layers
        },
        ctx.wren
      )

    n
  end

  defp promote(ctx),
    do: %{
      name: "Promote",
      type: "promote-to-house",
      assignee: "resident:#{ctx.id}",
      artifact: ctx.cite
    }

  defp draft(ctx),
    do: %{name: "Draft", type: "draft", assignee: "resident:#{ctx.id}", artifact: ctx.cite}

  defp source(ctx) do
    {:ok, %{content: text}} =
      Seshat.household_read(ctx.wren, "shared/#{ctx.slug}/#{@path}", space: ctx.space)

    HouseCopy.front(text)["source"]
  end

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(ctx.ws, n).layers), &(&1.act_id == id))

  test "U3: a succession copy whose source is the draft head is skipped", ctx do
    _head = write!(ctx, "The words.")
    promote!(ctx)
    n = task!(ctx, [[promote(ctx)]])

    assert {:skip, note} = HouseCopy.decide(ctx.id, ctx.ws, n, "#{n}.1")
    assert note =~ "nothing new to share"
  end

  test "U3: stale, her file's last commit the draft head: refreshed, done when the source's commit holds her file as the head does",
       ctx do
    _first = write!(ctx, "First words.")
    promote!(ctx)
    head = write!(ctx, "Second words.")
    # Her repository's head moves past her file's last commit.
    _aside = write!(ctx, "An aside.", "design/aside.md")
    n = task!(ctx, [[promote(ctx)]])

    assert {:refresh, r} = HouseCopy.decide(ctx.id, ctx.ws, n, "#{n}.1")
    assert r.head == head
    assert :ok = HouseQueue.refresh_copy(ctx.id, ctx.ws, n, "#{n}.1", r)

    # The source names her repository's head, not the draft head; her
    # file there is her file at the draft head.
    refute String.starts_with?(head, source(ctx) |> String.split("@") |> List.last())
    assert %{status: "done", note: note} = act(ctx, n, "#{n}.1")
    assert note =~ "exactly her file at the draft head"
  end

  test "U3: a draft head that is not her file's last commit: blocked, naming her file's last commit",
       ctx do
    first = write!(ctx, "First words.")
    _aside = write!(ctx, "An aside.", "design/aside.md")
    promote!(ctx)
    last = write!(ctx, "Second words.")
    # The copy is stale by sha: it names her repository's head before her
    # second words.
    n = task!(ctx, [[draft(ctx)], [promote(ctx)]])
    :ok = Sunna.queue_finish(ctx.ws, n, "#{n}.1", %{pin: String.slice(first, 0, 12)}, ctx.wren)

    assert {:block, note} = HouseCopy.decide(ctx.id, ctx.ws, n, "#{n}.2")
    assert note =~ "a succession copy cannot be made"
    assert note =~ String.slice(last, 0, 7)
  end
end
