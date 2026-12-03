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

  alias Commanded.EventStore.SnapshotData
  alias Oneiroi.AgathosDaimon.Resident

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
        Map.put(acc, k, Plug.Crypto.non_executable_binary_to_term(Base.decode64!(encoded)))

      {_k, _default}, acc ->
        acc
    end)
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
