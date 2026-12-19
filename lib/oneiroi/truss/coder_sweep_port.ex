defmodule Oneiroi.Truss.CoderSweepPort do
  @moduledoc """
  Runs queue recovery with Truss's keyed wake invalidation while the
  caller holds the resident's slot lock (kumbukumbu#179, truss#12).
  """
  alias Oneiroi.Sunna
  alias Oneiroi.Truss.Wakes

  @spec recover(String.t()) :: :ok | {:error, term()}
  def recover(resident_id),
    do: Sunna.recover_coder_sweeps(resident_id, &Wakes.supersede_coder_wakes/2)
end
