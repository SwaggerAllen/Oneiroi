defmodule Oneiroi.Brain.NeedsYou.Live do
  @moduledoc """
  The bell pushed, not pulled (brain#94; the witness, 2026-11-13: "make
  it an event based push rather than a pull"). A client used to read
  `needs_you` again on every change notice, and each read computes the
  list across every source: during her turns that was a read every few
  seconds per tab, and on 2026-11-13 at 22:31Z a dozen abandoned ones
  held the connection pool while her free time needed it.

  Now this process hears the change notices (apsu#24) and, for a resident
  someone is watching (a client's resident channel registers itself,
  `watch/1`), gathers a burst for `@gather_ms` and computes the list once,
  off its own process, broadcasting it on the `needs_you` topic for the
  channel to push. Nobody watching, nothing is computed. A read
  (`GET /needs_you`) still computes the list whole, so it is never
  stale; it is asked once, when the bell mounts, and after an act of his.

  Only the newest list for a resident is pushed (brain#143). A list is
  computed off this process and may take seconds on a loaded database,
  so two can be under way at once: one begun before an act of his was
  folded and one begun after. The older finishing last used to push the
  bell back to what it was, a failure he had just settled still in it.
  Each computation carries its number, and a list whose number is not
  the resident's newest is dropped.
  """
  use GenServer

  require Logger

  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.NeedsYou.Listing

  # How long a burst of notices is gathered before the list is computed:
  # a turn folds many events in a second, and one list answers them all.
  @gather_ms 1_000

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: :brain_needs_you_live)

  @doc "Registers the calling process as watching `resident_id`'s bell, until it exits."
  @spec watch(String.t()) :: :ok
  def watch(resident_id) do
    {:ok, _owner} = Registry.register(:brain_needs_you_watchers, resident_id, nil)
    :ok
  end

  @impl GenServer
  def init(:ok) do
    :ok = PubSub.subscribe(:apsu, :notices)
    # Her runner online or offline (brain#158) rings her bell too.
    :ok = PubSub.subscribe(:brain, :runner)
    {:ok, %{gathering: MapSet.new(), latest: %{}}}
  end

  @impl GenServer
  def handle_info({:oneiroi, _topic, _payload, _trace} = envelope, state) do
    case PubSub.receive(envelope) do
      # The house queue's stream is the household's (sunna#80): its
      # change rings every resident's bell in the house.
      {household_id, %{stream: "queue"}} when is_binary(household_id) ->
        {:noreply, house(state, household_id)}

      {resident_id, _notice} when is_binary(resident_id) ->
        {:noreply, gather(state, resident_id)}

      _other ->
        {:noreply, state}
    end
  end

  def handle_info({:compute, resident_id}, state) do
    state = %{state | gathering: MapSet.delete(state.gathering, resident_id)}

    if watched?(resident_id) do
      number = Map.get(state.latest, resident_id, 0) + 1
      compute(resident_id, number)
      {:noreply, %{state | latest: Map.put(state.latest, resident_id, number)}}
    else
      {:noreply, %{state | latest: Map.delete(state.latest, resident_id)}}
    end
  end

  # A list is pushed only when it is the newest begun for its resident.
  def handle_info({:computed, resident_id, number, entries}, state) do
    if Map.get(state.latest, resident_id) == number,
      do: PubSub.broadcast(:brain, :needs_you, {resident_id, entries})

    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  # Every resident of the house, read only while some bell is watched.
  defp house(state, household_id) do
    if Registry.count(:brain_needs_you_watchers) == 0 do
      state
    else
      residents =
        for %{kind: "resident", id: id} <- Oneiroi.Gaia.household_members(household_id),
            do: id

      Enum.reduce(residents, state, &gather(&2, &1))
    end
  end

  defp gather(state, resident_id) do
    cond do
      MapSet.member?(state.gathering, resident_id) ->
        state

      not watched?(resident_id) ->
        state

      true ->
        Process.send_after(self(), {:compute, resident_id}, @gather_ms)
        %{state | gathering: MapSet.put(state.gathering, resident_id)}
    end
  end

  defp watched?(resident_id),
    do: Registry.lookup(:brain_needs_you_watchers, resident_id) != []

  # Off this process, so one slow list never delays another resident's,
  # and a failure is the push's alone: the next notice or read answers.
  defp compute(resident_id, number) do
    live = self()

    Task.Supervisor.start_child(:brain_turns, fn ->
      send(live, {:computed, resident_id, number, Listing.list(resident_id)})
    end)
  end
end
