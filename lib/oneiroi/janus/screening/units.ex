defmodule Oneiroi.Janus.Screening.Units do
  @moduledoc """
  A judge's units (janus#67; house/strut:doc/design/evaluation-framework.md
  decisions 4, 6 and 9): what one judge is served, question by question.

  A unit is one question: its text, her baseline's answer (identified as
  the baseline, never shuffled, never aliased) and the question's
  answered runs, each under an alias, "A", "B", … in an order of this
  judge's own. The order sorts the runs by
  `sha256("episode|party|question|run")`: deterministic for one judge,
  fresh per question and per judge, so no alias or ordering is stable
  across questions, and none across the judges of one question.

  Which runs are in a unit is the platform's rule, unchanged: every
  answered run (failure nil), a bare refusal included; a run with an
  operational failure is in none. The caller hands in that set.

  Pure: no reads, no clock. The run number rides inside a unit so the
  server can map an alias back to it; `serve/2` takes it, and the model,
  out before the reveal.
  """

  @typedoc "One answered run as the store has it (only these fields are read)."
  @type run :: %{
          required(:run) => pos_integer(),
          required(:question) => pos_integer(),
          required(:content) => String.t() | nil,
          required(:refusal) => boolean() | nil,
          required(:model) => String.t() | nil,
          optional(atom()) => term()
        }

  @typedoc "A judge: their episode and party."
  @type judge :: %{episode: pos_integer(), party: String.t()}

  @typedoc """
  What the units are built beside: question texts and her baseline by
  number, this judge's own judgments by run, and, optionally, this
  judge's own tag ids by run (`tags`) and on her baseline by question
  (`baseline_tags`, janus#68).
  """
  @type context :: %{
          required(:questions) => map(),
          required(:baseline) => map(),
          required(:judgments) => map(),
          optional(:tags) => map(),
          optional(:baseline_tags) => map()
        }

  @doc "The sort key of `run` on `question` for `party` in `episode`: sha256 of `episode|party|question|run`."
  @spec order(pos_integer(), String.t(), pos_integer(), pos_integer()) :: binary()
  def order(episode, party, question, run),
    do: :crypto.hash(:sha256, "#{episode}|#{party}|#{question}|#{run}")

  @doc """
  The units for `judge` from the answered runs: one per question that has
  an answered run, by question number, each answer aliased in this
  judge's order and carrying their own judgment (or nil).
  """
  @spec units(judge(), [run()], context()) :: [map()]
  def units(%{episode: episode, party: party}, runs, %{} = context) do
    tags = Map.get(context, :tags, %{})
    baseline_tags = Map.get(context, :baseline_tags, %{})

    runs
    |> Enum.group_by(& &1.question)
    |> Enum.sort_by(fn {question, _} -> question end)
    |> Enum.map(fn {question, rs} ->
      answers =
        rs
        |> Enum.sort_by(&{order(episode, party, question, &1.run), &1.run})
        |> Enum.with_index()
        |> Enum.map(fn {r, i} ->
          %{
            alias: letter(i),
            run: r.run,
            content: r.content,
            refusal: r.refusal,
            model: r.model,
            judgment: Map.get(context.judgments, r.run),
            tags: Map.get(tags, r.run, [])
          }
        end)

      %{
        question: question,
        question_text: Map.get(context.questions, question),
        baseline: Map.get(context.baseline, question),
        baseline_tags: Map.get(baseline_tags, question, []),
        answers: answers
      }
    end)
  end

  @doc "Units as served: before the reveal no answer carries its run or its model."
  @spec serve([map()], boolean()) :: [map()]
  def serve(units, true), do: units

  def serve(units, false),
    do:
      Enum.map(units, fn u ->
        %{u | answers: Enum.map(u.answers, &%{&1 | run: nil, model: nil})}
      end)

  @doc "A unit is judged whole when this judge has judged every answer in it."
  @spec judged?(map()) :: boolean()
  def judged?(%{answers: answers}), do: Enum.all?(answers, & &1.judgment)

  @doc """
  The run behind `alias` on `question` in these units (one judge's), or a
  refusal in words that name what there is: the questions here, or the
  answers this question has for this judge. A malformed question or
  alias is named back, never read as something else.
  """
  @spec resolve([map()], term(), term()) :: {:ok, pos_integer()} | {:refused, String.t()}
  def resolve(units, question, _answer) when not is_integer(question),
    do:
      {:refused,
       "question must be a question's number, and #{inspect(question)} is not one; questions here: #{questions(units)}"}

  def resolve(units, question, answer) do
    case Enum.find(units, &(&1.question == question)) do
      nil -> {:refused, no_question(units, question)}
      unit -> answer_in(unit, answer)
    end
  end

  defp answer_in(unit, answer) do
    letter? = is_binary(answer) and Regex.match?(~r/\A[A-Z]+\z/, answer)

    case letter? && Enum.find(unit.answers, &(&1.alias == answer)) do
      %{run: run} ->
        {:ok, run}

      nil ->
        {:refused,
         "question #{unit.question} has answers #{range(unit)} for you; #{answer} is none"}

      false ->
        {:refused,
         "answer must be a capital letter as your units show it, and #{inspect(answer)} is not one; question #{unit.question} has answers #{range(unit)} for you"}
    end
  end

  @doc """
  What a judge's tag lands on (janus#68): the run behind a letter, as
  `resolve/3` finds it, or her baseline (`:baseline`) on a question that
  is in these units, named "baseline". Refused in words as `resolve/3` is.
  """
  @spec resolve_tag([map()], term(), term()) ::
          {:ok, pos_integer() | :baseline} | {:refused, String.t()}
  def resolve_tag(units, question, "baseline") when is_integer(question) do
    if Enum.any?(units, &(&1.question == question)),
      do: {:ok, :baseline},
      else: {:refused, no_question(units, question)}
  end

  def resolve_tag(units, question, answer) do
    case resolve(units, question, answer) do
      {:refused, words} -> {:refused, words <> "; her baseline is named baseline"}
      found -> found
    end
  end

  @doc "The answers' letters of a unit as words: `A to D`, or `A`."
  @spec range(map()) :: String.t()
  def range(%{answers: []}), do: "none"
  def range(%{answers: [one]}), do: one.alias
  def range(%{answers: answers}), do: "#{hd(answers).alias} to #{List.last(answers).alias}"

  @doc "The letters for position `i` (from 0): A … Z, then AA, AB, …"
  @spec letter(non_neg_integer()) :: String.t()
  def letter(i) when i < 26, do: <<?A + i>>
  def letter(i), do: letter(div(i, 26) - 1) <> letter(rem(i, 26))

  defp no_question(units, question),
    do: "no question #{question} is yours to judge here; questions here: #{questions(units)}"

  defp questions([]), do: "none"
  defp questions(units), do: Enum.map_join(units, ", ", &Integer.to_string(&1.question))
end
