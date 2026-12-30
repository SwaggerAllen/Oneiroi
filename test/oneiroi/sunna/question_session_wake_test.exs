defmodule Oneiroi.Sunna.QuestionSessionWakeTest do
  @moduledoc """
  A question's wake, and what comes back of it, reach a resident in her
  task session on that task, never her main chat (sunna/questions#6): a
  question asked of her opens her session for the task if she has none,
  though she holds no step there; a second question on the task reuses
  it; the answer reaches the asking step's holder in hers; a witness
  answerer is rung on his bell as before. The fault: a task question woke
  her main conversation, and the task's own session heard nothing.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Work

  # The wake port in the test's process (the worker runs here): tells the
  # test whom it woke, in which conversation, with what.
  defmodule Port do
    @moduledoc false
    def wake(resident_id, key, note, purpose) do
      send(self(), {:woken, resident_id, key, note, purpose})
      {:ok, %{}}
    end

    # A turn running in the session while the test says so (sunna#193).
    def session_working?(resident_id, _key), do: Process.get({:working, resident_id}, false)
  end

  setup do
    witness = Fixtures.account!()
    :ok = Gaia.store_key(witness.id, "sk-or-test", Actor.new(:witness, witness.id))
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    configure(%{{:sunna, :wake} => Port})

    ctx = %{
      h: witness.id,
      andrew: Actor.new(:witness, witness.id),
      a_andrew: "witness:#{witness.id}",
      lily_id: lily.id,
      scarlett_id: scarlett.id,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}"
    }

    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.andrew)

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "The brief",
          outcome: "answered",
          layers: [[%{name: "Draft", type: "draft", assignee: ctx.a_scarlett}]]
        },
        ctx.scarlett
      )

    draft = "#{n}.1"
    :ok = Service.take(ctx.h, n, draft, ctx.scarlett)
    Map.merge(ctx, %{n: n, draft: draft})
  end

  defp ask(ctx, answerer, decision) do
    {:ok, q} =
      Service.add_question(
        ctx.h,
        ctx.n,
        %{asks: ctx.draft, answerer: answerer, decision: decision, lean: "The short one."},
        ctx.scarlett
      )

    q
  end

  defp run(ctx, direction, q),
    do:
      QuestionWorker.perform(%Oban.Job{
        args: %{"direction" => direction, "household_id" => ctx.h, "task" => ctx.n, "act" => q},
        attempt: 1,
        errors: [],
        max_attempts: 20,
        worker: "Oneiroi.Sunna.Questions.QuestionWorker",
        queue: "sunna_work"
      })

  defp session_key(ctx, resident_id) do
    case Work.open_session(resident_id, ctx.h, ctx.n) do
      %{session_key: key} -> key
      nil -> nil
    end
  end

  test "a question asked of her wakes her task session on that task, opened for it, never her main chat",
       ctx do
    lily = ctx.lily_id
    # She holds no step on the task: she only answers its question.
    assert session_key(ctx, lily) == nil

    q = ask(ctx, ctx.a_lily, "Which name ships?")
    assert :ok = run(ctx, "asked", q)

    key = session_key(ctx, lily)
    assert is_binary(key)
    assert_received {:woken, ^lily, ^key, note, :work}
    assert note =~ q
    assert note =~ "Which name ships?"
    refute_received {:woken, ^lily, _other_key, _note, _purpose}

    # Work's Chat lists it beside the holders' sessions, so her witness
    # finds it (client#43).
    assert {:ok, %{residents: listed}} = Work.task_sessions(ctx.h, ctx.n, ctx.h)
    assert %{session_key: ^key} = Enum.find(listed, &(&1.resident_id == lily))
  end

  test "a second question on the same task reuses her task session", ctx do
    lily = ctx.lily_id
    first = ask(ctx, ctx.a_lily, "Which name ships?")
    assert :ok = run(ctx, "asked", first)
    key = session_key(ctx, lily)
    assert_received {:woken, ^lily, ^key, _note, :work}

    second = ask(ctx, ctx.a_lily, "Which colour ships?")
    assert :ok = run(ctx, "asked", second)
    assert_received {:woken, ^lily, ^key, note, :work}
    assert note =~ second
    assert session_key(ctx, lily) == key
  end

  test "the answer reaches the asking step's holder in her task session", ctx do
    scarlett = ctx.scarlett_id
    q = ask(ctx, ctx.a_lily, "Which name ships?")

    :ok =
      Service.answer_question(ctx.h, ctx.n, q, "The short one; changes no documents.", ctx.lily)

    assert :ok = run(ctx, "answered", q)

    key = session_key(ctx, scarlett)
    assert is_binary(key)
    assert_received {:woken, ^scarlett, ^key, note, :work}
    assert note =~ q
    assert note =~ "The short one; changes no documents."
  end

  test "a turn running in her task session is waited for: the job snoozes and wakes nobody yet",
       ctx do
    lily = ctx.lily_id
    q = ask(ctx, ctx.a_lily, "Which name ships?")
    Process.put({:working, lily}, true)

    assert {:snooze, seconds} = run(ctx, "asked", q)
    assert seconds > 0
    refute_received {:woken, ^lily, _key, _note, _purpose}

    Process.put({:working, lily}, false)
    assert :ok = run(ctx, "asked", q)
    key = session_key(ctx, lily)
    assert_received {:woken, ^lily, ^key, _note, :work}
  end

  test "a question asked of a witness rings his bell and wakes no conversation", ctx do
    q = ask(ctx, ctx.a_andrew, "Which name ships?")
    assert :ok = run(ctx, "asked", q)
    refute_received {:woken, _anyone, _key, _note, _purpose}
  end
end
