defmodule Oneiroi.Janus.BrainPort do
  @moduledoc """
  The brain port (janus#13, #91): what a succession calls to have a turn
  run. Her baseline's model, a screening run on the fork copy, and a
  resident woken with a succession's note, in her main conversation or
  a thread of its own. Every one is a turn, and a turn is the brain's.

  A port rather than a call, because the brain depends on this system
  for her tools: a direct call back is the cycle Boundary and `mix xref
  graph --format cycles` both reject. The implementation is named in
  `JANUS_BRAIN` and read at the call (`impl/0`), the shape of
  regression's trial port (`Oneiroi.Eunomia.Trial`, eunomia#10), so
  neither compiler sees an edge. The two ports stay apart: whether
  screening and regression share one is a decision not taken here.
  """

  use Oneiroi.Subsystem, system: :janus, slug: :brain_port

  use Boundary, deps: [], exports: []

  alias Oneiroi.Nisaba.Provider.Result

  @doc "Her own chat model, her pin or the brain's default: her baseline runs on it; nil when she is gone."
  @callback succession_model(resident_id :: String.t()) :: String.t() | nil

  @doc """
  A screening run: `prompt` answered as `model` in a fresh session on
  the fork copy, billed under `succession`. `opts` may carry `ledger:`
  and `c0:`. The result is the turn's last reply with its tool calls'
  trace, or `{:stopped, by, text}` when her safe word stopped it
  (janus#100: an answer, recorded as stopped), or a failure.
  """
  @callback succession_trial(
              resident_id :: String.t(),
              model :: String.t(),
              prompt :: String.t(),
              actor :: Oneiroi.Actor.t(),
              opts :: keyword()
            ) :: {:ok, Result.t(), list()} | {:stopped, atom(), String.t()} | {:error, term()}

  @doc "Wakes a resident in her main conversation with a succession's note."
  @callback succession_wake(resident_id :: String.t(), note :: String.t()) ::
              {:ok, map()} | {:error, term()}

  @doc "Wakes a resident in the thread `session` (the encounter's, a judge's) with a succession's note."
  @callback succession_wake(resident_id :: String.t(), note :: String.t(), session :: String.t()) ::
              {:ok, map()} | {:error, term()}

  @doc """
  A wake as `succession_wake/2` or `/3` (`session` nil for her main
  conversation), with `late:`, the caller's settle for an answer that
  outlasts the wait, called with that answer when the turn ends
  (brain#166). A port without it wakes by `/2` or `/3`.
  """
  @callback succession_wake(
              resident_id :: String.t(),
              note :: String.t(),
              session :: String.t() | nil,
              opts :: keyword()
            ) :: {:ok, map()} | {:error, term()}

  @doc "Whether a turn runs or waits in the thread `session` now (the encounter's, janus#125): a wake that outlasted its wait runs on."
  @callback succession_working?(resident_id :: String.t(), session :: String.t()) :: boolean()
  # Optional: a port without it answers that nothing runs (janus#125).
  @optional_callbacks succession_working?: 2, succession_wake: 4

  @doc "The implementation `JANUS_BRAIN` names."
  @spec impl() :: module()
  defexport(impl(), span: false, do: Oneiroi.Config.fetch!(:janus, :brain))
end
