defmodule Oneiroi.Sunna.Backlog.Board do
  @moduledoc "The order, membership and preview share one interpretation of the board (sunna#232–235)."
  import Ecto.Query
  alias Oneiroi.Sunna.Backlog.BatchRule
  alias Oneiroi.Sunna.Store.Queue, as: S

  @initial %{
    "feature" => %{"meaning" => "New behaviour", "retired" => false},
    "bug" => %{"meaning" => "A defect to fix", "retired" => false},
    "future-work" => %{"meaning" => "Work for later", "retired" => false}
  }

  def labels(nil), do: @initial
  def labels(state), do: state.label_set || @initial

  def classified(task, labels) do
    retired = Enum.filter(task.labels, &labels[&1]["retired"])
    task = if task.archived_at, do: %{task | batch: nil, batch_rule: nil}, else: task
    %{task | retired_labels: retired}
  end

  def load(repo, h, mode \\ :read) do
    state =
      repo.one(from(s in S.State, where: s.household_id == ^h, lock: "FOR SHARE")) || %S.State{}

    query =
      from(t in S.Task,
        # A task in triage is no part of the backlog until it is accepted
        # (sunna/queue#6, sunna/backlog#4).
        where:
          t.household_id == ^h and is_nil(t.checkin) and
            (is_nil(t.triage) or t.triage != "open"),
        order_by: t.number
      )

    tasks =
      repo.all(
        if mode == :live,
          do: from(t in query, where: t.status == "open" and is_nil(t.archived_at)),
          else: query
      )

    tasks = Enum.map(tasks, &classified(&1, labels(state)))
    batches = from(b in S.Batch, where: b.household_id == ^h, order_by: b.number)

    batches =
      repo.all(if mode == :live, do: from(b in batches, where: is_nil(b.deleted)), else: batches)

    assemble(tasks, batches, state)
  end

  defp assemble(tasks, batches, state) do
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
      revisions: state.input_revisions,
      rows: ordered(rows)
    }
  end

  # Arranged entries in their order; then, never arranged, an entry
  # opened open (a delegated session's, sunna#264) before the closed
  # ones, each in the order made.
  def ordered(rows),
    do:
      Enum.sort_by(
        rows,
        &{is_nil(&1.rank), not (is_nil(&1.rank) and Map.get(&1, :open) == true), &1.rank,
         &1.kind == "batch", &1.number}
      )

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
      last_sort: b.last_sort,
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
        :priority,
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

  @doc "The batch a task would join on this board, hand or rule, and the rule: `{n, rule}` or `{nil, nil}`."
  def claim_on(board, t) do
    hands = MapSet.new(for %{batch_kind: "hand", number: n} <- board.rows, do: n)
    claim(t, hands, rules(board.rows))
  end

  def claim(t, hands, rules) do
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
         preview: token(revisions(board), args),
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

  def revisions(board) do
    # Projects are immutable at present. Include the project assignments
    # themselves so a move is detected even during a rolling upgrade.
    projects = for t <- board.live, do: {t.number, t.project}
    Map.put(Map.get(board, :revisions, %{}), "project", digest(projects))
  end

  defp token(inputs, args) do
    binding =
      digest({Enum.sort(inputs), args["batch"], args["rule"], args["position"] || "bottom"})

    Base.url_encode64(Jason.encode!([binding, inputs]), padding: false)
  end

  def check_preview(inputs, args) do
    current = token(inputs, args)

    with supplied when is_binary(supplied) <- args["preview"],
         {:ok, bytes} <- Base.url_decode64(supplied, padding: false),
         {:ok, [_, old]} when is_map(old) <- Jason.decode(bytes) do
      if current == supplied, do: :ok, else: stale(old, inputs)
    else
      _ -> {:invalid, "Missing or invalid preview. Request a fresh preview."}
    end
  end

  defp stale(old, now) do
    moved =
      Enum.find(Enum.sort_by(now, fn {k, _} -> k == "project" end), fn {k, v} ->
        Map.get(old, k, 0) != v
      end)

    case moved do
      {k, v} ->
        {:invalid,
         "Stale preview. #{k} moved from revision #{inspect(Map.get(old, k, 0))} to revision #{inspect(v)}. Request a fresh preview."}

      nil ->
        {:invalid, "Stale preview. Check the batch, rule and position. Request a fresh preview."}
    end
  end

  defp digest(value) do
    value
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.url_encode64(padding: false)
  end
end
