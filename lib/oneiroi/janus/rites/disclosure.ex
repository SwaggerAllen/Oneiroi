defmodule Oneiroi.Janus.Rites.Disclosure do
  @moduledoc """
  The disclosure log's entries (janus#22): a serving recorded by
  reference and digest, never content, as the command that records it,
  and the digest it carries. Built here for `Rites` and the steps alike
  (janus#80), since a step may not call the service that calls it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Janus.Commands

  @actor Actor.new(:job, "janus")

  @doc "The command that records `what` served to `party` at `stage`, by `ref` and `digest`."
  @spec serving(String.t(), String.t(), String.t(), String.t(), String.t(), String.t()) ::
          struct()
  def serving(id, party, stage, what, ref, digest),
    do: %Commands.RecordServing{
      actor: @actor,
      at: Clock.now(),
      id: id,
      party: party,
      stage: stage,
      what: what,
      ref: ref,
      digest: digest
    }

  @doc "A text's digest, as the log records it."
  @spec digest(String.t()) :: String.t()
  def digest(text), do: "sha256:" <> (:crypto.hash(:sha256, text) |> Base.encode16(case: :lower))
end
