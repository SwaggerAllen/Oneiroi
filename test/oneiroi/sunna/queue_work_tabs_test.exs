defmodule Oneiroi.Sunna.QueueWorkTabsTest do
  @moduledoc """
  What Work's tabs read off the house queue (task #50): the waiting
  view's two groups (sunna#191), Questions (client#34), Records by slot
  with what is operative first (client#35), a task's counts (client#85)
  and the tasks a document is being worked on in (seshat#129).
  """
  # Sync: the queue's process manager is one process for the whole node.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Clock.Fake, as: FakeClock
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Store.Queue, as: S

  @design "lily:design/plan.md"
  @pr "github:pr/5"

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    other = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, lily.id)

    # Her Claude Code is attached, so it may hold a step (sunna#117).
    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(lily.id, "laptop", [witness.id], me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, andrew)

    %{
      h: h,
      andrew: andrew,
      me: me,
      her: "resident:#{lily.id}",
      code: "coder:#{lily.id}",
      his: "witness:#{witness.id}",
      scarlett: "resident:#{scarlett.id}",
      scarlett_actor: Actor.new(:resident, scarlett.id),
      other_actor: Actor.new(:resident, other.id)
    }
  end

  defp open(ctx, slug, layers, owner \\ nil) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: slug,
          outcome: "done",
          owner: owner || ctx.her,
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  defp step(who, type, attrs \\ %{}), do: Map.merge(%{type: type, assignee: who}, attrs)
  defp acts(cards), do: Enum.map(cards, & &1.act)

  describe "the waiting view's two groups (sunna#191)" do
    test "a later review is later, never now, until its layer opens; then now once", ctx do
      n = open(ctx, "w", [[step(ctx.her, "draft")], [step(ctx.his, "review")]])

      assert Sunna.queue_waiting_now(ctx.h, ctx.his) == []

      w = Sunna.queue_waiting_on(ctx.h, ctx.his)
      assert w.now == []
      assert [%{act: act, until: until}] = w.later
      assert act == "#{n}.2"
      assert until == "task ##{n}'s layer 2 opens"

      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{}, ctx.me)

      assert ["#{n}.2"] == acts(Sunna.queue_waiting_now(ctx.h, ctx.his))
      assert Sunna.queue_waiting_on(ctx.h, ctx.his).later == []
    end

    test "an approved review waiting on its merge is not counted", ctx do
      n = open(ctx, "m", [[step(ctx.his, "review")]])
      assert ["#{n}.1"] == acts(Sunna.queue_waiting_now(ctx.h, ctx.his))

      # Approved and waiting on its pull request's merge, as the
      # projection holds it (sunna#118).
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.update_all(
          from(a in S.Activity, where: a.household_id == ^ctx.h and a.act_id == ^"#{n}.1"),
          set: [status: "active", view: "active", awaiting_merge: true]
        )
      end)

      assert Sunna.queue_waiting_now(ctx.h, ctx.his) == []

      assert [%{until: "its pull request merges"}] =
               Sunna.queue_waiting_on(ctx.h, ctx.his).later
    end

    test "a step of a task waiting on another is later until the wait ends", ctx do
      a = open(ctx, "a", [[step(ctx.his, "draft")]])
      b = open(ctx, "b", [[step(ctx.her, "draft")]])
      :ok = Sunna.queue_task_wait(ctx.h, b, a, "after a", ctx.andrew)

      assert Sunna.queue_waiting_now(ctx.h, ctx.her) == []
      assert [%{act: act, until: until}] = Sunna.queue_waiting_on(ctx.h, ctx.her).later
      assert act == "#{b}.1"
      assert until == "task ##{a} is complete (sunna#144)"

      :ok = Sunna.queue_finish(ctx.h, a, "#{a}.1", %{}, ctx.andrew)
      assert ["#{b}.1"] == acts(Sunna.queue_waiting_now(ctx.h, ctx.her))
      assert Sunna.queue_waiting_on(ctx.h, ctx.her).later == []
    end

    test "her Claude Code's ready step and an open question of hers are hers now", ctx do
      n = open(ctx, "c", [[step(ctx.code, "implement"), step(ctx.his, "draft")]])

      {:ok, q} =
        Sunna.queue_add_question(
          ctx.h,
          n,
          %{asks: "#{n}.2", answerer: ctx.her, decision: "Which way?", lean: "This way."},
          ctx.andrew
        )

      # The step among the activities, the question among the questions
      # (sunna#197), both in the first group.
      waiting = Sunna.queue_waiting_on(ctx.h, ctx.her)
      assert acts(waiting.now) == ["#{n}.1"]
      assert [%{citation: ^q}] = waiting.questions
      # Asked for by the Claude Code's own assignee, the same.
      by_code = Sunna.queue_waiting_on(ctx.h, ctx.code)
      assert acts(by_code.now) == acts(waiting.now)
      assert by_code.questions == waiting.questions

      # Blocked, it goes to later (a reading), never in both.
      :ok = Sunna.queue_block(ctx.h, n, "#{n}.1", "stuck", nil, ctx.andrew)
      assert [] = acts(Sunna.queue_waiting_now(ctx.h, ctx.her))
      assert [%{citation: ^q}] = Sunna.queue_waiting_on(ctx.h, ctx.her).questions

      assert [%{until: "it is unblocked: stuck"}] =
               Sunna.queue_waiting_on(ctx.h, ctx.her).later
    end
  end

  describe "Questions (client#34)" do
    test "one answerer's open questions across tasks, oldest first; answered ones apart", ctx do
      a = open(ctx, "qa", [[step(ctx.her, "draft")]])
      b = open(ctx, "qb", [[step(ctx.her, "draft")]])

      ask = fn n ->
        {:ok, q} =
          Sunna.queue_add_question(
            ctx.h,
            n,
            %{asks: "#{n}.1", answerer: ctx.his, decision: "Go?", lean: "Go."},
            ctx.me
          )

        q
      end

      q1 = ask.(b)

      # A minute on, the second.
      now = Clock.now()
      on_exit(fn -> FakeClock.put(now) end)
      FakeClock.put(DateTime.add(now, 60))
      q2 = ask.(a)

      open_ones = Sunna.queue_questions(ctx.h, %{answerer: ctx.his, status: ["open"]})

      # Oldest first, whatever the task numbers say; each with how long
      # it has been open.
      assert Enum.map(open_ones, & &1.citation) == [q1, q2]
      assert Enum.all?(open_ones, &(is_nil(&1.answered_at) and is_integer(&1.open_for)))

      assert [%{citation: ^q2}] =
               Sunna.queue_questions(ctx.h, %{task: a, status: ["open"]})

      :ok = Sunna.queue_answer_question(ctx.h, b, q1, "Yes.", ctx.andrew)

      assert [%{citation: ^q2}] = Sunna.queue_open_questions(ctx.h, ctx.his)

      assert [%{citation: ^q1, answered_at: %DateTime{}, answer: "Yes."}] =
               Sunna.queue_questions(ctx.h, %{answerer: ctx.his, status: ["answered"]})

      # The task page counts its open questions (client#85).
      assert %{open_questions: 0} = Sunna.queue_task(ctx.h, b)
      assert %{open_questions: 1} = Sunna.queue_task(ctx.h, a)
    end
  end

  describe "Records (client#35)" do
    setup ctx do
      n =
        open(ctx, "r", [
          [step(ctx.her, "draft", %{name: "Draft", artifact: @design, slot: "design"})],
          [step(ctx.his, "review", %{name: "Review", artifact: @design, slot: "design"})],
          [step(ctx.code, "implement", %{name: "Build", artifact: @pr, slot: "pr"})],
          [
            step(ctx.his, "review", %{name: "PR review", artifact: @pr, slot: "pr"}),
            step(ctx.scarlett, "review", %{name: "Her PR review", artifact: @pr, slot: "pr"})
          ]
        ])

      :ok = Sunna.queue_attach_document(ctx.h, n, "lily:notes/src.md", nil, ctx.andrew)
      %{n: n}
    end

    defp records(ctx, filter, viewer \\ nil),
      do: Sunna.queue_records(ctx.h, filter, viewer || ctx.andrew)

    defp group(task, name), do: Enum.find(task.groups, &(&1.group == name))

    test "the design leads with its operative pin, its two earlier pins superseded", ctx do
      n = ctx.n
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{pin: "p1"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "changes", pin: "p1", head: "p1", return_to: "#{n}.1", note: "again"},
          ctx.andrew
        )

      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{pin: "p2"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: "p3", head: "p3", note: "good"},
          ctx.andrew
        )

      assert [task] = records(ctx, %{task: n})
      assert task.may_move

      assert %{records: [design]} = group(task, "proposal")

      assert %{
               key: "lily:design/plan.md",
               slot: "design",
               attached: false,
               operative: %{citation: "lily:design/plan.md@p3", pin: "p3", why: why},
               superseded: [
                 %{pin: "p2", superseded_by: "p3"},
                 %{pin: "p1", superseded_by: "p2", citation: "lily:design/plan.md@p1"}
               ]
             } = design

      assert why == "#{n}.2 decided: approved"

      # The review's decisions, each at the pin it decided on.
      assert %{records: [evidence]} = group(task, "review_evidence")

      assert %{
               role: "review",
               operative: %{pin: "p3", why: decided},
               superseded: [%{pin: "p1", superseded_by: "p3"}]
             } = evidence

      assert decided == "#{n}.2 approved"

      assert %{records: [%{key: "github:pr/5.md", operative: %{pin: nil}, matched_by: [her]}]} =
               group(task, "pr")

      # Her Claude Code's step is hers.
      assert her == ctx.her

      assert %{records: [%{key: "lily:notes/src.md", attached: true, role: "source"}]} =
               group(task, "supporting")
    end

    test "the assignee filter matches open-layer steps only, and combines with the picker",
         ctx do
      n = ctx.n
      m = open(ctx, "r2", [[step(ctx.her, "draft", %{artifact: "lily:notes/other.md"})]])

      # The draft is hers now; his review and the PR reviews wait in
      # later layers and match nothing.
      assert [%{number: ^n} = t, %{number: ^m}] = records(ctx, %{who: ctx.her})
      assert [%{group: "proposal", records: [%{key: "lily:design/plan.md"}]}] = t.groups
      assert records(ctx, %{who: ctx.his}) == []

      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{pin: "p1"}, ctx.me)

      # His ready review is on the design: that record alone, never the
      # pull request he reviews later.
      assert [%{number: ^n, groups: [%{group: "proposal", records: [design]}]}] =
               records(ctx, %{who: ctx.his})

      assert design.matched_by == [ctx.his]

      assert design.operative == %{
               citation: "#{@design}@p1",
               pin: "p1",
               why: "#{n}.2 is ready on it"
             }

      # The picker and the filter combine; the picker alone lists the task.
      assert [%{number: ^m}] = records(ctx, %{who: ctx.her, task: m})
      assert records(ctx, %{who: ctx.his, task: m}) == []
      assert [%{number: ^m, groups: [%{group: "supporting"}]}] = records(ctx, %{task: m})

      # Her Claude Code's step counts as hers.
      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: "p1", head: "p1", note: "good"},
          ctx.andrew
        )

      assert [
               %{number: ^n, groups: [%{group: "pr", records: [%{key: "github:pr/5.md"}]}]},
               %{number: ^m}
             ] =
               records(ctx, %{who: ctx.her})

      assert [%{number: ^n}, %{number: ^m}] = records(ctx, %{who: ctx.code})
    end

    test "may_move: the owner, a witness and an activity's holder, nobody else", ctx do
      may = fn viewer -> hd(records(ctx, %{task: ctx.n}, viewer)).may_move end

      assert may.(ctx.andrew)
      assert may.(ctx.me)
      assert may.(ctx.scarlett_actor)
      refute may.(ctx.other_actor)

      :ok = Sunna.queue_drop(ctx.h, ctx.n, "not now", ctx.andrew)
      refute may.(ctx.andrew)
    end

    test "an unfilled slot is a record; a document's current pin when nothing decided", ctx do
      n = open(ctx, "s", [[step(ctx.his, "review", %{artifact: "lily:notes/x.md@abc1234"})]])
      t = open(ctx, "u", [[step(ctx.her, "draft", %{artifact: "slot:design", slot: "design"})]])

      assert [%{groups: [%{group: "supporting", records: [r]}]}] = records(ctx, %{task: n})
      assert %{operative: %{pin: "abc1234", why: why}, superseded: []} = r
      assert why == "#{n}.1 is ready on it"

      assert [%{groups: [%{group: "proposal", records: [slot]}]}] = records(ctx, %{task: t})
      assert %{key: "slot:design", operative: %{citation: "slot:design", pin: nil}} = slot
    end
  end

  describe "the tasks working on a document (seshat#129)" do
    test "a ready or active step on it, at any pin, keyed as sunna#108 keys it", ctx do
      a = open(ctx, "d1", [[step(ctx.her, "draft", %{artifact: "lily:design/plan@abc1234"})]])

      b =
        open(ctx, "d2", [
          [step(ctx.his, "draft")],
          [step(ctx.his, "review", %{artifact: @design})]
        ])

      _c = open(ctx, "d3", [[step(ctx.her, "draft", %{artifact: "lily:design/other.md"})]])

      assert [%{number: ^a, title: "d1", project: "p"}] =
               Sunna.queue_tasks_working_on(ctx.h, "lily:design/plan.md")

      assert [%{number: ^a}] = Sunna.queue_tasks_working_on(ctx.h, "lily:design/plan@def5678")

      :ok = Sunna.queue_finish(ctx.h, b, "#{b}.1", %{}, ctx.andrew)

      assert [%{number: ^a}, %{number: ^b}] =
               Sunna.queue_tasks_working_on(ctx.h, "lily:design/plan.md")

      :ok = Sunna.queue_finish(ctx.h, a, "#{a}.1", %{pin: "abc"}, ctx.me)
      assert [%{number: ^b}] = Sunna.queue_tasks_working_on(ctx.h, @design)
    end
  end
end
