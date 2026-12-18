defmodule Oneiroi.Brain.PrivateRecall do
  @moduledoc """
  Agreement v6 has no exception. Only a local fixture may exercise the
  protected delivery contract. Live turns and previews have no entry here.
  """
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.ProtectedRecall

  def deliver(actor, %{mode: :local_fixture, envelope: :protected} = ctx, agreement, load) do
    if Config.fetch!(:brain, :resident_private_memory_enabled) and effective?(agreement) and
         actor.kind == :resident and actor.id == ctx.resident_id do
      limits = CommonRecall.limits()

      budget = %{
        lines: Config.fetch!(:brain, :resident_private_memory_lines),
        tokens: min(ctx.remaining, Config.fetch!(:brain, :resident_private_memory_tokens))
      }

      ProtectedRecall.local(actor, ctx, load.(), %{limits | ranked: budget})
    else
      :unavailable
    end
  end

  def deliver(_, _, _, _), do: :unavailable

  defp effective?(%{
         version: v,
         proposed_by: :witness,
         agreed_by: :resident,
         state: :in_force,
         full_preview_exception: :resident_private_recall
       })
       when is_integer(v) and v > 6, do: true

  defp effective?(_), do: false
end
