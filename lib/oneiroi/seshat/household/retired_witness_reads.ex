defmodule Oneiroi.Seshat.Household.RetiredWitnessReads do
  @moduledoc """
  The retired `SESHAT_HOUSEHOLD_WITNESS_READS` (seshat#170, retiring
  seshat#64): reading a house is all or nothing, and no `config/0`
  declares the setting any more. This is the one place it is still read,
  once at application start after the event store is up, from the raw
  environment and never through `config/0`.

  Set to any value, it logs one line naming the setting retired; unset,
  nothing. Set to `own`, each household records, as the platform, that
  its witnesses' reads widened from `own` to whole, and each of its
  residents gets a house letter in her chat saying so, quoting no post.
  A household whose stream already holds that record gets neither again:
  the record is its own marker. A succession's workspace records
  nothing, since it was to be read whole already (seshat#114).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu

  @variable "SESHAT_HOUSEHOLD_WITNESS_READS"
  @actor Actor.new(:job, "household_reads")

  @letter "Your house's witnesses now read the whole house: the witnesses of other " <>
            "residents read every thread, reply, document and react, past posts included " <>
            "(seshat#170). The setting that let a witness read only what it or a resident " <>
            "it witnesses took part in is retired. Nothing else changes: who may post, " <>
            "reply and vote stands as before."

  @doc "The check run at start: reads the raw environment once (seshat#170)."
  @spec boot() :: :ok
  def boot, do: check(System.get_env(@variable))

  @doc false
  # The check for one value of the variable: nil is unset.
  @spec check(String.t() | nil) :: :ok
  def check(nil), do: :ok

  def check(value) do
    Logger.warning(
      "#{@variable} is retired (seshat#170): every member reads a house whole; the value is ignored"
    )

    if value == "own", do: Enum.each(Gaia.household_ids(), &widen/1)
    :ok
  end

  # One household: the record, and the letters only when it is new.
  defp widen(household_id) do
    case Gaia.widen_witness_reads(household_id) do
      {:ok, :widened} ->
        for %{kind: "resident", id: resident_id} <- Gaia.household_members(household_id),
            do:
              Kumbukumbu.send_letter(
                resident_id,
                nil,
                %{to: "Oneiroi chat", text: @letter},
                @actor
              )

        :ok

      {:ok, :already} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "seshat: the widening of household #{household_id}'s witness reads was not recorded",
          Oneiroi.Error.metadata(reason)
        )
    end
  end
end
