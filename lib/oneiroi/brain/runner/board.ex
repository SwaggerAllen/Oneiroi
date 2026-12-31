defmodule Oneiroi.Brain.Runner.Board do
  @moduledoc """
  The runner's board (brain#157, #158): the turns waiting for a resident's
  runner, each held by the turn's own task (`Oneiroi.Brain.Runner.Routing.run/3`)
  in her session, and what the platform last heard from the runner.

  It keeps nothing the event store needs and touches no table: a turn on
  the board is a turn her session is running, so a restart ends it as it
  ends a platform turn mid-call, and the runner's presence is heard again
  within one heartbeat. One process on the one web instance the platform
  runs; a second instance would need the board shared, and none is.

  A turn is leased to one runner adapter for `runner_lease_seconds`;
  starting it, every status and a heartbeat naming it extend the lease. A
  safe-word stop keeps the lease for the reply but refuses further calls.
  Expiry then concludes the stop. An ordinary lapse requeues the turn;
  past `runner_lapses` the turn's task is told to fail it. A runner that
  is heard from (a heartbeat, a poll) is online until `runner_silence_seconds`
  pass without a word. One adapter holds at most `slots` turns at once
  (brain#173): its runner's places, which the caller reads (brain#171);
  a poll past them waits for a place as it waits for a turn. Each change
  between the two is said on the
  `runner` topic (`{resident_id, %{online, last_seen_at}}`): heard at
  the word that brings it back, and at the sweep that finds the silence. Instants come from the callers, so a test's clock
  is the board's; the sweep that lapses leases runs every `runner_sweep_ms`
  on the platform's clock (none under the suite, which sweeps by hand).
  """
  use GenServer

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Error
  alias Oneiroi.Config

  @name :brain_runner_board

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: @name)

  @doc """
  Puts a turn on the board for `pid`, the task running it, and leases it
  at once to a runner waiting on `next/4`. `entry` names the turn:
  `resident_id`, `turn_ref`, `session_key`, `kind`, `purpose`, `model`,
  `backend_model`, `offline`, `answer_by`.
  """
  @spec post(map(), pid(), DateTime.t()) :: :ok
  def post(entry, pid, now), do: GenServer.call(@name, {:post, entry, pid, now})

  @doc """
  The oldest turn waiting for her runner, leased to `adapter` while it
  holds fewer than `slots` (brain#173); waits up to `wait_ms` for a turn
  and a place, then `:none`. A poll is the runner heard.
  """
  @spec next(String.t(), String.t(), non_neg_integer(), DateTime.t(), pos_integer()) ::
          {:ok, map()} | :none
  def next(resident_id, adapter, wait_ms, now, slots \\ 1) do
    GenServer.call(@name, {:next, resident_id, adapter, wait_ms, now, slots}, wait_ms + 5_000)
  catch
    # The board slower than the wait: nothing leased, the runner asks again.
    :exit, {:timeout, _} = late ->
      _ = Error.caught(:brain_runner_no_such_turn, :brain_runner_board_next_late, late)
      :none
  end

  @doc "A leased turn's task, its lease extended: for `start` and `status`."
  @spec touch(String.t(), String.t(), String.t(), DateTime.t()) ::
          {:ok, pid(), map()} | {:error, Error.t()}
  def touch(resident_id, ref, adapter, now),
    do: GenServer.call(@name, {:touch, resident_id, ref, adapter, now})

  @doc "A leased turn taken off the board for its end: the task to tell. Its place goes to a poll waiting for one."
  @spec take(String.t(), String.t(), String.t(), DateTime.t()) ::
          {:ok, pid(), map()} | {:error, Error.t()}
  def take(resident_id, ref, adapter, now),
    do: GenServer.call(@name, {:take, resident_id, ref, adapter, now})

  @doc """
  The runner says the leased turn could not run (brain#157, #158), and the
  board decides by the reason and her setting: `{outcome, pid, tell}`,
  where `tell` is what her turn's task is to do (`nil`, `:fall_back` or
  `{:refuse, error}`).
  """
  @spec failed(String.t(), String.t(), String.t(), String.t(), DateTime.t() | nil, DateTime.t()) ::
          {:ok, String.t(), pid(), term()} | {:error, Error.t()}
  def failed(resident_id, ref, adapter, reason, reset_at, now),
    do: GenServer.call(@name, {:failed, resident_id, ref, adapter, reason, reset_at, now})

  @doc "The runner is alive; a turn it names keeps its lease."
  @spec heartbeat(String.t(), String.t(), map(), DateTime.t()) :: :ok
  def heartbeat(resident_id, adapter, beat, now),
    do: GenServer.call(@name, {:heartbeat, resident_id, adapter, beat, now})

  @doc """
  The turn an MCP call from `adapter` belongs to (brain#172). `pinned`,
  the turn its run's own MCP config names, is that turn when this adapter
  holds it and refused by its check when it does not, never another;
  without it, the turn `named` in the call when this adapter holds it,
  refused by name when her witness stopped it (brain#157), else its
  newest held that is not stopped, nil when it holds none.
  """
  @spec held_turn(String.t(), String.t(), String.t() | nil, String.t() | nil, String.t() | nil) ::
          {:ok, map()} | {:error, Error.t()} | {:safe_word, String.t() | nil} | nil
  def held_turn(resident_id, adapter, named, pinned \\ nil, label \\ nil),
    do: GenServer.call(@name, {:held_turn, resident_id, adapter, named, pinned, label})

  @doc "Resolve tools/list by the same rules as tools/call (`held_turn/5`), even before start."
  def listing_target(id, adapter, named, pinned),
    do: GenServer.call(@name, {:listing_target, id, adapter, named, pinned})

  @doc "Keep the opened turn surface with its lease for MCP calls."
  @spec put_surface(String.t(), String.t(), map()) :: :ok
  def put_surface(resident_id, ref, surface),
    do: GenServer.call(@name, {:put_surface, resident_id, ref, surface})

  @doc "A tool call the turn made through MCP, kept for its capture."
  @spec tool_called(String.t(), String.t(), map()) :: :ok
  def tool_called(resident_id, ref, record),
    do: GenServer.call(@name, {:tool_called, resident_id, ref, record})

  @doc "Her turn was stopped (brain#61): off the board, and a runner holding it is refused by name."
  @spec stop(String.t(), String.t()) :: :ok | {:safe_word, map()}
  def stop(resident_id, ref), do: GenServer.call(@name, {:stop, resident_id, ref})

  @doc "What the platform last heard of her runner, and the turns waiting for it."
  @spec state(String.t(), DateTime.t()) :: map()
  def state(resident_id, now), do: GenServer.call(@name, {:state, resident_id, now})

  @doc "Whether her runner was heard within the silence bound."
  @spec online?(String.t(), DateTime.t()) :: boolean()
  def online?(resident_id, now), do: state(resident_id, now).online

  @doc "Lapses the leases past their time and falls back what her setting says to, as of `now`; the timer's work, run by hand under the suite."
  @spec sweep(DateTime.t()) :: :ok
  def sweep(now), do: GenServer.call(@name, {:sweep, now})

  # ---- the process ----

  @impl GenServer
  def init(:ok) do
    schedule()
    {:ok, %{residents: %{}, waiters: %{}}}
  end

  @impl GenServer
  def handle_call({:post, entry, pid, now}, _from, s) do
    ref = Process.monitor(pid)

    turn =
      entry
      |> Map.merge(%{
        pid: pid,
        monitor: ref,
        queued_at: now,
        lease: nil,
        lapses: 0,
        not_before: nil,
        stopped: nil,
        refused: %{},
        tools: []
      })

    s = update(s, entry.resident_id, &put_in(&1, [:turns, entry.turn_ref], turn))
    {:reply, :ok, dispatch(s, entry.resident_id, now)}
  end

  def handle_call({:next, id, adapter, wait_ms, now, slots}, from, s) do
    s = heard(s, id, now)
    turn = if room?(s, id, adapter, slots), do: leasable(resident(s, id), now)

    case turn do
      %{} = turn ->
        {turn, s} = lease(s, id, turn, adapter, now)
        {:reply, {:ok, public(turn)}, s}

      nil when wait_ms <= 0 ->
        {:reply, :none, s}

      # No turn, or no place for one (brain#173): it waits for both.
      nil ->
        timer = Process.send_after(self(), {:waited, id, from}, wait_ms)
        waiting = Map.get(s.waiters, id, []) ++ [{from, adapter, timer, slots}]
        {:noreply, %{s | waiters: Map.put(s.waiters, id, waiting)}}
    end
  end

  def handle_call({:touch, id, ref, adapter, now}, _from, s) do
    case held(s, id, ref, adapter) do
      {:ok, turn} ->
        turn = %{turn | lease: lease_until(now, adapter)}
        s = update(s, id, &put_in(&1, [:turns, ref], turn))
        {:reply, {:ok, turn.pid, public(turn)}, s}

      refused ->
        {:reply, refused, s}
    end
  end

  def handle_call({:take, id, ref, adapter, now}, _from, s) do
    case held(s, id, ref, adapter) do
      {:ok, turn} ->
        {:reply, {:ok, turn.pid, public(turn)}, s |> drop(id, ref) |> dispatch(id, now)}

      refused ->
        {:reply, refused, s}
    end
  end

  def handle_call({:failed, id, ref, adapter, reason, reset_at, now}, _from, s) do
    case held(s, id, ref, adapter) do
      {:ok, %{stopped: {:safe_word, _}} = turn} ->
        {:reply, {:ok, "stopped", turn.pid, {:safe_word, public(turn)}}, drop(s, id, ref)}

      {:ok, turn} ->
        {outcome, tell, s} = decide(s, id, turn, reason, reset_at, now)
        {:reply, {:ok, outcome, turn.pid, tell}, dispatch(s, id, now)}

      refused ->
        {:reply, refused, s}
    end
  end

  def handle_call({:heartbeat, id, adapter, beat, now}, _from, s) do
    s =
      s
      |> heard(id, now)
      |> update(id, fn r ->
        r = Map.merge(r, %{backend: beat[:backend], version: beat[:version]})

        case Map.get(r.turns, beat[:turn_ref]) do
          %{lease: %{adapter: ^adapter}} = turn ->
            put_in(r, [:turns, turn.turn_ref], %{turn | lease: lease_until(now, adapter)})

          _none ->
            r
        end
      end)

    {:reply, :ok, s}
  end

  def handle_call({:stop, id, ref}, _from, s) do
    r = resident(s, id)

    case r.turns[ref] || r.ending[ref] do
      %{stopped: {:safe_word, _}} = turn ->
        {:reply, {:safe_word, public(turn)}, drop(s, id, ref)}

      %{} = turn ->
        {:reply, :ok, update(s, id, &put_in(&1, [:turns, ref], %{turn | stopped: :witness}))}

      nil ->
        {:reply, :ok, s}
    end
  end

  def handle_call({:state, id, now}, _from, s), do: {:reply, view(resident(s, id), now), s}

  def handle_call({:listing_target, id, adapter, named, pinned}, _from, s) do
    case attributed(s, id, adapter, named, pinned) do
      {:ok, %{stopped: {:safe_word, _} = cause}} -> {:reply, cause, s}
      {:ok, turn} -> {:reply, {:ok, turn.pid, turn.lease_ref}, s}
      other -> {:reply, other, s}
    end
  end

  # Attribution and the first refusal are one board operation (brain/runner#2).
  def handle_call({:held_turn, id, adapter, named, pinned, label}, _from, s) do
    case attributed(s, id, adapter, named, pinned) do
      {:ok, %{stopped: {:safe_word, _} = cause}} ->
        {:reply, cause, s}

      {:ok, turn} when is_binary(label) ->
        cause = {:safe_word, label}
        s = update(s, id, &put_in(&1, [:turns, turn.turn_ref, :stopped], cause))
        {:reply, cause, s}

      {:ok, turn} ->
        # Only MCP needs these. The board serializes refusals even when
        # two requests on the same lease overlap.
        ref = turn.turn_ref
        remember = fn key -> GenServer.call(@name, {:refusal, id, ref, key}) end

        held =
          Map.merge(public(turn), %{
            wake_refs: Map.get(turn, :wake_refs, %{}),
            runner_refusal: remember
          })

        {:reply, {:ok, held}, s}

      other ->
        {:reply, other, s}
    end
  end

  def handle_call({:refusal, id, ref, key}, _from, s) do
    case Map.get(resident(s, id).turns, ref) do
      nil ->
        {:reply, nil, s}

      turn ->
        # MCP has no provider round counter. One held turn is one batch.
        seen = Map.put_new(turn.refused, key, 1)
        {:reply, turn.refused[key], update(s, id, &put_in(&1, [:turns, ref, :refused], seen))}
    end
  end

  def handle_call({:put_surface, id, ref, surface}, _from, s) do
    s =
      update(s, id, fn r ->
        case Map.get(r.turns, ref) do
          %{stopped: nil} = turn when is_map_key(surface, :flush_stop) ->
            put_in(r, [:turns, ref], %{turn | stopped: {:safe_word, dropped(surface.flush_stop)}})

          %{} = turn ->
            put_in(r, [:turns, ref], Map.merge(turn, surface))

          nil ->
            r
        end
      end)

    {:reply, :ok, if(Map.has_key?(surface, :flush_stop), do: drop(s, id, ref), else: s)}
  end

  def handle_call({:tool_called, id, ref, record}, _from, s) do
    s =
      update(s, id, fn r ->
        case Map.get(r.turns, ref) do
          %{} = turn -> put_in(r, [:turns, ref], %{turn | tools: turn.tools ++ [record]})
          nil -> r
        end
      end)

    {:reply, :ok, s}
  end

  def handle_call({:sweep, now}, _from, s), do: {:reply, :ok, sweep_all(s, now)}

  @impl GenServer
  def handle_info({:waited, id, from}, s) do
    {mine, rest} = Enum.split_with(Map.get(s.waiters, id, []), &(elem(&1, 0) == from))
    for {f, _adapter, _timer, _slots} <- mine, do: GenServer.reply(f, :none)
    {:noreply, %{s | waiters: Map.put(s.waiters, id, rest)}}
  end

  def handle_info(:sweep, s) do
    schedule()
    {:noreply, sweep_all(s, Clock.now())}
  end

  # The turn's task ended (its turn captured, failed or stopped): off,
  # and the place it held goes to a poll waiting for one (brain#173).
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, s) do
    residents =
      Map.new(s.residents, fn {id, r} ->
        ended = fn {_ref, t} -> t.monitor == monitor end
        {id, %{r | turns: Map.reject(r.turns, ended), ending: Map.reject(r.ending, ended)}}
      end)

    s = %{s | residents: residents}
    now = Clock.now()
    {:noreply, Enum.reduce(Map.keys(s.waiters), s, &dispatch(&2, &1, now))}
  end

  def handle_info(_other, s), do: {:noreply, s}

  defp attributed(s, id, adapter, named, pinned) do
    r = resident(s, id)
    ref = pinned || named

    case r.turns[ref] || r.ending[ref] do
      %{stopped: {:safe_word, _}} = turn ->
        {:ok, turn}

      _ when is_binary(pinned) ->
        held(s, id, pinned, adapter)

      # Named, held by this adapter and stopped by her witness: refused
      # by that name, never sent to her newest other turn (brain#157).
      %{stopped: :witness, lease: %{adapter: ^adapter}} ->
        held(s, id, named, adapter)

      _ ->
        eligible =
          r.turns
          |> Map.values()
          |> Enum.filter(&match?(%{lease: %{adapter: ^adapter}, stopped: nil}, &1))

        turn =
          Enum.find(eligible, &(&1.turn_ref == named)) ||
            Enum.max_by(eligible, & &1.queued_at, DateTime, fn -> nil end)

        turn && {:ok, turn}
    end
  end

  # ---- deciding ----

  # A crash is a lapse now (brain#157); the backend unable to run her
  # model refuses the turn; a rate limit is her setting's (brain#158).
  defp decide(s, id, turn, "crashed", _reset_at, now) do
    lapse(s, id, turn, now)
  end

  defp decide(s, id, turn, "model_unavailable", _reset_at, _now) do
    error = Error.new(:brain_runner_model_unavailable, :brain_runner_model_unavailable)
    {"refused", {:refuse, error}, drop(s, id, turn.turn_ref)}
  end

  defp decide(s, id, turn, "rate_limited", reset_at, now) do
    until = reset_at || DateTime.add(now, Config.fetch!(:brain, :runner_limit_seconds), :second)
    s = update(s, id, &Map.put(&1, :limited_until, until))

    if turn.offline == "fall_back" do
      {"fell_back", :fall_back, drop(s, id, turn.turn_ref)}
    else
      turn = %{turn | lease: nil, not_before: until}
      {"held", nil, update(s, id, &put_in(&1, [:turns, turn.turn_ref], turn))}
    end
  end

  defp lapse(s, id, turn, now) do
    lapses = turn.lapses + 1

    if lapses > Config.fetch!(:brain, :runner_lapses) do
      error =
        Error.new(:brain_runner_lapsed, :brain_runner_lapsed,
          lapses: lapses,
          turn_ref: turn.turn_ref
        )

      {"refused", {:refuse, error}, drop(s, id, turn.turn_ref)}
    else
      turn = %{turn | lease: nil, lapses: lapses}
      s = update(s, id, &put_in(&1, [:turns, turn.turn_ref], turn))
      {"requeued", nil, dispatch(s, id, now)}
    end
  end

  # ---- the sweep ----

  defp sweep_all(s, now), do: Enum.reduce(Map.keys(s.residents), s, &sweep(&2, &1, now))

  defp sweep(s, id, now) do
    r = resident(s, id)
    online = view(r, now).online
    s = if r.announced == :online and not online, do: announce(s, id, :offline, now), else: s

    r.turns
    |> Map.values()
    |> Enum.reduce(s, &sweep_turn(&2, id, &1, online, now))
    |> dispatch(id, now)
  end

  defp sweep_turn(s, id, %{stopped: {:safe_word, _}} = turn, _online, now) do
    if DateTime.before?(turn.lease.until, now) do
      send(turn.pid, {:runner, {:safe_word, public(turn)}, nil})
      drop(s, id, turn.turn_ref)
    else
      s
    end
  end

  defp sweep_turn(s, id, turn, online, now) do
    cond do
      turn.lease != nil and DateTime.compare(turn.lease.until, now) == :lt ->
        {_outcome, tell, s} = lapse(s, id, turn, now)
        if tell, do: send(turn.pid, {:runner, tell, nil})
        s

      # Her runner away and her setting falling back (brain#158): the
      # waiting turn runs on the platform.
      turn.lease == nil and not online and turn.offline == "fall_back" ->
        send(turn.pid, {:runner, :fall_back, nil})
        drop(s, id, turn.turn_ref)

      true ->
        s
    end
  end

  defp schedule do
    case Config.fetch!(:brain, :runner_sweep_ms) do
      ms when ms > 0 -> Process.send_after(self(), :sweep, ms)
      _off -> :ok
    end
  end

  # ---- the queue ----

  # Lease the oldest waiting turns to the runners waiting for them, each
  # poll in its order once its adapter has a place (brain#173).
  defp dispatch(s, id, now) do
    waiting = Map.get(s.waiters, id, [])

    with %{} = turn <- leasable(resident(s, id), now),
         {before, [{from, adapter, timer, _slots} | rest]} <-
           Enum.split_while(waiting, fn {_f, a, _t, slots} -> not room?(s, id, a, slots) end) do
      Process.cancel_timer(timer)
      {turn, s} = lease(s, id, turn, adapter, now)
      GenServer.reply(from, {:ok, public(turn)})
      dispatch(%{s | waiters: Map.put(s.waiters, id, before ++ rest)}, id, now)
    else
      _none -> s
    end
  end

  # Whether `adapter` holds fewer turns than its places (brain#173): a
  # stopped turn still counts until its task ends, its run not yet ended.
  defp room?(s, id, adapter, slots) do
    r = resident(s, id)

    held =
      Enum.count(
        Map.merge(r.turns, r.ending),
        &match?({_ref, %{lease: %{adapter: ^adapter}}}, &1)
      )

    held < slots
  end

  defp leasable(r, now) do
    r.turns
    |> Map.values()
    |> Enum.filter(fn t ->
      t.lease == nil and is_nil(t.stopped) and
        (t.not_before == nil or DateTime.compare(t.not_before, now) != :gt)
    end)
    |> Enum.sort_by(& &1.queued_at, DateTime)
    |> List.first()
  end

  defp lease(s, id, turn, adapter, now) do
    # A heartbeat extends the same lease. A requeue gives the next runner a fresh list.
    ref = make_ref()
    send(turn.pid, {:runner_lease, ref})
    turn = Map.merge(turn, %{lease: lease_until(now, adapter), lease_ref: ref})
    {turn, update(s, id, &put_in(&1, [:turns, turn.turn_ref], turn))}
  end

  defp lease_until(now, adapter) do
    %{
      adapter: adapter,
      until: DateTime.add(now, Config.fetch!(:brain, :runner_lease_seconds), :second)
    }
  end

  # A turn this runner holds: on the board, not stopped, its lease this
  # adapter's (a lease that lapsed and went to another is not).
  defp held(s, id, ref, adapter) do
    case Map.get(resident(s, id).turns, ref) do
      nil ->
        {:error, Error.new(:brain_runner_no_such_turn, :brain_runner_no_such_turn, turn_ref: ref)}

      %{stopped: :witness} ->
        {:error, Error.new(:brain_runner_turn_stopped, :brain_runner_turn_stopped, turn_ref: ref)}

      %{lease: %{adapter: ^adapter}} = turn ->
        {:ok, turn}

      _lapsed ->
        {:error, Error.new(:brain_runner_lease_lapsed, :brain_runner_lease_lapsed, turn_ref: ref)}
    end
  end

  # Her runner heard: its word kept, and its return said.
  defp heard(s, id, now) do
    s = update(s, id, &Map.put(&1, :seen_at, now))
    if resident(s, id).announced == :online, do: s, else: announce(s, id, :online, now)
  end

  defp announce(s, id, said, now) do
    s = update(s, id, &Map.put(&1, :announced, said))
    r = resident(s, id)

    :ok =
      PubSub.broadcast(
        :brain,
        :runner,
        {id, %{online: view(r, now).online, last_seen_at: r.seen_at}}
      )

    s
  end

  defp drop(s, id, ref) do
    update(s, id, fn r ->
      case Map.get(r.turns, ref) do
        # No longer leased or answerable, but keep the slot and cause
        # until DOWN, including for a witness Stop racing the answer.
        %{stopped: {:safe_word, _}} = turn ->
          %{r | turns: Map.delete(r.turns, ref), ending: Map.put(r.ending, ref, turn)}

        %{monitor: monitor} ->
          Process.demonitor(monitor, [:flush])
          %{r | turns: Map.delete(r.turns, ref)}

        nil ->
          r
      end
    end)
  end

  # The flush's stop latches its cause (brain/runner#2): the dropped
  # call's label, or none for a stop in her words.
  defp dropped(%{cause: {:call, label}}), do: label
  defp dropped(%{cause: :words}), do: nil

  defp resident(s, id),
    do:
      Map.get(s.residents, id, %{
        turns: %{},
        ending: %{},
        seen_at: nil,
        backend: nil,
        version: nil,
        limited_until: nil,
        announced: nil
      })

  defp update(s, id, fun), do: %{s | residents: Map.put(s.residents, id, fun.(resident(s, id)))}

  defp view(r, now) do
    silence = Config.fetch!(:brain, :runner_silence_seconds)

    limited =
      if r.limited_until && DateTime.compare(r.limited_until, now) == :gt, do: r.limited_until

    %{
      online: r.seen_at != nil and DateTime.diff(now, r.seen_at, :second) <= silence,
      last_seen_at: r.seen_at,
      held: Enum.count(r.turns, fn {_ref, t} -> t.lease == nil end),
      limited_until: limited,
      backend_version: r.version
    }
  end

  # What a runner is told of its turn, never the task.
  defp public(turn) do
    Map.take(turn, [
      :resident_id,
      :turn_ref,
      :session_key,
      :kind,
      :purpose,
      :surface_kind,
      :surface,
      :started_at,
      :model,
      :backend_model,
      :answer_by,
      :offline,
      :tools,
      :stopped
    ])
    |> Map.put(:lease_expires_at, turn.lease && turn.lease.until)
  end
end
