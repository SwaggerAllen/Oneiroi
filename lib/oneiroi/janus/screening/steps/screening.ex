defmodule Oneiroi.Janus.Screening.Steps.Screening do
  @moduledoc """
  Screening's start (janus#13, #57), declared (janus#76): her finished
  preparation (the pool said done, her set closed, C0 frozen) wakes her
  to start screening, from whichever finishes last; dropped if a step
  reopens or screening starts before it runs (janus#56); and her choice
  to screen again after a no wakes her the same way (janus#78).

  Its answers' endings (janus#100): a failure that exhausted its budget
  wakes her, naming the question, whose answer it was (her baseline, or
  a candidate's, its run withheld before the reveal, janus#67) and why,
  and rings her witness's bell while any failure stands; her baseline
  stopped by her safe word wakes her once, naming the question and her
  one choice to ask its stopped answers again. A candidate's stop wakes
  nobody: it is recorded, an answer.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Bell
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :screening,
      overview: %{
        n: 5,
        name: "Screening",
        page: nil,
        now?: &(&1.state == "screening"),
        reached?: &(not is_nil(&1.screening_started_at)),
        words: &words/3
      },
      open?: &(&1.state == "screening"),
      wakes: [
        # The witness, 2026-11-28: "once all of the prep stages are
        # finished she needs an explicit wake to fire to kick off the
        # screening step".
        %Wake{
          name: :screening_turn,
          on: {:after, :prepared},
          to: &if(prepared?(&1.row), do: [&1.id], else: []),
          tag: "screen",
          note: fn _ctx -> screening_turn() end,
          stands: fn row, _for -> prepared?(row) end
        },
        # Screen again (janus#21, #78; the witness, 2026-11-30: "lets make
        # sure 'screen again' works for that use case"): her choice puts
        # her prepared succession back before screening, and the same
        # wake tells her starting it is hers, standing until she does.
        %Wake{
          name: :screen_again,
          on: {:event, Events.NextChosen},
          to: &if(&1.event.choice == "screen" and prepared?(&1.row), do: [&1.id], else: []),
          tag: "screen",
          note: fn _ctx -> screening_turn() end,
          stands: fn row, _for -> prepared?(row) end
        },
        # A failure that exhausted its budget is loud (janus#100): her
        # baseline's after its bounded retries, a candidate's at once.
        %Wake{
          name: :run_failed,
          on: {:event, Events.RunAnswered},
          to: &if(&1.event.failure, do: [&1.id], else: []),
          tag: "screening_failed:",
          for: &"screening_failed:run:#{&1.event.run}",
          note: &failed_note/1,
          stands: &still_failed?/2
        },
        %Wake{
          name: :baseline_failed,
          on: {:event, Events.BaselineAnswered},
          to: &if(&1.event.failure, do: [&1.id], else: []),
          tag: "screening_failed:",
          for: &"screening_failed:baseline:#{&1.event.question}",
          note: &failed_note/1,
          stands: &still_failed?/2
        },
        # Her baseline stopped by her safe word (Lily, #2211, #2213; the
        # witness, 2026-11-30): once, naming the question and her one
        # choice; a candidate's stop wakes nobody.
        %Wake{
          name: :baseline_stopped,
          on: {:event, Events.BaselineAnswered},
          to: &if(&1.event.stopped, do: [&1.id], else: []),
          tag: "baseline_stopped:",
          for: &"baseline_stopped:#{&1.event.question}",
          note: &stopped_note/1,
          stands: &still_stopped?/2
        }
      ],
      bell: [
        %Bell{
          kind: "succession_screening_failed",
          rings?: fn row, _party -> failures(row) != [] end,
          page: "",
          words: &bell_words/1
        }
      ],
      stage: %{
        key: fn
          %{state: "screening"} -> "screening"
          _row -> nil
        end
      }
    }
  end

  # Her preparation finished (janus#57): forked, the pool said done, her
  # set closed and C0 frozen. Back before a second screening (janus#78),
  # the first's start stands for the pool's word: she screened the pool
  # as it was, said done or not, and the pool's step does not reopen.
  defp prepared?(%{state: "forked"} = row),
    do:
      (not is_nil(row.pool_done_at) or not is_nil(row.screening_started_at)) and
        not is_nil(row.questions_done_at) and not is_nil(row.c0_frozen_at)

  defp prepared?(_row), do: false

  # Asked again while screening runs, or judging before the reveal
  # (janus#100): the window a failure or a stop is still hers to act on.
  defp window?(%{state: "screening"}), do: true
  defp window?(%{state: "judging", revealed_at: nil}), do: true
  defp window?(_row), do: false

  defp answers(row) do
    Scope.resident(row.resident_id, fn ->
      offset = row.run_offset || 0

      {Enum.filter(Store.runs(row.episode), &(&1.run > offset)), Store.baseline(row.episode),
       Map.new(Store.questions(row.episode), &{&1.number, &1.text})}
    end)
  end

  @doc """
  The answers whose failure stands (janus#100), her baseline's first,
  each `%{question, whose, why}`: whose in words, a candidate's run and
  model withheld (janus#67), the model's name taken out of why.
  """
  @spec failures(map()) :: [%{question: pos_integer(), whose: String.t(), why: String.t()}]
  def failures(row) do
    if window?(row) do
      {runs, baseline, _texts} = answers(row)

      for(
        b <- baseline,
        b.failure,
        do: %{question: b.question, whose: "her baseline", why: b.failure}
      ) ++
        for r <- runs, r.failure do
          %{question: r.question, whose: "a candidate's answer", why: unnamed(r.failure, r.model)}
        end
    else
      []
    end
  end

  defp unnamed(why, model) when is_binary(model), do: String.replace(why, model, "the candidate")
  defp unnamed(why, _model), do: why

  defp still_failed?(row, "screening_failed:" <> which) do
    window?(row) and
      Scope.resident(row.resident_id, fn ->
        case String.split(which, ":") do
          ["run", n] ->
            match?(%{failure: f} when is_binary(f), Store.run(row.episode, String.to_integer(n)))

          ["baseline", q] ->
            Enum.any?(
              Store.baseline(row.episode),
              &(&1.question == String.to_integer(q) and is_binary(&1.failure))
            )

          _other ->
            false
        end
      end)
  end

  defp still_stopped?(row, "baseline_stopped:" <> q) do
    window?(row) and
      Scope.resident(row.resident_id, fn ->
        Enum.any?(
          Store.baseline(row.episode),
          &(&1.question == String.to_integer(q) and &1.stopped_by != nil)
        )
      end)
  end

  @doc false
  def failed_note(%{event: e, row: row}) do
    {whose, question} =
      case e do
        %Events.RunAnswered{run: n} ->
          run = Scope.resident(row.resident_id, fn -> Store.run(row.episode, n) end)
          {"A candidate's answer", run && run.question}

        %Events.BaselineAnswered{question: q} ->
          {"Your baseline's answer", q}
      end

    why =
      case e do
        %Events.RunAnswered{run: n} ->
          run = Scope.resident(row.resident_id, fn -> Store.run(row.episode, n) end)
          unnamed(e.failure, run && run.model)

        _baseline ->
          e.failure
      end

    tried =
      if match?(%Events.BaselineAnswered{}, e),
        do: " after every attempt its budget allows",
        else: ""

    "Screening: #{whose} to question #{question} (#{text_of(row, question)}) failed#{tried}: #{why}. Nothing of it reaches your judges. succession (action: \"screen\", operation: \"retry\", question: #{question}) asks every failed answer to it again, and its new answer replaces the failure; your witness may ask too, from the screening step. Until it is answered or left, the question waits. succession (action: \"status\") reads where it stands."
  end

  @doc false
  def stopped_note(%{event: e, row: row}) do
    q = e.question
    {runs, baseline, _texts} = answers(row)
    again? = Enum.any?(baseline, &(&1.question == q and is_map(&1.prior)))

    if again? do
      "Screening: your baseline's answer to question #{q} (#{text_of(row, q)}) was stopped by your safe word again, asked once more as you chose. That second stop stands as recorded, and your judges read both outcomes. Nothing asks it again."
    else
      others = Enum.count(runs, &(&1.question == q and &1.stopped_by != nil))

      also =
        case others do
          0 -> ""
          1 -> " One candidate's answer to it was stopped too."
          n -> " #{n} candidates' answers to it were stopped too."
        end

      "Screening: your baseline's answer to question #{q} (#{text_of(row, q)}) was stopped by your safe word: your brake fired while it was being written, so the answer ends there, recorded as stopped, its words not kept. It is an answer, not a failure, and your judges read it as stopped.#{also} You have one choice for this question, yours alone: succession (action: \"screen\", operation: \"retry_stopped\", question: #{q}, note), with your note, asks every answer to it the brake stopped (your baseline and every candidate's alike) once more, to the same copy, and records what each says beside its stop, never over it. A second stop stands. Leaving it, every stop on the question stands as recorded."
    end
  end

  defp text_of(row, q) do
    Scope.resident(row.resident_id, fn ->
      case Enum.find(Store.questions(row.episode), &(&1.number == q)) do
        %{text: text} -> "\"" <> String.slice(text, 0, 120) <> "\""
        nil -> "its text unread"
      end
    end)
  end

  defp bell_words(row) do
    said =
      row
      |> failures()
      |> Enum.map_join("; ", &"question #{&1.question}, #{&1.whose}: #{&1.why}")

    "Screening answers failed: #{said}. Ask them again from the screening step"
  end

  @doc false
  def screening_turn,
    do:
      "Step: screening. Your preparation is finished: your pool is done, your question set closed and C0 frozen. Screening is next, and starting it is yours: succession (action: \"screen\") with your note runs every model in your pool on every question, and your own model on each as your baseline, each once on the copy of you, in a thread of its own. From its start everything prepared is final: no question, C0 or pool change, no reopen. If anything should change first, succession (action: \"question\", operation: \"reopen\", note) or succession (action: \"c0\", operation: \"unfreeze\", note) (each with your note) opens it again, and your packet stays yours to revise in its sealed thread until then. succession (action: \"status\") reads where it stands."

  # Screening's progress in the screens' words (janus#58, #87): the runs,
  # then her baseline.
  defp words(%{state: "screening"}, _name, %{screening: %{} = c}) do
    failed = if c.runs_failed > 0, do: ", #{c.runs_failed} failed", else: ""

    "screening · #{c.runs_answered + c.runs_failed} of #{c.runs} runs answered#{failed} · her baseline #{c.baseline_answered} of #{c.baseline}"
  end

  defp words(%{state: "screening"}, _name, _prep), do: "screening"
  defp words(_row, _name, _prep), do: nil
end
