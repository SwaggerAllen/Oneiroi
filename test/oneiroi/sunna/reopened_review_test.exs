defmodule Oneiroi.Sunna.ReopenedReviewTest do
  @moduledoc """
  Task #25's shape (2026-12-06): her review of a promoted document,
  approved, is reopened with the promotion before it because the
  document was not promoted right; the promotion runs again, and the
  review is hers to decide again. 25.9 then ran twenty times in about
  seventy minutes with no decision recorded, and was blocked out of
  runs. Each candidate cause is held here against the real queue: the
  reopened review is decided again (by the tool's path, approved or sent
  back, on the house copy's pin as read now or as first approved); the
  reopen starts its count over (sunna#134); and a run of it in which she
  decides ends with it moved, its count fresh (sunna#170).
  """
  # The brain's session process runs her turn and its tools outside the
  # test process, against the shared sandbox.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Work.Loop

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)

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

    on_exit(fn -> Fake.clear(for: id) end)

    wren = Actor.new(:resident, id, "fake/model")
    h = Gaia.household_of(andrew)
    {:ok, _} = Seshat.household_name(andrew, "rook-#{System.unique_integer([:positive])}")
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, wren)

    {:ok, _} =
      Seshat.write(id, "design/note.md", "---\ntitle: A note\n---\n\nThe words.\n", wren)

    doc = "#{slug}:design/note.md"
    her = "resident:#{id}"

    # His review lets the promotion; hers reads the house's copy after it.
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Share it",
          outcome: "reviewed in the house",
          layers: [
            [
              %{
                type: "review",
                assignee: "witness:#{witness.id}",
                artifact: doc,
                destination: "house",
                action: "promote-to-house"
              }
            ],
            [%{type: "promote-to-house", assignee: her, artifact: doc, destination: "house"}],
            [%{type: "review", assignee: her, artifact: doc}],
            [%{type: "notes", assignee: "witness:#{witness.id}"}]
          ]
        },
        wren
      )

    :ok = HouseQueue.decide(h, n, "#{n}.1", %{outcome: "approved", note: "good"}, andrew)
    # The platform promotes it (sunna#104), and her review reads the copy.
    _ = Loop.check(id)
    assert %{status: "done"} = act(h, n, "#{n}.2")
    copy = act(h, n, "#{n}.3").artifact
    assert "house/" <> _ = copy
    {:ok, %{path: path}} = Seshat.house_citation(copy)

    %{andrew: andrew, wren: wren, id: id, h: h, n: n, path: path}
  end

  # 25.9's history to 03:31Z: approved, reopened with the promotion, the
  # promotion done again; her review ready for her once more.
  defp approved_then_reopened(ctx) do
    n = ctx.n
    rev = "#{n}.3"
    {:ok, first} = Seshat.household_read(ctx.wren, ctx.path)

    :ok =
      HouseQueue.decide(
        ctx.h,
        n,
        rev,
        %{outcome: "approved", note: "fine", pin: first.commit},
        ctx.wren
      )

    assert %{status: "done"} = act(ctx.h, n, rev)
    end_any_run(ctx)

    :ok = Sunna.queue_reopen(ctx.h, n, rev, "the copy was wrong; review it again", ctx.andrew)
    :ok = Sunna.queue_reopen(ctx.h, n, "#{n}.2", "promote it again", ctx.andrew)
    assert %{status: "pending", view: "waiting", approved_pin: nil} = act(ctx.h, n, rev)
    assert %{activity_runs: []} = Sunna.work_line(ctx.id)
    clear_jobs()

    # The check promotes it again, then her line takes the review.
    assert {:started, ^rev} = Loop.check(ctx.id)
    assert %{status: "done"} = act(ctx.h, n, "#{n}.2")
    assert %{view: "active", approved_pin: nil} = act(ctx.h, n, rev)
    assert %{activity_runs: [%{act: ^rev, runs: 1}]} = Sunna.work_line(ctx.id)
    first.commit
  end

  describe "a reopened review, approved before, is decided again" do
    test "approved, on the copy as read now, at the pin first approved, or with none", ctx do
      first = approved_then_reopened(ctx)
      rev = "#{ctx.n}.3"
      {:ok, now} = Seshat.household_read(ctx.wren, ctx.path)

      for pin <- [now.commit, first, nil] do
        assert :ok =
                 HouseQueue.decide(
                   ctx.h,
                   ctx.n,
                   rev,
                   %{outcome: "approved", note: "fine again", pin: pin},
                   ctx.wren
                 )

        assert %{status: "done"} = act(ctx.h, ctx.n, rev)
        :ok = Sunna.queue_reopen(ctx.h, ctx.n, rev, "once more", ctx.andrew)
      end
    end

    test "sent back", ctx do
      _ = approved_then_reopened(ctx)
      rev = "#{ctx.n}.3"

      assert :ok =
               HouseQueue.decide(
                 ctx.h,
                 ctx.n,
                 rev,
                 %{outcome: "changes", note: "the copy is still wrong", return_to: "#{ctx.n}.1"},
                 ctx.wren
               )

      assert %{status: "pending", view: "waiting"} = act(ctx.h, ctx.n, rev)
    end
  end

  # Task #54 exactly (report #62): doc-to-pr, a peer resident's review
  # sent back to the draft, the draft redone and promoted again, then
  # approved on the copy's pin, the next layer's review opening.
  test "doc-to-pr: the peer's review, sent back to the draft, is approved on the new copy", ctx do
    witness_id = ctx.andrew.id

    {:ok, scar_id} =
      AgathosDaimon.create(
        "Scar",
        "scar-#{System.unique_integer([:positive])}",
        witness_id,
        ctx.andrew
      )

    Fixtures.agreed!(scar_id, witness_id)
    scar = Actor.new(:resident, scar_id, "fake/model")
    {:ok, sdir} = SimaQian.repository_dir(scar_id)
    on_exit(fn -> File.rm_rf!(sdir) end)
    end_any_run(ctx)

    {:ok, _} = Seshat.write(ctx.id, "design/q.md", "---\ntitle: Q\n---\n\nDraft 1.\n", ctx.wren)

    :ok =
      Service.define_template(ctx.h, "doc-to-pr", %{from: "doc-to-pr"}, ctx.andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "q#{System.unique_integer([:positive])}",
          title: "Q",
          outcome: "q",
          template: "doc-to-pr",
          roles: %{
            "author" => "resident:#{ctx.id}",
            "peer" => "resident:#{scar_id}",
            "witness" => "witness:#{witness_id}"
          },
          slots: %{"design" => "#{elem(AgathosDaimon.fetch(ctx.id), 1).slug}:design/q.md"}
        },
        ctx.wren
      )

    :ok = Sunna.queue_take(ctx.h, n, "#{n}.1", ctx.wren)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "draft 1"}, ctx.wren)
    :ok = Brain.promote_activity(ctx.id, ctx.h, n, "#{n}.2")
    assert %{status: "done"} = act(ctx.h, n, "#{n}.2")
    rev = "#{n}.3"
    :ok = Sunna.queue_take(ctx.h, n, rev, scar)

    assert :ok =
             HouseQueue.decide(
               ctx.h,
               n,
               rev,
               %{outcome: "changes", note: "two gaps", return_to: "#{n}.1"},
               scar
             )

    end_any_run(ctx)
    :ok = Sunna.queue_take(ctx.h, n, "#{n}.1", ctx.wren)
    {:ok, _} = Seshat.write(ctx.id, "design/q.md", "---\ntitle: Q\n---\n\nDraft 2.\n", ctx.wren)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "draft 2"}, ctx.wren)
    :ok = Brain.promote_activity(ctx.id, ctx.h, n, "#{n}.2")
    assert %{status: "done"} = act(ctx.h, n, "#{n}.2")
    :ok = Sunna.queue_take(ctx.h, n, rev, scar)
    {:ok, %{path: path}} = Seshat.house_citation(act(ctx.h, n, rev).artifact)
    {:ok, now} = Seshat.household_read(scar, path)

    assert :ok =
             HouseQueue.decide(
               ctx.h,
               n,
               rev,
               %{
                 outcome: "approved",
                 note: "both resolved",
                 pin: String.slice(now.commit, 0, 12)
               },
               scar
             )

    assert %{status: "done"} = act(ctx.h, n, rev)
  end

  test "the reopen starts its count over, whatever it held", ctx do
    rev = "#{ctx.n}.3"
    {:ok, first} = Seshat.household_read(ctx.wren, ctx.path)

    :ok =
      HouseQueue.decide(
        ctx.h,
        ctx.n,
        rev,
        %{outcome: "approved", note: "fine", pin: first.commit},
        ctx.wren
      )

    end_any_run(ctx)

    # A count left standing on the decided review, as if never cleared.
    for _ <- 1..19 do
      {:ok, [_]} =
        WorkRouter.dispatch(%Commands.StartActivityRun{
          actor: Actor.platform(),
          at: Clock.now(),
          id: ctx.id,
          household: ctx.h,
          task: ctx.n,
          act: rev,
          session_key: "k#{System.unique_integer([:positive])}",
          day: "2026-12-06"
        })

      end_run(ctx.id, rev)
    end

    assert %{activity_runs: [%{act: ^rev, runs: 19}]} = Sunna.work_line(ctx.id)
    :ok = Sunna.queue_reopen(ctx.h, ctx.n, rev, "the copy was wrong", ctx.andrew)
    assert %{activity_runs: []} = Sunna.work_line(ctx.id)
  end

  test "her line runs the reopened review, and her decision in the run ends it moved", ctx do
    _ = approved_then_reopened(ctx)
    n = ctx.n
    rev = "#{n}.3"

    Oneiroi.ToolCallFixture.script(
      fn request ->
        last = List.last(request.messages)[:content] || ""

        if request.tool_choice == "none" or last =~ "#{rev}: approved" do
          {:ok, "Approved again."}
        else
          {:calls,
           [
             %{
               name: "queue_decide",
               arguments: %{task: n, act: rev, outcome: "approved", note: "the copy is right now"}
             }
           ]}
        end
      end,
      for: ctx.id
    )

    [%{"session_key" => key}] = jobs(ctx.id)

    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, n, rev, 1)
    assert %{status: "done"} = act(ctx.h, n, rev)
    assert %{running_act: nil, activity_runs: []} = Sunna.work_line(ctx.id)
  end

  defp act(h, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(h, n).layers), &(&1.act_id == id))

  defp end_any_run(ctx) do
    case Sunna.work_line(ctx.id) do
      %{running_act: act} when is_binary(act) -> end_run(ctx.id, act)
      _free -> :ok
    end
  end

  defp end_run(id, act) do
    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: id,
        act: act,
        moved: false
      })
  end

  defp jobs(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker", select: j.args)
      )
    end)
    |> Enum.filter(&(&1["resident_id"] == id and &1["turn"] != "check"))
  end

  defp clear_jobs do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end
end
