defmodule OneiroiWeb.TaskPageActionsRouteTest do
  @moduledoc """
  The action list through the routes that read it (sunna/queue#22,
  client#52, client#53): the task page's \`actions\` and the document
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
      ~r/a release step is done by the platform alone/i
    ]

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
    alone.(tool.(%{task: r, act: "#{r}.1", move: "finish", note: "done"}), ends)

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
    alone.(tool.(%{task: run.task, act: run.act, move: "finish", note: "done"}), ran)
  end
end
