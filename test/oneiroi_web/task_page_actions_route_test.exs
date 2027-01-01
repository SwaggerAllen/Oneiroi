defmodule OneiroiWeb.TaskPageActionsRouteTest do
  @moduledoc """
  The action list through the routes that read it (sunna/queue#22,
  client#85, client#53): the task page's \`actions\` and the document
  context's \`review_actions\`, held to their schemas, give one review's
  decisions held by its open question in the same words, and the decide
  route refuses with exactly those words (screen:next-house's task page,
  examples 7 and 13). The queue tool's task read lists the same moves.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Rules.Plugins
  alias Oneiroi.Sunna.Work.StepRuns

  @plan "human/andrew/plan.md"

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    :ok = Gaia.name_witness(account.id, "Andrew", andrew)
    house = "nest#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    h = Gaia.household_of(andrew)
    lily = Fixtures.resident!(account)
    Fixtures.agreed!(lily.id, account.id)

    {:ok, _} =
      Seshat.household_post(andrew, %{
        "kind" => "human",
        "path" => @plan,
        "title" => "The plan",
        "content" => "Draft one."
      })

    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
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
                assignee: "witness:#{account.id}",
                artifact: "house/#{house}:doc/#{@plan}"
              }
            ]
          ]
        },
        andrew
      )

    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)

    {:ok, conn: login(account), andrew: andrew, lily: lily, h: h, n: n, house: house}
  end

  defp decisions(list),
    do:
      list
      |> Enum.filter(&(&1["action"] in ~w(approve changes declined waive)))
      |> Enum.map(&{&1["action"], &1["enabled"], Enum.map(&1["reasons"], fn r -> r["words"] end)})

  test "examples 7 and 13: the page, the document screen and the decide route say one thing",
       ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    act = "#{ctx.n}.1"
    page = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", spec)
    assert {"approve", true, []} in decisions(page["actions"]["steps"][act])

    {:ok, q} =
      Service.add_question(
        ctx.h,
        ctx.n,
        %{asks: act, answerer: "resident:#{ctx.lily.id}", decision: "Which?", lean: "This"},
        ctx.andrew
      )

    page = ctx.conn |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", spec)
    held = decisions(page["actions"]["steps"][act])
    assert [_, _, _, _] = held

    for {_action, enabled, [words | _]} <- held do
      refute enabled
      assert words =~ q
      # Her name, as example 7 says it, never her id (198.10's item 3).
      assert words =~ "#{q} (open, for Lily)"
      refute words =~ ~r/(resident|witness|coder):[0-9a-f]/
    end

    context =
      ctx.conn
      |> get("/v1/documents/context", %{citation: "house/#{ctx.house}:doc/#{@plan}"})
      |> json_response(200)

    assert_schema(context, "DocumentContext", spec)
    assert decisions(context["review_actions"]) == held

    {_, _, [words | _]} = List.keyfind(held, "approve", 0)

    assert %{"error" => %{"meaning" => ^words}} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{ctx.n}/activities/#{act}/decide", %{
               outcome: "approved",
               pin: "abc1234",
               note: "fine"
             })
             |> json_response(422)

    # Her tool's read of the task names the same hold among her moves.
    {:ok, key} = Kumbukumbu.main_session(ctx.lily.id, ctx.h, ctx.andrew)

    turn = %{
      resident_id: ctx.lily.id,
      session_key: key,
      turn_ref: "t-actions",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.lily.id, "fake/model")
    }

    said = Tools.run("queue_task", Jason.encode!(%{task: ctx.n}), turn)
    assert said =~ "Your moves now:"
    assert said =~ "#{q}: answer"
  end

  # 198.10's item 3: the words a member's id was in say her name, the
  # same through the page's list, a refused press on the route and her
  # queue tool: the mark's marker (example 9), an open question's
  # answerer (example 3) and the holder an assign names (S3).
  test "names, never ids: the list, the route and the tool say one member's name alike", ctx do
    {:ok, m} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "names",
          title: "Names",
          outcome: "named",
          layers: [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.andrew
      )

    act = "#{m}.1"
    lily = Actor.new(:resident, ctx.lily.id, "fake/model")

    {:ok, _} =
      Oneiroi.Sunna.queue_action(
        ctx.h,
        "mark",
        %{"task" => m, "question" => "Still needed?", "answerer" => "witness:#{ctx.andrew.id}"},
        ctx.andrew
      )

    take =
      Enum.find(
        Oneiroi.Sunna.queue_actions(ctx.h, m, lily).steps[act],
        &(&1.action == "take")
      )

    [%{words: words} | _] = take.reasons
    assert words =~ "Questionable — Andrew asked Still needed?"
    refute words =~ ~r/(resident|witness|coder):[0-9a-f]/

    {:ok, key} = Kumbukumbu.main_session(ctx.lily.id, ctx.h, ctx.andrew)

    turn = %{
      resident_id: ctx.lily.id,
      session_key: key,
      turn_ref: "t-names",
      started_at: Clock.now(),
      resident: lily
    }

    said = Tools.run("queue_move", Jason.encode!(%{task: m, act: act, move: "take"}), turn)
    assert said =~ "Questionable — Andrew asked Still needed?"
    refute said =~ ~r/(resident|witness|coder):[0-9a-f]/

    # S3 on the route: the holder by her name, in the words a press shows.
    assert %{"error" => %{"meaning" => meaning}} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{m}/activities/#{act}/assign", %{
               assignee: "resident:#{ctx.lily.id}"
             })
             |> json_response(422)

    assert meaning =~ "It is already Lily's."
    refute meaning =~ ~r/(resident|witness|coder):[0-9a-f]/
  end

  test "a page read with no list says none: a stranger reads no task", ctx do
    stranger = Fixtures.account!()
    assert login(stranger) |> get("/v1/household/queue/tasks/#{ctx.n}") |> json_response(404)
  end

  # sunna/queue#45, brain/toolkit#2: a refusal whose named part is a
  # whole reason says it alone, on the page's list, a refused press on
  # the route and her tool, never followed by its kind's general rule:
  # S3, a move on a step the schedule runs, a check-in reply's finish.
  test "a whole reason is said alone: the list, the route and the tool recite no kind", ctx do
    lily = Actor.new(:resident, ctx.lily.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(ctx.lily.id, ctx.h, ctx.andrew)

    turn = %{
      resident_id: ctx.lily.id,
      session_key: key,
      turn_ref: "t-whole",
      started_at: Clock.now(),
      resident: lily
    }

    tool = fn args -> Tools.run("queue_move", Jason.encode!(args), turn) end

    press = fn n, act, move, body ->
      ctx.conn
      |> post("/v1/household/queue/tasks/#{n}/activities/#{act}/#{move}", body)
      |> json_response(422)
      |> get_in(["error", "meaning"])
    end

    # A move the list holds says its reasons; one it leaves out (never
    # the caller's there, in any state) says nothing to recite.
    listed = fn n, act, actor, move ->
      case Enum.find(Sunna.queue_actions(ctx.h, n, actor).steps[act], &(&1.action == move)) do
        nil ->
          :left_out

        entry ->
          refute entry.enabled
          Enum.map(entry.reasons, & &1.words)
      end
    end

    # Each kind's general rule, as any reader might be told it.
    recitals = [
      ~r/a queue entry is well formed/i,
      ~r/does not hold it already/i,
      ~r/the activity is not where the move needs it/i,
      ~r/a release step is done by the platform alone/i,
      # and each kind's remedy where it does not fit the case
      # (sunna/queue#45): a release's merge, an earlier layer's wait.
      ~r/release staging into main/i,
      ~r/a layer opens when every activity before it/i
    ]

    # The remedy a refused press carries: the case's own, or none.
    remedy = fn n, act, move, body ->
      ctx.conn
      |> post("/v1/household/queue/tasks/#{n}/activities/#{act}/#{move}", body)
      |> json_response(422)
      |> get_in(["error", "remedy"])
    end

    alone = fn said, reason ->
      assert said =~ reason
      for r <- recitals, do: refute(said =~ r, said)
    end

    # S3: an assign to the step's holder.
    {:ok, m} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "whole",
          title: "Whole",
          outcome: "said",
          layers: [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.andrew
      )

    s3 = "It is already Lily's."
    # Its own kind: an assign to the holder is no malformed entry.
    assert %{"error" => %{"kind" => "sunna_queue_already_holder"}} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{m}/activities/#{m}.1/assign", %{
               assignee: "resident:#{ctx.lily.id}"
             })
             |> json_response(422)

    assert press.(m, "#{m}.1", "assign", %{assignee: "resident:#{ctx.lily.id}"}) == s3

    # Its kind's remedy fits it, and is kept.
    assert remedy.(m, "#{m}.1", "assign", %{assignee: "resident:#{ctx.lily.id}"}) ==
             "assign it to another member, or leave it with its holder"

    alone.(
      tool.(%{task: m, act: "#{m}.1", move: "assign", assignee: "resident:#{ctx.lily.id}"}),
      s3
    )

    # A check-in reply's finish, in a task of its own: the platform ends it.
    {:ok, r} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "reply",
          title: "Reply",
          outcome: "replied",
          layers: [[%{name: "Reply", type: "checkin-reply", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.andrew
      )

    :ok = Service.take(ctx.h, r, "#{r}.1", lily)
    ends = "#{r}.1 is finished by the platform as its run ends; skip it with a note instead."
    assert listed.(r, "#{r}.1", lily, "finish") == :left_out
    assert press.(r, "#{r}.1", "finish", %{note: "done"}) == ends
    # Its reason says what to do: no release remedy after it.
    assert remedy.(r, "#{r}.1", "finish", %{note: "done"}) == nil
    # A kind of its own, never a release's.
    assert %{"error" => %{"kind" => "sunna_queue_finish_by_platform"}} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{r}/activities/#{r}.1/finish", %{note: "done"})
             |> json_response(422)

    said = tool.(%{task: r, act: "#{r}.1", move: "finish", note: "done"})
    alone.(said, ends)
    assert String.ends_with?(said, ends)

    # A step the schedule runs, blocked by its run's cuts.
    # Near the real time, so the signed-in session still holds.
    now = Clock.now()
    Clock.Fake.put(now)
    :ok = Gaia.store_key(ctx.andrew.id, "sk-or-test", ctx.andrew)
    Fake.reply("Good morning.", for: ctx.lily.id)
    at = Calendar.strftime(DateTime.add(now, 1800), "%H:%M")
    {:ok, _} = Sunna.set_checkin(ctx.lily.id, "morning", "Morning", at, ctx.andrew, holds: [])
    Clock.Fake.advance(1800)
    :ok = Sunna.tick(ctx.lily.id)

    latest = fn ->
      Steps.work(ctx.lily.id).checkin_runs |> Map.values() |> Enum.max_by(& &1.number)
    end

    for _ <- 1..4, do: :ok = Steps.cut(latest.(), "no main session")
    run = latest.()
    assert run.state == "blocked"
    ran = "The schedule runs this step and the platform ends it. Retry a failed or blocked step."
    assert listed.(run.task, run.act, ctx.andrew, "finish") == [ran]
    assert press.(run.task, run.act, "finish", %{note: "done"}) == ran
    assert remedy.(run.task, run.act, "finish", %{note: "done"}) == nil
    said = tool.(%{task: run.task, act: run.act, move: "finish", note: "done"})
    alone.(said, ran)
    assert String.ends_with?(said, ran)
  end

  # sunna/queue#47: a step's Reopen and a review's return to it are one
  # check, offered and accepted together or held in the same words. The
  # case found by hand: a check-in reply skipped in an ordinary task, a
  # review after it; the page refused Reopen as an unreadable run while
  # the review's return was offered and reopened it.
  test "a step's Reopen and a review's return to it: one check, one answer", ctx do
    id = ctx.andrew.id
    doc = "house/#{ctx.house}:doc/#{@plan}"

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "reply-review",
          title: "Reply, then read",
          outcome: "read",
          layers: [
            [%{name: "Reply", type: "checkin-reply", assignee: "resident:#{ctx.lily.id}"}],
            [%{name: "Read it", type: "review", assignee: "witness:#{id}", artifact: doc}]
          ]
        },
        ctx.andrew
      )

    :ok = Sunna.queue_skip(ctx.h, n, "#{n}.1", "not today", ctx.andrew)
    {reopen, return} = offers(ctx, n, "#{n}.1", "#{n}.2")

    named = "#{n}.1 cannot be reopened: a done or skipped check-in reply can't be reopened"
    assert {:held, [words]} = reopen
    assert String.starts_with?(words, named)
    refute words =~ "could not be read"
    assert {:held, ^named} = return

    # The press says the list's words; the return is refused and the step
    # stays skipped.
    assert ctx.conn
           |> post("/v1/household/queue/tasks/#{n}/activities/#{n}.1/reopen", %{note: "again"})
           |> json_response(422)
           |> get_in(["error", "meaning"]) == words

    assert %{"error" => %{"kind" => "sunna_queue_return_refused", "meaning" => meaning}} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{n}/activities/#{n}.2/decide", %{
               outcome: "changes",
               note: "Say more",
               return_to: "#{n}.1"
             })
             |> json_response(422)

    assert meaning =~ named
    assert %{status: "skipped"} = step(ctx, n, "#{n}.1")
  end

  # sunna/queue#47 over every step kind a task opened by hand can hold: the
  # task page's Reopen of a finished step and a review's return to it
  # agree, both offered or both held in the step's one refusal; and where
  # Reopen is offered, pressing it is accepted and the step is never
  # finished again from the run that finished it (sunna/checkins#14),
  # through the press and the tick after it. A step the platform runs is
  # also finished by its own run.
  test "property: for every step kind, Reopen and the review's return agree", ctx do
    id = ctx.andrew.id
    doc = "house/#{ctx.house}:doc/#{@plan}"
    verbs = for m <- Plugins.all(), v <- m.verbs, v != "review", do: v

    seen =
      for verb <- Enum.uniq(verbs),
          holder <- ["resident:#{ctx.lily.id}", "witness:#{id}", "unknown"],
          ending <- [:skip, :finish, :run],
          reduce: [] do
        acc ->
          step = %{name: "Work", type: verb, assignee: holder, artifact: doc}
          review = %{name: "Read it", type: "review", assignee: "witness:#{id}", artifact: doc}

          opened =
            Fixtures.queue_open_task(
              ctx.h,
              %{
                project: "p",
                slug: "k-#{System.unique_integer([:positive])}",
                title: verb,
                outcome: "agreed",
                layers: [[step], [review]],
                settings: settings_for(verb)
              },
              ctx.andrew
            )

          with {:ok, n} <- opened,
               :ok <- finish_first(ctx, n, holder, ending),
               %{status: s} when s in ~w(done skipped) <- step(ctx, n, "#{n}.1") do
            {reopen, return} = offers(ctx, n, "#{n}.1", "#{n}.2")

            case {reopen, return} do
              {:offered, :offered} ->
                :ok

              {{:held, words}, {:held, named}} ->
                assert Enum.any?(words, &String.starts_with?(&1, named)),
                       inspect({verb, words, named})

              other ->
                flunk("#{verb} (#{ending}) disagrees: #{inspect(other)}")
            end

            if reopen == :offered, do: press_reopen(ctx, n, "#{n}.1", {verb, ending})
            [{verb, ending, if(reopen == :offered, do: :offered, else: :held)} | acc]
          else
            _unopened -> acc
          end
      end

    kinds = MapSet.new(seen, &elem(&1, 0))
    missing = MapSet.difference(MapSet.new(~w(checkin-reply checkin-thread draft)), kinds)
    assert MapSet.size(missing) == 0, inspect({missing, kinds})
    assert Enum.any?(seen, &match?({_, _, :held}, &1))
    assert Enum.any?(seen, &match?({_, _, :offered}, &1))
    # The thread step finished by its own run is among the steps reopened.
    assert {"checkin-thread", :run, :offered} in seen, inspect(seen)
  end

  # The thread step's own settings (sunna/checkins#8), so its run opens a
  # room; every other kind is opened with none.
  defp settings_for("checkin-thread"), do: %{"1.1" => %{"name" => "prop", "label" => "Prop"}}
  defp settings_for(_verb), do: %{}

  # Reopen pressed where it is offered: accepted, and then neither the
  # press nor the tick after it finishes the step again from the run that
  # finished it.
  defp press_reopen(ctx, n, act, seen) do
    before = last_run(ctx, act)

    assert ctx.conn
           |> post("/v1/household/queue/tasks/#{n}/activities/#{act}/reopen", %{note: "again"})
           |> json_response(200),
           inspect(seen)

    :ok = StepRuns.advance(ctx.h, n)
    after_run = last_run(ctx, act)
    %{status: status} = step(ctx, n, act)

    refute status in ~w(done skipped) and not is_nil(before) and after_run == before,
           "#{inspect(seen)} was finished again from #{before && before.run_id}"
  end

  # A step's last run the scheduled steps keep, on the household's stream
  # or a resident's.
  defp last_run(ctx, act) do
    Enum.find_value([ctx.h, ctx.lily.id], fn id ->
      s = Steps.work(id)
      s.checkin_runs[s.checkin_steps[{ctx.h, act}]]
    end)
  end

  defp step(ctx, n, act),
    do: Sunna.queue_task(ctx.h, n).layers |> List.flatten() |> Enum.find(&(&1.act_id == act))

  defp finish_first(ctx, n, _holder, :skip),
    do: Sunna.queue_skip(ctx.h, n, "#{n}.1", "skip", ctx.andrew)

  # The platform's own run, as the tick starts it, then its job.
  defp finish_first(ctx, n, _holder, :run) do
    :ok = StepRuns.advance(ctx.h, n)

    case last_run(ctx, "#{n}.1") do
      %{id: id, run_id: run_id, state: "claimed"} when id == ctx.h ->
        Steps.perform(%{"checkin_step" => id, "run_id" => run_id})

      _not_the_platforms ->
        :not_run
    end
  end

  defp finish_first(ctx, n, "resident:" <> rid, :finish) do
    her = Actor.new(:resident, rid)

    with :ok <- Service.take(ctx.h, n, "#{n}.1", her),
         do: Service.finish(ctx.h, n, "#{n}.1", %{note: "done"}, her)
  end

  defp finish_first(ctx, n, _witness, :finish) do
    with :ok <- Service.take(ctx.h, n, "#{n}.1", ctx.andrew),
         do: Service.finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.andrew)
  end

  # The task page's Reopen of `act` for the witness, and the return to it
  # of review `review` as the document screen reads it: `:offered`, or
  # `{:held, words}`; the return's held words are the step's own
  # refusal, as its Reopen names it.
  defp offers(ctx, n, act, review) do
    entry =
      Enum.find(Sunna.queue_actions(ctx.h, n, ctx.andrew).steps[act], &(&1.action == "reopen"))

    reopen =
      if entry.enabled, do: :offered, else: {:held, Enum.map(entry.reasons, & &1.words)}

    {:ok, read} = Sunna.queue_review_read(ctx.h, n, review, "witness:#{ctx.andrew.id}")
    target = Enum.find(Sunna.queue_review_returns(read).targets, &(&1.act == act))

    return =
      case target.hold do
        nil ->
          :offered

        %{words: words} ->
          [_, named] = Regex.run(~r/back to waiting, and (.*?); if you cannot approve/, words)
          {:held, named}
      end

    {reopen, return}
  end
end
