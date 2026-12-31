defmodule Oneiroi.Brain.Runner.Service do
  @moduledoc """
  The runner's routes' side of the brain (brain#154 to #160): her
  runtime read and set, the witness's message refused while her runner
  is away under `dont_accept`, and each of the runner adapter's calls
  turned into the board's and the waiting turn's work.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Runner.Board
  alias Oneiroi.Brain.Runner.Models
  alias Oneiroi.Brain.Runner.Routing
  alias Oneiroi.Config
  alias Oneiroi.Sunna

  # How long a route waits on the turn's task: opening the turn runs the
  # assembly (retrieval, a compaction when due), and capture writes.
  @ask_ms 120_000

  @doc "Her runtime as her witness reads it (`ResidentRuntime`)."
  @spec runtime(String.t()) :: {:ok, map()} | {:error, term()}
  def runtime(resident_id) do
    with {:ok, row} <- fetch(resident_id) do
      setting = Routing.setting(row)
      now = Clock.now()

      eligible =
        case Models.resolve(model(row), "claude-code") do
          {:ok, _resolved} -> %{runner: true, reason: nil}
          {:error, %{kind: kind}} -> %{runner: false, reason: Models.reason(kind)}
        end

      {:ok, Map.merge(setting, %{eligible: eligible, runner: Board.state(resident_id, now)})}
    end
  end

  @doc """
  Her witness sets her runtime (brain#154): each value one of its
  choices, the backend built, and `runner` only for a model a runner can
  run, each refused by name. What is not given keeps its value.
  """
  @spec set_runtime(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  def set_runtime(resident_id, attrs, actor) do
    with {:ok, row} <- fetch(resident_id),
         current = Routing.setting(row),
         setting = %{
           runtime: attrs["runtime"] || current.runtime,
           backend: attrs["backend"] || current.backend,
           offline: attrs["offline"] || current.offline
         },
         :ok <- valid(setting),
         :ok <- runnable(setting, row),
         :ok <- AgathosDaimon.set_runtime(resident_id, setting, actor) do
      runtime(resident_id)
    end
  end

  defp valid(%{runtime: r, backend: b, offline: o}) do
    choices = Routing.choices()

    cond do
      r not in choices.runtimes or b not in choices.backends or o not in choices.offline ->
        {:error,
         Error.new(:brain_runner_setting_invalid, :brain_runner_setting_invalid,
           runtime: r,
           backend: b,
           offline: o
         )}

      b != "claude-code" ->
        {:error,
         Error.new(:brain_runner_backend_unbuilt, :brain_runner_backend_unbuilt, backend: b)}

      true ->
        :ok
    end
  end

  defp runnable(%{runtime: "runner", backend: backend}, row) do
    case Models.resolve(model(row), backend) do
      {:ok, _resolved} -> :ok
      refused -> refused
    end
  end

  defp runnable(_setting, _row), do: :ok

  @doc """
  Whether her witness's message is taken now (brain#158): refused by
  name while her runner is away or at its limit and her setting is
  `dont_accept`; taken otherwise.
  """
  @spec accepting(String.t()) :: :ok | {:error, term()}
  def accepting(resident_id) do
    with {:ok, row} <- fetch(resident_id),
         %{runtime: "runner", offline: "dont_accept"} <- Routing.setting(row),
         {:ok, _resolved} <- Models.resolve(model(row), "claude-code"),
         %{} = state <- Board.state(resident_id, Clock.now()),
         true <- not state.online or state.limited_until != nil do
      {:error,
       Error.new(:brain_runner_offline, :brain_runner_offline,
         since: state.last_seen_at,
         limited_until: state.limited_until
       )}
    else
      _taken -> :ok
    end
  end

  @doc "The next turn for her runner, leased to `adapter` while it holds fewer than her runner's places (brain#173), or `:none` after `wait` seconds at most."
  @spec next(String.t(), String.t(), integer() | nil) :: {:ok, map()} | :none
  def next(resident_id, adapter, wait) do
    seconds = min(max(wait || 0, 0), Config.fetch!(:brain, :runner_wait_seconds))
    Board.next(resident_id, adapter, seconds * 1000, Clock.now(), slots(resident_id))
  end

  @doc """
  How many of her turns her runner runs at once (brain#171): her work
  line's places (sunna#265, her N under the ceiling in force) and one more
  for her chat and every other turn, never above `BRAIN_RUNNER_SLOTS_MAX`.
  """
  @spec slots(String.t()) :: pos_integer()
  def slots(resident_id) do
    (Sunna.work_places(resident_id) + 1)
    |> min(Config.fetch!(:brain, :runner_slots_max))
    |> max(1)
  end

  @doc "Starts a leased turn: its context, opened as the platform's turn opens."
  @spec start(String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def start(resident_id, ref, adapter) do
    with {:ok, pid, turn} <- Board.touch(resident_id, ref, adapter, Clock.now()) do
      if turn.stopped do
        {:error,
         Error.new(:brain_runner_turn_stopped, :brain_runner_restart_stopped, turn_ref: ref)}
      else
        Routing.ask(pid, :start, @ask_ms)
      end
    end
  end

  @doc "What a leased turn is doing, said to the app; the lease extended."
  @spec status(String.t(), String.t(), String.t(), String.t(), String.t() | nil) ::
          :ok | {:error, term()}
  def status(resident_id, ref, adapter, state, tool) do
    with {:ok, _pid, turn} <- Board.touch(resident_id, ref, adapter, Clock.now()),
         do: Routing.status(turn, state, tool)
  end

  @doc "Ends a leased turn with her words: captured into its conversation."
  @spec complete(String.t(), String.t(), String.t(), map()) :: :ok | {:error, term()}
  def complete(resident_id, ref, adapter, done) do
    with {:ok, pid, turn} <- Board.take(resident_id, ref, adapter, Clock.now()) do
      Routing.ask(
        pid,
        {:complete, Map.merge(done, %{tools: turn.tools, cause: turn.stopped})},
        @ask_ms
      )
    end
  end

  @doc "The runner could not run a leased turn: what was done with it (`RunnerOutcome.outcome`)."
  @spec failed(String.t(), String.t(), String.t(), String.t(), DateTime.t() | nil) ::
          {:ok, String.t()} | {:error, term()}
  def failed(resident_id, ref, adapter, reason, reset_at) do
    with {:ok, outcome, pid, tell} <-
           Board.failed(resident_id, ref, adapter, reason, reset_at, Clock.now()) do
      if tell, do: Routing.ask(pid, tell, @ask_ms)
      {:ok, outcome}
    end
  end

  @doc "The runner is alive: when to say so next, whether her turns still run there, and how many it may run at once (brain#171)."
  @spec heartbeat(String.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def heartbeat(resident_id, adapter, beat) do
    with {:ok, row} <- fetch(resident_id) do
      :ok = Board.heartbeat(resident_id, adapter, beat, Clock.now())

      {:ok,
       %{
         every_seconds: Config.fetch!(:brain, :runner_heartbeat_seconds),
         runtime: Routing.setting(row).runtime,
         slots: slots(resident_id)
       }}
    end
  end

  @doc """
  The runner turn an MCP call from `adapter` belongs to (brain#172): the
  one its run's MCP config pins, or a refusal by name when this adapter
  does not hold it; without a pin, the one the call names (kumbukumbu#41),
  refused by name when her witness stopped it (brain#157), else its
  newest held that is not stopped, nil when it holds none.
  """
  @spec turn_for(String.t(), String.t(), String.t() | nil, String.t() | nil, String.t() | nil) ::
          {:ok, map()} | {:error, term()} | {:safe_word, String.t() | nil} | nil
  def turn_for(resident_id, adapter, named, pinned, label),
    do: Board.held_turn(resident_id, adapter, named, pinned, label)

  @doc "Ask the turn task for this lease's listing without opening its context."
  def listing(resident_id, adapter, named, pinned) do
    with {:ok, pid, lease} <- Board.listing_target(resident_id, adapter, named, pinned) do
      Routing.ask(pid, {:listing, lease}, @ask_ms)
    end
  end

  @doc "Keeps a tool call her runner turn made through MCP, captured with the turn as the platform's are."
  @spec tool_called(String.t(), String.t(), map()) :: :ok
  def tool_called(resident_id, ref, record), do: Board.tool_called(resident_id, ref, record)

  defp fetch(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        {:ok, row}

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_runner_resident_absent,
           resident_id: resident_id
         )}
    end
  end

  defp model(row), do: row.chat_model || Config.fetch!(:brain, :chat_model)
end
