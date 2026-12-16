defmodule Oneiroi.Truss.Sweeper do
  @moduledoc """
  Every half minute forget the replay record
  of messages handled more than `replay_ttl_seconds` ago (truss#4).
  """
  use GenServer

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Scope
  alias Oneiroi.Truss.Error
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Wakes
  alias Oneiroi.TrussContract

  @every_ms 30_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "One sweep, now: `%{forgotten: n}`."
  @spec sweep() :: %{forgotten: non_neg_integer()}
  def sweep do
    before = DateTime.add(Clock.now(), -TrussContract.replay_ttl_seconds(), :second)
    forgotten = Scope.platform(fn -> Store.prune_received(before) end)
    %{forgotten: forgotten}
  end

  @impl GenServer
  def init(opts) do
    every = Keyword.get(opts, :every_ms, @every_ms)
    if every, do: Process.send_after(self(), :sweep, every)
    {:ok, every}
  end

  @impl GenServer
  def handle_info(:sweep, every) do
    try do
      sweep()
      Wakes.reconcile()
    rescue
      exception ->
        e = Error.caught(:truss_sweep_failed, :truss_sweeper_sweep, exception)
        Logger.warning("truss: a sweep failed", Oneiroi.Error.metadata(e))
    end

    Process.send_after(self(), :sweep, every)
    {:noreply, every}
  end
end
