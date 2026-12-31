defmodule Oneiroi.Sunna.Store.HistoryReplay do
  @moduledoc """
  Operator rebuild of one household's history from one writer (sunna/queue#50).
  Run the writer itself on a private set of tables, including its checkpoint.
  Nothing subscribes, acknowledges an event, or sends a change notice. Only
  the history is published, in one transaction, after verifying the result.
  """
  import Ecto.Query
  alias Commanded.Event.Upcaster
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Store.Queue.History

  @tables %{
    queue: ~w(sunna_queue_project sunna_queue_task sunna_queue_activity sunna_queue_question
              sunna_queue_fact sunna_queue_merge_pass sunna_task_round sunna_queue_notice
              sunna_queue_listen sunna_queue_template sunna_queue_document sunna_queue_batch
              sunna_queue_task_wait sunna_queue_state),
    work:
      ~w(sunna_work_queue sunna_work_runs sunna_work_session sunna_work_activity_runs sunna_coder_notice)
  }
  # A closed set of DDL statements, constructed at compile time.
  @shadow Map.new(@tables, fn {writer, tables} ->
            statements =
              for table <- ["projection_versions", "sunna_queue_history" | tables] do
                {"CREATE TEMP TABLE #{table} (LIKE public.#{table} INCLUDING ALL) ON COMMIT DROP",
                 "DROP TABLE pg_temp.#{table}"}
              end

            {writer, statements}
          end)
  @receipts ["session claimed", "session released"]

  def run(h, writer, accepts?, handle) do
    Scope.platform(fn -> rebuild(h, writer, accepts?, handle) end, timeout: :infinity)
  end

  defp rebuild(h, writer, accepts?, handle) do
    name = "sunna_#{writer}"

    [[through]] =
      Repo.query!(
        "SELECT coalesce(max(last_seen_event_number), 0) FROM public.projection_versions WHERE projection_name = $1",
        [name]
      ).rows

    [[path]] = Repo.query!("SHOW search_path").rows

    tables(writer, :create)

    # Fail closed if a future fold adds a table. No unqualified query
    # during a fold can fall through to a persistent projection.
    Repo.query!("SET LOCAL search_path TO pg_temp")
    fold(through, name, accepts?, handle)
    report = publish(h, writer)
    Repo.query!("SELECT set_config('search_path', $1, true)", [path])
    tables(writer, :drop)
    report
  end

  # Identifiers cannot be bind parameters. Both statements come only
  # from the compile-time list above, with no operator input in either.
  # sobelow_skip ["SQL.Query"]
  defp tables(writer, action) do
    for {create, drop} <- Map.fetch!(@shadow, writer) do
      Repo.query!(if(action == :create, do: create, else: drop))
    end
  end

  defp fold(through, name, accepts?, handle) do
    batch = Oneiroi.Config.fetch!(:apsu, :event_read_batch)

    Oneiroi.EventStore.stream_all_forward(0, read_batch_size: batch)
    |> Stream.take_while(&(&1.event_number <= through))
    # Narrow the scope here. The subscription's handle/2 clauses select
    # the events this writer folds, regardless of their stream.
    |> Stream.filter(accepts?)
    |> Enum.each(fn entry ->
      # No stream_id: a private fold has no client to notify.
      metadata = %{event_id: entry.event_id, event_number: entry.event_number, handler_name: name}
      :ok = handle.(Upcaster.upcast(entry.data, metadata), metadata)
    end)
  end

  # Receipt kinds only delimit the writer's partition. Never pair old
  # rows with events. Compare bags (including multiplicity), and check
  # every already-numbered row separately before replacing the partition.
  defp publish(h, writer) do
    all = from(r in History, where: r.household_id == ^h)

    target =
      case writer do
        :work -> from(r in all, where: r.what in @receipts)
        :queue -> from(r in all, where: r.what not in @receipts)
      end

    old = Repo.all(target, prefix: "public")
    fresh = Repo.all(all)
    verify!(old, fresh)

    if Enum.any?(old, &is_nil(&1.event_number)) do
      ids = Enum.map(old, & &1.id)
      n = length(ids)
      {^n, _} = Repo.delete_all(from(r in target, where: r.id in ^ids), prefix: "public")
      # LIKE INCLUDING ALL allocates fresh serial ids in fold order.
      {^n, _} =
        Repo.insert_all(
          History,
          from(r in all, prefix: "pg_temp", select: map(r, ^History.__schema__(:fields))),
          prefix: "public"
        )
    end

    missing = from(r in all, where: is_nil(r.event_number) or is_nil(r.ordinal))
    %{rows: length(fresh), unnumbered: Repo.aggregate(missing, :count, prefix: "public")}
  end

  defp verify!(old, fresh) do
    plain = &Map.drop(&1, [:__meta__, :id, :event_number, :ordinal])
    numbered = &Map.drop(&1, [:__meta__, :id])
    keys = MapSet.new(fresh, &{&1.task, &1.event_number, &1.ordinal})
    records = MapSet.new(fresh, numbered)

    unless Enum.frequencies_by(old, plain) == Enum.frequencies_by(fresh, plain) and
             MapSet.size(keys) == length(fresh) and
             Enum.all?(fresh, &(is_integer(&1.event_number) and is_integer(&1.ordinal))) and
             Enum.all?(old, &(is_nil(&1.event_number) or MapSet.member?(records, numbered.(&1)))) do
      raise "history replay differs from the stored history; nothing replaced"
    end
  end
end
