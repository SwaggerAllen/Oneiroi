defmodule Oneiroi.Seshat.TaskThreadRoundsTest do
  @moduledoc """
  In the house a round starts only from a person, and a task's threads
  have no rounds (seshat#132), under round-robin threads (seshat#89): a
  witness's new house thread and a resident's reply from her main chat
  start them; her reply from a work session starts none; a post in a
  task's thread issues no house token and lists no house round, its
  round the task's own (seshat/turns#2). The in-memory
  provider; no network.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.Seshat.Sheet.TurnWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Queue.Service

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      {:ok, work} = Kumbukumbu.open_session(id, "work", "brain", [witness.id], Actor.platform())
      %{id: id, actor: Actor.new(:resident, id), chat: chat, work: work}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, h: Gaia.household_of(andrew)}
  end

  defp reply(r, key, thread, text),
    do:
      Tools.run("household_reply", Jason.encode!(%{thread: thread, content: text}), %{
        resident_id: r.id,
        session_key: key,
        turn_ref: "t",
        resident: r.actor
      })

  defp live(ctx, thread) do
    t = Gaia.round_thread(ctx.h, thread)
    t && t.live_turn && Gaia.round_turn(ctx.h, t.live_turn)
  end

  # Every turn of the thread's rounds passes, and its rounds stop.
  defp stop!(ctx, thread) do
    turn = live(ctx, thread)
    Clock.Fake.advance(DateTime.diff(turn.expires_at, Clock.now()) + 1)

    :ok =
      perform_job(TurnWorker, %{"household_id" => ctx.h, "round_expire" => turn.turn_id})

    skip_all(ctx, thread, 6)
    assert %{stopped: true} = Gaia.round_thread(ctx.h, thread)
  end

  defp skip_all(_ctx, _thread, 0), do: :ok

  defp skip_all(ctx, thread, left) do
    case live(ctx, thread) do
      nil ->
        :ok

      t ->
        who = if t.resident_id == ctx.lily.id, do: ctx.lily, else: ctx.scarlett
        {:ok, _} = Seshat.household_rounds(who.actor, thread, :skip)
        skip_all(ctx, thread, left - 1)
    end
  end

  test "a witness's new house thread starts a round for each resident", ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.andrew, %{"title" => "Supper", "content" => "Who cooks?"})

    assert %{round: 1, stopped: false, order: order} = Gaia.round_thread(ctx.h, thread)
    assert Enum.sort(order) == Enum.sort([ctx.lily.id, ctx.scarlett.id])
    assert live(ctx, thread)
  end

  test "her reply to a stopped house thread starts it from her main chat, never from work",
       ctx do
    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.andrew, %{"title" => "Plans", "content" => "Sunday?"})

    stop!(ctx, thread)

    # From a work session: written, and the thread stays stopped.
    assert reply(ctx.lily, ctx.lily.work, thread, "From my desk.") =~ "Replied in #{thread}"
    assert %{stopped: true, live_turn: nil} = Gaia.round_thread(ctx.h, thread)

    # From her main chat: the rounds start again.
    assert reply(ctx.lily, ctx.lily.chat, thread, "Saturday, then.") =~ "Replied in #{thread}"
    assert %{stopped: false} = Gaia.round_thread(ctx.h, thread)
    assert live(ctx, thread)
  end

  test "a post in a task's thread issues no house token and lists no house round: its round is the task's",
       ctx do
    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t",
          title: "T",
          outcome: "done",
          layers: [[%{name: "Do it", type: "work", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.andrew
      )

    :ok = perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => ctx.h, "task" => n})
    thread = Seshat.task_thread_path(n)

    assert reply(ctx.lily, ctx.lily.chat, thread, "Starting.") =~ "Replied in #{thread}"
    {:ok, _} = Seshat.household_reply(ctx.andrew, thread, %{"content" => "Good."})

    assert Gaia.round_thread(ctx.h, thread) == nil
    refute Enum.any?(Gaia.round_turns(ctx.h), &(&1.thread == thread))
    assert all_enqueued(worker: TurnWorker) == []

    # The house's round_robin setting does not apply: the task's own round
    # runs (seshat/turns#2), in her task session.
    assert [%{thread: ^thread}] = Oneiroi.Sunna.task_rounds(ctx.h, n)
  end
end
