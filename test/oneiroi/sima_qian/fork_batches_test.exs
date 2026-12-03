defmodule Oneiroi.SimaQian.ForkBatchesTest do
  @moduledoc """
  A fork copied in batches, each retried alone (sima-qian#81): a batch
  that fails every try stops the fork there, its progress and its copy
  kept; the next attempt under the same key resumes at that batch and
  copies nothing that had landed; a sweep removes the half-made copy and
  its progress, so the next attempt starts over; and the copy is
  snapshotted, so its first command loads no history (agathos-daimon#68).
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Fork
  alias Oneiroi.SimaQian.ForkProgress

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    her = Actor.new(:resident, resident.id, "fake/model")
    :ok = AgathosDaimon.write_file(resident.id, "SOUL.md", "# Soul\n\nCurious.", %{}, andrew)
    day = Oneiroi.Sunna.today(resident.id).day

    for n <- 1..6,
        do: {:ok, _} = Seshat.journal_add(resident.id, day, "note", "line #{n}", her)

    # Small batches, so her history is many of them and her journal more
    # than one chunk; two tries a batch.
    :ok =
      configure(%{
        {:sima_qian, :fork_batch} => 3,
        {:sima_qian, :fork_rows} => 2,
        {:sima_qian, :fork_batch_tries} => 2
      })

    test = self()
    handler = "fork-batches-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      [[:oneiroi, :sima_qian, :fork_batch], [:commanded, :aggregate, :populate, :stop]],
      fn event, measurements, meta, _ -> send(test, {event, measurements, meta}) end,
      nil
    )

    on_exit(fn ->
      :telemetry.detach(handler)
      File.rm_rf!(SimaQian.Backup.dir(resident.id))
    end)

    {:ok, id: resident.id, andrew: andrew, day: day, key: "succession:#{resident.id}:1"}
  end

  defp es(sql, params) do
    conn = Keyword.fetch!(EventStore.Config.lookup(Oneiroi.EventStore), :conn)
    Postgrex.query!(conn, sql, params).rows
  end

  # The copy's own events, by id: a batch copied again would mint new ones.
  defp event_ids(copy) do
    es(
      """
      SELECT se.event_id::text FROM eventstore.streams st
      JOIN eventstore.stream_events se ON se.stream_id = st.stream_id AND se.original_stream_id = st.stream_id
      WHERE st.stream_uuid = ANY($1::text[])
      """,
      [Export.stream_uuids(copy)]
    )
    |> List.flatten()
    |> MapSet.new()
  end

  defp batches do
    receive do
      {[:oneiroi, :sima_qian, :fork_batch], _m, %{batch: name}} -> [name | batches()]
    after
      0 -> []
    end
  end

  # A row of hers in `table` already standing under the copy's id: the
  # copy's own insert of it then breaks the table's unique index.
  defp plant(table, her, copy) do
    Scope.platform(fn ->
      # The table name is the test's own literal.
      Repo.query!(
        ~s|INSERT INTO "#{table}" SELECT (jsonb_populate_record(NULL::"#{table}", to_jsonb(f) \|\| jsonb_build_object('resident_id', $2::text))).* FROM "#{table}" f WHERE resident_id = $1::uuid|,
        [Ecto.UUID.dump!(her), copy]
      )
    end)
  end

  defp rows(table, id) do
    Scope.platform(fn ->
      Repo.query!(~s|SELECT count(*) FROM "#{table}" WHERE resident_id = $1::uuid|, [
        Ecto.UUID.dump!(id)
      ]).rows
    end)
  end

  defp unplant(table, copy) do
    Scope.platform(fn ->
      Repo.query!(~s|DELETE FROM "#{table}" WHERE resident_id = $1::uuid|, [
        Ecto.UUID.dump!(copy)
      ])
    end)
  end

  test "a batch that fails stops the fork there; the next attempt resumes at it and recopies nothing",
       ctx do
    %{copy_id: copy} = Fork.plan(ctx.id, ctx.key)
    plant("agathos_daimon_file", ctx.id, copy)

    assert {:error, %{kind: :sima_qian_fork_batch_failed} = failed} =
             SimaQian.succession_fork(ctx.id, ctx.andrew, ctx.key)

    # The refusal names the batch it stopped at.
    assert failed.details[:batch] == "rows:agathos_daimon_file"

    first = batches()
    assert Enum.any?(first, &String.starts_with?(&1, "events:"))
    assert "snapshot" in first
    refute "repository" in first

    %{done: done} = ForkProgress.fetch(copy)
    refute Map.has_key?(done, "rows:agathos_daimon_file")
    refute Map.has_key?(done, "repository")
    landed_rows = for "rows:" <> _ = name <- first, do: name
    assert landed_rows != []

    # Her events landed, every one, before the rows stopped.
    copied = event_ids(copy)
    assert MapSet.size(copied) == length(Export.events(ctx.id))

    # The cause goes; the job's next attempt resumes at the failed batch.
    unplant("agathos_daimon_file", copy)

    assert {:ok, %{copy_id: ^copy, events: events}} =
             SimaQian.succession_fork(ctx.id, ctx.andrew, ctx.key)

    second = batches()
    assert hd(second) == "rows:agathos_daimon_file"
    refute Enum.any?(second, &String.starts_with?(&1, "events:"))
    refute "snapshot" in second
    assert MapSet.disjoint?(MapSet.new(second), MapSet.new(landed_rows))
    assert "repository" in second

    # Every event the first attempt copied is the copy's still, and only
    # its mark was added.
    assert events == MapSet.size(copied)
    assert MapSet.subset?(copied, event_ids(copy))
    assert MapSet.size(event_ids(copy)) == MapSet.size(copied) + 1

    # Her rows are the copy's, the failed table and the chunked journal too.
    assert rows("agathos_daimon_file", copy) == rows("agathos_daimon_file", ctx.id)
    assert {:ok, %{state: "fork", fork_of: fork_of}} = AgathosDaimon.fetch(copy)
    assert fork_of == ctx.id
    assert length(Seshat.journal_day(copy, ctx.day).entries) == 6

    # Made once: the same key returns the copy again and records nothing.
    assert {:ok, %{copy_id: ^copy}} = SimaQian.succession_fork(ctx.id, ctx.andrew, ctx.key)
    assert batches() == []
  end

  test "a sweep removes a half-made copy and its progress, so the next attempt starts over",
       ctx do
    %{copy_id: copy} = Fork.plan(ctx.id, ctx.key)
    plant("agathos_daimon_file", ctx.id, copy)
    assert {:error, _} = SimaQian.succession_fork(ctx.id, ctx.andrew, ctx.key)

    assert {:ok, [^copy]} = SimaQian.succession_sweep(ctx.id, [])
    assert ForkProgress.fetch(copy) == nil
    assert Export.stream_uuids(copy) == []
    assert AgathosDaimon.fetch(copy) == :error

    assert {:ok, %{copy_id: fresh}} = SimaQian.succession_fork(ctx.id, ctx.andrew, ctx.key)
    assert fresh != copy
  end

  test "the copy is snapshotted at its head, so its first command loads no history", ctx do
    {:ok, %{copy_id: copy, sequence: sequence}} =
      SimaQian.succession_fork(ctx.id, ctx.andrew, ctx.key)

    uuid = "resident-" <> copy

    # MarkFork, the copy's first command, read nothing past the snapshot.
    assert_received {[:commanded, :aggregate, :populate, :stop], %{count: 0},
                     %{aggregate_uuid: ^uuid}}

    assert {:ok, %{source_version: snapped}} =
             Commanded.EventStore.read_snapshot(Oneiroi.Commanded, uuid)

    assert snapped >= sequence
  end
end
