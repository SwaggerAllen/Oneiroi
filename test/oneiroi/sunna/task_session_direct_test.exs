defmodule Oneiroi.Sunna.TaskSessionDirectTest do
  @moduledoc """
  Her witness's message to her task session (sunna/work#5, task #257
  part B): a turn there, answered there, headed by the session's brief
  and the rule that talk decides nothing (sunna/work#4,
  sunna/questions#4); paid as her main chat is, never a step's run, and
  nothing of it in her main chat or the task's thread. Who may send is
  the route's (part A); here the turn the message gets once it is sent.
  Each acceptance example is named by its number in task #257's
  decisions. The brain is the platform's own, on the in-memory provider.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Work.Loop

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    Fixtures.agreed!(lily.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(lily.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: lily.id) end)
    :ok = Sunna.set_work_in_quiet_hours(lily.id, "on", andrew)

    test = self()

    Fake.script(
      fn request ->
        send(test, {:request, request})
        {:ok, "It stays undecided until you approve it on the review's page."}
      end,
      for: lily.id
    )

    me = Actor.new(:resident, lily.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "direct",
          title: "The direct task",
          outcome: "drafted",
          layers: [
            [%{type: "draft", assignee: "resident:#{lily.id}"}],
            [%{type: "review", assignee: "witness:#{witness.id}"}]
          ]
        },
        me
      )

    %{id: lily.id, h: h, n: n, andrew: andrew, me: me, chat: chat}
  end

  defp system_text(request) do
    request.messages
    |> Enum.filter(&(&1[:role] in [:system, "system"]))
    |> Enum.map_join("\n", &to_string(&1[:content]))
  end

  defp chat_count(ctx),
    do: length(Kumbukumbu.transcript({:resident, ctx.id}, ctx.chat) |> List.wrap())

  test "(19) (20) his message to her task session is answered there, headed by the brief and the rule; the review stays undecided and her chat and the thread show nothing new",
       ctx do
    {:ok, key} = Sunna.open_task_session_for(ctx.h, ctx.n, ctx.id)
    chat_before = chat_count(ctx)
    runs_before = Sunna.work_line(ctx.id).runs_today

    assert {:ok, _turn} = Oneiroi.Brain.turn(ctx.id, key, "approved, go ahead", ctx.andrew)
    assert_received {:request, request}

    told = system_text(request)
    assert told =~ "**Where task ##{ctx.n} stands now**"
    assert told =~ "Your witness's message"
    assert told =~ "Talk decides nothing"
    assert inspect(request.messages) =~ "approved, go ahead"

    # Answered there.
    transcript = inspect(Kumbukumbu.transcript({:resident, ctx.id}, key))
    assert transcript =~ "It stays undecided"

    # Nothing moved; nothing elsewhere; no run of a step.
    review =
      Enum.find(List.flatten(Sunna.queue_task(ctx.h, ctx.n).layers), &(&1.act_id == "#{ctx.n}.2"))

    assert review.approved_pin == nil and review.status != "done"
    assert chat_count(ctx) == chat_before
    assert Seshat.household_task_posts_since(ctx.h, ctx.n, ~U[2000-01-01 00:00:00Z]) == []
    assert Sunna.work_runs(ctx.id) == []
    assert Sunna.work_line(ctx.id).runs_today == runs_before

    # The turn's end is the session's last: the next turn's summary is since it.
    assert %DateTime{} =
             eventually(fn ->
               Scope.resident(ctx.id, fn -> Store.work_session_by_key(key) end).last_turn_ended_at
             end)
  end

  test "(22) his message while a step runs in the session gets its own turn, and the step continues in its own run",
       ctx do
    act = "#{ctx.n}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{run_id: run_id, key: key}] = Sunna.work_runs(ctx.id)
    runs_before = Sunna.work_line(ctx.id).runs_today

    assert {:ok, _turn} = Oneiroi.Brain.turn(ctx.id, key, "how is it going?", ctx.andrew)
    assert_received {:request, request}
    assert system_text(request) =~ "Your witness's message"

    # The step's run is the same run, uncounted again, and its turn goes on.
    assert [%{run_id: ^run_id}] = Sunna.work_runs(ctx.id)
    assert Sunna.work_line(ctx.id).runs_today == runs_before
    _ = Loop.activity_turn(ctx.id, run_id, ctx.h, ctx.n, act, 1)
    assert_received {:request, step_request}
    assert inspect(step_request.messages) =~ "This is a run of your work line"
  end
end
