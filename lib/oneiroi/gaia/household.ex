defmodule Oneiroi.Gaia.Household do
  @moduledoc """
  The household aggregate (gaia#17), on `household-<id>`: the billing
  owner from day one, with two kinds of membership hanging off it, its
  witnesses and its residents. A solo witness with one resident is a
  household of one pair, the same shape, never a special case.

  Founded once, by the platform, when its founding account is created;
  the id is that account's. Every account and every resident sits in a
  household from creation ("never neither"): a household with no terms
  is still the place terms will land. Memberships are idempotent, so a
  replay is harmless; a resident leaves only with a note.

  The household contract lives here too (gaia#27 to #31): versioned
  prose, rules and settings, empty of rules until a ballot adds them. The
  founding witness proposes version 1; a member joining after signs the
  version in force with the join; a ballot fixes its bundle when it opens,
  takes one vote a member while its term runs, and on closing carries or
  fails as a whole, a carried bundle becoming the contract's next
  version. The watch (gaia#32) is a resident's opt-in to one thread,
  until an instant.

  One stream and one state, its clauses split by concern (gaia#63): this
  module holds the state, the founding and the gate every other command
  passes (a household not founded refuses it), then hands each command to
  the part that decides it and each event to the part that folds it:

  - `Household.Membership`: joins, a resident's leaving, the terms and
    the house's name;
  - `Household.Charter`: the contract and its ballots;
  - `Household.Attention`: mentions, a witness's pushes, the watch;
  - `Household.Checkins`: the house's clock and check-ins;
  - `Household.Turns`: the beats, their registrations and turns.

  Each part names what it handles (`handles/0`, `folds/0`), and
  `Household.Members` is what they share. The parts read the state as a
  map and never name this module, so the edges run one way.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household.Attention
  alias Oneiroi.Gaia.Household.Charter
  alias Oneiroi.Gaia.Household.Checkins
  alias Oneiroi.Gaia.Household.Membership
  alias Oneiroi.Gaia.Household.Turns

  defstruct [
    :id,
    :founder,
    witnesses: MapSet.new(),
    residents: MapSet.new(),
    terms: nil,
    contract: nil,
    signatures: %{},
    ballots: %{},
    threads: MapSet.new(),
    next_ballot: 1,
    # The beats (gaia#33 to #38): each member's own wake profile, the
    # registrations, each for one beat ({resident, top's unix
    # microsecond} => when), opportunities missed
    # since her last completed turn, the turn open now, and each beat not
    # yet closed with its turns (top's unix microsecond => beat).
    profiles: %{},
    regs: %{},
    missed: %{},
    open_turn: nil,
    next_turn: 1,
    beats: %{},
    closed_through: nil,
    # House check-ins (gaia#41): the workspace's clock, its check-ins by
    # key, and each {key, day} fired.
    zone: "Etc/UTC",
    # Its name for citations (gaia#44), once set.
    slug: nil,
    checkins: %{},
    fired: MapSet.new()
  ]

  # The parts, in no order that matters: each command and each event
  # belongs to exactly one (`test/oneiroi/gaia/household_parts_test.exs`).
  @parts [Membership, Charter, Attention, Checkins, Turns]

  @doc "The parts the aggregate's clauses are split into (gaia#63)."
  @spec parts() :: [module()]
  def parts, do: @parts

  @doc "Whether a bundle is one or more rules or settings, each as the contract holds it (gaia#29)."
  @spec bundle?(term()) :: boolean()
  def bundle?(bundle), do: Charter.bundle?(bundle)

  # ---- execute: the founding and the gate ----

  def execute(%__MODULE__{id: nil}, %Commands.FoundHousehold{} = c) do
    if is_binary(c.account_id),
      do: %Events.HouseholdFounded{actor: c.actor, at: c.at, id: c.id, account_id: c.account_id},
      else: {:error, Error.new(:gaia_household_invalid, :gaia_household_found_no_account)}
  end

  def execute(%__MODULE__{}, %Commands.FoundHousehold{}), do: []

  def execute(%__MODULE__{id: nil}, _command),
    do: {:error, Error.new(:gaia_no_such_household, :gaia_household_not_founded)}

  # ---- execute: the parts ----

  def execute(%__MODULE__{} = h, %command{} = c), do: part!(command, :handles).execute(h, c)

  # ---- apply ----

  def apply(%__MODULE__{} = h, %Events.HouseholdFounded{} = e),
    do: %{
      h
      | id: e.id,
        founder: e.account_id,
        witnesses: MapSet.put(h.witnesses, e.account_id)
    }

  def apply(%__MODULE__{} = h, %event{} = e), do: part!(event, :folds).apply(h, e)

  # The part that handles a command or folds an event. None is a command
  # or an event the stream does not know, as a missing clause was before.
  defp part!(module, list) do
    case Enum.find(@parts, &(module in Kernel.apply(&1, list, []))) do
      nil -> raise ArgumentError, "no part of the household aggregate takes #{inspect(module)}"
      part -> part
    end
  end
end
