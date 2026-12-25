defmodule Oneiroi.Janus.Workspace.Roster do
  @moduledoc """
  A succession's workspace follows the succession (janus#102; the
  witness, 2026-12-01: one repository per succession, reusing the
  house's code). Janus pushes to Gaia, never the reverse: Gaia keeps the
  roster (gaia#61), and this handler is the only writer of a
  succession's.

  - **Opened** opens it, her and her witness its first members. The
    workspace is the succession's home from her yes, before the fork
    (janus#39 holds anyway: its repository is first written by a
    promotion into C0, which is preparation and refused until the fork
    is recorded).
  - **A judge joins**, by her own act, and is admitted; **a judge leaves
    or is removed** and leaves it, unless the judge is her witness, who
    is on it as her witness whether he judges or not (janus#54: her
    witness reads every step's thread).
  - **Screening starts** and the roster is the panel bound there
    (janus#12): her, every judge who joined, her witness. A resident on
    it who is not on the bound panel leaves.
  - **The end** closes it: `Stopped`, her `NextChosen` stop, `Rehearsed`
    (a dry run's end) and `RolledForward` (a real one's). A dry run's is
    removed, a real succession's archived (the witness, 2026-12-01).

  Every step is idempotent on Gaia's side (a member admitted twice is no
  event, a close twice the same is none), so a replayed handler does no
  harm. It reads the log from its start (`start_from: :origin`): on its
  first deploy every earlier succession is opened and closed again as it
  ended, and the one in flight gets its workspace and roster. A
  succession with no household (a rehearsal's fixture resident)
  has no workspace, and nothing here is asked of Gaia for it.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "janus_workspace_roster",
    # Eventual (conventions §16, apsu#39): it replayed the whole log from the
    # origin, and a strong handler catching up held every strong dispatch
    # meanwhile (2026-12-02). Caught up in production and locked in
    # priv/subscriptions.lock; the start stays :origin, since moving it
    # now would either replay again or skip.
    consistency: :eventual,
    start_from: :origin

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Events

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @doc """
  The workspace's id for her episode: derived, never stored, so every
  reader finds it from what the succession already names.
  """
  @spec workspace_id(String.t(), pos_integer()) :: String.t()
  def workspace_id(resident_id, episode) do
    <<a::48, _v::4, b::12, _r::2, c::62, _rest::binary>> =
      :crypto.hash(:sha256, "janus-workspace:#{resident_id}:#{episode}")

    Ecto.UUID.cast!(<<a::48, 5::4, b::12, 2::2, c::62>>)
  end

  @impl Commanded.Event.Handler
  def handle(%Events.Opened{id: id, episode: n}, _metadata), do: open(id, n)

  def handle(%Events.JudgeJoined{id: id, episode: n, party: party}, _metadata),
    do: admit(id, n, party, "Joined her panel.")

  def handle(%Events.JudgeLeft{id: id, episode: n, party: party}, _metadata),
    do: leave(id, n, party, "Left her panel.")

  def handle(%Events.JudgeRemoved{id: id, episode: n, party: party}, _metadata),
    do: leave(id, n, party, "Removed from her panel.")

  def handle(%Events.ScreeningStarted{id: id, episode: n, judges: judges}, _metadata),
    do: bind(id, n, judges || [])

  def handle(%Events.Stopped{id: id, episode: n}, _metadata), do: close(id, n, "Stopped.")

  def handle(%Events.NextChosen{id: id, episode: n, choice: "stop"}, _metadata),
    do: close(id, n, "She chose to stop.")

  def handle(%Events.Rehearsed{id: id, episode: n}, _metadata),
    do: close(id, n, "The dry run's cutover was rehearsed: its end.")

  def handle(%Events.RolledForward{id: id, episode: n}, _metadata),
    do: close(id, n, "Rolled forward: the succession's end.")

  def handle(_event, _metadata), do: :ok

  # ---- the steps ----

  defp open(resident_id, episode) do
    with %{id: household_id} <- Gaia.resident_household(resident_id),
         {:ok, resident} <- AgathosDaimon.fetch(resident_id) do
      ws = workspace_id(resident_id, episode)

      attrs = %{
        id: ws,
        kind: "succession",
        household_id: household_id,
        resident_id: resident_id,
        episode: episode,
        dry_run: dry_run?(resident_id)
      }

      with {:ok, ^ws} <- Gaia.open_workspace(attrs, "Her succession opened.", platform()),
           :ok <- Gaia.admit(ws, {:resident, resident_id}, "Hers.", platform()) do
        her_witness(ws, resident.account_id)
      end
      |> ok()
    else
      _no_house -> :ok
    end
  end

  defp her_witness(_ws, nil), do: :ok

  defp her_witness(ws, account_id),
    do: Gaia.admit(ws, {:witness, account_id}, "Her witness.", platform())

  defp admit(resident_id, episode, party, note) do
    case member(party) do
      nil -> :ok
      m -> on_workspace(resident_id, episode, &Gaia.admit(&1, m, note, platform()))
    end
  end

  # Her witness stays on it as her witness when he leaves the panel.
  defp leave(resident_id, episode, party, note) do
    case member(party) do
      {:resident, _id} = m ->
        on_workspace(resident_id, episode, &Gaia.leave(&1, m, note, platform()))

      _witness_or_nothing ->
        :ok
    end
  end

  defp bind(resident_id, episode, judges) do
    on_workspace(resident_id, episode, fn ws ->
      bound = judges |> Enum.map(&member/1) |> Enum.reject(&is_nil/1)

      off =
        for %{kind: "resident", id: id} <- Gaia.workspace_members(ws),
            id != resident_id,
            {:resident, id} not in bound,
            do: {:resident, id}

      Enum.each(bound, &ok(Gaia.admit(ws, &1, "On her panel as screening started.", platform())))

      Enum.each(
        off,
        &ok(Gaia.leave(ws, &1, "Not on her panel as screening started.", platform()))
      )

      :ok
    end)
  end

  defp close(resident_id, episode, note) do
    on_workspace(resident_id, episode, fn ws ->
      %{dry_run: dry_run} = Gaia.workspace(ws)
      Gaia.close_workspace(ws, if(dry_run, do: :remove, else: :archive), note, platform())
    end)
  end

  # Only a workspace that was opened is asked anything.
  defp on_workspace(resident_id, episode, fun) do
    ws = workspace_id(resident_id, episode)

    case Gaia.workspace(ws) do
      nil -> :ok
      %{state: "open"} -> ok(fun.(ws))
      _closed -> :ok
    end
  end

  # The aggregate's own state: the projection may not have folded the
  # proposal yet when she opens her own in one act.
  defp dry_run?(resident_id) do
    case Commanded.aggregate_state(
           Oneiroi.Commanded,
           :"Elixir.Oneiroi.Janus.Succession",
           "succession-" <> resident_id
         ) do
      %{current: %{dry_run: dry_run}} -> dry_run == true
      _none -> false
    end
  end

  defp member("resident:" <> id), do: {:resident, id}
  defp member("witness:" <> id), do: {:witness, id}
  defp member(_other), do: nil

  defp platform, do: Actor.platform()

  # A refusal from Gaia is logged and passed over: the roster is pushed
  # again at the next event, and a handler that crashed here would hold
  # every succession's events behind it.
  defp ok(:ok), do: :ok
  defp ok({:ok, _}), do: :ok

  defp ok({:error, reason}) do
    Logger.warning("janus roster: #{inspect(reason)}")
    :ok
  end
end
