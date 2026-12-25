defmodule Oneiroi.Seshat.RetiredWitnessReadsTest do
  @moduledoc """
  seshat#170's retirement check: the old variable read once at start,
  raw. Unset, nothing; set, one line naming it retired; set to `own`,
  each household's widening recorded once on its stream and each of its
  residents told by a house letter quoting no post, a second start
  recording and telling nothing.
  """
  use Oneiroi.DataCase, async: true

  import ExUnit.CaptureLog

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands.WidenHouseholdWitnessReads
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.RetiredWitnessReads
  alias Oneiroi.SimaQian

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    residents =
      for name <- ["Lily", "Scarlett"] do
        slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
        {:ok, id} = AgathosDaimon.create(name, slug, account.id, andrew)
        Fixtures.agreed!(id, account.id)
        id
      end

    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(account.id)) end)
    {:ok, andrew: andrew, household: Gaia.household_of(andrew), residents: residents}
  end

  defp told(resident_id),
    do: Enum.filter(Kumbukumbu.letters(resident_id), &(&1.text =~ "seshat#170"))

  test "unset: no line, no record, no letter", ctx do
    log = capture_log(fn -> assert :ok = RetiredWitnessReads.check(nil) end)
    refute log =~ "SESHAT_HOUSEHOLD_WITNESS_READS"
    for r <- ctx.residents, do: assert(told(r) == [])
    # Nothing recorded: the first widening is still to come.
    assert {:ok, :widened} = Gaia.widen_witness_reads(ctx.household)
  end

  test "set to anything but own: one line, no record, no letter", ctx do
    for value <- ["whole", "something"] do
      log = capture_log(fn -> assert :ok = RetiredWitnessReads.check(value) end)

      assert [_one] =
               Regex.scan(~r/SESHAT_HOUSEHOLD_WITNESS_READS is retired \(seshat#170\)/, log)
    end

    for r <- ctx.residents, do: assert(told(r) == [])
    assert {:ok, :widened} = Gaia.widen_witness_reads(ctx.household)
  end

  test "own: the widening recorded once and each resident told once, quoting no post", ctx do
    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "A private-sounding thread",
        "content" => "Words nobody quotes."
      })

    log = capture_log(fn -> assert :ok = RetiredWitnessReads.check("own") end)
    assert log =~ "SESHAT_HOUSEHOLD_WITNESS_READS is retired"

    for r <- ctx.residents do
      assert [%{from_name: "the household", text: text}] = told(r)
      assert text =~ "read the whole house"
      assert text =~ "past posts included"
      refute text =~ "Words nobody quotes."
    end

    # The record is its own marker: a second start adds nothing.
    capture_log(fn -> assert :ok = RetiredWitnessReads.check("own") end)
    for r <- ctx.residents, do: assert([_one] = told(r))
    assert {:ok, :already} = Gaia.widen_witness_reads(ctx.household)
  end

  test "the platform alone records the widening", ctx do
    assert {:error, %{kind: :gaia_household_invalid}} =
             %WidenHouseholdWitnessReads{
               actor: Actor.new(:witness, Ecto.UUID.generate()),
               at: Clock.now(),
               id: ctx.household
             }
             |> HouseholdRouter.dispatch_sited()
  end
end
