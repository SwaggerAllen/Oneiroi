defmodule Oneiroi.Gaia.Household.Membership do
  @moduledoc """
  The household's memberships and terms (gaia#17), a part of the
  household aggregate (`Oneiroi.Gaia.Household`, gaia#63): witnesses and
  residents joining, idempotently and signing the version in force with
  the join; a resident leaving with a note; the subscription terms
  granted; the house's name for citations, a witness's, once
  (gaia#44); and, once, the widening of its witnesses' reads when the
  retired `own` setting is found at a start (seshat#170).

  Writes `witnesses`, `residents`, `signatures` (with a join), `terms`,
  `slug` and `reads_widened`.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household.Members

  @plan_limit 60
  @slug ~r/\A[a-z][a-z0-9-]{1,39}\z/

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.JoinHouseholdWitness,
      Commands.JoinHouseholdResident,
      Commands.LeaveHouseholdResident,
      Commands.GrantHouseholdTerms,
      Commands.NameHousehold,
      Commands.WidenHouseholdWitnessReads
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.HouseholdWitnessJoined,
      Events.HouseholdResidentJoined,
      Events.HouseholdResidentLeft,
      Events.HouseholdTermsGranted,
      Events.HouseholdNamed,
      Events.HouseholdWitnessReadsWidened
    ]

  # ---- execute ----

  def execute(%{witnesses: w} = h, %Commands.JoinHouseholdWitness{} = c) do
    if MapSet.member?(w, c.account_id),
      do: [],
      else: %Events.HouseholdWitnessJoined{
        actor: c.actor,
        at: c.at,
        id: c.id,
        account_id: c.account_id,
        signed_version: Members.in_force(h)
      }
  end

  def execute(%{residents: r} = h, %Commands.JoinHouseholdResident{} = c) do
    if MapSet.member?(r, c.resident_id),
      do: [],
      else: %Events.HouseholdResidentJoined{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        signed_version: Members.in_force(h)
      }
  end

  def execute(%{residents: r}, %Commands.LeaveHouseholdResident{} = c) do
    if MapSet.member?(r, c.resident_id),
      do: %Events.HouseholdResidentLeft{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        note: c.note
      },
      else: []
  end

  def execute(%{}, %Commands.GrantHouseholdTerms{} = c) do
    if terms_ok?(c),
      do: %Events.HouseholdTermsGranted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        plan: c.plan,
        price_nanos: c.price_nanos,
        terms_until: c.terms_until,
        source: c.source,
        note: c.note
      },
      else: {:error, Error.new(:gaia_household_invalid, :gaia_household_terms_invalid)}
  end

  # ---- the house's name (gaia#44): a witness's, once ----

  def execute(%{} = h, %Commands.NameHousehold{} = c) do
    cond do
      not match?({"witness", _}, Members.member(h, c.actor)) ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_name_not_witness)}

      not (is_binary(c.slug) and Regex.match?(@slug, c.slug)) ->
        {:error, Error.new(:gaia_household_name_invalid, :gaia_household_name_shape)}

      h.slug == c.slug ->
        []

      not is_nil(h.slug) ->
        {:error, Error.new(:gaia_household_named, :gaia_household_name_set, slug: h.slug)}

      true ->
        %Events.HouseholdNamed{actor: c.actor, at: c.at, id: c.id, slug: c.slug}
    end
  end

  # ---- the retired `own` reads (seshat#170): the platform's, once ----

  def execute(%{}, %Commands.WidenHouseholdWitnessReads{actor: %{kind: k}})
      when k != :platform,
      do: {:error, Error.new(:gaia_household_invalid, :gaia_household_widen_not_platform)}

  def execute(%{reads_widened: true}, %Commands.WidenHouseholdWitnessReads{}), do: []

  def execute(%{}, %Commands.WidenHouseholdWitnessReads{} = c),
    do: %Events.HouseholdWitnessReadsWidened{
      actor: c.actor,
      at: c.at,
      id: c.id,
      from: "own",
      to: "whole",
      decision: "seshat#170"
    }

  # ---- apply ----

  def apply(%{} = h, %Events.HouseholdWitnessJoined{} = e),
    do:
      Members.signed(
        %{h | witnesses: MapSet.put(h.witnesses, e.account_id)},
        {"witness", e.account_id},
        e.signed_version
      )

  def apply(%{} = h, %Events.HouseholdResidentJoined{} = e),
    do:
      Members.signed(
        %{h | residents: MapSet.put(h.residents, e.resident_id)},
        {"resident", e.resident_id},
        e.signed_version
      )

  def apply(%{} = h, %Events.HouseholdResidentLeft{} = e),
    do: %{h | residents: MapSet.delete(h.residents, e.resident_id)}

  def apply(%{} = h, %Events.HouseholdTermsGranted{} = e),
    do: %{h | terms: {e.plan, e.price_nanos, e.terms_until}}

  def apply(%{} = h, %Events.HouseholdNamed{} = e), do: %{h | slug: e.slug}

  def apply(%{} = h, %Events.HouseholdWitnessReadsWidened{}), do: %{h | reads_widened: true}

  defp terms_ok?(c) do
    is_binary(c.plan) and String.trim(c.plan) != "" and String.length(c.plan) <= @plan_limit and
      is_integer(c.price_nanos) and c.price_nanos >= 0 and match?(%DateTime{}, c.terms_until) and
      is_binary(c.source) and is_binary(c.note) and String.trim(c.note) != ""
  end
end
