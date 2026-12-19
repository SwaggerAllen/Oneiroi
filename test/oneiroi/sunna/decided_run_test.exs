defmodule Oneiroi.Sunna.DecidedRunTest do
  @moduledoc """
  A review decided ends its holder's run on it (sunna#170): the line is
  free the moment the decision lands, whatever the outcome, its count
  for the review starts over, and the decision is the whole move. Task
  #29 (2026-12-06): 29.3 decided `changes` inside its run, the line still
  said it ran 29.3, its finish was refused, and its reviewer blocked it
  to close the run, leaving it blocked once its layer opened again. A
  review approved and awaiting its merge is no longer hers to run
  (sunna#171).
  """
  # The brain's session process runs her turn and its tools outside the
  # test process, against the shared sandbox.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.WorkLoop
  alias Oneiroi.Sunna.WorkRouter

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    %{id: resident.id, h: h, me: me, andrew: andrew}
  end

  # A draft of his, then her review of it, thrown back to the draft.
  defp open_reviewed(ctx, review \\ %{}) do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "The brief",
          outcome: "reviewed",
          layers: [
            [%{type: "draft", assignee: "witness:#{ctx.andrew.id}"}],
            [Map.merge(%{type: "review", assignee: "resident:#{ctx.id}"}, review)]
          ]
        },
        ctx.me
      )

    :ok = Sunna.queue_arrange(ctx.h, [%{"task" => n, "open" => true}], ctx.andrew)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.andrew)
    n
  end

  # Her turn: she decides, then asks her line where it stands, as
  # Scarlett did, and tells the test what it said.
  defp decide_then_ask(ctx, n, decision) do
    test = self()
    rev = "#{n}.2"

    Oneiroi.ToolCallFixture.script(
      fn request ->
        last = List.last(request.messages)[:content] || ""

        cond do
          request.tool_choice == "none" ->
            {:ok, "Done."}

          last =~ "Your line" ->
            send(test, {:line, last})
            {:ok, "Decided."}

          last =~ "#{rev}: #{decision[:outcome]}" ->
            send(test, {:decided, last})
            {:calls, [%{name: "work_list", arguments: %{}}]}

          true ->
            {:calls,
             [%{name: "queue_decide", arguments: Map.merge(%{task: n, act: rev}, decision)}]}
        end
      end,
      for: ctx.id
    )
  end

  defp run_once(ctx, n) do
    rev = "#{n}.2"
    clear_jobs()
    assert {:started, ^rev} = WorkLoop.check(ctx.id)
    [%{"session_key" => key}] = jobs(ctx.id)
    clear_jobs()
    {key, WorkLoop.activity_turn(ctx.id, key, ctx.h, n, rev, 1)}
  end

  describe "a decision on the run's own review ends the run at once" do
    test "changes: the line is free before her turn ends, and the review waits for the revision",
         ctx do
      n = open_reviewed(ctx)
      rev = "#{n}.2"

      decide_then_ask(ctx, n, %{outcome: "changes", note: "rework it", return_to: "#{n}.1"})
      {_key, result} = run_once(ctx, n)
      assert result == :ok

      # The tool's answer says the decision is the whole move.
      assert_received {:decided, answer}
      assert answer =~ "nothing more to record"

      # Asked in the same turn, after the decision: her line runs nothing.
      assert_received {:line, line}
      refute line =~ "running activity #{rev}"

      assert %{running_act: nil, activity_runs: []} = Sunna.work_line(ctx.id)
      assert %{status: "pending", view: "waiting"} = act(ctx, n, rev)
      assert %{view: "ready"} = act(ctx, n, "#{n}.1")
    end

    test "declined: the same", ctx do
      n = open_reviewed(ctx)
      rev = "#{n}.2"

      decide_then_ask(ctx, n, %{outcome: "declined", note: "not this", return_to: "#{n}.1"})
      {_key, :ok} = run_once(ctx, n)

      assert_received {:line, line}
      refute line =~ "running activity #{rev}"
      assert %{running_act: nil, activity_runs: []} = Sunna.work_line(ctx.id)
      assert %{view: "waiting"} = act(ctx, n, rev)
    end

    test "approved: the same, the review done", ctx do
      n = open_reviewed(ctx)
      rev = "#{n}.2"

      decide_then_ask(ctx, n, %{outcome: "approved", note: "good"})
      {_key, :ok} = run_once(ctx, n)

      assert_received {:line, line}
      refute line =~ "running activity #{rev}"
      assert %{running_act: nil, activity_runs: []} = Sunna.work_line(ctx.id)
      assert %{status: "done"} = act(ctx, n, rev)
    end

    # sunna#171: approved and awaiting its pull request's merge, the
    # review stays active, the platform's to settle: before, the run went
    # on to its wrap, her finish was refused, and every check ran it
    # again until it was blocked out of runs.
    test "approved and awaiting its merge: the run ends, and her line never runs it again", ctx do
      n =
        open_reviewed(ctx, %{
          artifact: "https://github.com/someone/elsewhere/pull/7",
          destination: "main",
          action: "merge"
        })

      rev = "#{n}.2"

      decide_then_ask(ctx, n, %{outcome: "approved", note: "merge it", pin: "abc1234"})
      {_key, :ok} = run_once(ctx, n)

      assert_received {:line, line}
      refute line =~ "running activity #{rev}"

      assert %{status: "active", view: "active", awaiting_merge: true} = act(ctx, n, rev)
      assert %{running_act: nil, activity_runs: []} = Sunna.work_line(ctx.id)

      assert {:rested, "running, holding: nothing of yours is ready" <> _} =
               WorkLoop.check(ctx.id)

      refute WorkLoop.due?(ctx.id)
    end
  end

  test "decided outside a run (her chat), the review's own count starts over", ctx do
    n = open_reviewed(ctx)
    rev = "#{n}.2"

    for _ <- 1..19 do
      assert {:started, ^rev} = WorkLoop.check(ctx.id)
      end_run(ctx.id, rev)
    end

    assert %{activity_runs: [%{act: ^rev, runs: 19}]} = Sunna.work_line(ctx.id)

    :ok =
      Sunna.queue_decide(
        ctx.h,
        n,
        rev,
        %{outcome: "changes", note: "rework it", return_to: "#{n}.1"},
        ctx.me
      )

    assert %{activity_runs: []} = Sunna.work_line(ctx.id)

    # The second round: the draft redone, her review runs with its count fresh.
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "redone"}, ctx.andrew)
    assert {:started, ^rev} = WorkLoop.check(ctx.id)
    assert %{activity_runs: [%{act: ^rev, runs: 1}]} = Sunna.work_line(ctx.id)
  end

  # Task #29's end state: a review blocked by its reviewer after its own
  # `changes` sent it back stays blocked when the work it returned is done
  # again, since a block is a person's (sunna#145) and the platform cannot
  # tell whether its reason still holds; a reopen makes it ready, and her
  # line takes it with its count fresh.
  test "a review blocked after its decision stays blocked through the rework; a reopen readies it",
       ctx do
    n = open_reviewed(ctx)
    rev = "#{n}.2"

    :ok =
      Sunna.queue_decide(
        ctx.h,
        n,
        rev,
        %{outcome: "changes", note: "Return to #{n}.1", return_to: "#{n}.1"},
        ctx.me
      )

    :ok = Sunna.queue_block(ctx.h, n, rev, "close the ended-review run", nil, ctx.me)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "redone"}, ctx.andrew)

    assert %{status: "blocked", view: "blocked"} = act(ctx, n, rev)
    assert {:rested, _nothing_ready} = WorkLoop.check(ctx.id)

    :ok = Sunna.queue_reopen(ctx.h, n, rev, "the revision is in; review it again", ctx.andrew)
    assert %{status: "pending", view: "ready"} = act(ctx, n, rev)
    assert {:started, ^rev} = WorkLoop.check(ctx.id)
    assert %{activity_runs: [%{act: ^rev, runs: 1}]} = Sunna.work_line(ctx.id)
  end

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == id))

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
        from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.WorkWorker", select: j.args)
      )
    end)
    |> Enum.filter(&(&1["resident_id"] == id and &1["turn"] != "check"))
  end

  defp clear_jobs do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.WorkWorker"))
    end)
  end
end
