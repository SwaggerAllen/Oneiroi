defmodule Oneiroi.Sunna.QuestionWakeRetryTest do
  @moduledoc """
  A question's wake whose turn crashed is never recorded as delivered,
  and is tried again (sunna/questions#3, sunna/wake#3): each attempt a
  wake of its own on the log, the failed ones recorded failed with the
  error's kind; a retry that runs is answered as any wake is; after the
  last retry fails too, the asking step's holder is told the question
  never reached its answerer, naming it and the failure. The incident:
  154.5/q1 (2026-12-27), whose wake was read, its turn crashed, and the
  job completed with nothing tried again.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Error, as: BrainError
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Wake

  # The wake port, scripted per resident in the test's process (the
  # worker runs here): each wake answers the next outcome given, then
  # `{:ok, %{}}`, and tells the test whom it woke with what.
  defmodule Port do
    @moduledoc false
    use Oneiroi.WorkTurnSession

    def wake(resident_id, _key, note, _purpose) do
      send(self(), {:woken, resident_id, note})

      case Process.get({:outcomes, resident_id}, []) do
        [next | rest] ->
          Process.put({:outcomes, resident_id}, rest)
          next

        [] ->
          {:ok, %{}}
      end
    end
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
      lily_id: lily.id,
      scarlett_id: scarlett.id,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}"
    }

    {n, draft, q} = asked(ctx)
    Map.merge(ctx, %{n: n, draft: draft, q: q})
  end

  # Scarlett's draft, and a question beside it for Lily.
  defp asked(ctx) do
    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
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

    {:ok, q} =
      Service.add_question(
        ctx.h,
        n,
        %{
          asks: draft,
          answerer: ctx.a_lily,
          decision: "Which name ships?",
          lean: "The short one."
        },
        ctx.scarlett
      )

    {n, draft, q}
  end

  defp args(ctx),
    do: %{"direction" => "asked", "household_id" => ctx.h, "task" => ctx.n, "act" => ctx.q}

  # The job at this attempt as Oban runs a retry: every earlier attempt
  # left its error, so none reads as a Lifeline rescue (apsu#75).
  defp attempt(ctx, n),
    do:
      QuestionWorker.perform(%Oban.Job{
        args: args(ctx),
        attempt: n,
        errors: for(_ <- 1..(n - 1)//1, do: %{"error" => "crashed"}),
        max_attempts: 20,
        worker: "Oneiroi.Sunna.Questions.QuestionWorker",
        queue: "sunna_work"
      })

  defp crashed,
    do: {:error, BrainError.new(:brain_turn_crashed, :brain_session_turn_crashed)}

  defp crashes(ctx, count),
    do: Process.put({:outcomes, ctx.lily_id}, List.duplicate(crashed(), count))

  # Her question wakes, oldest first.
  defp question_wakes(ctx) do
    for(w <- Sunna.wakes([ctx.lily_id]), w.channel == "question", do: w)
    |> Enum.sort_by(& &1.at, DateTime)
  end

  test "a crashed turn fails its job, is recorded failed and tried again; the retry runs and she answers",
       ctx do
    crashes(ctx, 1)
    lily = ctx.lily_id

    # The first attempt: woken, her turn crashes, the job fails so Oban
    # tries it again, a minute on.
    assert {:error, %{kind: :brain_turn_crashed}} =
             attempt(ctx, 1)

    assert_received {:woken, ^lily, note}
    assert note =~ ctx.q
    assert QuestionWorker.backoff(%Oban.Job{attempt: 1}) == 60
    assert QuestionWorker.backoff(%Oban.Job{attempt: 3}) == 240

    # On the log: read (its note went in), and failed, never delivered.
    assert [first] = eventually(fn -> Enum.filter(question_wakes(ctx), & &1.failed_at) end)
    assert first.read_at
    assert first.failure["kind"] == "brain_turn_crashed"
    assert first.failure["reason"] =~ "stopped before it answered"

    # The retry: a wake of its own, which runs.
    assert :ok = attempt(ctx, 2)
    assert_received {:woken, ^lily, _note}

    # Both may carry the same instant, so the retry is the wake that is
    # not the first, never the later of the two by `at`.
    wakes = eventually(fn -> question_wakes(ctx) end, &(length(&1) == 2))
    assert [second] = Enum.reject(wakes, &(&1.wake_id == first.wake_id))
    assert second.read_at
    refute second.failed_at

    # Woken, she answers: the question closes as any does.
    :ok = Sunna.queue_answer_question(ctx.h, ctx.n, ctx.q, "The short one.", ctx.lily)
    assert %{status: "answered"} = Reads.question(ctx.h, ctx.n, ctx.q)
  end

  test "a turn that keeps crashing ends after the last retry, recorded failed, and the asking step's holder is told",
       ctx do
    retries = Oneiroi.Config.fetch!(:sunna, :question_wake_retries)
    assert retries == 3
    crashes(ctx, retries + 1)
    lily = ctx.lily_id
    scarlett = ctx.scarlett_id

    for attempt <- 1..retries do
      assert {:error, %{kind: :brain_turn_crashed}} =
               attempt(ctx, attempt)

      assert_received {:woken, ^lily, _note}
      refute_received {:woken, ^scarlett, _note}
    end

    # The last attempt fails too: the job ends, and Scarlett, who holds
    # the asking step, is told by the channel an answer takes.
    assert :ok = attempt(ctx, retries + 1)
    assert_received {:woken, ^lily, _note}
    assert_received {:woken, ^scarlett, told}
    assert told =~ ctx.q
    assert told =~ "never reached"
    assert told =~ "tried #{retries + 1} times"
    assert told =~ "stopped before it answered"
    assert told =~ "The short one."

    # Every attempt is on her log, each failed.
    wakes = eventually(fn -> question_wakes(ctx) end, &Enum.all?(&1, fn w -> w.failed_at end))
    assert length(wakes) == retries + 1
    assert Enum.all?(wakes, &(&1.failure["kind"] == "brain_turn_crashed"))

    # Nothing answered it: still open, on its step.
    assert %{status: "open"} = Reads.question(ctx.h, ctx.n, ctx.q)
  end

  test "a decline, or a wait outlasted, is not tried again and records no failure", ctx do
    outlasted = {:error, BrainError.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
    Process.put({:outcomes, ctx.lily_id}, [outlasted])

    assert :ok = attempt(ctx, 1)
    refute Wake.retry?(elem(outlasted, 1))
    assert Wake.retry?(elem(crashed(), 1))

    assert [wake] = eventually(fn -> question_wakes(ctx) end)
    assert wake.read_at
    refute wake.failed_at
  end
end
