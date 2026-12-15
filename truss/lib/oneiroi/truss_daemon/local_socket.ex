defmodule Oneiroi.TrussDaemon.LocalSocket do
  @moduledoc """
  The local Unix socket the kit's hooks and `oneiroi-delegate` speak to
  (truss#4, contract §10.5): `<base>/truss/sock` in a `0700` directory,
  the socket itself `0600` from right after it is bound, a stale one from
  an earlier run removed on start.

  Newline-delimited JSON, one request per connection: the first line is
  decoded as `:to_daemon_local`, answered with one `:to_hook` line, and
  the connection closed; an `ask` holds its connection open until the
  core answers it. Each connection's peer pid is read from the kernel
  (`PeerCred`) for the descent check.
  """

  use GenServer

  require Logger

  alias Oneiroi.TrussDaemon.LocalSocket.Conn

  @doc """
  Options: `:path`, `:core`, optional `:name`, `:proc` (a `ProcTree`, for
  the peer's liveness), `:peer_poll_ms` (1_000), `:read_timeout_ms` (5_000).
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    path = Keyword.fetch!(opts, :path)

    conn_opts = %{
      core: Keyword.fetch!(opts, :core),
      proc: Keyword.get(opts, :proc, Oneiroi.TrussDaemon.ProcTree.OS),
      peer_poll_ms: Keyword.get(opts, :peer_poll_ms, 1_000),
      read_timeout_ms: Keyword.get(opts, :read_timeout_ms, 5_000)
    }

    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- File.chmod(Path.dirname(path), 0o700),
         :ok <- remove_stale(path),
         {:ok, listener} <- listen(path) do
      {:ok, conns} = Task.Supervisor.start_link()
      acceptor = spawn_link(fn -> accept_loop(listener, conns, conn_opts) end)
      {:ok, %{path: path, listener: listener, acceptor: acceptor, conns: conns}}
    else
      {:error, reason} -> {:stop, {:local_socket, path, reason}}
    end
  end

  @impl true
  def handle_info({:EXIT, pid, reason}, %{acceptor: pid} = state),
    do: {:stop, {:acceptor, reason}, state}

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    :socket.close(state.listener)
    File.rm(state.path)
    :ok
  end

  defp remove_stale(path) do
    case File.rm(path) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp listen(path) do
    with {:ok, socket} <- :socket.open(:local, :stream, :default),
         :ok <- :socket.bind(socket, %{family: :local, path: path}),
         :ok <- File.chmod(path, 0o600),
         :ok <- :socket.listen(socket) do
      {:ok, socket}
    end
  end

  defp accept_loop(listener, conns, conn_opts) do
    case :socket.accept(listener) do
      {:ok, socket} ->
        {:ok, pid} = Task.Supervisor.start_child(conns, fn -> Conn.serve(socket, conn_opts) end)

        case :socket.setopt(socket, {:otp, :controlling_process}, pid) do
          :ok -> send(pid, :go)
          {:error, _reason} -> :socket.close(socket)
        end

        accept_loop(listener, conns, conn_opts)

      {:error, :closed} ->
        exit(:normal)

      {:error, reason} ->
        Logger.warning("truss local socket: accept failed (#{inspect(reason)})")
        accept_loop(listener, conns, conn_opts)
    end
  end
end

defmodule Oneiroi.TrussDaemon.LocalSocket.Conn do
  @moduledoc """
  One connection on the local socket: reads its one line, asks the core,
  writes the answer and closes. A held `ask` waits for the core's
  `{:truss_reply, line}`; this process ending first (the hook closed its
  connection, or half-closed it and then its process went away) is how
  the core learns the hook is gone.
  """

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussDaemon.{Core, PeerCred}

  @doc "Serves one accepted connection (waits for `:go`, sent once it owns the socket)."
  @spec serve(:socket.socket(), map()) :: :ok
  def serve(socket, opts) do
    receive do
      :go -> :ok
    after
      5_000 -> exit(:normal)
    end

    peer =
      case PeerCred.pid(socket) do
        {:ok, pid} -> pid
        {:error, _reason} -> nil
      end

    deadline = System.monotonic_time(:millisecond) + opts.read_timeout_ms

    case read_line(socket, "", deadline) do
      {:ok, line} -> request(socket, line, peer, opts)
      {:error, :too_long} -> reply(socket, malformed("line is longer than the frame bound"))
      {:error, _reason} -> :socket.close(socket)
    end

    :ok
  end

  defp request(socket, line, peer, opts) do
    case TrussContract.decode(line, :to_daemon_local) do
      {:ok, message} ->
        case Core.local(opts.core, message, peer) do
          {:reply, out} -> reply(socket, out)
          :hold -> hold(socket, peer, opts)
        end

      {:malformed, _msg_id, reason} ->
        reply(socket, malformed(reason))
    end
  end

  defp read_line(socket, buffer, deadline) do
    max = TrussContract.max_frame_bytes()

    case :binary.split(buffer, "\n") do
      [line, _rest] ->
        {:ok, line}

      [_partial] when byte_size(buffer) > max ->
        {:error, :too_long}

      [_partial] ->
        timeout = max(deadline - System.monotonic_time(:millisecond), 0)

        case :socket.recv(socket, 0, timeout) do
          {:ok, data} -> read_line(socket, buffer <> data, deadline)
          {:error, :closed} when buffer != "" -> {:ok, buffer}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  # Waits for the core's answer while watching the connection: data after
  # the line is ignored; end of stream is a half-close (socat's, once its
  # input ends) unless the peer's process is gone too.
  defp hold(socket, peer, opts) do
    case :socket.recv(socket, 0, :nowait) do
      {:ok, _data} ->
        hold(socket, peer, opts)

      {:select, {:select_info, _tag, handle}} ->
        receive do
          {:truss_reply, line} ->
            reply(socket, line)

          {:"$socket", ^socket, :select, ^handle} ->
            hold(socket, peer, opts)

          {:"$socket", ^socket, :abort, _info} ->
            :socket.close(socket)
        end

      {:error, :closed} ->
        half_closed(socket, peer, opts)

      {:error, _reason} ->
        :socket.close(socket)
    end
  end

  defp half_closed(socket, peer, opts) do
    receive do
      {:truss_reply, line} -> reply(socket, line)
    after
      opts.peer_poll_ms ->
        if is_integer(peer) and opts.proc.alive?(peer),
          do: half_closed(socket, peer, opts),
          else: :socket.close(socket)
    end
  end

  defp reply(socket, line) do
    _ = :socket.send(socket, line)
    :socket.close(socket)
  end

  defp malformed(reason) do
    TrussContract.encode(%Message.Malformed{reason: String.slice(reason, 0, 400)}) <> "\n"
  end
end
