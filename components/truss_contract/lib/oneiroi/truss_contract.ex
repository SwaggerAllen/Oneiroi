defmodule Oneiroi.TrussContract do
  @moduledoc """
  The truss socket's closed contract (systems/truss.md #4), shared by the
  platform and the daemon: one JSON object per frame (one per line on
  the local socket), each of a kind its direction carries, every field
  of its type, nothing else. `decode/2` is the only way in; whatever it
  refuses is dropped, logged and answered malformed by the caller.

  Delivery's constants live here, not in settings, because both ends
  must agree on them: a received `msg_id` is remembered, with the reply
  it caused, for `replay_ttl_seconds/0`; a frame past
  `max_frame_bytes/0` is malformed unread.
  """

  alias Oneiroi.TrussContract.{Field, Messages}

  @type direction :: :to_daemon | :to_platform | :to_daemon_local | :to_hook

  @doc "How long a receiver remembers a handled `msg_id` and its reply."
  @spec replay_ttl_seconds() :: 86_400
  def replay_ttl_seconds, do: 86_400

  @doc "The largest frame either end reads."
  @spec max_frame_bytes() :: 65_536
  def max_frame_bytes, do: 65_536

  @doc """
  The one line the daemon ever types (truss#5): the letter's number,
  checked as an integer, and nothing of the letter's words.
  """
  @spec wake_line(pos_integer()) :: String.t()
  def wake_line(letter) when is_integer(letter) and letter >= 1 and letter <= 2_147_483_648,
    do: "Oneiroi: letter ##{letter} waits for this conversation."

  @doc """
  Reads one frame in `direction`. A frame that is not a message of that
  direction is `{:malformed, msg_id, reason}`, with the `msg_id` when one
  can be read (a lowercase UUID v4 under `"msg_id"`), else nil.
  """
  @spec decode(binary(), direction()) ::
          {:ok, struct()} | {:malformed, String.t() | nil, String.t()}
  def decode(frame, direction) when is_binary(frame) do
    with :ok <- within_bound(frame),
         {:ok, map} <- object(frame),
         {:ok, module} <- kind(map, direction) do
      case module.from_map(map) do
        {:ok, message} -> {:ok, message}
        {:error, reason} -> {:malformed, readable(map, "msg_id"), reason}
      end
    else
      {:error, map, reason} -> {:malformed, readable(map, "msg_id"), reason}
    end
  end

  @doc """
  The `wake_id` of a `wake` frame that failed validation, when it can be
  read, so the daemon can answer `wake_result{outcome: "malformed"}`.
  """
  @spec malformed_wake_id(binary()) :: String.t() | nil
  def malformed_wake_id(frame) when is_binary(frame) do
    with :ok <- within_bound(frame),
         {:ok, %{"type" => "wake"} = map} <- object(frame) do
      readable(map, "wake_id")
    else
      _ -> nil
    end
  end

  @doc "Writes one message as its JSON frame (no trailing newline)."
  @spec encode(struct()) :: binary()
  def encode(%module{} = message), do: JSON.encode!(module.to_map(message))

  @doc "The message modules `direction` carries."
  @spec kinds(direction()) :: [module()]
  def kinds(direction), do: Messages.for_direction(direction)

  defp within_bound(frame) do
    if byte_size(frame) <= max_frame_bytes(),
      do: :ok,
      else: {:error, nil, "frame is larger than #{max_frame_bytes()} bytes"}
  end

  defp object(frame) do
    case JSON.decode(frame) do
      {:ok, map} when is_map(map) -> {:ok, map}
      {:ok, _other} -> {:error, nil, "frame is not a JSON object"}
      {:error, _} -> {:error, nil, "frame is not JSON"}
    end
  end

  defp kind(%{"type" => type} = map, direction) when is_binary(type) do
    case Enum.find(Messages.for_direction(direction), &(&1.type() == type)) do
      nil -> {:error, map, "type #{inspect(type)} is not one #{direction} carries"}
      module -> {:ok, module}
    end
  end

  defp kind(map, _direction), do: {:error, map, "frame has no type"}

  defp readable(map, key) when is_map(map) do
    value = Map.get(map, key)
    if Field.uuid?(value), do: value, else: nil
  end

  defp readable(_map, _key), do: nil
end
