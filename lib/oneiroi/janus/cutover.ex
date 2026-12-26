defmodule Oneiroi.Janus.Cutover do
  @moduledoc """
  The end of a succession (systems/janus/cutover.md): the roll-forward
  her final consent starts and its job, and the fork copy discarded at a
  stop when no nominee ever met her (janus#28), with its job. The
  rehearsal's mix task is the application's.

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. Its workers are enqueued by name.
  """
  use Oneiroi.Subsystem, system: :janus, slug: :cutover

  use Boundary,
    deps: [
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Rites,
      Oneiroi.Janus.Steps,
      Oneiroi.Janus.Store,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.SimaQian
    ],
    exports: []

  alias Oneiroi.Janus.Cutover.Discard
  alias Oneiroi.Janus.Cutover.Errors

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "The step this subsystem declares (janus#75), for the steps registry (apsu#93)."
  @spec own_steps() :: [{atom(), module()}]
  def own_steps, do: [cutover: Oneiroi.Janus.Cutover.Steps.Cutover]

  @doc "The discard's unit (`DiscardWorker`): the fork copy gone, and recorded."
  @spec discard(String.t(), pos_integer()) :: :ok | {:error, term()}
  defexport(discard(id, episode), do: Discard.discard(id, episode))

  @doc "Discards one fork copy and records it (a rehearsal's scratch copy, or her fork), through the rites' transport."
  @spec discard_copy(String.t(), String.t()) :: :ok | {:error, term()}
  defexport(discard_copy(id, copy), do: Discard.discard_copy(id, copy))
end
