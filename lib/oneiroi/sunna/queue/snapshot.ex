defmodule Oneiroi.Sunna.Queue.Snapshot do
  @moduledoc """
  The house queue's aggregates' state as a snapshot (sunna#123): the
  household's (`Queue`) and each task's (`QueueTask`, sunna#124), written
  through Commanded's JSON serializer every `snapshot_every` events and
  read back when the aggregate starts, so a household's queue loads from
  its last snapshot and the events after it rather than from its first
  event.

  JSON keeps no integer and no atom keys, and the serializer decodes
  every key it meets as an atom. So each keyed map in the state is
  written as a list of its entries (`[key, value]`, or the value alone
  where it carries its own key), never as a JSON object keyed by a slug,
  a task's number or a document's citation: no key a person wrote ever
  becomes an atom, and every key comes back as the type it was. Only the
  field names of the state's own maps are decoded as atoms, which they
  were.
  """

  @doc "A keyed map as a list of `[key, value]` entries, in key order."
  @spec pairs(map()) :: [list()]
  def pairs(map) when is_map(map), do: map |> Enum.sort() |> Enum.map(fn {k, v} -> [k, v] end)

  @doc "A list of `[key, value]` entries back as a map, each key read by `key`."
  @spec unpairs([list()] | map() | nil, (term() -> term())) :: map()
  def unpairs(nil, _key), do: %{}
  def unpairs(map, _key) when is_map(map), do: map
  def unpairs(entries, key), do: Map.new(entries, fn [k, v] -> {key.(k), v} end)

  @doc "A map whose values carry their own key, as the list of its values in key order."
  @spec values(map()) :: [map()]
  def values(map) when is_map(map), do: map |> Enum.sort() |> Enum.map(&elem(&1, 1))

  @doc "The list `values/1` wrote, keyed again by the field `field` of each value."
  @spec keyed([map()] | nil, atom()) :: map()
  def keyed(nil, _field), do: %{}
  def keyed(list, field), do: Map.new(list, &{Map.fetch!(&1, field), &1})

  @doc "A key as written: a string stays one, an integer one."
  @spec same(term()) :: term()
  def same(k), do: k

  # A task's keyed maps (its documents, citation → role; triage's holds,
  # held closes, owed work, the waits it needs, its folds and fold lines,
  # sunna/queue#7 to #11), each keyed by a step's id or a task's number.
  @keyed ~w(documents holds held_closes owes needs folds fold_lines)a

  @doc "A task's state as written: each keyed map as entries."
  @spec dump_task(map()) :: map()
  def dump_task(task) do
    Enum.reduce(@keyed, task, fn k, t ->
      if is_map(Map.get(t, k)), do: Map.put(t, k, pairs(Map.get(t, k))), else: t
    end)
  end

  @doc "A task's state read back: each keyed map a map again."
  @spec load_task(map()) :: map()
  def load_task(task) do
    Enum.reduce(@keyed, task, fn k, t ->
      if is_list(Map.get(t, k)), do: Map.put(t, k, unpairs(Map.get(t, k), &same/1)), else: t
    end)
  end
end

defimpl Jason.Encoder, for: Oneiroi.Sunna.Queue.Household do
  alias Oneiroi.Sunna.Queue.Snapshot, as: S

  def encode(s, opts) do
    Jason.Encode.map(
      %{
        projects: S.pairs(s.projects),
        templates: S.pairs(s.templates),
        next_task: s.next_task,
        tasks: S.values(s.tasks),
        project_moves: S.pairs(s.project_moves),
        occurrences: S.pairs(s.occurrences),
        cut_over: s.cut_over,
        paused: s.paused,
        orders: S.pairs(s.orders),
        batches: S.pairs(s.batches),
        labels: S.pairs(s.labels),
        migrated: s.migrated,
        next_batch: s.next_batch,
        backlog_revision: s.backlog_revision,
        opened_here: s.opened_here,
        restreamed: s.restreamed,
        work_runs: s.work_runs
      },
      opts
    )
  end
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.Sunna.Queue.Household do
  alias Oneiroi.Sunna.Queue.Snapshot, as: S

  # Arrives as `struct(Queue, decoded)`: each keyed map still the list
  # the encoder wrote.
  def decode(s) do
    %{
      s
      | projects: S.unpairs(s.projects, &S.same/1),
        templates: S.unpairs(s.templates, &S.same/1),
        tasks: S.keyed(s.tasks, :number),
        project_moves: S.unpairs(s.project_moves, &S.same/1),
        occurrences: S.unpairs(s.occurrences, &S.same/1),
        orders: S.unpairs(s.orders, &S.same/1),
        labels: if(is_list(s.labels), do: S.unpairs(s.labels, &S.same/1), else: s.labels),
        batches:
          Map.new(S.unpairs(s.batches, &S.same/1), fn
            {n, %{} = b} -> {n, b}
            {n, name} -> {n, %{name: name, kind: "hand", rule: nil, deleted: false}}
          end)
    }
  end
end

defimpl Jason.Encoder, for: Oneiroi.Sunna.Queue.Task do
  alias Oneiroi.Sunna.Queue.Snapshot, as: S

  def encode(s, opts) do
    Jason.Encode.map(
      %{
        tasks: s.tasks |> S.values() |> Enum.map(&S.dump_task/1),
        acts: S.values(s.acts),
        # A task's questions (sunna#197), each carrying its citation, and
        # the old question activities' ids, each to its citation.
        questions: S.values(s.questions),
        aliases: S.pairs(s.aliases)
      },
      opts
    )
  end
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.Sunna.Queue.Task do
  alias Oneiroi.Sunna.Queue.Snapshot, as: S

  def decode(s) do
    %{
      s
      | tasks: s.tasks |> Enum.map(&S.load_task/1) |> S.keyed(:number),
        acts: S.keyed(s.acts, :id),
        questions: S.keyed(s.questions, :citation),
        aliases: S.unpairs(s.aliases, &S.same/1)
    }
  end
end
