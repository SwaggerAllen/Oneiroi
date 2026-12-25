defmodule Oneiroi.Janus.Screening.Judges do
  @moduledoc """
  A judge's share of a screening as the service reads it (janus#58, #59,
  #67, #68): this screening's runs, the units each judge is served, the
  questions a judge has not yet judged whole, her seat and her judging
  wakes. Read by `Successions` around its commands and by the judging
  step (`Oneiroi.Janus.Screening.Steps.Judging`, janus#79), whose wakes stand only
  while what they hand still waits; pure reads over the store and the
  job queue, calling nothing that calls them.
  """

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Screening.Units
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  # The worker, by atom: it calls `Successions`, which reads here
  # (janus#56), so an alias here would close a cycle.
  @wake :"Elixir.Oneiroi.Janus.Steps.WakeWorker"

  @doc """
  This screening's runs: a same-episode re-screen's numbers follow the
  first's (delta §9), and only its own are judged. Under the caller's scope.
  """
  @spec screened(map()) :: [map()]
  def screened(row),
    do: Store.runs(row.episode) |> Enum.filter(&(&1.run > (row.run_offset || 0)))

  @doc """
  The runs to judge, each question's answered runs: the platform's rule
  unchanged (janus#58), every run answered with no failure, a bare
  refusal included. A question is served once all its runs have landed,
  so a judge's aliases never shift under them while screening still runs
  (janus#67). Under the caller's scope.
  """
  @spec unit_runs(map()) :: [map()]
  def unit_runs(row) do
    row
    |> screened()
    |> Enum.group_by(& &1.question)
    |> Enum.filter(fn {_q, rs} -> Enum.all?(rs, & &1.answered_at) end)
    |> Enum.flat_map(fn {_q, rs} -> Enum.filter(rs, &is_nil(&1.failure)) end)
  end

  @doc """
  One judge's units, run numbers inside (never served before the reveal:
  `Units.serve/2`). Under the caller's scope.
  """
  @spec units(map(), String.t() | nil) :: [map()]
  def units(row, party) do
    Units.units(
      %{episode: row.episode, party: party || ""},
      unit_runs(row),
      %{
        questions: Map.new(Store.questions(row.episode), &{&1.number, &1.text}),
        baseline: Map.new(Store.baseline(row.episode), &{&1.question, &1.content}),
        judgments:
          if(party, do: Map.new(Store.judgments(row.episode, party), &{&1.run, &1}), else: %{})
      }
      |> Map.merge(own_tags(row, party))
    )
  end

  # This judge's own tag ids, on runs and on her baseline (janus#68), in
  # the order of the tag set's numbers: never another judge's.
  defp own_tags(_row, nil), do: %{tags: %{}, baseline_tags: %{}}

  defp own_tags(row, party) do
    order =
      row.episode
      |> Store.tags()
      |> Enum.with_index()
      |> Map.new(&{elem(&1, 0).tag_id, elem(&1, 1)})

    {baseline, runs} =
      row.episode
      |> Store.tag_applications(party)
      |> Enum.sort_by(&Map.get(order, &1.tag_id))
      |> Enum.split_with(&is_nil(&1.run))

    %{
      tags: runs |> Enum.group_by(& &1.run, & &1.tag_id),
      baseline_tags: baseline |> Enum.group_by(& &1.question, & &1.tag_id)
    }
  end

  @doc "A judge's units not yet judged whole, by question number."
  @spec unjudged(String.t(), map(), String.t()) :: [pos_integer()]
  def unjudged(resident_id, row, party) do
    Scope.resident(resident_id, fn ->
      for u <- units(row, party), not Units.judged?(u), do: u.question
    end)
  end

  @doc "The seat `party` holds on her panel this episode, or nil."
  @spec seat(String.t(), map(), String.t()) :: map() | nil
  def seat(resident_id, row, party),
    do:
      Enum.find(
        Scope.resident(resident_id, fn -> Store.panel(row.episode) end),
        &(&1.party == party)
      )

  @doc """
  Her judging wakes, newest first: what each handed her and how it
  stands. Under her succession's scope of its own: a tool's process
  carries none, and the judgment that read it raised in production
  (2026-11-28, Scarlett's two failed saves) while the tests' leaked
  scope hid it.
  """
  @spec jobs(String.t(), String.t()) :: [map()]
  def jobs(resident_id, judge),
    do:
      Scope.resident(resident_id, fn ->
        Jobs.recent(@wake, %{"for" => "judge:resident:#{judge}", "of" => resident_id})
      end)

  @doc "Her judging thread: the one her last judging wake opened, or nil for a new one."
  @spec last_session(String.t(), String.t()) :: String.t() | nil
  def last_session(resident_id, judge) do
    case jobs(resident_id, judge) do
      [%{args: %{"session" => key}} | _] when is_binary(key) -> key
      _none -> nil
    end
  end
end
