defmodule Oneiroi.Brain.Plugins.PrivateRecall do
  @moduledoc """
  Agreement v6 has no exception. Only a local fixture may exercise the
  protected delivery contract. Live turns and previews have no entry here.
  """
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.ProtectedRecall

  def deliver(actor, %{mode: :local_fixture, envelope: :protected} = ctx, agreement, load) do
    if actor.kind == :resident and actor.id == ctx.resident_id do
      limits = CommonRecall.limits()

      budget = %{
        lines: Config.fetch!(:brain, :resident_private_memory_lines),
        tokens: min(ctx.remaining, Config.fetch!(:brain, :resident_private_memory_tokens))
      }

      ProtectedRecall.local(actor, ctx, agreement, load, %{limits | ranked: budget})
    else
      :unavailable
    end
  end

  def deliver(_, _, _, _), do: :unavailable
end
