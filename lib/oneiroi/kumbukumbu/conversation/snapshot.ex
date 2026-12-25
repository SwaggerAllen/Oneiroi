defmodule Oneiroi.Kumbukumbu.Conversation.Snapshot do
  @moduledoc """
  The conversation aggregate's state as a snapshot (kumbukumbu#172),
  written through Commanded's JSON serializer every `snapshot_every`
  events and read back when the aggregate starts, so a session loads
  from its last snapshot and the events after it rather than from its
  first event.

  The state is refs, content keys and instants, never a word of the
  conversation: what a turn said and what it was given stay on the
  events. JSON keeps no atom, tuple, MapSet or instant, and the
  serializer reads every object key back as an atom, so each set is
  written as a sorted list, each map keyed by a turn's ref as a list of
  `[ref, value]` entries (no ref ever becomes an atom), a content key as
  its `[instant, hash]` pair and the state as its name. Only the field
  names are JSON keys, which are the struct's own.
  """

  alias Oneiroi.Kumbukumbu.Conversation

  @states %{"absent" => :absent, "open" => :open}

  @doc "The state as the JSON object the serializer writes."
  @spec dump(struct()) :: map()
  def dump(%Conversation{} = s) do
    %{
      id: s.id,
      session_key: s.session_key,
      kind: s.kind,
      state: Atom.to_string(s.state),
      turns: s.turns |> Enum.map(&Tuple.to_list/1) |> Enum.sort(),
      started: Enum.sort(s.started),
      failures: s.failures |> Enum.sort() |> Enum.map(fn {ref, why} -> [ref, why] end),
      compacted_through: s.compacted_through,
      claims:
        s.claims
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {ref, at} -> [ref, DateTime.to_iso8601(at)] end),
      captured: Enum.sort(s.captured)
    }
  end

  @doc "The state `dump/1` wrote, read back: arrives as `struct(Conversation, decoded)`."
  @spec load(struct()) :: struct()
  def load(%Conversation{} = s) do
    %{
      s
      | state: Map.fetch!(@states, s.state),
        turns: MapSet.new(s.turns, fn [at, hash] -> {at, hash} end),
        started: MapSet.new(s.started),
        failures: Map.new(s.failures, fn [ref, why] -> {ref, why} end),
        claims: Map.new(s.claims, fn [ref, at] -> {ref, instant(at)} end),
        captured: MapSet.new(s.captured)
    }
  end

  defp instant(at) do
    {:ok, instant, _offset} = DateTime.from_iso8601(at)
    instant
  end
end

defimpl Jason.Encoder, for: Oneiroi.Kumbukumbu.Conversation do
  def encode(s, opts),
    do: s |> Oneiroi.Kumbukumbu.Conversation.Snapshot.dump() |> Jason.Encode.map(opts)
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.Kumbukumbu.Conversation do
  def decode(s), do: Oneiroi.Kumbukumbu.Conversation.Snapshot.load(s)
end
