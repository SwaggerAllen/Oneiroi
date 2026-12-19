defmodule Oneiroi.Sunna.QueueBoard do
  @moduledoc "The order, membership and preview share one interpretation of the board (sunna#232–235)."
  import Ecto.Query
  alias Oneiroi.Sunna.BatchRule
  alias Oneiroi.Sunna.QueueStore, as: S

  @initial %{
    "feature" => %{"meaning" => "New behaviour", "retired" => false},
    "bug" => %{"meaning" => "A defect to fix", "retired" => false},
    "future-work" => %{"meaning" => "Work for later", "retired" => false}
  }

  def labels(nil), do: @initial
  def labels(state), do: state.label_set || @initial

  def classified(task, labels) do
    retired = Enum.filter(task.labels, &labels[&1]["retired"])
    %{task | retired_labels: retired}
  end

  def load(repo, h) do
    state = repo.get(S.State, h) || %S.State{}
    tasks = repo.all(from(t in S.Task, where: t.household_id == ^h, order_by: t.number))
    tasks = Enum.map(tasks, &classified(&1, labels(state)))
    batches = repo.all(from(b in S.Batch, where: b.household_id == ^h, order_by: b.number))
    live = Enum.filter(tasks, &(&1.status == "open" and is_nil(&1.archived_at)))
    active = Enum.reject(batches, & &1.deleted)
    groups = Enum.group_by(live, & &1.batch)
    known = MapSet.new(active, & &1.number)

    rows =
      Enum.map(active, &batch(&1, groups)) ++
        for t <- live, not MapSet.member?(known, t.batch), do: loose(t)

    %{
      tasks: tasks,
      live: live,
      batches: batches,
      labels: labels(state),
      revision: state.backlog_revision,
      epoch: state.membership_epoch,
      rows: Enum.sort_by(rows, &{is_nil(&1.rank), &1.rank, &1.kind == "batch", &1.number})
    }
  end

  defp loose(t), do: %{kind: "task", number: t.number, open: t.open, rank: t.rank}

  defp batch(b, groups) do
    members =
      Map.get(groups, b.number, []) |> Enum.sort_by(&{is_nil(&1.rank), &1.rank, &1.number})

    %{
      kind: "batch",
      number: b.number,
      name: b.name,
      open: b.open,
      rank: b.rank,
      batch_kind: if(b.rule, do: "rule", else: "hand"),
      rule: b.rule,
      saved_at: b.saved_at,
      saved_by: b.saved_by,
      tasks: Enum.map(members, & &1.number)
    }
  end

  def entries(board) do
    top = Enum.find_index(board.rows, &(Map.get(&1, :tasks) != []))

    for {row, i} <- Enum.with_index(board.rows) do
      row
      |> Map.delete(:rank)
      |> Map.merge(%{open: row.open or i == top, top: i == top})
      |> retired(board.labels)
    end
  end

  defp retired(%{rule: rule} = row, labels) when is_binary(rule) do
    {:ok, tree} = BatchRule.parse(rule)
    names = for {"label", _, l} <- BatchRule.terms(tree), labels[l]["retired"], do: l
    Map.put(row, :retired, Enum.uniq(names))
  end

  defp retired(row, _), do: row

  def finished(board) do
    deleted = MapSet.new(Enum.filter(board.batches, & &1.deleted), & &1.number)

    board.tasks
    |> Enum.filter(
      &((&1.status in ["complete", "dropped"] and &1.completed_at) && is_nil(&1.archived_at))
    )
    |> Enum.sort_by(& &1.completed_at, {:desc, DateTime})
    |> Enum.map(
      &Map.merge(summary(&1), %{
        kind: "task",
        at: &1.completed_at,
        batch_deleted: MapSet.member?(deleted, &1.batch)
      })
    )
  end

  def summary(task),
    do:
      Map.take(task, [
        :number,
        :title,
        :project,
        :labels,
        :retired_labels,
        :mark,
        :batch,
        :batch_rule,
        :status
      ])

  def rules(rows) do
    for %{rule: rule, number: n} <- rows, rule do
      {:ok, tree} = BatchRule.parse(rule)
      {n, tree, rule}
    end
  end

  def claims(board) do
    hands = MapSet.new(for %{batch_kind: "hand", number: n} <- board.rows, do: n)
    rules = rules(board.rows)

    for t <- board.live, into: %{} do
      {t.number, claim(t, hands, rules)}
    end
  end

  defp claim(t, hands, rules) do
    if MapSet.member?(hands, t.batch) do
      {t.batch, nil}
    else
      matching(rules, t)
    end
  end

  defp matching(rules, t) do
    Enum.find_value(rules, {nil, nil}, fn {n, tree, rule} ->
      if BatchRule.matches?(tree, t), do: {n, rule}
    end)
  end

  def preview(board, args, projects) do
    n = args["batch"]
    old = Enum.find(board.rows, &(&1.kind == "batch" and &1.number == n))

    with :ok <- editable(n, old),
         {:ok, tree} <- BatchRule.parse(args["rule"]),
         :ok <- BatchRule.validate(tree, board.labels, projects, previous(old)) do
      rows = replace_rule(board.rows, old, args)
      places = claims(%{board | rows: rows})
      target = n || :new

      changes =
        for t <- board.live do
          {dest, _} = places[t.number]
          {change(t, dest, target, tree), Map.merge(summary(t), %{from: t.batch, to: dest})}
        end

      groups = Enum.group_by(changes, &elem(&1, 0), &elem(&1, 1))

      {:ok,
       %{
         preview: digest(board, args),
         add: groups[:add] || [],
         remove: groups[:remove] || [],
         held: groups[:held] || []
       }}
    end
  end

  defp editable(nil, _), do: :ok
  defp editable(n, nil), do: {:invalid, "Unknown or deleted batch #{n}"}
  defp editable(n, %{rule: nil}), do: {:invalid, "Batch #{n} is a hand batch"}
  defp editable(_, _), do: :ok
  defp previous(nil), do: nil
  defp previous(row), do: elem(BatchRule.parse(row.rule), 1)

  defp change(%{batch: n}, dest, n, _) when dest != n, do: :remove
  defp change(%{batch: b}, n, n, _) when b != n, do: :add
  defp change(t, dest, n, tree), do: if(dest != n and BatchRule.matches?(tree, t), do: :held)

  defp replace_rule(rows, nil, args) do
    List.insert_at(rows, if(args["position"] == "top", do: 0, else: -1), %{
      number: :new,
      rule: args["rule"]
    })
  end

  defp replace_rule(rows, old, args),
    do: Enum.map(rows, fn r -> if r == old, do: %{r | rule: args["rule"]}, else: r end)

  def inputs(board) do
    tasks =
      for t <- board.tasks,
          do: {t.number, t.project, Enum.sort(t.labels), t.batch, t.status, t.archived_at}

    batches =
      for {%{rule: rule} = row, i} <- Enum.with_index(board.rows),
          rule,
          do: {row.number, i, rule, row.open}

    {tasks, batches}
  end

  defp digest(board, args) do
    {inputs(board), Map.get(board, :epoch, 0), args["batch"], args["rule"],
     args["position"] || "bottom"}
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.url_encode64(padding: false)
  end
end
