defmodule Oneiroi.TrussDaemon.PeerCred do
  @moduledoc """
  The pid of the process at the other end of an accepted local socket,
  for truss#4's descent check. OTP's `:socket` names no portable option
  for it, so it is read raw:

  - Linux: `SO_PEERCRED` (`SOL_SOCKET` 1, option 17), a `struct ucred`
    of three native-endian 32-bit integers, pid first.
  - macOS: `LOCAL_PEERPID` (`SOL_LOCAL` 0, option 2), one integer.
    Coded to Apple's headers; not exercised by the test suite, which
    runs on Linux.
  """

  @sol_socket 1
  @so_peercred 17
  @sol_local 0
  @local_peerpid 2

  @doc "The peer's OS pid, or an error naming why it is unknown."
  @spec pid(:socket.socket()) :: {:ok, pos_integer()} | {:error, term()}
  def pid(socket) do
    case :os.type() do
      {:unix, :linux} -> linux(socket)
      {:unix, :darwin} -> darwin(socket)
      other -> {:error, {:unsupported_os, other}}
    end
  end

  defp linux(socket) do
    case :socket.getopt_native(socket, {@sol_socket, @so_peercred}, 12) do
      {:ok, <<pid::native-signed-32, _uid::native-32, _gid::native-32>>} when pid > 0 ->
        {:ok, pid}

      {:ok, other} ->
        {:error, {:bad_peercred, other}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp darwin(socket) do
    case :socket.getopt_native(socket, {@sol_local, @local_peerpid}, :integer) do
      {:ok, pid} when is_integer(pid) and pid > 0 -> {:ok, pid}
      {:ok, other} -> {:error, {:bad_peerpid, other}}
      {:error, reason} -> {:error, reason}
    end
  end
end
