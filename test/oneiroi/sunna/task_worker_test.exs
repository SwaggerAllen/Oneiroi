defmodule Oneiroi.Sunna.TaskWorkerTest do
  @moduledoc """
  A task's worker under her coder (sunna/coder#3): started at the task's
  first coding step bound to a conversation, kept for every later coding
  step, replaced when its conversation was lost, released when the task
  closes, each a line on the task's history; the handoff routed to the
  worker's conversation with several open; the short brief naming the
  pin, read first; and a mention's turn to it, which moves no step.
  Acceptance examples 1 to 4 and 12's server side.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Queue.Reads

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id)
    h = witness.id

    {:ok, _token} = AgathosDaimon.register_adapter(resident.id, "coder-codex", "brain", andrew)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      witness_id: witness.id,
      coder: "coder:#{resident.id}"
    }
  end

  # A conversation of her primary's, opened as a legacy one so several
  # can be open at once (one slot each would keep only the newest).
  defp conversation(ctx),
    do: Fixtures.legacy_adapter!(ctx.id, "coder-codex", "codex", ctx.witness_id, ctx.me)

  # A task whose coding steps are her coder's: the decision transfer,
  # then the implement.
  defp task(ctx) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: [
            [%{name: "Transfer", type: "implement", assignee: ctx.coder}],
            [%{name: "Build", type: "implement", assignee: ctx.coder}]
          ]
        },
        ctx.me
      )

    n
  end

  defp lines(ctx, n, what),
    do: for(l <- Reads.task(ctx.h, n).history, l.what == what, do: l)

  defp status(ctx, n, act),
    do:
      ctx.h
      |> Reads.task(n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.act_id == act))
      |> Map.fetch!(:status)

  defp finish(ctx, n, act),
    do: :ok = Sunna.queue_finish(ctx.h, n, act, %{note: "done"}, ctx.andrew)

  defp end_conversation(ctx, key) do
    :ok = Kumbukumbu.end_session(ctx.id, key, "exit", ctx.me)
    :ok = Coders.session_ended(ctx.id, key, "exit", Clock.now())
  end

  test "(1) one worker does the transfer and the implement; the second brief is short, names the pin and what changed since",
       ctx do
    a = conversation(ctx)
    n = task(ctx)
    assert Sunna.task_worker(ctx.h, n) == nil

    assert :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "transfer", ctx.me)

    assert %{state: "working", session_key: ^a, act: act, replaced: 0} =
             Sunna.task_worker(ctx.h, n)

    assert act == "#{n}.1"
    assert [%{act_id: ^act}] = lines(ctx, n, "worker started")

    finish(ctx, n, "#{n}.1")

    # A second conversation opens: several open, and the worker's first.
    b = conversation(ctx)
    choices = Bindings.choices(ctx.id, ctx.h, n)
    assert choices =~ "session_key #{a}"
    assert choices =~ "holds task ##{n}'s worker"
    assert choices =~ "the handoff goes to it"
    assert {pos_a, _} = :binary.match(choices, a)
    assert {pos_b, _} = :binary.match(choices, b)
    assert pos_a < pos_b

    brief = Sunna.Coder.worker_brief(ctx.h, n, "#{n}.2", ctx.id, changed(ctx, n))
    assert brief =~ "**The brief: short**"

    assert brief =~
             "the step (#{n}.2), the exact pin to work from, what changed since its last step"

    assert brief =~ "What changed since its last step"

    # Naming none, the implement goes to the worker's conversation.
    assert :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.2", "implement", ctx.me)
    assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, "#{n}.2")
    assert %{session_key: ^a, replaced: 0, state: "working"} = Sunna.task_worker(ctx.h, n)
    assert [_one] = lines(ctx, n, "worker started")
    assert [] = lines(ctx, n, "worker replaced")
  end

  test "(2) the brief tells the worker to read the document at the named pin before it edits, and to stop and ask where they disagree",
       ctx do
    _a = conversation(ctx)
    n = task(ctx)

    first = Sunna.Coder.worker_brief(ctx.h, n, "#{n}.1", ctx.id, changed(ctx, n))
    assert first =~ "**The brief: full**"
    assert first =~ "has no worker yet"

    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "transfer", ctx.me)
    finish(ctx, n, "#{n}.1")
    later = Sunna.Coder.worker_brief(ctx.h, n, "#{n}.2", ctx.id, changed(ctx, n))

    for brief <- [first, later] do
      assert brief =~ "read the document at that pin before it changes anything"
      assert brief =~ "older revision"
      assert brief =~ "stop and ask where your brief and the pin disagree"
    end
  end

  test "(3) the conversation ends between two steps: the next step gets a new worker, a full brief, and the history says replaced",
       ctx do
    a = conversation(ctx)
    n = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "transfer", ctx.me)
    finish(ctx, n, "#{n}.1")

    end_conversation(ctx, a)
    assert %{state: "lost", session_key: ^a} = Sunna.task_worker(ctx.h, n)

    brief = Sunna.Coder.worker_brief(ctx.h, n, "#{n}.2", ctx.id, changed(ctx, n))
    assert brief =~ "**The brief: full**"
    assert brief =~ "was lost"

    b = conversation(ctx)
    assert :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.2", "implement", ctx.me)
    assert %{state: "working", session_key: ^b, replaced: 1} = Sunna.task_worker(ctx.h, n)
    assert [%{note: note}] = lines(ctx, n, "worker replaced")
    assert note =~ a
    assert note =~ b
  end

  test "a worker whose conversation ended reads lost before any binding records the end", ctx do
    a = conversation(ctx)
    n = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "transfer", ctx.me)
    :ok = Kumbukumbu.end_session(ctx.id, a, "exit", ctx.me)
    assert %{state: "lost", session_key: ^a} = Sunna.task_worker(ctx.h, n)
  end

  test "a resume of the same session keeps its worker", ctx do
    a = conversation(ctx)
    n = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "transfer", ctx.me)
    :ok = Coders.session_ended(ctx.id, a, "exit", Clock.now())
    assert %{state: "lost"} = Sunna.task_worker(ctx.h, n)
    :ok = Coders.session_resumed(a)
    assert %{state: "working", session_key: ^a, replaced: 0} = Sunna.task_worker(ctx.h, n)
  end

  test "(4) two tasks under way have a worker each, and a step never crosses to the other's",
       ctx do
    a = conversation(ctx)
    n1 = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n1, "#{n1}.1", "one", ctx.me)

    b = conversation(ctx)
    n2 = task(ctx)

    # Several open and task 2 has no worker: she chooses, as sunna#219 has it.
    assert {:error, %{kind: :sunna_handoff_conversation_ambiguous}} =
             Sunna.queue_hand_off(ctx.h, n2, "#{n2}.1", "two", ctx.me)

    :ok = Sunna.queue_hand_off(ctx.h, n2, "#{n2}.1", "two", ctx.me, session_key: b)

    assert %{session_key: ^a} = Sunna.task_worker(ctx.h, n1)
    assert %{session_key: ^b} = Sunna.task_worker(ctx.h, n2)

    finish(ctx, n1, "#{n1}.1")
    finish(ctx, n2, "#{n2}.1")

    # Task 1's implement named to task 2's worker is refused, naming its own.
    assert {:error, %{kind: :sunna_handoff_worker_elsewhere, details: details}} =
             Sunna.queue_hand_off(ctx.h, n1, "#{n1}.2", "x", ctx.me, session_key: b)

    assert details[:worker] == a
    assert details[:named] =~ "session_key #{a}"

    :ok = Sunna.queue_hand_off(ctx.h, n1, "#{n1}.2", "one", ctx.me)
    :ok = Sunna.queue_hand_off(ctx.h, n2, "#{n2}.2", "two", ctx.me)
    assert %{session_key: ^a} = Sunna.binding(ctx.h, n1, "#{n1}.2")
    assert %{session_key: ^b} = Sunna.binding(ctx.h, n2, "#{n2}.2")

    # Each brief names its own task's worker alone.
    brief1 = Bindings.choices(ctx.id, ctx.h, n1)
    assert brief1 =~ "session_key #{a}, last spoke" or brief1 =~ "session_key #{a}"
    assert brief1 =~ "holds task ##{n1}'s worker"
    refute brief1 =~ "task ##{n2}"
  end

  test "her coder's take from another conversation than the open worker's binds nothing", ctx do
    a = conversation(ctx)
    n = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "one", ctx.me)
    finish(ctx, n, "#{n}.1")
    b = conversation(ctx)

    assert Bindings.for_take(ctx.h, n, "#{n}.2", b, ctx.me) == :none
    assert {:ok, %{session_key: ^a}} = Bindings.for_take(ctx.h, n, "#{n}.2", a, ctx.me)
  end

  test "the task closing releases its worker, one line on its history", ctx do
    _a = conversation(ctx)
    n = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "one", ctx.me)
    :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)

    assert %{state: "released"} = Sunna.task_worker(ctx.h, n)
    assert [%{note: "the task dropped"}] = lines(ctx, n, "worker released")
    assert [_] = lines(ctx, n, "worker started")
  end

  describe "(12) a mention's turn to the worker" do
    test "reaches only the worker's conversation, names the thread and reply, and moves no step",
         ctx do
      a = conversation(ctx)
      n = task(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "one", ctx.me)
      b = conversation(ctx)
      before = status(ctx, n, "#{n}.1")
      history = length(Reads.task(ctx.h, n).history)

      assert {:ok, :sent} =
               Sunna.worker_turn(ctx.h, n, ctx.id, %{
                 thread: "tasks/#{n}/thread",
                 reply: 4,
                 by: "Andrew",
                 note: "why two tables?"
               })

      assert [letter] =
               for(
                 l <- Kumbukumbu.letters(ctx.id),
                 l.to_name == "coder",
                 l.to_session in [a, b],
                 do: l
               )

      assert letter.to_session == a
      assert letter.text =~ "task ##{n}'s worker"
      assert letter.text =~ "tasks/#{n}/thread, reply #4"
      assert letter.text =~ "in_reply_to: 4"
      assert letter.text =~ "moves no step"

      assert status(ctx, n, "#{n}.1") == before
      assert length(Reads.task(ctx.h, n).history) == history
    end

    test "is refused by name with no worker, another's, or one lost", ctx do
      a = conversation(ctx)
      n = task(ctx)
      turn = %{thread: "t", reply: 1, by: "Andrew", note: "?"}

      assert {:error, %{kind: :sunna_worker_none}} = Sunna.worker_turn(ctx.h, n, ctx.id, turn)

      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "one", ctx.me)

      assert {:error, %{kind: :sunna_worker_not_hers}} =
               Sunna.worker_turn(ctx.h, n, Ecto.UUID.generate(), turn)

      end_conversation(ctx, a)

      assert {:error, %{kind: :sunna_worker_unavailable}} =
               Sunna.worker_turn(ctx.h, n, ctx.id, turn)
    end
  end

  test "the short brief's what-changed is the task brief since the worker's last step", ctx do
    _a = conversation(ctx)
    n = task(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "one", ctx.me)
    finish(ctx, n, "#{n}.1")
    _b = conversation(ctx)

    brief = Sunna.Coder.worker_brief(ctx.h, n, "#{n}.2", ctx.id, changed(ctx, n))
    assert brief =~ "**The brief: short**"
    assert brief =~ Sunna.task_brief(ctx.h, n, ctx.id, nil)
  end

  # What changed since an instant: the work line's task brief
  # (sunna/work#4), as the loop passes it.
  defp changed(ctx, n), do: &Sunna.task_brief(ctx.h, n, ctx.id, &1)
end
