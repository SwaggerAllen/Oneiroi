defmodule Oneiroi.TrussDaemon.ProcTree do
  @moduledoc """
  The OS's process tree, as the daemon asks it: whether a process
  descends from (or is) another, whether a process is still alive, and
  the command it runs. A behaviour so the wake's and the relay's checks are tested without
  arranging real process trees.
  """

  @callback descends?(pid :: pos_integer(), ancestor :: pos_integer()) :: boolean()
  @callback alive?(pid :: pos_integer()) :: boolean()
  @callback command(pid :: pos_integer()) :: String.t() | nil
end

defmodule Oneiroi.TrussDaemon.ProcTree.OS do
  @moduledoc """
  The real process tree. Linux reads each parent from `/proc/<pid>/stat`;
  macOS asks `ps -o ppid= -p <pid>`. The command is `/proc/<pid>/comm`
  on Linux and `ps -o comm= -p <pid>` elsewhere, as the kit's launcher
  reads it. A walk stops at pid 1, at a process
  that is gone, or after 128 hops.
  """

  @behaviour Oneiroi.TrussDaemon.ProcTree

  @max_hops 128

  @impl true
  def descends?(pid, ancestor) when is_integer(pid) and is_integer(ancestor),
    do: walk(pid, ancestor, @max_hops)

  @impl true
  def alive?(pid) when is_integer(pid) and pid > 0 do
    case :os.type() do
      {:unix, :linux} -> File.exists?("/proc/#{pid}")
      _other -> match?({_out, 0}, ps(["-o", "pid=", "-p", Integer.to_string(pid)]))
    end
  end

  @impl true
  def command(pid) when is_integer(pid) and pid > 0 do
    case :os.type() do
      {:unix, :linux} -> linux_command(pid)
      _other -> ps_command(pid)
    end
  end

  defp linux_command(pid) do
    case File.read("/proc/#{pid}/comm") do
      {:ok, comm} -> String.trim(comm)
      {:error, _} -> nil
    end
  end

  defp ps_command(pid) do
    case ps(["-o", "comm=", "-p", Integer.to_string(pid)]) do
      {out, 0} -> String.trim(out)
      _ -> nil
    end
  end

  defp walk(pid, ancestor, _hops) when pid == ancestor, do: true
  defp walk(pid, _ancestor, _hops) when pid <= 1, do: false
  defp walk(_pid, _ancestor, 0), do: false

  defp walk(pid, ancestor, hops) do
    case parent(pid) do
      nil -> false
      ppid -> walk(ppid, ancestor, hops - 1)
    end
  end

  @doc "The parent of `pid`, or nil when it is gone."
  @spec parent(pos_integer()) :: non_neg_integer() | nil
  def parent(pid) do
    case :os.type() do
      {:unix, :linux} -> linux_parent(pid)
      _other -> ps_parent(pid)
    end
  end

  # /proc/<pid>/stat is "pid (comm) state ppid ...", and comm may hold
  # spaces and parentheses, so the fields are read after the last ")".
  defp linux_parent(pid) do
    with {:ok, stat} <- File.read("/proc/#{pid}/stat"),
         [_, rest] <- :binary.split(stat, ")", [:global]) |> last_two(),
         [_state, ppid | _] <- String.split(rest),
         {n, ""} <- Integer.parse(ppid) do
      n
    else
      _ -> nil
    end
  end

  defp last_two(parts) when length(parts) >= 2,
    do: [Enum.join(Enum.drop(parts, -1), ")"), List.last(parts)]

  defp last_two(_parts), do: nil

  defp ps_parent(pid) do
    case ps(["-o", "ppid=", "-p", Integer.to_string(pid)]) do
      {out, 0} ->
        case Integer.parse(String.trim(out)) do
          {n, ""} -> n
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp ps(args) do
    System.cmd("ps", args, stderr_to_stdout: true)
  rescue
    _ in ErlangError -> {"", 1}
  end
end
