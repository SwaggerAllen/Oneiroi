defmodule Oneiroi.Sunna.Queue.BatchSort do
  @moduledoc """
  The two reads for a dependency sort (sunna#247). Compute the graph
  outside the household lock. Inside it check membership again and
  dispatch with the ranks of all unarchived members for the queue stream to check.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backlog.BatchOrder
  alias Oneiroi.Sunna.Backlog.DependencySort
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.QueueRouter
  alias Oneiroi.Sunna.Store.Queue, as: S

  def preview(id, batch) do
    with {:ok, read} <- read(id, batch), do: {:ok, read.preview}
  end

  def prepare(id, batch, inputs) do
    with :ok <- validate(inputs),
         {:ok, read} <- read(id, batch) do
      {:ok, Map.put(read, :inputs, inputs)}
    end
  end

  def commit(%{id: id, preview: p, ranks: ranks} = read, actor) do
    with :ok <- recheck(read),
         :ok <- check(read, read.inputs),
         {:ok, claims} <- claims(id, p) do
      QueueRouter.dispatch_sited(%C.SortBatch{
        id: id,
        actor: actor,
        at: Clock.now(),
        batch: p.batch,
        before: p.members,
        after: p.proposed,
        ranks: ranks,
        rule_members: claims,
        archived: read.archived,
        revision: Ecto.UUID.generate()
      })
    end
  end

  # Re-read the entire live rule order, including new claims absent
  # from the optimistic read. The lock covers this read through projection.
  defp claims(id, p) do
    Scope.platform(fn ->
      case Repo.get_by(S.Batch, household_id: id, number: p.batch) do
        %{deleted: deleted} when not is_nil(deleted) ->
          deleted(p.batch, deleted)

        %{rule: nil} ->
          {:ok, nil}

        _ ->
          check_claims(id, p)
      end
    end)
  end

  defp check_claims(id, p) do
    members =
      Repo.all(
        from(t in S.Task,
          where:
            t.household_id == ^id and t.batch == ^p.batch and t.status == "open" and
              is_nil(t.archived_at),
          order_by: [t.rank, t.number],
          select: t.number
        )
      )

    if members == p.members do
      {:ok, members}
    else
      n = List.first((members -- p.members) ++ (p.members -- members))
      member_changed(id, p.batch, n, nil)
    end
  end

  defp deleted(batch, d) do
    BatchOrder.changed(batch, %{
      change: "membership",
      what: "deleted",
      actor: d["by"],
      at: d["at"]
    })
  end

  defp recheck(%{id: id, preview: p, states: states}) do
    # Read by task identity even if a concurrent arrangement moves one
    # away and back. The aggregate independently guards its batch.
    numbers = Map.keys(states)

    current =
      Scope.platform(fn ->
        Repo.all(
          from(t in S.Task,
            where: t.household_id == ^id and t.number in ^numbers,
            select: map(t, [:number, :status, :archived_at])
          )
        )
      end)

    now = states(current)

    case Enum.find(Map.keys(states), fn n -> now[n] != states[n] end) do
      nil -> :ok
      n -> member_changed(id, p.batch, n, now[n])
    end
  end

  defp batch_rows(id, batch) do
    Repo.all(
      from(t in S.Task,
        where: t.household_id == ^id and (t.batch == ^batch or not is_nil(t.archived_at)),
        order_by: [t.rank, t.number],
        select: map(t, [:number, :rank, :status, :archived_at])
      )
    )
  end

  defp states(rows),
    do: Map.new(rows, fn t -> {t.number, if(t.archived_at, do: "archived", else: t.status)} end)

  defp read(id, batch) when is_integer(batch) and batch > 0 and batch <= 2_147_483_647 do
    Scope.platform(fn ->
      case Repo.get_by(S.Batch, household_id: id, number: batch) do
        nil -> invalid("Batch #{batch} does not exist")
        %{deleted: nil} -> proposal(id, batch)
        %{deleted: d} -> deleted(batch, d)
      end
    end)
  end

  defp read(_, _), do: invalid("batch must be a positive batch number")

  defp proposal(id, batch) do
    # Read the exceptions together with membership. An archive may
    # already have cleared the batch column on the task row.
    {archived, rows} = Enum.split_with(batch_rows(id, batch), & &1.archived_at)
    states = states(rows)
    members = for t <- rows, states[t.number] == "open", do: t.number
    ranks = for t <- rows, do: [t.number, t.rank]

    edges =
      Repo.all(from(w in S.TaskWait, where: w.household_id == ^id, select: {w.task, w.waits_on}))

    preview = DependencySort.preview(members, edges, freed(id))

    {:ok,
     %{
       id: id,
       ranks: ranks,
       archived: MapSet.new(archived, & &1.number),
       states: states,
       edges: edges,
       preview: Map.put(preview, :batch, batch)
     }}
  end

  defp freed(id) do
    releases =
      Repo.all(
        from(a in S.Activity,
          where:
            a.household_id == ^id and a.type == "release" and a.awaiting_release and
              a.status == "active",
          select: a.task
        )
      )

    closed =
      Repo.all(
        from(t in S.Task,
          where: t.household_id == ^id and t.status in ["complete", "dropped"],
          select: {t.number, t.status}
        )
      )

    Map.merge(Map.new(releases, &{&1, "release"}), Map.new(closed))
  end

  defp validate(body) when is_map(body) do
    case Map.keys(body) -- ~w(members waits leftovers) do
      [] ->
        with :ok <- field(body, "members", &number?/1),
             :ok <- field(body, "waits", &edge?/1),
             :ok <- field(body, "leftovers", &leftover?/1) do
          distinct_waits(body)
        end

      [key | _] ->
        invalid("Unexpected sort argument #{inspect(key)}")
    end
  end

  defp validate(_), do: invalid("Expected a sort preview object")

  defp distinct_waits(body) do
    all = body["waits"] ++ Enum.map(body["leftovers"], &[&1["task"], &1["on"]])

    if Enum.uniq(all) == all,
      do: :ok,
      else: invalid("A wait occurs twice in waits or leftovers")
  end

  defp field(body, key, valid) do
    list = body[key]

    if is_list(list) and Enum.all?(list, valid) and Enum.uniq(list) == list,
      do: :ok,
      else: invalid("Expected #{key} as a list of distinct preview entries")
  end

  defp number?(n), do: is_integer(n) and n > 0 and n <= 2_147_483_647
  defp edge?([a, b]), do: number?(a) and number?(b)
  defp edge?(_), do: false

  defp leftover?(%{"task" => a, "on" => b, "reason" => r} = m),
    do: map_size(m) == 3 and edge?([a, b]) and r in ~w(dropped complete release)

  defp leftover?(_), do: false

  defp check(%{id: id, preview: p} = read, body) do
    before = body["members"]
    old = Map.new(body["leftovers"], fn w -> {[w["task"], w["on"]], w["reason"]} end)
    current = Map.new(p.leftovers, &{[&1.task, &1.on], &1.reason})

    cond do
      before != p.members ->
        n = List.first((before -- p.members) ++ (p.members -- before))
        state = if n in read.archived, do: "archived", else: read.states[n]
        member_changed(id, p.batch, n, state)

      Enum.sort(body["waits"]) != p.waits or old != current ->
        wait_changed(read, body["waits"], old, current)

      p.cycles != [] ->
        invalid("A cycle through task ##{hd(hd(p.cycles))} prevents sorting")

      true ->
        :ok
    end
  end

  defp order_change(id, batch, n) do
    queue = Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{id}")

    if queue.batches[batch].kind == "rule",
      do: claim_change(id, batch, n) || queue.orders[batch],
      else: queue.orders[batch]
  end

  defp member_changed(id, batch, n, state) do
    order = order_change(id, batch, n)

    event =
      Map.get(
        %{
          "complete" => E.TaskCompleted,
          "archived" => E.TaskArchived,
          "dropped" => E.TaskDropped,
          "open" => E.ActivityReopened
        },
        state
      )

    record = if event, do: latest(id, n, &(&1.__struct__ == event))

    if record &&
         (state != "open" or is_nil(order) or at_or_after?(record.data.at, order.at)) do
      what = if state == "open", do: "reopened", else: state
      changed("Task ##{n} #{what}", record)
    else
      BatchOrder.changed(batch, order)
    end
  end

  defp claim_change(id, batch, n) do
    changes = ["joined batch #{batch}", "left batch #{batch}"]

    query = from(l in S.History, where: l.household_id == ^id, order_by: [desc: l.id], limit: 1)

    # A member leaving and returning can change order without changing
    # the set. In that case there is no single differing task number.
    query =
      if n do
        from(l in query, where: l.task == ^n and l.what in ^changes)
      else
        from(l in query,
          where:
            l.what in ^changes or
              (l.batch == ^batch and l.what in ["order arranged", "sorted by dependencies"])
        )
      end

    line = Scope.platform(fn -> Repo.one(query) end)

    if line,
      do: %{
        change: if(n, do: "membership", else: "order"),
        what: if(line.task, do: "task ##{line.task} #{line.what}", else: line.what),
        actor: "#{line.actor_kind}:#{line.actor_id}",
        at: DateTime.to_iso8601(line.at)
      }
  end

  defp at_or_after?(at, stored) do
    {:ok, instant, _offset} = DateTime.from_iso8601(stored)
    DateTime.compare(at, instant) != :lt
  end

  # One edge entering or leaving the graph can change the relevance
  # of a whole outside path. Use the log order of the actual changes,
  # including a prerequisite starting or ceasing to count.
  defp wait_changed(%{id: id, edges: edges, preview: p}, waits, old, current) do
    before = Map.merge(Map.new(waits, &{&1, :live}), old)
    now = Map.merge(Map.new(p.waits, &{&1, :live}), current)
    affected = Enum.filter(Enum.uniq(Map.keys(before) ++ Map.keys(now)), &(before[&1] != now[&1]))
    stored = MapSet.new(edges)

    affected
    |> Enum.flat_map(&causes(id, &1, before[&1], now[&1], stored))
    |> Enum.reject(fn {_, record} -> is_nil(record) end)
    |> Enum.max_by(fn {_, record} -> record.event_number end, fn ->
      {"The supplied waits no longer join these members", nil}
    end)
    |> then(fn {what, record} -> changed(what, record) end)
  end

  defp causes(id, [a, b], old, now, stored) do
    wait = "Wait ##{a} on ##{b}"

    direct =
      cond do
        {a, b} not in stored ->
          [
            {wait <> " cleared",
             latest(id, a, &(match?(%E.TaskWaitCleared{}, &1) and &1.on == b))}
          ]

        is_nil(old) ->
          [{wait <> " set", latest(id, a, &(match?(%E.TaskWaitSet{}, &1) and &1.on == b))}]

        true ->
          []
      end

    if is_binary(old) or is_binary(now) do
      [status_change(id, b, wait) | direct]
    else
      direct
    end
  end

  defp status_change(id, n, wait) do
    actions = %{
      E.TaskCompleted => "completed",
      E.TaskDropped => "dropped",
      E.ReleaseAwaited => "reached release",
      E.ActivityReopened => "reopened",
      E.ReleaseSettled => "finished release"
    }

    record = latest(id, n, &Map.has_key?(actions, &1.__struct__))
    what = if record, do: actions[record.data.__struct__]
    {"#{wait} changed because ##{n} #{what}", record}
  end

  defp latest(id, n, match) do
    case Oneiroi.EventStore.stream_forward("task-#{id}-#{n}") do
      {:error, _} -> nil
      stream -> stream |> Stream.filter(&match.(&1.data)) |> Enum.at(-1)
    end
  end

  defp changed(what, record) do
    by =
      if record,
        do:
          " by #{record.data.actor.kind}:#{record.data.actor.id} at #{DateTime.to_iso8601(record.data.at)}",
        else: ""

    {:error,
     Error.new(:sunna_queue_sort_changed, :sunna_queue_sort_inputs_changed, named: what <> by)}
  end

  defp invalid(named),
    do: {:error, Error.new(:sunna_queue_sort_invalid, :sunna_queue_sort_input, named: named)}
end
