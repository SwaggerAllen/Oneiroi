defmodule Oneiroi.TrussDaemon.Handled do
  @moduledoc """
  The handled-once record on the machine's disk (truss#4), so a restarted
  daemon still answers a platform message it handled with the reply it
  gave, never handling it twice: `<base>/truss/handled.json`, `0600` in
  the truss directory, rewritten whole (a temporary file renamed over it)
  each time the record changes.

  Bounded twice. By age: an id is kept for
  `Oneiroi.TrussContract.replay_ttl_seconds/0` (a day), the window both
  ends agree a message may still be sent again in, and dropped after it
  on load and on every prune. By count: at most `max_entries/0` ids, the
  newest kept, so a flood within the day cannot grow the file without
  end; at the bound's rate the file stays a few megabytes.

  Times are wall-clock seconds, since the monotonic clock restarts with
  the VM. A reply still pending when the daemon stopped (a wake whose
  run died with it) loads as no reply: the message stays handled, and a
  repeat is acknowledged and not run again.
  """

  require Logger

  @version 1
  @max_entries 10_000

  @type seen :: %{String.t() => {integer(), binary() | :pending | nil}}

  @doc "The most ids the record keeps."
  @spec max_entries() :: pos_integer()
  def max_entries, do: @max_entries

  @doc """
  The record at `path`, without what is older than `ttl` seconds at `now`
  or past the count bound. A missing file is an empty record; an
  unreadable one is too, logged.
  """
  @spec load(Path.t(), integer(), non_neg_integer()) :: seen()
  def load(path, now, ttl) do
    case File.read(path) do
      {:ok, raw} ->
        case decode(raw) do
          {:ok, seen} ->
            seen |> prune(now, ttl) |> bound()

          :error ->
            Logger.warning("truss: the handled-once record #{path} is unreadable; starting empty")
            %{}
        end

      {:error, :enoent} ->
        %{}

      {:error, reason} ->
        Logger.warning("truss: the handled-once record #{path} cannot be read (#{reason})")
        %{}
    end
  end

  @doc "Writes the record to `path`, bounded by count, `0600`."
  @spec save(Path.t(), seen()) :: :ok | {:error, term()}
  def save(path, seen) do
    entries =
      for {id, {at, reply}} <- bound(seen) do
        %{
          "id" => id,
          "at" => at,
          "reply" => if(is_binary(reply), do: reply),
          "pending" => reply == :pending
        }
      end

    tmp = path <> ".tmp"

    with :ok <- File.write(tmp, JSON.encode!(%{"version" => @version, "seen" => entries})),
         :ok <- File.chmod(tmp, 0o600),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      {:error, reason} = error ->
        Logger.warning("truss: the handled-once record #{path} was not written (#{reason})")
        error
    end
  end

  @doc "Drops what is older than `ttl` seconds at `now`."
  @spec prune(seen(), integer(), non_neg_integer()) :: seen()
  def prune(seen, now, ttl), do: Map.reject(seen, fn {_id, {at, _reply}} -> now - at > ttl end)

  @doc "Keeps the newest `max_entries/0` ids."
  @spec bound(seen()) :: seen()
  def bound(seen) when map_size(seen) <= @max_entries, do: seen

  def bound(seen) do
    seen
    |> Enum.sort_by(fn {_id, {at, _reply}} -> at end, :desc)
    |> Enum.take(@max_entries)
    |> Map.new()
  end

  defp decode(raw) do
    case JSON.decode(raw) do
      {:ok, %{"version" => @version, "seen" => entries}} when is_list(entries) ->
        {:ok, Enum.reduce(entries, %{}, &entry/2)}

      _other ->
        :error
    end
  end

  # A pending reply loads as none: what was running it stopped with the VM.
  defp entry(%{"id" => id, "at" => at} = e, acc) when is_binary(id) and is_integer(at) do
    reply = if is_binary(e["reply"]), do: e["reply"]
    Map.put(acc, id, {at, reply})
  end

  defp entry(_bad, acc), do: acc
end
