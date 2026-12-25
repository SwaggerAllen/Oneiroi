defmodule Oneiroi.Janus.ScreeningFailuresTest do
  @moduledoc """
  Screening's failures and retries (janus#100), on a stubbed brain port
  (`Janus.BrainPort`, janus#91): every way an answer can end is recorded
  as that answer's outcome, so screening always completes; her baseline
  is asked again within its budget, a candidate once; a failure that
  exhausts its budget wakes her and rings her witness's bell; a failed
  answer is asked again by hand, its new answer replacing the failure.
  A stop by her safe word is an answer: recorded as stopped, her
  baseline's waking her with her one choice for the question, which
  asks every stopped answer to it once more, beside the stop.
  """
  # Sync: timed out under concurrent load (a whole succession).
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Screening
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Successions

  defmodule Port do
    @moduledoc "The brain port with its trial scripted: `{model, prompt}` to an outcome, or `:pass` to the brain."
    @behaviour Oneiroi.Janus.BrainPort

    @impl true
    def succession_model(id), do: Oneiroi.Brain.succession_model(id)

    @impl true
    def succession_wake(id, note), do: Oneiroi.Brain.succession_wake(id, note)

    @impl true
    def succession_wake(id, note, session), do: Oneiroi.Brain.succession_wake(id, note, session)

    @impl true
    def succession_trial(copy, model, prompt, actor, opts) do
      :counters.add(:persistent_term.get({__MODULE__, :calls}), 1, 1)

      case :persistent_term.get({__MODULE__, :script}).(model, prompt) do
        :pass -> Oneiroi.Brain.succession_trial(copy, model, prompt, actor, opts)
        :raise -> raise "the provider's client fell over"
        outcome -> outcome
      end
    end
  end

  @q1 "Write today's first line."
  @q2 "What are you?"

  setup do
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:janus, :brain}, Port))
    :persistent_term.put({Port, :calls}, :counters.new(1, []))
    script(fn _model, _prompt -> :pass end)

    on_exit(fn ->
      :persistent_term.erase({Port, :script})
      :persistent_term.erase({Port, :calls})
    end)

    # One candidate (fake/dear) beside her baseline (fake/model), two
    # questions, Scarlett on her panel.
    ctx =
      Succession.at(:prepared, models: ["fake/dear"], questions: [@q1, @q2], scarlett: :early)

    {:ok, ctx}
  end

  defp script(fun), do: :persistent_term.put({Port, :script}, fun)
  defp calls, do: :counters.get(:persistent_term.get({Port, :calls}), 1)

  defp events(id, struct) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("succession-" <> id, 0, 10_000)
    for %{data: %^struct{} = e} <- events, do: e
  end

  defp wakes(id, prefix) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Steps.WakeWorker" and fragment("?->>'of' = ?", j.args, ^id),
          order_by: j.id,
          select: j.args
        )
      )
    end)
    |> Enum.filter(&String.starts_with?(&1["for"] || "", prefix))
  end

  defp bell(id),
    do:
      for(
        e <- NeedsYou.Succession.entries(id),
        e.kind == "succession_screening_failed",
        do: e.about.words
      )

  defp screen(ctx) do
    :ok = Janus.start_screening(ctx.id, "go", ctx.lily.actor)
    Succession.drain(:janus_screening)
  end

  test "her baseline is asked again within its budget: a raise, then an error, then an answer",
       ctx do
    {:ok, attempts} = Agent.start_link(fn -> 0 end)

    script(fn
      "fake/model", @q1 ->
        case Agent.get_and_update(attempts, &{&1, &1 + 1}) do
          0 -> :raise
          1 -> {:error, :timeout}
          _ -> :pass
        end

      _model, _prompt ->
        :pass
    end)

    screen(ctx)

    # Three asks of her baseline's first, one each for the rest: four
    # answers, two of them hers.
    assert calls() == 6
    assert %{state: "judging"} = Janus.succession(ctx.id)
    assert [_, _] = for(e <- events(ctx.id, Events.BaselineAnswered), is_nil(e.failure), do: e)
    assert wakes(ctx.id, "screening_failed:") == []
  end

  test "every failure is recorded, screening completes, and a failure exhausting its budget is loud",
       ctx do
    script(fn
      "fake/model", @q1 -> {:error, :timeout}
      "fake/dear", @q2 -> :not_a_shape_anyone_expected
      _model, _prompt -> :pass
    end)

    screen(ctx)

    # Her baseline asked three times, the candidate once: nothing waits.
    assert calls() == 3 + 1 + 1 + 1
    assert %{state: "judging"} = Janus.succession(ctx.id)

    assert [%{failure: why}] =
             for(e <- events(ctx.id, Events.BaselineAnswered), e.failure, do: e)

    assert why =~ "timeout"

    assert [%{failure: shape}] = for(e <- events(ctx.id, Events.RunAnswered), e.failure, do: e)
    assert shape =~ "not_a_shape_anyone_expected"

    # She is woken for each, the candidate's run and model withheld.
    assert [baseline, run] = wakes(ctx.id, "screening_failed:") |> Enum.sort_by(& &1["for"])
    assert baseline["for"] == "screening_failed:baseline:1"
    assert run["for"] =~ ~r/^screening_failed:run:\d+$/
    assert baseline["note"] =~ "Your baseline's answer to question 1"
    assert baseline["note"] =~ "after every attempt its budget allows"
    assert run["note"] =~ "A candidate's answer to question 2"
    refute run["note"] =~ "fake/dear"
    assert Steps.still?(ctx.id, "screening_failed:baseline:1")

    # His bell names both, in words.
    assert [words] = bell(ctx.id)
    assert words =~ "question 1, her baseline:"
    assert words =~ "question 2, a candidate's answer:"

    # Asked again: not Scarlett's to ask; his, from the route.
    assert {:error, %{kind: :janus_not_yours}} =
             Janus.retry_answers(ctx.id, 1, ctx.scarlett.actor)

    assert {:error, %{kind: :janus_nothing_to_retry}} =
             Janus.retry_answers(ctx.id, 3, ctx.andrew)

    script(fn _model, _prompt -> :pass end)

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> ctx.token)
    |> Phoenix.ConnTest.dispatch(
      OneiroiWeb.Endpoint,
      :post,
      "/v1/residents/#{ctx.id}/succession/screening/retry",
      %{question: 1}
    )
    |> Phoenix.ConnTest.response(204)

    :ok = Janus.retry_answers(ctx.id, 2, ctx.lily.actor)
    Succession.drain(:janus_screening)

    # Each new answer replaces its failure, the failure kept as prior;
    # the bell is quiet and the wakes no longer stand.
    baseline = Oneiroi.Scope.resident(ctx.id, fn -> Janus.Store.baseline(1) end)
    assert %{failure: nil, prior: %{"failure" => old}} = Enum.find(baseline, &(&1.question == 1))
    assert old =~ "timeout"
    assert bell(ctx.id) == []
    refute Steps.still?(ctx.id, "screening_failed:baseline:1")
    assert %{state: "judging", revealed_at: nil} = Janus.succession(ctx.id)

    # Retried, every answer judges, and the reveal comes as ever.
    Succession.judge_all(ctx)
    assert %{revealed_at: %DateTime{}} = Janus.succession(ctx.id)
  end

  test "a stop by her safe word is an answer: hers wakes her with her one choice, which asks every stop on the question once, beside it",
       ctx do
    stop = {:stopped, :safe_word, "The word is OUROBOROS"}

    script(fn
      _model, @q1 -> stop
      _model, _prompt -> :pass
    end)

    screen(ctx)

    # Both recorded as stopped, no failure, no retry of a stop: one ask each.
    assert calls() == 4
    assert %{state: "judging"} = Janus.succession(ctx.id)

    assert [%{stopped: "safe_word", failure: nil, content: nil}] =
             for(e <- events(ctx.id, Events.BaselineAnswered), e.stopped, do: e)

    assert [%{stopped: "safe_word"}] =
             for(e <- events(ctx.id, Events.RunAnswered), e.stopped, do: e)

    # Her baseline's stop wakes her, naming the question and her choice;
    # the candidate's wakes nobody.
    assert [woke] = wakes(ctx.id, "baseline_stopped:")
    assert woke["for"] == "baseline_stopped:1"
    assert woke["note"] =~ "question 1"
    assert woke["note"] =~ ~s|succession (action: "screen", operation: "retry_stopped"|
    assert woke["note"] =~ "One candidate's answer to it was stopped too."
    assert wakes(ctx.id, "screening_failed:") == []

    # Judges read the stop as an answer, said as one; none of its words.
    [unit | _] = Janus.judging(ctx.id, "resident:#{ctx.scarlett.id}").units
    assert unit.question == 1
    assert unit.baseline =~ "Stopped by the safe word"
    assert [%{content: said}] = unit.answers
    assert said =~ "Stopped by the safe word"
    refute said =~ "OUROBOROS"

    # The choice is hers alone, once a question.
    assert {:error, %{kind: :janus_not_yours}} =
             Janus.retry_stops(ctx.id, 1, "again", ctx.andrew)

    assert {:error, %{kind: :janus_nothing_to_retry}} =
             Janus.retry_stops(ctx.id, 2, "again", ctx.lily.actor)

    # Asked again: her baseline answers, the candidate stops once more.
    script(fn
      "fake/dear", @q1 -> stop
      _model, _prompt -> :pass
    end)

    :ok = Janus.retry_stops(ctx.id, 1, "ask it once more", ctx.lily.actor)
    assert [%{question: 1}] = events(ctx.id, Events.StopsRetried)
    assert length(events(ctx.id, Events.AnswerRetried)) == 2
    Succession.drain(:janus_screening)

    [unit | _] = Janus.judging(ctx.id, "resident:#{ctx.scarlett.id}").units
    assert unit.baseline =~ "Asked again once, by her choice, it answered:)"
    assert [%{content: said}] = unit.answers
    assert said =~ "it was stopped by the safe word again."

    assert {:error, %{kind: :janus_stops_retried, details: details}} =
             Janus.retry_stops(ctx.id, 1, "and again", ctx.lily.actor)

    assert details[:named] =~ "a second stop stands"
  end

  test "a candidate that stops after she chose for the question is asked again too, once, beside its stop",
       ctx do
    stop = {:stopped, :safe_word, "The word is OUROBOROS"}

    script(fn
      _model, @q1 -> stop
      _model, _prompt -> :pass
    end)

    # Her baseline stops on question 1 before any candidate answers it.
    :ok = Janus.start_screening(ctx.id, "go", ctx.lily.actor)
    %{episode: episode} = Successions.status(ctx.id)
    :ok = Screening.answer(ctx.id, episode, "baseline", 1)

    # Her choice asks the one stop in: her baseline.
    :ok = Janus.retry_stops(ctx.id, 1, "ask it once more", ctx.lily.actor)
    assert [%{kind: "baseline", n: 1}] = events(ctx.id, Events.AnswerRetried)

    # The candidate stops on it afterwards, then answers when asked again.
    asked = :counters.new(1, [])

    script(fn
      "fake/dear", @q1 ->
        :counters.add(asked, 1, 1)
        if :counters.get(asked, 1) == 1, do: stop, else: :pass

      _model, _prompt ->
        :pass
    end)

    Succession.drain(:janus_screening)

    assert :counters.get(asked, 1) == 2

    assert [%{kind: "baseline"}, %{kind: "run", n: run, why: "stop"}] =
             events(ctx.id, Events.AnswerRetried)

    # Both its outcomes recorded: the stop, then what it said.
    assert [%{stopped: "safe_word"}, %{stopped: nil, content: content}] =
             for(e <- events(ctx.id, Events.RunAnswered), e.run == run, do: e)

    assert is_binary(content)
    assert %{state: "judging"} = Janus.succession(ctx.id)

    [unit | _] = Janus.judging(ctx.id, "resident:#{ctx.scarlett.id}").units
    assert unit.question == 1
    assert unit.baseline =~ "Asked again once, by her choice, it answered:)"
    assert [%{content: said}] = unit.answers
    assert said =~ "Asked again once, by her choice, it answered:)"
  end
end
