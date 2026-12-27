defmodule Oneiroi.Sunna.Backlog.Schedule do
  @moduledoc """
  What a change to the backlog schedules and unschedules, worked out by
  its result (sunna/backlog#5): the live tasks open before and after it,
  over the board as it stands (`Board.load(repo, h, :live)`). The
  change is applied to a copy of the board and its rule batches claim
  again (sunna/backlog#6), so a label, a priority, a rule, a close, a
  placement or a move is read the same way, however the closing would
  happen.
  """
  alias Oneiroi.Sunna.Backlog.BatchRule
  alias Oneiroi.Sunna.Backlog.Board

  @doc "The live tasks open on this board: every task of an open entry, the top held open."
  def open(board) do
    for e <- Board.entries(board),
        e.open,
        n <- if(e.kind == "batch", do: e.tasks, else: [e.number]),
        into: MapSet.new(),
        do: n
  end

  @doc "The tasks open before and closed after, in number order."
  def closing(before, later),
    do: MapSet.difference(open(before), open(later)) |> Enum.sort()

  @doc "The tasks closed before and open after, in number order."
  def opening(before, later),
    do: MapSet.difference(open(later), open(before)) |> Enum.sort()

  @doc "The board with one live task's fields changed (labels, priority), its claims recomputed."
  def task(board, n, fields) do
    live = Enum.map(board.live, &if(&1.number == n, do: Map.merge(&1, fields), else: &1))
    settle(%{board | live: live})
  end

  @doc """
  The board with a task live again (a restore, sunna/queue#19): loose at
  the bottom, never arranged, its claims recomputed so a rule batch may
  take it.
  """
  def add(board, task) do
    task = Map.merge(%{batch: nil, batch_rule: nil, labels: [], priority: nil}, task)
    settle(%{board | live: board.live ++ [task]})
  end

  @doc "The board with a rule saved on a batch, or a new rule batch at the top or the bottom."
  def rule(board, nil, rule, position, open) do
    row = %{
      kind: "batch",
      number: :new,
      name: nil,
      open: open == true,
      rank: nil,
      batch_kind: "rule",
      rule: rule,
      tasks: []
    }

    rows = if position == "top", do: [row | board.rows], else: board.rows ++ [row]
    settle(%{board | rows: rerank(rows)})
  end

  def rule(board, n, rule, _position, _open) do
    rows =
      Enum.map(board.rows, fn
        %{kind: "batch", number: ^n} = r -> %{r | rule: rule, batch_kind: "rule"}
        r -> r
      end)

    settle(%{board | rows: rows})
  end

  @doc "The board, unsettled, with one batch opened or closed."
  def open_batch(board, n, open) do
    rows =
      Enum.map(board.rows, fn
        %{kind: "batch", number: ^n} = r -> %{r | open: open, rank: r.rank || 0}
        r -> r
      end)

    %{board | rows: rerank(rows)}
  end

  @doc """
  The board, unsettled (`settle/1` recomputes its claims), with live
  tasks placed in a hand batch, at `at` (`"top"`,
  `"bottom"`, or `{:after, task}`), in the order given; with `nil` for
  the batch, taken out of their hand batch, each a loose entry just
  after the batch it left, closed.
  """
  def place(board, tasks, nil, _at) do
    {rows, live} =
      Enum.reduce(tasks, {board.rows, board.live}, fn n, {rows, live} ->
        from = Enum.find(live, &(&1.number == n)).batch
        rows = Enum.map(rows, &drop_member(&1, n))
        i = Enum.find_index(rows, &(&1.kind == "batch" and &1.number == from))
        loose = %{kind: "task", number: n, open: false, rank: 0}
        {List.insert_at(rows, i + 1, loose), set_batch(live, n, nil)}
      end)

    %{board | rows: rerank(rows), live: live}
  end

  def place(board, tasks, batch, at) do
    rows =
      board.rows
      |> Enum.reject(&(&1.kind == "task" and &1.number in tasks))
      |> Enum.map(&drop_member(&1, tasks))
      |> Enum.map(fn
        %{kind: "batch", number: ^batch} = r ->
          %{r | tasks: inserted(r.tasks, tasks, at), rank: r.rank || 0}

        r ->
          r
      end)

    live = Enum.reduce(tasks, board.live, &set_batch(&2, &1, batch))
    %{board | rows: rerank(rows), live: live}
  end

  @doc """
  The board, unsettled, with one entry (`{"batch", n}` or `{"task", n}`) moved to
  `"top"`, `"bottom"` (after the last arranged entry), or before or
  after another entry (`{:before | :after, {kind, n}}`).
  """
  def move(board, {kind, n}, to) do
    row = Enum.find(board.rows, &(&1.kind == kind and &1.number == n))
    rest = Enum.reject(board.rows, &(&1 == row))

    i =
      case to do
        "top" ->
          0

        "bottom" ->
          Enum.count(rest, &(not is_nil(&1.rank)))

        {side, {k, m}} ->
          j = Enum.find_index(rest, &(&1.kind == k and &1.number == m))
          if side == :after, do: j + 1, else: j
      end

    %{board | rows: rerank(List.insert_at(rest, i, %{row | rank: 0}))}
  end

  @doc "The arrangement an event carries for this board: its arranged entries in order."
  def entries(board) do
    for r <- board.rows, not is_nil(r.rank) do
      case r do
        %{kind: "batch"} -> %{"batch" => r.number, "tasks" => r.tasks, "open" => r.open == true}
        %{kind: "task"} -> %{"task" => r.number, "open" => r.open == true}
      end
    end
  end

  # Every row arranged up to the last one arranged keeps an arranged
  # place, in its order; the rows never arranged after it stay so.
  defp rerank(rows) do
    last = rows |> Enum.with_index() |> Enum.filter(&(not is_nil(elem(&1, 0).rank)))
    last = if last == [], do: -1, else: elem(List.last(last), 1)

    for {r, i} <- Enum.with_index(rows),
        do: if(i <= last, do: %{r | rank: i}, else: %{r | rank: nil})
  end

  defp inserted(members, tasks, "top"), do: tasks ++ (members -- tasks)
  defp inserted(members, tasks, "bottom"), do: (members -- tasks) ++ tasks

  defp inserted(members, tasks, {:after, m}) do
    rest = members -- tasks
    i = Enum.find_index(rest, &(&1 == m))
    List.insert_at(rest, i + 1, tasks) |> List.flatten()
  end

  defp drop_member(%{kind: "batch"} = r, n), do: %{r | tasks: r.tasks -- List.wrap(n)}
  defp drop_member(r, _), do: r

  defp set_batch(live, n, b),
    do: Enum.map(live, &if(&1.number == n, do: %{&1 | batch: b, batch_rule: nil}, else: &1))

  # The rule batches claim again (sunna/backlog#6): a hand placement
  # stays; otherwise the highest-ranked matching rule batch, open or
  # closed; otherwise loose. A task that leaves a batch for no batch is
  # a loose entry, closed, never arranged; one that joins is appended.
  @doc "The board with its rule batches' claims recomputed (sunna/backlog#6)."
  def settle(board) do
    hands = MapSet.new(for %{kind: "batch", batch_kind: "hand", number: n} <- board.rows, do: n)
    rules = for %{kind: "batch", rule: r, number: n} <- board.rows, is_binary(r), do: {n, r}
    rules = for {n, r} <- rules, {:ok, tree} = parse(r), do: {n, tree, r}

    claims =
      Map.new(board.live, fn t ->
        {dest, rule} = Board.claim(t, hands, rules)
        {t.number, {dest, rule}}
      end)

    live = Enum.map(board.live, fn t -> %{t | batch: elem(claims[t.number], 0)} end)
    dest = Map.new(live, &{&1.number, &1.batch})

    rows =
      Enum.map(board.rows, fn
        %{kind: "batch", number: n} = r ->
          kept = Enum.filter(r.tasks, &(dest[&1] == n))
          new = for t <- live, t.batch == n, t.number not in kept, do: t.number
          %{r | tasks: kept ++ Enum.sort(new)}

        %{kind: "task", number: n} = r ->
          if is_nil(dest[n]), do: r, else: nil
      end)
      |> Enum.reject(&is_nil/1)

    loose = MapSet.new(for %{kind: "task", number: n} <- rows, do: n)

    added =
      for t <- live,
          is_nil(t.batch),
          not MapSet.member?(loose, t.number),
          do: %{kind: "task", number: t.number, open: false, rank: nil}

    %{board | live: live, rows: rows ++ added}
  end

  defp parse(rule), do: BatchRule.parse(rule)
end
