defmodule Oneiroi.AgathosDaimon.ResidentSnapshot.Undecodable do
  @moduledoc "A snapshot field that does not decode, named by its field and the failure's kind; never its bytes (agathos-daimon#70)."
  defexception [:field, :cause]

  @impl Exception
  def message(%{field: field, cause: cause}),
    do: "#{field}: does not decode (#{inspect(cause)})"
end

defmodule Oneiroi.AgathosDaimon.ResidentSnapshot do
  @moduledoc """
  The resident aggregate's state as a snapshot (agathos-daimon#68),
  written through Commanded's JSON serializer every `snapshot_every`
  events and read back when the aggregate starts, so a resident loads
  from her last snapshot and the events after it rather than from her
  first event; and taken on demand for a fork's copy (`take/1`,
  sima-qian#81), whose first command would otherwise fold every event
  of hers it holds.

  The state is nine parts' fields (agathos-daimon#65), and their values
  are atoms (`state`, a letter's delivery, a proposal's state), tuples
  (`custody`, the soul's `{number, text}` lines, the remote's check),
  MapSets (`retired`, `exported_letters`, `state_keys`), maps keyed by
  integers (letters, proposals) and instants. JSON keeps none of those,
  and the serializer reads every key back as an atom. So each field is
  written as its Erlang term (`etf:` and the term's Base64), and read
  back exactly, through Plug's non-executable decoder (atoms created as
  needed, agathos-daimon#69): no field is described twice, so a part that adds one
  needs no mapping here, only a `snapshot_version` bump if an old
  snapshot would mislead it. Only the field names are JSON keys, which
  are the struct's own.
  """

  alias Commanded.Aggregates.Aggregate
  alias Commanded.EventStore.SnapshotData
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Resident
  alias Oneiroi.AgathosDaimon.ResidentSnapshot.Undecodable

  @prefix "etf:"
  @app Oneiroi.Commanded

  @doc "The state as the JSON object the serializer writes: each field its term."
  @spec dump(Resident.t()) :: map()
  def dump(%Resident{} = r) do
    r
    |> Map.from_struct()
    |> Map.new(fn {k, v} -> {k, @prefix <> Base.encode64(:erlang.term_to_binary(v))} end)
  end

  @doc "The state read back: each field written by `dump/1` its term again; any other left as the struct's default."
  @spec load(Resident.t()) :: Resident.t()
  def load(%Resident{} = r) do
    r
    |> Map.from_struct()
    |> Enum.reduce(r, fn
      {k, @prefix <> encoded}, acc ->
        # Not `:safe`: a snapshot is the platform's own row, written by
        # `dump/1`, and on a node just started an atom in it may not exist
        # yet; `:safe` refused it, and every command to her aggregate
        # crashed on the decode until something created the atom
        # (2026-12-03, agathos-daimon#69). Functions are still refused.
        Map.put(acc, k, field(k, encoded))

      {_k, _default}, acc ->
        acc
    end)
  end

  # A field that will not decode is named, never shown (agathos-daimon#70):
  # the exception says which field and what failed, so a verify can say
  # where a snapshot broke without a word of what it held.
  defp field(k, encoded) do
    Plug.Crypto.non_executable_binary_to_term(Base.decode64!(encoded))
  rescue
    e -> reraise Undecodable, [field: k, cause: e.__struct__], __STACKTRACE__
  end

  @doc """
  Folds `resident-<id>` from its snapshot, when it has one of this shape,
  to its head, and writes a snapshot there (sima-qian#81). `{:ok,
  version}`, the version snapped; `{:ok, nil}` when the resident is not
  snapshotted or her stream is empty.
  """
  @spec take(String.t()) :: {:ok, non_neg_integer() | nil} | {:error, term()}
  def take(id) do
    case options() do
      nil -> {:ok, nil}
      version -> fold("resident-" <> id, version)
    end
  end

  defp fold(uuid, version) do
    {state, from} = start(uuid, version)

    case Commanded.EventStore.stream_forward(@app, uuid, from + 1, 1_000) do
      {:error, :stream_not_found} ->
        {:ok, nil}

      events ->
        {state, at} =
          Enum.reduce(events, {state, from}, fn e, {s, _} ->
            {Resident.apply(s, e.data), e.stream_version}
          end)

        record(uuid, state, at, version)
    end
  end

  defp record(_uuid, _state, 0, _version), do: {:ok, nil}

  defp record(uuid, state, at, version) do
    snapshot = %SnapshotData{
      source_uuid: uuid,
      source_version: at,
      source_type: Atom.to_string(Resident),
      data: state,
      metadata: %{"snapshot_module_version" => version}
    }

    with :ok <- Commanded.EventStore.record_snapshot(@app, snapshot), do: {:ok, at}
  end

  defp start(uuid, version) do
    case Commanded.EventStore.read_snapshot(@app, uuid) do
      {:ok, %SnapshotData{source_version: at, data: %Resident{} = state, metadata: meta}} ->
        if Map.get(meta, "snapshot_module_version", 1) == version,
          do: {state, at},
          else: {%Resident{}, 0}

      _none ->
        {%Resident{}, 0}
    end
  end

  # ---- rebuild and verify (agathos-daimon#70, #71) ----

  @doc "Whether the resident aggregate is snapshotted here: its `snapshot_version`, or nil."
  @spec snapshotted() :: pos_integer() | nil
  def snapshotted, do: options()

  @doc """
  Verifies `resident-<id>`'s snapshot against her whole stream, in memory,
  writing nothing (agathos-daimon#70): the saved snapshot (present, its
  version, whether it decodes, and if not which field failed), her
  stream's head, the events folded and the time taken, and, when it
  decodes, whether the state rebuilt from her first event to the
  snapshot's version is the snapshot's, with each field that differs
  named by its shape and size alone, never its contents.
  """
  @spec verify(String.t()) :: {:ok, map()} | {:error, Oneiroi.Error.t()}
  def verify(id) do
    with {:ok, version} <- snapshotting() do
      uuid = "resident-" <> id
      started = System.monotonic_time(:millisecond)
      saved = saved(uuid, version)
      at = saved[:version]
      {_state, head, folded, at_snapshot} = rebuild(uuid, at)
      {matches, differences} = compare(saved, at_snapshot)

      {:ok,
       %{
         resident_id: id,
         snapshot: Map.take(saved, [:present, :version, :decodes, :error]),
         head: head,
         events_folded: folded,
         ms: System.monotonic_time(:millisecond) - started,
         matches: matches,
         differences: differences
       }}
    end
  end

  @doc """
  Rebuilds `resident-<id>`'s snapshot from her whole stream
  (agathos-daimon#71): the saved one is deleted without being decoded,
  every event folded from her first, a fresh snapshot recorded at her
  head (none for an empty stream), and her running aggregate stopped, so
  her next command starts from the fresh one. Answers what was there
  before (present, version, decodes), the version recorded, the events
  folded and the time taken.
  """
  @spec rebuild_snapshot(String.t()) :: {:ok, map()} | {:error, Oneiroi.Error.t()}
  def rebuild_snapshot(id) do
    with {:ok, version} <- snapshotting() do
      uuid = "resident-" <> id
      started = System.monotonic_time(:millisecond)
      previous = saved(uuid, version)

      with :ok <- delete(uuid),
           {state, head, folded, _} = rebuild(uuid, nil),
           {:ok, recorded} <- recorded(record(uuid, state, head, version)) do
        stop(uuid)

        {:ok,
         %{
           resident_id: id,
           previous: Map.take(previous, [:present, :version, :decodes]),
           recorded_version: recorded,
           events_folded: folded,
           ms: System.monotonic_time(:millisecond) - started
         }}
      end
    end
  end

  defp snapshotting do
    case options() do
      nil -> {:error, Error.new(:agathos_daimon_not_snapshotted, :agathos_daimon_snapshot_off)}
      version -> {:ok, version}
    end
  end

  # The saved snapshot as the aggregate would read it: through the store's
  # own decode, an exception there being what a start would crash on.
  defp saved(uuid, version) do
    case Commanded.EventStore.read_snapshot(@app, uuid) do
      {:ok, %SnapshotData{source_version: at, data: %Resident{} = state, metadata: meta}} ->
        shape = Map.get(meta, "snapshot_module_version", 1)

        %{
          present: true,
          version: at,
          decodes: true,
          error:
            if(shape == version,
              do: nil,
              else:
                "written in shape #{shape}, read in shape #{version}: the aggregate ignores it"
            ),
          state: state
        }

      {:error, :snapshot_not_found} ->
        %{present: false, version: nil, decodes: false, error: nil}

      {:error, reason} ->
        %{present: true, version: nil, decodes: false, error: "unread: #{kind(reason)}"}

      {:ok, %SnapshotData{source_version: at}} ->
        %{present: true, version: at, decodes: false, error: "not a resident's state"}
    end
  rescue
    # oneiroi:allow error_site: a snapshot that will not decode is what this reads, named by its field
    e in Undecodable ->
      %{present: true, version: nil, decodes: false, error: Exception.message(e)}

    # oneiroi:allow error_site: the same, failing before a field is reached, named by its kind
    e ->
      %{
        present: true,
        version: nil,
        decodes: false,
        error: "does not decode (#{inspect(e.__struct__)})"
      }
  end

  defp kind(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp kind(%{__struct__: s}), do: inspect(s)
  defp kind(_reason), do: "store error"

  # Every event of hers from the first, folded: the state at the head, the
  # head, how many were folded, and the state as it stood at version `at`
  # (nil when `at` is nil).
  defp rebuild(uuid, at) do
    case Commanded.EventStore.stream_forward(@app, uuid, 0, 1_000) do
      {:error, :stream_not_found} ->
        {%Resident{}, 0, 0, if(at, do: %Resident{})}

      events ->
        Enum.reduce(
          events,
          {%Resident{}, 0, 0, if(at == 0, do: %Resident{})},
          &fold_one(&1, &2, at)
        )
    end
  end

  defp recorded({:ok, _version} = ok), do: ok

  defp recorded({:error, reason}),
    do:
      {:error,
       Error.caught(:agathos_daimon_snapshot_failed, :agathos_daimon_snapshot_record, reason)}

  defp fold_one(e, {s, _head, n, snap}, at) do
    s = Resident.apply(s, e.data)
    {s, e.stream_version, n + 1, if(e.stream_version == at, do: s, else: snap)}
  end

  defp delete(uuid) do
    case Commanded.EventStore.delete_snapshot(@app, uuid) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error,
         Error.caught(:agathos_daimon_snapshot_failed, :agathos_daimon_snapshot_delete, reason)}
    end
  end

  # Her running aggregate, stopped (as a cutover stops one, sima-qian#68):
  # the next command starts it again from the fresh snapshot. One not
  # running, or stopping as it is asked, is stopped already.
  defp stop(uuid) do
    Aggregate.shutdown(@app, Resident, uuid)
  catch
    # oneiroi:allow error_site: an aggregate that is not running is the state this asks for
    :exit, _gone -> :ok
  end

  # Whether the snapshot is the state rebuilt to its version, and each
  # field that is not, by shape and size.
  defp compare(%{decodes: true, state: snapped}, %Resident{} = rebuilt) do
    differences =
      rebuilt
      |> Map.from_struct()
      |> Enum.reject(fn {k, v} -> Map.get(snapped, k) == v end)
      |> Enum.map(fn {k, v} ->
        %{field: Atom.to_string(k), detail: detail(v, Map.get(snapped, k))}
      end)

    {differences == [], differences}
  end

  defp compare(%{decodes: true}, nil),
    do: {false, [%{field: "version", detail: "the snapshot's version is past her stream's head"}]}

  defp compare(_saved, _rebuilt), do: {nil, []}

  @doc false
  # A difference in shape and size alone: how many entries, members,
  # items or bytes each side holds, or what kind of value; never a value
  # a person wrote.
  def detail(rebuilt, snapped), do: "#{size(rebuilt)} rebuilt, #{size(snapped)} in snapshot"

  defp size(%MapSet{} = s), do: count(MapSet.size(s), "member")
  defp size(%DateTime{}), do: "an instant"
  defp size(%{__struct__: _}), do: "a struct"
  defp size(m) when is_map(m), do: count(map_size(m), "entry")
  defp size(l) when is_list(l), do: count(length(l), "item")
  defp size(b) when is_binary(b), do: count(byte_size(b), "byte")
  defp size(t) when is_tuple(t), do: "a tuple of #{tuple_size(t)}"
  defp size(nil), do: "none"
  defp size(b) when is_boolean(b), do: "a boolean"
  defp size(a) when is_atom(a), do: "an atom"
  defp size(n) when is_integer(n), do: "the number #{n}"
  defp size(_other), do: "a value"

  defp count(1, "entry"), do: "1 entry"
  defp count(n, "entry"), do: "#{n} entries"
  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  # The resident's `snapshot_version`, or nil when it is not snapshotted.
  defp options do
    snapshotting = Application.get_env(:oneiroi, @app, [])[:snapshotting] || %{}

    case Map.get(snapshotting, Resident) do
      nil -> nil
      opts -> if (opts[:snapshot_every] || 0) > 0, do: Keyword.get(opts, :snapshot_version, 1)
    end
  end
end

defimpl Jason.Encoder, for: Oneiroi.AgathosDaimon.Resident do
  def encode(r, opts),
    do: r |> Oneiroi.AgathosDaimon.ResidentSnapshot.dump() |> Jason.Encode.map(opts)
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.AgathosDaimon.Resident do
  # Arrives as `struct(Resident, decoded)`: each field still the string
  # the encoder wrote.
  def decode(r), do: Oneiroi.AgathosDaimon.ResidentSnapshot.load(r)
end
