defmodule Oneiroi.Sunna.TaskPageActionsTest do
  @moduledoc """
  The task page's one check per action (sunna/queue#22) and its five new
  refusals (sunna/queue#23 to #25, sunna/work#7 and #8): screen:next-house's
  *Task page above the fold*, its server examples by number. Example 14
  is the agreement: for every fixture sunna/queue#22 lists, every step,
  action and viewer, the real command against the real read
  (\`Sunna.queue_actions/3\`, the list the task page and the queue tool
  give), accepted exactly when the list offers the action enabled, its
  refusal's words among the list's reasons when it is disabled, and
  refused when the list leaves it out; a refused command writes nothing.
  """
  use Oneiroi.DataCase, async: false
  use ExUnitProperties

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Checks
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Rules

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    other = Fixtures.resident!(witness)
    h = witness.id
    l = Actor.new(:resident, lily.id)

    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(lily.id, "laptop", [witness.id], l,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    :ok = Service.open_project(h, %{slug: "p", name: "P"}, l)
    w = Actor.new(:witness, witness.id)

    ctx = %{
      h: h,
      w: w,
      l: l,
      s: Actor.new(:resident, scarlett.id),
      o: Actor.new(:resident, other.id),
      a_w: "witness:#{witness.id}",
      a_l: "resident:#{lily.id}",
      a_s: "resident:#{scarlett.id}",
      a_o: "resident:#{other.id}",
      a_cc: "coder:#{lily.id}"
    }

    # A task to wait on, never touched.
    Map.put(ctx, :spare, open(ctx, [[%{name: "Spare", type: "draft", assignee: ctx.a_o}]]))
  end

  # ---- fixtures ----

  defp open(ctx, layers, owner \\ nil) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "done",
          layers: layers
        },
        owner || ctx.l
      )

    n
  end

  defp draft(who), do: %{name: "Draft", type: "draft", assignee: who}

  defp review(who, extra \\ %{}),
    do: Map.merge(%{name: "Look", type: "review", assignee: who}, extra)

  # Lily owns it: Scarlett's draft, the witness's review, Lily's step.
  defp plain(ctx),
    do: open(ctx, [[draft(ctx.a_s)], [review(ctx.a_w, %{throwback: "1.1"})], [draft(ctx.a_l)]])

  defp id(n, k), do: "#{n}.#{k}"

  # Lily owns it: Scarlett's draft beside the other member's, the
  # witness's review, Lily's step.
  defp shared(ctx),
    do:
      open(ctx, [
        [draft(ctx.a_s), draft(ctx.a_o)],
        [review(ctx.a_w, %{throwback: "1.1"})],
        [draft(ctx.a_l)]
      ])

  # The block the work line writes for spent runs, as its holder.
  defp spent!(c, n, act, who \\ nil) do
    :ok =
      Service.block(
        c.h,
        n,
        act,
        Rules.out_of_runs() <>
          ": 5 runs with nothing moving; your witness gives them back on its task",
        nil,
        who || c.s
      )
  end

  defp fixtures do
    %{
      "ready" => fn c -> plain(c) end,
      "waiting" => fn c -> plain(c) end,
      "active" => fn c ->
        n = plain(c)
        :ok = Service.take(c.h, n, id(n, 1), c.s)
        n
      end,
      "listening" => fn c ->
        n = open(c, [[draft(c.a_s)], [review(c.a_w)]])
        :ok = Service.take(c.h, n, id(n, 1), c.s)

        {:ok, _} =
          Sunna.queue_listen(
            c.h,
            n,
            id(n, 1),
            %{events: [%{kind: "research", number: 12, request: %{status: "open"}}], hours: nil},
            c.s
          )

        n
      end,
      "blocked" => fn c ->
        n = plain(c)
        :ok = Service.block(c.h, n, id(n, 1), "stuck on a word", nil, c.s)
        n
      end,
      "failed" => fn c ->
        n = plain(c)
        :ok = Service.fail(c.h, n, id(n, 1), "it broke", c.s)
        n
      end,
      "out of runs" => fn c ->
        n = plain(c)

        :ok =
          Service.block(
            c.h,
            n,
            id(n, 1),
            Rules.out_of_runs() <>
              ": 5 runs with nothing moving; your witness gives them back on its task",
            nil,
            c.s
          )

        n
      end,
      # sunna/work#7's gate on a move to its own layer: the step out of
      # runs shares its layer, so the owner could move it (198.10).
      "out of runs, sharing its layer" => fn c ->
        n = shared(c)
        spent!(c, n, id(n, 1))
        n
      end,
      # Skipped while out of runs, its count started over; its owner may
      # reopen it, left as it is (198.8/q3).
      "skipped out of runs" => fn c ->
        n = shared(c)
        spent!(c, n, id(n, 1))
        :ok = Service.skip(c.h, n, id(n, 1), "not needed", c.l)
        n
      end,
      "done" => fn c ->
        n = plain(c)
        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        n
      end,
      "skipped" => fn c ->
        n = plain(c)
        :ok = Service.skip(c.h, n, id(n, 1), "not needed", c.l)
        n
      end,
      "unknown holder" => fn c -> open(c, [[draft("unknown")], [review(c.a_w)]]) end,
      "awaiting merge" => fn c ->
        n =
          open(c, [
            [draft(c.a_s)],
            [review(c.a_w, %{artifact: "github/owner/repo:pr/7", action: "merge"})],
            [draft(c.a_l)]
          ])

        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)

        :ok =
          Service.decide(
            c.h,
            n,
            id(n, 2),
            %{outcome: "approved", pin: "abc1234", note: "yes"},
            c.w
          )

        n
      end,
      "awaiting release" => fn c ->
        n = open(c, [[draft(c.a_s)], [%{name: "Ship", type: "release", assignee: c.a_w}]])
        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        n
      end,
      "waived" => fn c ->
        n = open(c, [[draft(c.a_s)], [review(c.a_l)], [draft(c.a_s)]])
        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        :ok = Service.decide(c.h, n, id(n, 2), %{outcome: "waived", note: "no need"}, c.l)
        n
      end,
      "waived ahead" => fn c ->
        n = open(c, [[draft(c.a_s)], [review(c.a_l)], [draft(c.a_s)]])
        :ok = Service.decide(c.h, n, id(n, 2), %{outcome: "waived", note: "ahead"}, c.l)
        n
      end,
      "promote-to-house" => fn c ->
        open(c, [
          [
            %{
              name: "Share",
              type: "promote-to-house",
              assignee: c.a_l,
              artifact: "lily:design/x.md"
            }
          ],
          [review(c.a_w)]
        ])
      end,
      "review before gated work" => fn c ->
        n =
          open(c, [
            [draft(c.a_s)],
            [
              review(c.a_w, %{
                artifact: "github/owner/repo:pr/8",
                action: "merge",
                destination: "staging"
              })
            ],
            [
              %{
                name: "Merge",
                type: "merge",
                assignee: c.a_w,
                artifact: "github/owner/repo:pr/8",
                destination: "staging"
              }
            ]
          ])

        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        n
      end,
      "merge review without a pull request" => fn c ->
        n =
          open(c, [
            [draft(c.a_s)],
            [review(c.a_w, %{artifact: "lily:design/x.md", action: "merge"})]
          ])

        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        n
      end,
      "marked" => fn c ->
        n = plain(c)

        {:ok, _} =
          Sunna.queue_action(
            c.h,
            "mark",
            %{"task" => n, "question" => "Still needed?", "answerer" => c.a_w},
            c.s
          )

        n
      end,
      "complete" => fn c ->
        n = open(c, [[draft(c.a_s)]])
        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        n
      end,
      "dropped" => fn c ->
        n = plain(c)
        :ok = Service.drop(c.h, n, "not wanted", c.l)
        n
      end,
      "coder step, another's task" => fn c ->
        open(c, [[%{name: "Build", type: "implement", assignee: c.a_cc}], [review(c.a_w)]], c.s)
      end,
      "coder step" => fn c ->
        open(c, [[%{name: "Build", type: "implement", assignee: c.a_cc}], [review(c.a_w)]])
      end,
      "question open" => fn c ->
        n = plain(c)
        :ok = Service.take(c.h, n, id(n, 1), c.s)

        {:ok, _} =
          Service.add_question(
            c.h,
            n,
            %{asks: id(n, 1), answerer: c.a_w, decision: "Which?", lean: "This one"},
            c.s
          )

        n
      end,
      "waits on a task" => fn c ->
        n = plain(c)
        :ok = Service.set_task_wait(c.h, n, c.spare, "after it", c.l)
        n
      end,
      # The waits sunna/queue#55 to #58 hold, each read through the same
      # completion guards the commands use (Acts.over?/2, completed?/1).
      "wait set late on a started step" => fn c ->
        n = plain(c)
        :ok = Service.take(c.h, n, id(n, 1), c.s)
        :ok = Service.set_task_wait(c.h, n, c.spare, "after it", c.w)
        n
      end,
      "close held by a wait" => fn c ->
        n = open(c, [[draft(c.a_s)]])
        :ok = Service.take(c.h, n, id(n, 1), c.s)
        :ok = Service.set_task_wait(c.h, n, c.spare, "after it", c.w)
        :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
        n
      end,
      "completion held by a wait" => fn c -> completion_held(c) end,
      "completion held by a wait, marked" => fn c ->
        n = completion_held(c)

        {:ok, _} =
          Sunna.queue_action(
            c.h,
            "mark",
            %{"task" => n, "question" => "Still needed?", "answerer" => c.a_w},
            c.s
          )

        n
      end
    }
  end

  # Every step done while the task waits, by its release settling at
  # main after the wait was set: the completion held (sunna/queue#58).
  defp completion_held(c) do
    n = open(c, [[draft(c.a_s)], [%{name: "Ship", type: "release", assignee: c.a_w}]])
    :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
    :ok = Service.set_task_wait(c.h, n, c.spare, "after it", c.w)
    :ok = Service.settle_release(c.h, n, id(n, 2), "feed601aaaa", Actor.platform())
    %{state: "completion_held"} = Map.fetch!(Reads.wait_banners(c.h, [n]), n)
    %{status: "open"} = Reads.task(c.h, n).task
    n
  end

  # ---- the real commands, with valid inputs ----

  defp step_presses(c, n, a, actor) do
    act = a.act_id

    %{
      "take" => fn ->
        Service.take(c.h, n, act, actor)
      end,
      "finish" => fn ->
        Service.finish(c.h, n, act, %{note: "check", pin: gated_pin(c, n, a)}, actor)
      end,
      "fail" => fn ->
        Service.fail(c.h, n, act, "check", actor)
      end,
      "block" => fn ->
        Service.block(c.h, n, act, "check", nil, actor)
      end,
      "skip" => fn ->
        Service.skip(c.h, n, act, "check", actor)
      end,
      "reopen" => fn ->
        Service.reopen(c.h, n, act, "check", actor)
      end,
      "assign" => fn ->
        Service.assign(c.h, n, act, other_holder(c, a), nil, actor)
      end,
      "hand_off" => fn ->
        Service.hand_off(c.h, n, act, "check", actor)
      end,
      "own_layer" => fn ->
        Service.own_layer(c.h, n, act, "check", actor)
      end,
      "attach_pr" => fn ->
        Service.attach_pr(c.h, n, act, pr(a), nil, actor)
      end,
      "unwaive" => fn ->
        Service.withdraw_waiver(c.h, n, act, "check", actor)
      end,
      "withdraw_close" => fn ->
        Service.withdraw_held_close(c.h, n, act, "check", actor)
      end,
      "runs_back" => fn ->
        Sunna.queue_runs_back(c.h, n, act, "check", actor)
      end,
      "ask" => fn ->
        Service.add_question(
          c.h,
          n,
          %{asks: act, answerer: answerer(c, actor), decision: "Which?", lean: "This"},
          actor
        )
      end,
      "approve" => fn ->
        Service.decide(
          c.h,
          n,
          act,
          %{outcome: "approved", pin: pin_of(a.artifact) || "check", note: "check"},
          actor
        )
      end,
      "waive" => fn ->
        Service.decide(c.h, n, act, %{outcome: "waived", note: "check"}, actor)
      end,
      "changes" => fn ->
        Service.decide(
          c.h,
          n,
          act,
          %{
            outcome: "changes",
            pin: pin_of(a.artifact) || "check",
            return_to: return_to(c, n, a),
            note: "check"
          },
          actor
        )
      end,
      "declined" => fn ->
        Service.decide(
          c.h,
          n,
          act,
          %{
            outcome: "declined",
            pin: pin_of(a.artifact) || "check",
            return_to: return_to(c, n, a),
            note: "check"
          },
          actor
        )
      end
    }
  end

  defp step_press(c, n, a, action, actor), do: Map.fetch!(step_presses(c, n, a, actor), action).()

  defp question_presses(c, n, q, actor) do
    %{
      "answer" => fn ->
        Service.answer_question(c.h, n, q.citation, "check", actor)
      end,
      "route" => fn ->
        Service.route_question(c.h, n, q.citation, c.a_w, "check", actor)
      end,
      "withdraw" => fn ->
        Service.withdraw_question(c.h, n, q.citation, "check", actor)
      end,
      "supersede" => fn ->
        Service.add_question(
          c.h,
          n,
          %{
            asks: q.asks,
            answerer: q.answerer,
            decision: "check",
            lean: "check",
            supersedes: q.citation
          },
          actor
        )
      end
    }
  end

  defp question_press(c, n, q, action, actor),
    do: Map.fetch!(question_presses(c, n, q, actor), action).()

  defp task_presses(c, n, on, actor) do
    args = fn kv -> Map.put(kv, "task", n) end

    %{
      "new_activity" => fn ->
        Service.edit_layers(c.h, n, same_layers(c, n), "check", actor)
      end,
      "wait" => fn ->
        Service.set_task_wait(c.h, n, c.spare, "check", actor)
      end,
      "stop_waiting" => fn ->
        Service.clear_task_wait(c.h, n, on, "check", actor)
      end,
      "labels" => fn ->
        Sunna.queue_action(c.h, "task_labels", args.(%{"add" => ["bug"]}), actor)
      end,
      "priority" => fn ->
        Sunna.queue_action(c.h, "task_priority", args.(%{"priority" => 2}), actor)
      end,
      "mark" => fn ->
        Sunna.queue_action(c.h, "mark", args.(%{"question" => "check"}), actor)
      end,
      "mark_concern" => fn ->
        Sunna.queue_action(c.h, "mark_concern", args.(%{"concern" => "check"}), actor)
      end,
      "mark_proceed" => fn ->
        Sunna.queue_action(
          c.h,
          "mark_answer",
          args.(%{"answer" => "proceed", "note" => "check"}),
          actor
        )
      end,
      "mark_revise" => fn ->
        Sunna.queue_action(
          c.h,
          "mark_answer",
          args.(%{
            "answer" => "proceed_revised",
            "outcome" => "done",
            "class" => "clarification",
            "note" => "check"
          }),
          actor
        )
      end,
      "mark_drop" => fn ->
        Sunna.queue_action(
          c.h,
          "mark_answer",
          args.(%{"answer" => "drop", "note" => "check"}),
          actor
        )
      end,
      "mark_refer" => fn ->
        Sunna.queue_action(
          c.h,
          "mark_refer",
          args.(%{"recommendation" => "drop", "note" => "check"}),
          actor
        )
      end,
      "mark_withdraw" => fn ->
        Sunna.queue_action(c.h, "mark_withdraw", args.(%{"reason" => "check"}), actor)
      end,
      "waive_all" => fn ->
        Service.stand_waiver(c.h, n, "check", actor)
      end,
      "unwaive_all" => fn ->
        Service.withdraw_waiver(c.h, n, nil, "check", actor)
      end,
      "note" => fn ->
        Service.note_task(c.h, n, "check", actor)
      end,
      "reset" => fn ->
        Service.reset_template(c.h, n, nil, nil, actor, house: true)
      end,
      "reset_documents" => fn ->
        Service.reset_documents(c.h, n, nil, actor)
      end,
      "drop" => fn ->
        Service.drop(c.h, n, "check", actor)
      end,
      "archive" => fn ->
        Service.archive(c.h, n, "check", actor)
      end
    }
  end

  defp task_press(c, n, action, on, actor),
    do: Map.fetch!(task_presses(c, n, on, actor), action).()

  defp accepted?(:ok), do: true
  defp accepted?({:ok, _}), do: true
  defp accepted?(_), do: false

  defp gated_pin(c, n, a) do
    Enum.find_value(steps(c, n), fn x ->
      x.type == "review" and x.layer == a.layer - 1 and x.artifact == a.artifact and
        x.approved_pin
    end)
  end

  defp pin_of(artifact) when is_binary(artifact) do
    case String.split(artifact, "@", parts: 2) do
      [_, pin] when pin != "" -> pin
      _ -> nil
    end
  end

  defp pin_of(_), do: nil

  defp pr(a),
    do:
      if(is_binary(a.artifact) and Rules.pr_citation?(a.artifact),
        do: a.artifact,
        else: "github/owner/repo:pr/1"
      )

  # The step it sends back to, on this task (a fresh copy's ids are its own).
  defp return_to(c, n, a) do
    case a.throwback do
      t when is_binary(t) -> id(n, t |> String.split(".") |> List.last())
      nil -> Enum.find_value(steps(c, n), &(&1.layer < a.layer && &1.act_id))
    end
  end

  defp other_holder(c, %{type: "implement"} = a) do
    Enum.find_value(Reads.builders(c.h), fn id -> "coder:#{id}" != a.assignee && "coder:#{id}" end) ||
      "unknown"
  end

  defp other_holder(c, a) do
    members = Enum.map(Reads.members(c.h), & &1.assignee)
    Enum.find(members, &(&1 != a.assignee)) || "unknown"
  end

  defp answerer(c, actor) do
    me = Rules.assignee_of_actor(actor)
    members = Enum.map(Reads.members(c.h), & &1.assignee)

    Enum.find(members, &(&1 != me and String.starts_with?(&1, "witness:"))) ||
      Enum.find(members, &(&1 != me))
  end

  defp same_layers(c, n),
    do: Enum.map(Reads.task(c.h, n).layers, fn l -> Enum.map(l, &%{"id" => &1.act_id}) end)

  defp steps(c, n), do: List.flatten(Reads.task(c.h, n).layers)

  defp viewers(c), do: [{"witness", c.w}, {"owner", c.l}, {"holder", c.s}, {"other member", c.o}]

  # What the task records: its history and its steps, to hold a refused
  # press to writing nothing.
  defp record(c, n) do
    page = Reads.task(c.h, n)

    {length(page.history),
     Enum.map(List.flatten(page.layers), &{&1.act_id, &1.status, &1.assignee}), page.task.status,
     page.task.mark}
  end

  # ---- example 14 ----

  # Every disagreement between the read's list and the real command, for
  # one fixture, each viewer, step, question and action.
  defp disagreements(c, name, build) do
    n = build.(c)

    for {who, actor} <- viewers(c),
        {label, entries, action, on, press} <- cases(c, n, actor),
        said = case_disagreement(c, n, build, find(entries, action, on), press),
        said != nil,
        do: {name, who, label, said}
  end

  defp find(entries, action, on), do: Enum.find(entries, &(&1.action == action and &1.on == on))

  defp cases(c, n, actor) do
    list = Sunna.queue_actions(c.h, n, actor)
    page = Reads.task(c.h, n)

    step_cases(c, page, list, actor) ++
      question_cases(c, page, list, actor) ++ task_cases(c, page, list, actor)
  end

  defp k(id), do: id |> String.split(".") |> List.last()

  defp step_cases(c, page, list, actor) do
    for a <- List.flatten(page.layers), action <- Checks.step_actions() do
      press = fn n2 -> step_press(c, n2, %{a | act_id: id(n2, k(a.act_id))}, action, actor) end
      {"#{k(a.act_id)} #{action}", Map.get(list.steps, a.act_id, []), action, nil, press}
    end
  end

  defp question_cases(c, page, list, actor) do
    for q <- page.questions || [], action <- Checks.question_actions() do
      press = fn n2 -> question_press(c, n2, same_question(c, n2, q), action, actor) end
      {"#{q.citation} #{action}", Map.get(list.questions, q.citation, []), action, nil, press}
    end
  end

  # The same question on a fresh copy of the task.
  defp same_question(c, n2, q),
    do: Enum.find(Reads.task(c.h, n2).questions, &(&1.n == q.n and k(&1.asks) == k(q.asks)))

  defp task_cases(c, page, list, actor) do
    for action <- Checks.task_actions(), on <- ons(action, page) do
      {"task #{action}", list.task, action, on, fn n2 -> task_press(c, n2, action, on, actor) end}
    end
  end

  defp ons("stop_waiting", page), do: Enum.map(page.waits_on || [], & &1.number)
  defp ons(_action, _page), do: [nil]

  defp case_disagreement(c, _n, build, %{enabled: true}, press) do
    n2 = build.(c)

    case press.(n2) do
      result ->
        if accepted?(result), do: nil, else: "enabled, but refused: #{words(result)}"
    end
  end

  defp case_disagreement(c, n, _build, entry, press) do
    before = record(c, n)
    result = press.(n)

    cond do
      accepted?(result) ->
        "#{if entry, do: "disabled", else: "left out"}, but accepted"

      record(c, n) != before ->
        "refused, but wrote"

      entry && words(result) not in Enum.map(entry.reasons, & &1.words) ->
        "disabled with #{inspect(Enum.map(entry.reasons, & &1.words))}, refused with #{inspect(words(result))}"

      true ->
        nil
    end
  end

  defp words({:error, e}), do: Checks.words(e)
  defp words(other), do: inspect(other)

  describe "example 14: the command is accepted exactly when the list offers it" do
    for name <-
          ~w(ready active listening blocked failed done skipped dropped complete marked waived) ++
            [
              "waiting",
              "out of runs",
              "out of runs, sharing its layer",
              "skipped out of runs",
              "unknown holder",
              "awaiting merge",
              "awaiting release",
              "waived ahead",
              "promote-to-house",
              "review before gated work",
              "merge review without a pull request",
              "coder step",
              "coder step, another's task",
              "question open",
              "waits on a task",
              "wait set late on a started step",
              "close held by a wait",
              "completion held by a wait",
              "completion held by a wait, marked"
            ] do
      @tag fixture: name
      test "on #{name}", c do
        build = Map.fetch!(fixtures(), unquote(name))
        assert disagreements(c, unquote(name), build) == []
      end
    end
  end

  # sunna/queue#22 against sunna/queue#55 to #60: a wait holds what the
  # platform offers and does, never a person's move, so no reason the
  # list gives for any viewer names the task waited on.
  describe "a waiting task's list" do
    for name <- [
          "waits on a task",
          "wait set late on a started step",
          "close held by a wait",
          "completion held by a wait",
          "completion held by a wait, marked"
        ] do
      test "gives no reason that is the wait, on #{name}", c do
        n = Map.fetch!(fixtures(), unquote(name)).(c)
        on = ~r/(?<![\w.])##{c.spare}\b/

        said =
          for {who, actor} <- viewers(c),
              list = Sunna.queue_actions(c.h, n, actor),
              entries = list.task ++ Enum.flat_map(list.steps, &elem(&1, 1)),
              %{reasons: reasons, action: action} <- entries,
              %{words: words} <- reasons,
              Regex.match?(on, words),
              do: {who, action, words}

        assert said == []
        assert "stop_waiting" in names(Sunna.queue_actions(c.h, n, c.w).task)
      end
    end
  end

  # ---- the examples by number, and the five refusals ----

  defp entry(list, action, on \\ nil), do: Enum.find(list, &(&1.action == action and &1.on == on))

  defp step_list(c, n, k, actor),
    do: Map.get(Sunna.queue_actions(c.h, n, actor).steps, id(n, k), [])

  defp names(list), do: list |> Enum.map(& &1.action) |> Enum.sort()

  describe "the task page's server examples" do
    test "3: an open question holds Finish and Skip with the server's words naming it", c do
      n = Map.fetch!(fixtures(), "question open").(c)
      finish = entry(step_list(c, n, 1, c.s), "finish")
      refute finish.enabled
      [reason | _] = finish.reasons
      assert reason.words =~ "#{n}.1/q1"
      {:error, e} = Service.finish(c.h, n, id(n, 1), %{note: "x"}, c.s)
      assert Checks.words(e) == reason.words
      skip = entry(step_list(c, n, 1, c.l), "skip")
      refute skip.enabled
      assert Enum.map(skip.reasons, & &1.words) == Enum.map(finish.reasons, & &1.words)
    end

    test "4: another member on someone else's active step has no move on it", c do
      n = Map.fetch!(fixtures(), "active").(c)
      assert step_list(c, n, 1, c.o) == []
    end

    test "5: a witness on a resident's ready step has Take, Block, Skip and Assign", c do
      n = plain(c)
      list = step_list(c, n, 1, c.w)
      for a <- ~w(take block skip assign), do: assert(entry(list, a).enabled, a)
    end

    test "6: a coder step not handed off: she and a witness take it, the witness hands it over",
         c do
      n = Map.fetch!(fixtures(), "coder step").(c)
      assert entry(step_list(c, n, 1, c.l), "take").enabled
      # The server lets her hand her own step over too (a difference from
      # example 6's text, recorded in the PR).
      assert entry(step_list(c, n, 1, c.l), "hand_off").enabled
      assert entry(step_list(c, n, 1, c.w), "take").enabled
      assert entry(step_list(c, n, 1, c.w), "hand_off").enabled
      assert step_list(c, n, 1, c.o) == []
    end

    test "7: a question on a review holds each decision with the same words", c do
      n = open(c, [[review(c.a_w)]])

      {:ok, _} =
        Service.add_question(
          c.h,
          n,
          %{asks: id(n, 1), answerer: c.a_l, decision: "Which?", lean: "This"},
          c.w
        )

      list = step_list(c, n, 1, c.w)

      for a <- ~w(approve changes declined waive) do
        e = entry(list, a)
        refute e.enabled, a
        assert hd(e.reasons).words =~ "#{n}.1/q1"
      end
    end

    test "8: a merge review with no pull request offers Attach PR to the right members only", c do
      n = open(c, [[draft(c.a_s)], [review(c.a_o, %{action: "merge"})]])

      for who <- [c.w, c.l, c.o, c.s],
          do: assert(entry(step_list(c, n, 2, who), "attach_pr"), inspect(who))

      stranger = Actor.new(:resident, Fixtures.resident!(Fixtures.account!()).id)
      assert Sunna.queue_actions(c.h, n, stranger) == nil
    end

    test "9: the mark holds Take with its words, Block still works, the answerer proceeds", c do
      n = Map.fetch!(fixtures(), "marked").(c)
      take = entry(step_list(c, n, 1, c.s), "take")
      refute take.enabled
      assert hd(take.reasons).site == "sunna_questionable"
      assert entry(step_list(c, n, 1, c.s), "block").enabled
      task = Sunna.queue_actions(c.h, n, c.w).task

      for a <- ~w(mark_proceed mark_revise mark_drop mark_refer),
          do: assert(entry(task, a).enabled, a)

      assert entry(Sunna.queue_actions(c.h, n, c.s).task, "mark_withdraw").enabled
      {:ok, _} = task_press(c, n, "mark_proceed", nil, c.w)
      assert entry(step_list(c, n, 1, c.s), "take").enabled
    end

    test "11 and S3 (sunna/queue#24): assigning a step to its holder is refused, writing nothing",
         c do
      n = Map.fetch!(fixtures(), "coder step").(c)
      :ok = Service.hand_off(c.h, n, id(n, 1), "yours", c.w)
      before = record(c, n)
      {:error, e} = Service.assign(c.h, n, id(n, 1), c.a_cc, nil, c.w)
      assert e.site == :sunna_queue_assign_already_holder
      assert Checks.words(e) =~ "It is already"
      assert record(c, n) == before
      assert Enum.find(steps(c, n), &(&1.act_id == id(n, 1))).assignee == c.a_cc
    end

    test "12: Finish on a listening step is enabled, says it ends the listening, and does", c do
      n = Map.fetch!(fixtures(), "listening").(c)
      finish = entry(step_list(c, n, 1, c.s), "finish")
      assert finish.enabled and finish.ends_listen
      :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
      assert Enum.find(steps(c, n), &(&1.act_id == id(n, 1))).status == "done"
    end

    test "13: a stale Finish is refused once a question opens, and the reread holds it", c do
      n = Map.fetch!(fixtures(), "active").(c)
      assert entry(step_list(c, n, 1, c.s), "finish").enabled

      {:ok, _} =
        Service.add_question(
          c.h,
          n,
          %{asks: id(n, 1), answerer: c.a_w, decision: "Which?", lean: "This"},
          c.l
        )

      before = record(c, n)
      {:error, e} = Service.finish(c.h, n, id(n, 1), %{note: "x"}, c.s)
      assert record(c, n) == before
      finish = entry(step_list(c, n, 1, c.s), "finish")
      refute finish.enabled
      assert Checks.words(e) in Enum.map(finish.reasons, & &1.words)
    end

    test "17: a complete task offers the owner and a witness Reopen on the last layer", c do
      n = Map.fetch!(fixtures(), "complete").(c)
      assert entry(step_list(c, n, 1, c.w), "reopen").enabled
      assert entry(step_list(c, n, 1, c.l), "reopen").enabled
      refute entry(step_list(c, n, 1, c.o), "reopen")
    end

    test "S2 (sunna/queue#23): a member's Failed on a review is refused; Block stays", c do
      n = open(c, [[review(c.a_w)]])

      for who <- [c.w, c.l] do
        before = record(c, n)
        {:error, e} = Service.fail(c.h, n, id(n, 1), "no", who)
        assert e.site == :sunna_queue_fail_review
        assert record(c, n) == before
        refute entry(step_list(c, n, 1, who), "fail")
      end

      assert entry(step_list(c, n, 1, c.w), "block").enabled
      :ok = Service.block(c.h, n, id(n, 1), "cannot decide", nil, c.w)
    end

    test "S2: the work line still fails a stopped review (sunna#109)", c do
      n = open(c, [[review(c.a_l)]])
      :ok = Service.take(c.h, n, id(n, 1), c.l)
      :ok = Service.fail(c.h, n, id(n, 1), "the run was stopped", Actor.new(:job, "sunna_work"))
      assert Enum.find(steps(c, n), &(&1.act_id == id(n, 1))).status == "failed"
    end

    test "S4 (sunna/queue#25): Waive all from a member holding no review is refused", c do
      n = plain(c)
      before = record(c, n)
      {:error, e} = Service.stand_waiver(c.h, n, "all", c.s)
      assert e.site == :sunna_queue_waive_all_none
      assert record(c, n) == before
      refute entry(Sunna.queue_actions(c.h, n, c.s).task, "waive_all")
      :ok = Service.stand_waiver(c.h, n, "all", c.w)
    end

    test "S1 (sunna/work#7): a reopen of a step out of runs is refused from anyone", c do
      n = Map.fetch!(fixtures(), "out of runs").(c)

      for who <- [c.w, c.l, c.s] do
        before = record(c, n)
        {:error, e} = Service.reopen(c.h, n, id(n, 1), "again", who)
        assert e.site == :sunna_queue_reopen_out_of_runs
        assert record(c, n) == before
      end

      reopen = entry(step_list(c, n, 1, c.s), "reopen")
      refute reopen.enabled
      assert hd(reopen.reasons).words =~ "a witness gives the runs back"
    end

    test "S5 (sunna/work#8): a give-back with no runs to give back is refused", c do
      n = plain(c)
      before = record(c, n)
      {:error, e} = Sunna.queue_runs_back(c.h, n, id(n, 1), "go", c.w)
      assert e.site == :sunna_work_runs_back_none
      assert record(c, n) == before
      runs = entry(step_list(c, n, 1, c.w), "runs_back")
      refute runs && runs.enabled
    end
  end

  # ---- 198.10: every way out of a spent block (sunna/work#7) ----

  @own_moves ~w(reopen own_layer skip take finish fail block assign hand_off)

  describe "a step out of runs: no reopen of its block but the give-back's" do
    test "S1: Move to its own layer on a step out of runs is refused from anyone, writing nothing; after the give-back it moves",
         c do
      n = Map.fetch!(fixtures(), "out of runs, sharing its layer").(c)

      for who <- [c.w, c.l] do
        before = record(c, n)
        {:error, e} = Service.own_layer(c.h, n, id(n, 1), "on its own", who)
        assert e.site == :sunna_queue_own_layer_out_of_runs
        assert Checks.words(e) =~ "a witness gives the runs back"
        assert record(c, n) == before
      end

      own = entry(step_list(c, n, 1, c.l), "own_layer")
      refute own.enabled
      assert [%{words: words}] = own.reasons
      assert words =~ "a witness gives the runs back"
      refute entry(step_list(c, n, 1, c.s), "own_layer")

      :ok = Sunna.queue_runs_back(c.h, n, id(n, 1), "go again", c.w)
      assert entry(step_list(c, n, 1, c.l), "own_layer").enabled
      :ok = Service.own_layer(c.h, n, id(n, 1), "on its own", c.l)
    end

    test "alone in its layer, Move to its own layer stays left out, as no give-back lets it", c do
      n = Map.fetch!(fixtures(), "out of runs").(c)
      refute entry(step_list(c, n, 1, c.l), "own_layer")
      refute entry(step_list(c, n, 1, c.w), "own_layer")
    end

    test "path a, left as it is: skipped while out of runs, its owner reopens it (198.8/q3)", c do
      n = Map.fetch!(fixtures(), "skipped out of runs").(c)
      assert entry(step_list(c, n, 1, c.l), "reopen").enabled
      :ok = Service.reopen(c.h, n, id(n, 1), "again", c.l)
      assert status_of(c, n, 1) == "pending"

      m = Map.fetch!(fixtures(), "skipped").(c)
      :ok = Service.reopen(c.h, m, id(m, 1), "again", c.l)
    end

    test "path b, left as it is: an earlier step reopened sends a later out-of-runs step back to waiting",
         c do
      n = open(c, [[draft(c.a_s)], [draft(c.a_o)]])
      :ok = Service.finish(c.h, n, id(n, 1), %{note: "done"}, c.s)
      spent!(c, n, id(n, 2), c.o)
      :ok = Service.reopen(c.h, n, id(n, 1), "again", c.l)
      assert status_of(c, n, 2) == "pending"
    end

    # Path c, found while checking every clause that starts a count over
    # (198.10's item 2): an outcome changed through a mark's revise sends
    # every step of the task back to waiting, a spent one included, and
    # the task's owner may answer it so. Left as it is, as answered
    # (198.8/q3): the whole task is redone on a new outcome.
    test "path c, left as it is: the owner's changed outcome sends a step out of runs back to waiting",
         c do
      n = Map.fetch!(fixtures(), "out of runs").(c)

      {:ok, _} =
        Sunna.queue_action(
          c.h,
          "mark",
          %{"task" => n, "question" => "Still?", "answerer" => c.a_l},
          c.s
        )

      {:ok, _} =
        Sunna.queue_action(
          c.h,
          "mark_answer",
          %{
            "task" => n,
            "answer" => "proceed_revised",
            "outcome" => "done again",
            "class" => "change",
            "note" => "new"
          },
          c.l
        )

      assert status_of(c, n, 1) == "pending"
    end

    # The rule as a property: whatever members other than a witness do to
    # the step itself, in any order, a step out of runs never runs again
    # (pending, ready or active) without the give-back. A skip is left
    # out: it leaves the block, and its reopen is left as it is (198.8/q3).
    property "no member's own moves on the step, a skip aside, run it again", c do
      check all(
              moves <-
                list_of(
                  tuple({
                    frequency([{3, constant(:owner)}, {1, member_of(~w(holder other)a)}]),
                    # The moves that reopen it weigh most.
                    frequency([
                      {4, member_of(~w(reopen own_layer))},
                      {1, member_of(@own_moves -- ["skip"])}
                    ])
                  }),
                  min_length: 2,
                  max_length: 5
                ),
              max_runs: 20
            ) do
        n = shared(c)
        spent!(c, n, id(n, 1))

        for {who, move} <- moves do
          _ = own_move(c, n, move, Map.fetch!(%{owner: c.l, holder: c.s, other: c.o}, who))
          status = status_of(c, n, 1)
          assert status == "blocked", inspect({moves, move, who, status})
        end
      end
    end
  end

  defp own_move(c, n, move, actor) do
    act = id(n, 1)

    Map.fetch!(
      %{
        "reopen" => fn -> Service.reopen(c.h, n, act, "again", actor) end,
        "own_layer" => fn -> Service.own_layer(c.h, n, act, "alone", actor) end,
        "skip" => fn -> Service.skip(c.h, n, act, "skip it", actor) end,
        "take" => fn -> Service.take(c.h, n, act, actor) end,
        "finish" => fn -> Service.finish(c.h, n, act, %{note: "done"}, actor) end,
        "fail" => fn -> Service.fail(c.h, n, act, "broke", actor) end,
        "block" => fn -> Service.block(c.h, n, act, "stuck", nil, actor) end,
        "assign" => fn -> Service.assign(c.h, n, act, c.a_o, nil, actor) end,
        "hand_off" => fn -> Service.hand_off(c.h, n, act, "yours", actor) end
      },
      move
    ).()
  end

  defp status_of(c, n, k), do: Enum.find(steps(c, n), &(&1.act_id == id(n, k))).status

  test "said/2 names each member by her name, her coder as hers, and leaves what it cannot name" do
    lily = "11111111-1111-1111-1111-111111111111"
    andrew = "22222222-2222-2222-2222-222222222222"
    stranger = "33333333-3333-3333-3333-333333333333"
    names = %{"resident:#{lily}" => "Lily", "witness:#{andrew}" => "Andrew"}

    assert Checks.said("It is already resident:#{lily}'s.", names) == "It is already Lily's."
    assert Checks.said("for coder:#{lily}", names) == "for Lily's coder"
    assert Checks.said("for claude-code:#{lily}", names) == "for Lily's coder"
    assert Checks.said("witness:#{andrew} asked", names) == "Andrew asked"
    assert Checks.said("for resident:#{stranger}", names) == "for resident:#{stranger}"
    # Already beside its name, in brackets: left as written.
    assert Checks.said("Andrew (witness:#{andrew})", names) == "Andrew (witness:#{andrew})"
  end

  test "a move that does not fit where the step stands is left out, never disabled", c do
    n = plain(c)
    names = names(step_list(c, n, 1, c.s))
    assert "take" in names
    refute "reopen" in names
    refute "own_layer" in names
    m = Map.fetch!(fixtures(), "active").(c)
    refute "take" in names(step_list(c, m, 1, c.s))
    done = Map.fetch!(fixtures(), "complete").(c)
    task = names(Sunna.queue_actions(c.h, done, c.w).task)
    refute "drop" in task
    refute "note" in task
  end

  test "reasons come in the list's order: the mark, then an open question, then the state", c do
    n = Map.fetch!(fixtures(), "question open").(c)

    {:ok, _} =
      Sunna.queue_action(
        c.h,
        "mark",
        %{"task" => n, "question" => "Still needed?", "answerer" => c.a_w},
        c.l
      )

    finish = entry(step_list(c, n, 1, c.s), "finish")

    assert [%{site: "sunna_questionable"}, %{kind: "sunna_queue_question_open"} | _] =
             finish.reasons
  end

  test "the list's shape names each action once a viewer may make it", c do
    n = plain(c)

    assert names(step_list(c, n, 1, c.s)) ==
             names(Enum.uniq_by(step_list(c, n, 1, c.s), &{&1.action, &1.on}))
  end
end
