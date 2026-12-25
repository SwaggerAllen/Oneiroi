defmodule Oneiroi.Janus.Cutover do
  @moduledoc """
  The end of a succession (systems/janus/cutover.md): the roll-forward
  her final consent starts and its job, and the fork copy discarded at a
  stop when no nominee ever met her (janus#28), with its job. The
  rehearsal's mix task is the application's.

  Its boundary is nested in Janus's: it reaches the parent's aggregate
  and step registry, and the rites for their transport.
  """

  use Boundary,
    deps: [
      Oneiroi.Janus,
      Oneiroi.Janus.Rites,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.SimaQian
    ],
    exports: [RollForward, Worker, DiscardWorker]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @actor Actor.new(:job, "janus")

  # ---- the fork, discarded (janus#28) ----

  @doc "The discard's unit (`DiscardWorker`): the fork copy gone, and recorded."
  @spec discard(String.t(), pos_integer()) :: :ok | {:error, term()}
  def discard(id, episode) do
    case Scope.resident(id, &Store.latest/0) do
      %{episode: ^episode, met_at: nil, copy_id: copy, fork_discarded_at: nil}
      when is_binary(copy) ->
        discard_copy(id, copy)

      _keep ->
        :ok
    end
  end

  @doc "Discards one fork copy and records it (a rehearsal's scratch copy, or her fork), through the rites' transport."
  @spec discard_copy(String.t(), String.t()) :: :ok | {:error, term()}
  def discard_copy(id, copy) do
    with :ok <- SimaQian.discard_fork(copy) do
      Rites.step_act(id, %Commands.RecordDiscard{
        actor: @actor,
        at: Clock.now(),
        id: id,
        copy_id: copy
      })
    end
  end
end
