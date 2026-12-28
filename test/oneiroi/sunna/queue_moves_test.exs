defmodule Oneiroi.Sunna.QueueMovesTest do
  @moduledoc """
  The move contract as the queue holds it, row by row (sunna#80 and the
  decisions that amend it): each permitted class of each move allowed,
  with history naming the real actor; the meaningful denials, which
  change nothing; and the state edges. A test here that disagreed with
  the contract would be a defect to report, never a reason to change it.
  The screen's doorway reaches the same commands (`queue_routes_test`),
  and her tools' (`queue_tools_test`, `queue_task_wait_disclosure_test`).
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id
    l = Actor.new(:resident, lily.id)

    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(lily.id, "laptop", [witness.id], l,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    :ok = Service.open_project(h, %{slug: "p", name: "P"}, l)

    %{
      h: h,
      w: Actor.new(:witness, witness.id),
      l: l,
      s: Actor.new(:resident, scarlett.id),
      work_line: Actor.new(:job, "sunna_work"),
      a_w: "witness:#{witness.id}",
      a_l: "resident:#{lily.id}",
      a_s: "resident:#{scarlett.id}",
      a_cc: "coder:#{lily.id}"
    }
  end

  # A task Lily owns: a step of Scarlett's, then a review of the
  # witness's, then a step of Lily's.
  defp task(ctx, layers \\ nil) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "done",
          layers:
            layers ||
              [
                [%{name: "Draft", type: "draft", assignee: ctx.a_s}],
                [%{name: "Look", type: "review", assignee: ctx.a_w, throwback: "1.1"}],
                [%{name: "After", type: "draft", assignee: ctx.a_l}]
              ]
        },
        ctx.l
      )

    n
  end

  defp act(ctx, n, id),
    do: Reads.task(ctx.h, n).layers |> List.flatten() |> Enum.find(&(&1.act_id == id))

  defp last(ctx, n), do: Reads.task(ctx.h, n).history |> List.last()

  defp refused_unchanged(ctx, n, id, fun) do
    before = act(ctx, n, id)
    assert {:error, %{kind: kind}} = fun.()
    assert act(ctx, n, id) == before
    kind
  end

  describe "take, finish, block and fail: may_work" do
    test "the assignee, the owner, a witness and the line each may; history names who", ctx do
      for {who, kind, id} <- [
            {ctx.s, "resident", ctx.s.id},
            {ctx.l, "resident", ctx.l.id},
            {ctx.w, "witness", ctx.w.id},
            {ctx.work_line, "job", "sunna_work"}
          ] do
        n = task(ctx)
        :ok = Service.take(ctx.h, n, "#{n}.1", who)
        assert %{what: "taken", actor_kind: ^kind, actor_id: ^id} = last(ctx, n)
        :ok = Service.fail(ctx.h, n, "#{n}.1", "broke", who)
        assert %{what: "failed", actor_kind: ^kind} = last(ctx, n)
      end
    end

    test "a resident neither assignee nor owner may not, and nothing changes", ctx do
      n = task(ctx, [[%{name: "Mine", type: "draft", assignee: ctx.a_l}]])

      for move <- [
            fn -> Service.take(ctx.h, n, "#{n}.1", ctx.s) end,
            fn -> Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.s) end,
            fn -> Service.block(ctx.h, n, "#{n}.1", "stuck", nil, ctx.s) end,
            fn -> Service.fail(ctx.h, n, "#{n}.1", "broke", ctx.s) end
          ] do
        assert refused_unchanged(ctx, n, "#{n}.1", move) == :sunna_queue_not_yours
      end
    end

    test "an unknown step is taken by any member, and becomes theirs", ctx do
      n = task(ctx, [[%{name: "Anyone", type: "draft", assignee: "unknown"}]])
      :ok = Service.take(ctx.h, n, "#{n}.1", ctx.s)
      assert %{assignee: assignee, status: "active"} = act(ctx, n, "#{n}.1")
      assert assignee == ctx.a_s
    end

    test "a Claude Code step is hers to work, never another resident's", ctx do
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.a_cc}]])

      assert refused_unchanged(ctx, n, "#{n}.1", fn ->
               Service.fail(ctx.h, n, "#{n}.1", "broke", ctx.s)
             end) == :sunna_queue_not_yours

      :ok = Service.fail(ctx.h, n, "#{n}.1", "broke", ctx.l)
    end

    test "finish and fail take a ready step with no take; block takes a later layer's", ctx do
      n = task(ctx)
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.s)
      assert %{status: "done"} = act(ctx, n, "#{n}.1")

      m = task(ctx)
      :ok = Service.fail(ctx.h, m, "#{m}.1", "broke", ctx.s)
      assert %{status: "failed"} = act(ctx, m, "#{m}.1")

      # Pending, in a layer not yet open.
      :ok = Service.block(ctx.h, m, "#{m}.3", "waiting on a word", nil, ctx.l)
      assert %{status: "blocked"} = act(ctx, m, "#{m}.3")
    end
  end

  describe "decide: the assignee alone" do
    test "a ready review is decided with no take, by its assignee", ctx do
      n = task(ctx)
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.s)
      :ok = Service.decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "fine"}, ctx.w)
      assert %{status: "done"} = act(ctx, n, "#{n}.2")
    end

    test "a witness deciding a review not his, or the owner, is refused", ctx do
      n =
        task(ctx, [
          [%{name: "Draft", type: "draft", assignee: ctx.a_l}],
          [%{name: "Look", type: "review", assignee: ctx.a_s, throwback: "1.1"}]
        ])

      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.l)

      for who <- [ctx.w, ctx.l] do
        assert refused_unchanged(ctx, n, "#{n}.2", fn ->
                 Service.decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "x"}, who)
               end) == :sunna_queue_not_yours
      end
    end
  end

  describe "skip" do
    test "the owner and a witness skip any unfinished step, a blocked one included", ctx do
      n = task(ctx)
      :ok = Service.block(ctx.h, n, "#{n}.1", "stuck", nil, ctx.s)
      :ok = Service.skip(ctx.h, n, "#{n}.1", "not needed", ctx.l)
      assert %{status: "skipped"} = act(ctx, n, "#{n}.1")
      :ok = Service.skip(ctx.h, n, "#{n}.3", "not needed", ctx.w)
    end

    test "an assignee skips only an optional step", ctx do
      n =
        task(ctx, [
          [
            %{name: "Must", type: "draft", assignee: ctx.a_s},
            %{name: "May", type: "draft", assignee: ctx.a_s, optional: true}
          ]
        ])

      assert refused_unchanged(ctx, n, "#{n}.1", fn ->
               Service.skip(ctx.h, n, "#{n}.1", "no", ctx.s)
             end) == :sunna_queue_not_yours

      :ok = Service.skip(ctx.h, n, "#{n}.2", "optional", ctx.s)
    end
  end

  describe "reopen" do
    test "blocked or failed: whoever may work it", ctx do
      n = task(ctx)
      :ok = Service.fail(ctx.h, n, "#{n}.1", "broke", ctx.s)
      :ok = Service.reopen(ctx.h, n, "#{n}.1", "fixed", ctx.s)
      assert %{status: "pending"} = act(ctx, n, "#{n}.1")
    end

    test "done or skipped: the owner or a witness, never another resident", ctx do
      n = task(ctx)
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.s)

      assert refused_unchanged(ctx, n, "#{n}.1", fn ->
               Service.reopen(ctx.h, n, "#{n}.1", "again", ctx.s)
             end) == :sunna_queue_not_yours

      :ok = Service.reopen(ctx.h, n, "#{n}.1", "again", ctx.w)
      assert %{status: "pending"} = act(ctx, n, "#{n}.1")
    end

    test "refused when later work has finished or awaits its merge; later taken work returns",
         ctx do
      n = task(ctx)
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.s)
      :ok = Service.decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "fine"}, ctx.w)
      :ok = Service.take(ctx.h, n, "#{n}.3", ctx.l)

      assert {:error, %{site: :sunna_queue_reopen_moved_on}} =
               Service.reopen(ctx.h, n, "#{n}.1", "again", ctx.l)

      # The review reopened sends the taken step after it back.
      :ok = Service.reopen(ctx.h, n, "#{n}.2", "look again", ctx.l)
      assert %{status: "pending"} = act(ctx, n, "#{n}.3")
      assert Enum.any?(Reads.task(ctx.h, n).history, &(&1.what == "returned to waiting"))
    end

    test "a review awaiting its merge counts as moved past", ctx do
      n =
        task(ctx, [
          [%{name: "Build", type: "implement", assignee: ctx.a_cc}],
          [
            %{
              name: "PR",
              type: "review",
              assignee: ctx.a_w,
              artifact: "github:pr/9",
              destination: "main",
              action: "merge",
              throwback: "1.1"
            }
          ]
        ])

      :ok = Service.hand_off(ctx.h, n, "#{n}.1", "go", ctx.l)
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{result: "github:pr/9"}, ctx.l)

      :ok =
        Service.decide(ctx.h, n, "#{n}.2", %{outcome: "approved", pin: "c3", note: "ok"}, ctx.w)

      assert %{awaiting_merge: true} = act(ctx, n, "#{n}.2")

      assert {:error, %{site: :sunna_queue_reopen_moved_on}} =
               Service.reopen(ctx.h, n, "#{n}.1", "again", ctx.l)
    end

    test "reopening done work in a complete task opens the task", ctx do
      n = task(ctx, [[%{name: "One", type: "draft", assignee: ctx.a_l}]])
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.l)
      assert Reads.task(ctx.h, n).task.status == "complete"
      :ok = Service.reopen(ctx.h, n, "#{n}.1", "again", ctx.l)
      assert %{task: %{status: "open"}, closed: nil} = Reads.task(ctx.h, n)
    end
  end

  describe "assign, hand_off, own_layer" do
    test "assign: a witness, the owner or the assignee; another resident never", ctx do
      n = task(ctx)

      assert refused_unchanged(ctx, n, "#{n}.3", fn ->
               Service.assign(ctx.h, n, "#{n}.3", ctx.a_s, "yours", ctx.s)
             end) == :sunna_queue_not_yours

      :ok = Service.assign(ctx.h, n, "#{n}.1", ctx.a_l, "yours", ctx.s)
      :ok = Service.assign(ctx.h, n, "#{n}.1", ctx.a_s, "back", ctx.l)
      :ok = Service.assign(ctx.h, n, "#{n}.1", ctx.a_l, "again", ctx.w)
    end

    test "hand_off: a witness or the resident whose Claude Code it is", ctx do
      n = task(ctx, [[%{name: "Build", type: "implement", assignee: ctx.a_cc}]])

      assert refused_unchanged(ctx, n, "#{n}.1", fn ->
               Service.hand_off(ctx.h, n, "#{n}.1", "go", ctx.s)
             end) == :sunna_queue_not_yours

      :ok = Service.hand_off(ctx.h, n, "#{n}.1", "go", ctx.w)
      assert %{handed_off: true} = act(ctx, n, "#{n}.1")
    end

    test "own_layer: the owner or a witness, never another resident", ctx do
      n =
        task(ctx, [
          [
            %{name: "A", type: "draft", assignee: ctx.a_s},
            %{name: "B", type: "draft", assignee: ctx.a_s}
          ]
        ])

      assert refused_unchanged(ctx, n, "#{n}.2", fn ->
               Service.own_layer(ctx.h, n, "#{n}.2", "after", ctx.s)
             end) == :sunna_queue_not_yours

      :ok = Service.own_layer(ctx.h, n, "#{n}.2", "after", ctx.l)
    end
  end
end
