defmodule Oneiroi.TrussDaemon.Core do
  @moduledoc """
  The one process holding the daemon's state: the outbox and the
  handled-once record (`Delivery`, truss#4), the open delegations, the
  permission requests whose hooks wait (truss#6), the wakes in flight
  (truss#5) and the coders' last seen state.

  It hears the link (`{:truss_link, :up | :down | {:frame, binary}}`),
  the local socket's connections (`local/3`) and its own watch tick.
  Every frame from the platform is decoded by the contract library;
  whatever it refuses is dropped, logged, and answered as truss#4 says.
  """

  use GenServer

  require Logger

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Subject
  alias Oneiroi.TrussDaemon
  alias Oneiroi.TrussDaemon.{Coders, Config, Delivery, Handled, Paths, Permissions, Wake}

  @expired_reason "no answer within 10 minutes; denied"
  @delegation_ended_reason "the delegated run ended"
  @at_machine_reason "answered at the machine"
  @session_ended_reason "the session ended"
  @revoked_reason "the truss daemon was revoked"

  @doc """
  Options: `:config` (`Config.t()`), `:transport` (`{module, server}`),
  optional `:name`, `:wake_env` (`Wake.Env.t()`), `:proc` (a
  `ProcTree`), `:expiry_ms` (595_000), `:watch_ms` (1_000, or nil for no
  timer), `:on_revoke` (stops the VM with status 0), `:handled_file`
  (the handled-once record, `Paths.handled_file/1` of the config's base).
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  A local socket request from the calling connection process, with the
  peer's OS pid when known. Answers `{:reply, line}` (write it, close)
  or `:hold` (wait for `{:truss_reply, line}`; exiting first means the
  hook went away).
  """
  @spec local(GenServer.server(), struct(), pos_integer() | nil) :: {:reply, binary()} | :hold
  def local(core, message, peer_pid), do: GenServer.call(core, {:local, message, peer_pid})

  @doc "Whether a permission prompt is waiting on the daemon (an update waits for none, truss#3)."
  @spec waiting?(GenServer.server()) :: boolean()
  def waiting?(core), do: GenServer.call(core, :waiting?)

  # -- init ---------------------------------------------------------------

  @impl GenServer
  def init(opts) do
    %Config{} = config = Keyword.fetch!(opts, :config)
    {:ok, tasks} = Task.Supervisor.start_link()
    handled = Keyword.get(opts, :handled_file, Paths.handled_file(config.base))
    seen = Handled.load(handled, now(), TrussContract.replay_ttl_seconds())

    state = %{
      config: config,
      transport: Keyword.fetch!(opts, :transport),
      wake_env: Keyword.get(opts, :wake_env, %Wake.Env{base: config.base}),
      proc: Keyword.get(opts, :proc, Oneiroi.TrussDaemon.ProcTree.OS),
      expiry_ms: Keyword.get(opts, :expiry_ms, 595_000),
      watch_ms: Keyword.get(opts, :watch_ms, 1_000),
      on_revoke: Keyword.get(opts, :on_revoke, fn -> System.stop(0) end),
      tasks: tasks,
      up: false,
      handled: handled,
      delivery: Delivery.new(seen),
      wakes: %{},
      delegations: %{},
      requests: Permissions.new(),
      coders: %{}
    }

    state = %{state | coders: observe(state)}
    schedule_watch(state)
    {:ok, state}
  end

  # -- the platform -------------------------------------------------------

  @impl GenServer
  def handle_info({:truss_link, :up}, state) do
    hello = hello(state)
    frame = TrussContract.encode(hello)

    state = %{
      state
      | up: true,
        delivery: Delivery.replace(state.delivery, hello.msg_id, :hello, frame)
    }

    Enum.each(Delivery.pending(state.delivery), &transmit(state, &1))
    {:noreply, state}
  end

  def handle_info({:truss_link, :down}, state), do: {:noreply, %{state | up: false}}

  def handle_info({:truss_link, {:frame, frame}}, state), do: {:noreply, received(state, frame)}

  # -- wakes finishing ----------------------------------------------------

  def handle_info({ref, outcome}, state)
      when is_reference(ref) and is_map_key(state.wakes, ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, wake_done(state, ref, outcome)}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, state)
      when is_map_key(state.wakes, ref) do
    Logger.error("truss wake crashed: #{inspect(reason, limit: 5)}")
    {:noreply, wake_done(state, ref, "no_session")}
  end

  # -- hooks going away, and expiry ---------------------------------------

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Permissions.by_monitor(state.requests, ref) do
      nil -> {:noreply, state}
      request -> {:noreply, hook_gone(state, request)}
    end
  end

  def handle_info({:expire, request_id}, state) do
    case Permissions.get(state.requests, request_id) do
      nil -> {:noreply, state}
      _request -> {:noreply, settle(state, request_id, @expired_reason, "expired")}
    end
  end

  # -- the watch ----------------------------------------------------------

  def handle_info(:watch, state) do
    schedule_watch(state)
    {:noreply, watch(state)}
  end

  def handle_info(_other, state), do: {:noreply, state}

  @impl GenServer
  def handle_call(:waiting?, _from, state),
    do: {:reply, Permissions.ids(state.requests) != [], state}

  def handle_call({:local, message, peer_pid}, {conn, _tag}, state) do
    {reply, state} = local_request(state, message, peer_pid, conn)
    {:reply, reply, state}
  end

  # -- received frames (truss#4) ------------------------------------------

  defp received(state, frame) do
    case TrussContract.decode(frame, :to_daemon) do
      {:ok, %Message.Ack{} = ack} ->
        if ack.status == "malformed",
          do:
            Logger.warning(
              "truss: the platform refused #{ack.msg_id} as malformed: #{ack.reason}"
            )

        %{state | delivery: Delivery.acked(state.delivery, ack.msg_id)}

      {:ok, message} ->
        case Delivery.seen(state.delivery, message.msg_id) do
          {:seen, reply} -> repeat(state, message.msg_id, "ok", nil, reply)
          :new -> handle_message(state, message)
        end

      {:malformed, msg_id, reason} ->
        Logger.warning("truss: dropped a malformed frame from the platform: #{reason}")
        malformed(state, msg_id, reason, TrussContract.malformed_wake_id(frame))
    end
  end

  defp repeat(state, msg_id, status, reason, reply) do
    ack(state, msg_id, status, reason)
    if is_binary(reply), do: transmit(state, reply)
    state
  end

  defp malformed(state, nil, _reason, nil), do: state

  defp malformed(state, msg_id, reason, wake_id) do
    case msg_id && Delivery.seen(state.delivery, msg_id) do
      {:seen, reply} ->
        repeat(state, msg_id, "malformed", reason, reply)

      _new_or_unreadable ->
        if msg_id, do: ack(state, msg_id, "malformed", reason)

        {state, reply} =
          if wake_id, do: wake_result(state, wake_id, "malformed"), else: {state, nil}

        if msg_id, do: remember(state, msg_id, reply), else: state
    end
  end

  defp handle_message(state, %Message.Wake{} = wake) do
    if Config.coder?(state.config, wake.slug, wake.runtime) do
      ack(state, wake.msg_id, "ok", nil)
      start_wake(state, wake)
    else
      reason = "slug and runtime #{wake.slug}/#{wake.runtime} name no primary on this machine"
      Logger.warning("truss: dropped a malformed wake: #{reason}")
      malformed(state, wake.msg_id, reason, wake.wake_id)
    end
  end

  defp handle_message(state, %Message.PermissionAnswer{} = answer) do
    ack(state, answer.msg_id, "ok", nil)
    {state, reply} = answered(state, answer)
    remember(state, answer.msg_id, reply)
  end

  defp handle_message(state, %Message.Revoke{msg_id: msg_id}) do
    ack(state, msg_id, "ok", nil)
    Logger.warning("truss: revoked by the platform; closing the socket and stopping")

    state =
      Enum.reduce(Permissions.ids(state.requests), state, fn id, acc ->
        settle(acc, id, @revoked_reason, nil)
      end)

    {module, server} = state.transport
    module.close(server)
    state.on_revoke.()
    remember(state, msg_id, nil)
  end

  defp remember(state, msg_id, reply),
    do: record(state, Delivery.remember(state.delivery, msg_id, now(), reply))

  # The handled-once record changed: kept, and written to disk so a
  # restart keeps it too (truss#4).
  defp record(state, delivery) do
    delivery = %{delivery | seen: Handled.bound(delivery.seen)}

    if delivery.seen != state.delivery.seen, do: Handled.save(state.handled, delivery.seen)
    %{state | delivery: delivery}
  end

  # -- the wake (truss#5) -------------------------------------------------

  defp start_wake(state, wake) do
    coder = {wake.slug, wake.runtime}

    if Enum.any?(state.wakes, fn {_ref, w} -> w.coder == coder end) do
      {state, reply} = wake_result(state, wake.wake_id, "busy")
      remember(state, wake.msg_id, reply)
    else
      env = state.wake_env
      task = Task.Supervisor.async_nolink(state.tasks, fn -> Wake.run(wake, env) end)
      entry = %{coder: coder, msg_id: wake.msg_id, wake_id: wake.wake_id}
      state = %{state | wakes: Map.put(state.wakes, task.ref, entry)}
      remember(state, wake.msg_id, :pending)
    end
  end

  defp wake_done(state, ref, outcome) do
    {entry, wakes} = Map.pop(state.wakes, ref)
    {state, reply} = wake_result(%{state | wakes: wakes}, entry.wake_id, outcome)
    record(state, Delivery.reply(state.delivery, entry.msg_id, reply))
  end

  defp wake_result(state, wake_id, outcome) do
    emit(state, %Message.WakeResult{
      msg_id: TrussDaemon.uuid(),
      wake_id: wake_id,
      outcome: outcome
    })
  end

  # -- the permission relay (truss#6) -------------------------------------

  defp answered(state, answer) do
    case Permissions.get(state.requests, answer.request_id) do
      nil ->
        result(state, answer.request_id, "no_such_request")

      %{nonce: nonce} when nonce != answer.nonce ->
        result(state, answer.request_id, "nonce_mismatch")

      _request ->
        settle(state, answer.request_id, {answer.decision, answer.reason}, "applied", :with_reply)
    end
  end

  # Answers the waiting hook (deny with `reason`, or `{decision, reason}`),
  # forgets the request and reports `outcome` (nil reports nothing).
  defp settle(state, request_id, answer, outcome),
    do: elem(settle(state, request_id, answer, outcome, :with_reply), 0)

  defp settle(state, request_id, answer, outcome, :with_reply) do
    {request, requests} = Permissions.pop(state.requests, request_id)
    state = %{state | requests: requests}

    if request do
      {decision, reason} = if is_tuple(answer), do: answer, else: {"deny", answer}

      line =
        local_line(%Message.Decision{request_id: request_id, decision: decision, reason: reason})

      send(request.conn, {:truss_reply, line})
      Process.demonitor(request.monitor, [:flush])
      Process.cancel_timer(request.timer)
    end

    if outcome, do: result(state, request_id, outcome), else: {state, nil}
  end

  defp result(state, request_id, outcome) do
    emit(state, %Message.PermissionResult{
      msg_id: TrussDaemon.uuid(),
      request_id: request_id,
      outcome: outcome
    })
  end

  defp hook_gone(state, request) do
    {_request, requests} = Permissions.pop(state.requests, request.request_id)
    Process.cancel_timer(request.timer)
    state = %{state | requests: requests}
    {state, _reply} = result(state, request.request_id, gone_outcome(state, request))
    state
  end

  # The hook's connection closed before any answer: a secondary's run, or a
  # primary whose session has ended, abandoned it; a primary whose session
  # still runs was answered at the machine (Claude Code kills the hook when
  # its own dialog is answered "No"; contract §12 Q3).
  defp gone_outcome(_state, %{role: :secondary}), do: "abandoned"

  defp gone_outcome(state, %{role: :primary} = request) do
    if Coders.session_key(state.config.base, request.slug, request.runtime) == request.session_key,
      do: "answered_at_machine",
      else: "abandoned"
  end

  # -- the local socket (truss#4) -----------------------------------------

  defp local_request(state, %Message.DelegationOpen{} = open, _peer, _conn) do
    delegation = Map.take(open, [:delegation_id, :slug, :runtime, :worktree, :pid])
    {ok(), %{state | delegations: Map.put(state.delegations, open.delegation_id, delegation)}}
  end

  defp local_request(state, %Message.DelegationClose{delegation_id: id}, _peer, _conn) do
    state =
      state.requests
      |> Permissions.of_delegation(id)
      |> Enum.reduce(state, fn request_id, acc ->
        settle(acc, request_id, @delegation_ended_reason, "abandoned")
      end)

    {ok(), %{state | delegations: Map.delete(state.delegations, id)}}
  end

  defp local_request(state, %Message.ToolDone{} = done, _peer, _conn) do
    case Permissions.done_by(state.requests, done.session_key, done.tool, done.input_hash) do
      nil -> {ok(), state}
      request_id -> {ok(), settle(state, request_id, @at_machine_reason, "answered_at_machine")}
    end
  end

  defp local_request(state, %Message.Ask{} = ask, peer, conn) do
    case admit(state, ask, peer) do
      {:ok, request} -> hold(state, ask, request, conn)
      {:deny, reason} -> {{:reply, deny_line(ask.request_id, reason)}, state}
    end
  end

  defp admit(state, ask, peer) do
    cond do
      Permissions.get(state.requests, ask.request_id) ->
        {:deny, "request #{ask.request_id} is already waiting"}

      match?(%Subject.Secondary{}, ask.subject) ->
        admit_secondary(state, ask, peer)

      true ->
        admit_primary(state, ask)
    end
  end

  defp admit_secondary(state, ask, peer) do
    id = ask.subject.delegation_id

    case Map.fetch(state.delegations, id) do
      :error ->
        {:deny, "delegation #{id} is not open on this machine"}

      {:ok, delegation} ->
        if is_integer(peer) and state.proc.descends?(peer, delegation.pid),
          do:
            {:ok, %{role: :secondary, slug: delegation.slug, delegation_id: id, session_key: nil}},
          else: {:deny, "the asking process does not descend from delegation #{id}'s process"}
    end
  end

  defp admit_primary(state, ask) do
    key = ask.subject.session_key

    case Enum.find(state.config.coders, fn coder ->
           coder.runtime == ask.runtime and
             Coders.session_key(state.config.base, coder.slug, coder.runtime) == key
         end) do
      nil -> {:deny, "no #{ask.runtime} coder on this machine runs session #{key}"}
      coder -> {:ok, %{role: :primary, slug: coder.slug, delegation_id: nil, session_key: key}}
    end
  end

  defp hold(state, ask, admitted, conn) do
    request =
      Map.merge(admitted, %{
        request_id: ask.request_id,
        nonce: ask.nonce,
        runtime: ask.runtime,
        tool: ask.tool,
        input_hash: ask.input_hash,
        conn: conn,
        monitor: Process.monitor(conn),
        timer: Process.send_after(self(), {:expire, ask.request_id}, state.expiry_ms)
      })

    state = %{state | requests: Permissions.put(state.requests, request)}

    {state, _frame} =
      emit(state, %Message.PermissionRequest{
        msg_id: TrussDaemon.uuid(),
        request_id: ask.request_id,
        nonce: ask.nonce,
        slug: admitted.slug,
        runtime: ask.runtime,
        tool: ask.tool,
        summary: ask.summary,
        subject: ask.subject
      })

    {:hold, state}
  end

  defp ok, do: {:reply, local_line(%Message.Ok{})}

  defp deny_line(request_id, reason),
    do: local_line(%Message.Decision{request_id: request_id, decision: "deny", reason: reason})

  defp local_line(message), do: TrussContract.encode(message) <> "\n"

  # -- the watch: state messages and turns that ended ---------------------

  defp schedule_watch(%{watch_ms: nil}), do: :ok
  defp schedule_watch(%{watch_ms: ms}), do: Process.send_after(self(), :watch, ms)

  defp observe(state) do
    Map.new(state.config.coders, fn %{slug: slug, runtime: runtime} ->
      base = state.config.base

      {{slug, runtime},
       {Coders.session_key(base, slug, runtime), Coders.idle?(base, slug, runtime)}}
    end)
  end

  defp watch(state) do
    seen = observe(state)

    state =
      Enum.reduce(seen, state, fn {{slug, runtime}, {key, idle} = now}, acc ->
        before = Map.get(acc.coders, {slug, runtime})
        if now == before, do: acc, else: changed(acc, slug, runtime, before, key, idle)
      end)

    record(
      %{state | coders: seen},
      Delivery.prune(state.delivery, now(), TrussContract.replay_ttl_seconds())
    )
  end

  defp changed(state, slug, runtime, before, key, idle) do
    state = close_ended_turns(state, slug, runtime, before, key, idle)

    if key do
      {state, _frame} =
        emit(state, %Message.State{
          msg_id: TrussDaemon.uuid(),
          slug: slug,
          runtime: runtime,
          session_key: key,
          idle: idle
        })

      state
    else
      state
    end
  end

  # A primary request still waiting when its session's open-turn marker
  # clears was answered at the machine; one whose session ended is
  # abandoned.
  defp close_ended_turns(state, slug, runtime, {old_key, false}, key, idle) when old_key != nil do
    outcome =
      cond do
        old_key != key -> "abandoned"
        idle -> "answered_at_machine"
        true -> nil
      end

    close_session(state, slug, runtime, old_key, outcome)
  end

  defp close_ended_turns(state, slug, runtime, {old_key, true}, key, _idle)
       when old_key != nil and old_key != key,
       do: close_session(state, slug, runtime, old_key, "abandoned")

  defp close_ended_turns(state, _slug, _runtime, _before, _key, _idle), do: state

  defp close_session(state, _slug, _runtime, _key, nil), do: state

  defp close_session(state, slug, runtime, key, outcome) do
    reason = if outcome == "abandoned", do: @session_ended_reason, else: @at_machine_reason

    state.requests
    |> Permissions.of_session(slug, runtime, key)
    |> Enum.reduce(state, fn id, acc -> settle(acc, id, reason, outcome) end)
  end

  # -- hello --------------------------------------------------------------

  defp hello(state) do
    base = state.config.base

    coders =
      Enum.map(state.config.coders, fn %{slug: slug, runtime: runtime} ->
        %Message.Hello.Coder{
          slug: slug,
          runtime: runtime,
          session_key: Coders.session_key(base, slug, runtime),
          idle: Coders.idle?(base, slug, runtime)
        }
      end)

    delegations =
      state.delegations
      |> Map.keys()
      |> Enum.sort()
      |> Enum.take(64)
      |> Enum.map(fn id ->
        %Message.Hello.Delegation{
          delegation_id: id,
          waiting: state.requests |> Permissions.of_delegation(id) |> Enum.take(16)
        }
      end)

    %Message.Hello{
      msg_id: TrussDaemon.uuid(),
      daemon_id: state.config.daemon_id,
      machine: state.config.machine,
      version: TrussDaemon.version(),
      coders: coders,
      delegations: delegations
    }
  end

  # -- sending ------------------------------------------------------------

  # Every message but `ack` is kept until acked (truss#4) and sent now if
  # the socket is up; the outbox sends it again on every reconnect.
  defp emit(state, message) do
    frame = TrussContract.encode(message)
    delivery = Delivery.push(state.delivery, message.msg_id, :message, frame)
    transmit(state, frame)
    {%{state | delivery: delivery}, frame}
  end

  defp ack(state, msg_id, status, reason) do
    transmit(
      state,
      TrussContract.encode(%Message.Ack{msg_id: msg_id, status: status, reason: reason})
    )
  end

  defp transmit(%{up: false}, _frame), do: :ok

  defp transmit(%{transport: {module, server}}, frame), do: module.send_frame(server, frame)

  # Wall-clock seconds: the handled-once record outlives the VM.
  defp now, do: System.os_time(:second)
end
