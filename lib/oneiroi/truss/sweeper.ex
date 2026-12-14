defmodule Oneiroi.Truss.Sweeper do
  @moduledoc """
  The platform's own clock on truss's records: every half minute it
  settles as expired each permission prompt its daemon left unreported
  past the expiry and the grace (truss#6), and forgets the replay record
  of messages handled more than `replay_ttl_seconds` ago (truss#4).
  """
  use GenServer

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Scope
  alias Oneiroi.Truss.Error
  alias Oneiroi.Truss.Permissions
  alias Oneiroi.Truss.Store
  alias Oneiroi.TrussContract

  @every_ms 30_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "One sweep, now: `%{expired: n, forgotten: n}`."
  @spec sweep() :: %{expired: non_neg_integer(), forgotten: non_neg_integer()}
  def sweep do
    expired = Permissions.expire_overdue()
    before = DateTime.add(Clock.now(), -TrussContract.replay_ttl_seconds(), :second)
    forgotten = Scope.platform(fn -> Store.prune_received(before) end)
    %{expired: expired, forgotten: forgotten}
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
    rescue
      exception ->
        e = Error.caught(:truss_sweep_failed, :truss_sweeper_sweep, exception)
        Logger.warning("truss: a sweep failed", Oneiroi.Error.metadata(e))
    end

    Process.send_after(self(), :sweep, every)
    {:noreply, every}
  end
end
