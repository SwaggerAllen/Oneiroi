defmodule Oneiroi.Brain.Plugins.RecallComparison do
  @moduledoc """
  Task 63's comparison. Pass a receiving turn, fixtures with :id, :text,
  :kind and author-provided :topics, and any carried references. Kinds
  include :control, :thin, :blur and :platform. No fixture is labelled here.

  Keep the returned runs. After inspection call report/2 with those runs
  and the author's judgments keyed by fixture id. Each judgment's :relevant
  maps topic to a list of exact placed lines across arms (an empty list
  means none). :control is :as_relevant or :less_relevant. Missing judgments
  stay pending. Re-reporting never reruns retrieval.
  """
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  def run(turn, fixtures, carried \\ []) do
    prepared =
      Enum.map(fixtures, fn fixture ->
        Map.put_new_lazy(fixture, :opening, fn ->
          Kumbukumbu.memory_query(turn.resident_id, fixture.text, turn.resident,
            paragraphs: true,
            refresh: false,
            purpose: :regression
          )
        end)
      end)

    # Pin the database (including both learned edge tables) before
    # reading the corpus. The SQL sandbox already owns its transaction.
    nested = Repo.in_transaction?() or Repo.config()[:pool] == Ecto.Adapters.SQL.Sandbox
    # The repository's reads (over HTTP) before the transaction opens.
    held = Recall.repository_reads(turn, turn.slug)

    Scope.batch(fn ->
      unless nested, do: Repo.query!("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
      Recall.compare(turn, prepared, carried, held)
    end)
  end

  def report(runs, judgments \\ %{}) do
    topics =
      for r <- runs, topic <- r.topics do
        relevant = get_in(judgments, [r.id, :relevant, topic])
        outcomes = Map.new(r.arms, fn {arm, result} -> {arm, verdict(result.lines, relevant)} end)
        Map.merge(outcomes, %{id: r.id, topic: topic, kind: r.kind})
      end

    controls =
      for r <- runs,
          r.kind == :control,
          lines = Map.new(r.arms, fn {arm, result} -> {arm, result.lines} end),
          lines.a != lines.b or lines.a != lines.c do
        %{id: r.id, lines: lines, judgment: get_in(judgments, [r.id, :control]) || :pending}
      end

    regressions =
      Enum.filter(topics, &(&1.a == :served and &1.c == :missed)) ++
        Enum.filter(controls, &(&1.judgment == :less_relevant))

    longest = Enum.max_by(runs, &String.length(&1.text), fn -> nil end)

    %{
      topics: topics,
      regressions: regressions,
      changed_controls: controls,
      missed_both: Enum.filter(topics, &(&1.a == :missed and &1.c == :missed)),
      residual: Enum.filter(topics, &(&1.kind in [:thin, :blur] and &1.c == :missed)),
      longest: longest && %{id: longest.id, query_count: longest.arms.c.run.query_count}
    }
  end

  defp verdict(_, nil), do: :pending

  defp verdict(lines, relevant),
    do: if(Enum.any?(lines, &(&1 in relevant)), do: :served, else: :missed)
end
