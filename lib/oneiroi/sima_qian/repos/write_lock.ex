defmodule Oneiroi.SimaQian.Repos.WriteLock do
  @moduledoc """
  One write at a time per Gitea repository on this node (sima-qian#87).
  Gitea's change-files call pushes against the head it read when it
  started, so two writes to one repository at once raced the branch and
  the slower was refused (2026-12-06). A writer asks for its repository's
  key and waits its turn, granted in the order asked, up to a bound; the
  lock is released when its function returns or raises, or when its
  holder dies. A key no one holds costs nothing, and writes to other
  repositories never wait on it. Nothing here touches the database: the
  wait holds no connection (the reason is in the decision's).

  Reentrant per process: a holder asking again for its own key runs at
  once.
  """
  use GenServer

  @name :sima_qian_write_locks

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: @name)

  @doc """
  Runs `fun` holding `key`'s lock: its result, or `:busy` when the lock
  was not granted within `wait_ms`.
  """
  @spec hold(term(), non_neg_integer(), (-> result)) :: result | :busy when result: term()
  def hold(key, wait_ms, fun) do
    if key in held(),
      do: fun.(),
      else: acquire_and_run(key, wait_ms, fun)
  end

  defp acquire_and_run(key, wait_ms, fun) do
    case GenServer.call(@name, {:acquire, key, wait_ms}, :infinity) do
      {:ok, ref} ->
        Process.put({__MODULE__, :held}, [key | held()])

        try do
          fun.()
        after
          Process.put({__MODULE__, :held}, List.delete(held(), key))
          GenServer.cast(@name, {:release, key, ref})
        end

      :busy ->
        :busy
    end
  end

  defp held, do: Process.get({__MODULE__, :held}, [])

  # State: key => %{holder: {pid, ref}, waiting: :queue of {from, pid, ref, timer}}
  @impl GenServer
  def init(_opts), do: {:ok, %{}}

  @impl GenServer
  def handle_call({:acquire, key, wait_ms}, {pid, _} = from, locks) do
    ref = Process.monitor(pid)

    case Map.fetch(locks, key) do
      :error ->
        {:reply, {:ok, ref}, Map.put(locks, key, %{holder: {pid, ref}, waiting: :queue.new()})}

      {:ok, lock} ->
        timer = Process.send_after(self(), {:expire, key, ref}, wait_ms)
        waiting = :queue.in({from, pid, ref, timer}, lock.waiting)
        {:noreply, Map.put(locks, key, %{lock | waiting: waiting})}
    end
  end

  @impl GenServer
  def handle_cast({:release, key, ref}, locks) do
    case locks do
      %{^key => %{holder: {_pid, ^ref}}} ->
        Process.demonitor(ref, [:flush])
        {:noreply, next(locks, key)}

      _other ->
        {:noreply, locks}
    end
  end

  @impl GenServer
  def handle_info({:expire, key, ref}, locks) do
    case drop_waiter(locks, key, ref) do
      {{from, _pid, ^ref, _timer}, locks} ->
        Process.demonitor(ref, [:flush])
        GenServer.reply(from, :busy)
        {:noreply, locks}

      nil ->
        {:noreply, locks}
    end
  end

  def handle_info({:DOWN, ref, :process, _pid, _why}, locks) do
    case Enum.find(locks, fn {_key, lock} -> match?({_, ^ref}, lock.holder) end) do
      {key, _lock} ->
        {:noreply, next(locks, key)}

      nil ->
        {:noreply, drop_dead_waiter(locks, ref)}
    end
  end

  # The holder is gone: the first waiter takes the lock, or the key goes.
  defp next(locks, key) do
    lock = Map.fetch!(locks, key)

    case :queue.out(lock.waiting) do
      {{:value, {from, pid, ref, timer}}, rest} ->
        Process.cancel_timer(timer)
        GenServer.reply(from, {:ok, ref})
        Map.put(locks, key, %{holder: {pid, ref}, waiting: rest})

      {:empty, _} ->
        Map.delete(locks, key)
    end
  end

  defp drop_waiter(locks, key, ref) do
    with %{^key => lock} <- locks,
         {[found], rest} <- split(lock.waiting, ref) do
      {found, Map.put(locks, key, %{lock | waiting: rest})}
    else
      _ -> nil
    end
  end

  defp drop_dead_waiter(locks, ref) do
    Map.new(locks, fn {key, lock} ->
      case split(lock.waiting, ref) do
        {[{_from, _pid, ^ref, timer}], rest} ->
          Process.cancel_timer(timer)
          {key, %{lock | waiting: rest}}

        _none ->
          {key, lock}
      end
    end)
  end

  defp split(queue, ref) do
    {found, rest} = queue |> :queue.to_list() |> Enum.split_with(&match?({_, _, ^ref, _}, &1))
    {found, :queue.from_list(rest)}
  end
end
