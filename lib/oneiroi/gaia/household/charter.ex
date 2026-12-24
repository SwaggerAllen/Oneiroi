defmodule Oneiroi.Gaia.Household.Charter do
  @moduledoc """
  The household contract and its ballots (gaia#27 to #31), a part of the
  household aggregate (`Oneiroi.Gaia.Household`, gaia#63): versioned
  prose, rules and settings, empty of rules until a ballot adds them. The
  founding witness proposes version 1, with its own bundle held to a
  ballot's checks (gaia#50); a member signs the version in force; a
  ballot fixes its bundle when it opens, takes one vote a member while
  its term runs, and on closing carries or fails as a whole, a carried
  bundle becoming the contract's next version, and unanimity waiving the term (gaia#54).
  Both the waiver and majority use eligible members before applying the
  bundle. Witnesses participate unconditionally without residents (gaia#79).

  Writes `contract`, `signatures`, `ballots`, `threads` and
  `next_ballot`; reads the members and the founder.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.HouseDomains
  alias Oneiroi.Gaia.Household.Members
  alias Oneiroi.Gaia.HouseSettings

  @prose_max 20_000
  @bundle_max 20
  @rule_max 2_000
  @setting_key ~r/\A[a-z][a-z0-9_]{0,63}\z/
  @value_max 500
  # A term is set by its proposer, in days, with no platform default
  # (gaia#29); the bound only keeps the instant a date.
  @term_days_max 3_650

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.ProposeHouseholdContract,
      Commands.SignHouseholdContract,
      Commands.OpenHouseholdBallot,
      Commands.VoteHouseholdBallot,
      Commands.CloseHouseholdBallot
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.HouseholdContractProposed,
      Events.HouseholdContractSigned,
      Events.HouseholdBallotOpened,
      Events.HouseholdBallotVoted,
      Events.HouseholdBallotClosed,
      Events.HouseholdContractAmended
    ]

  # ---- the contract (gaia#27, #28) ----

  def execute(%{} = h, %Commands.ProposeHouseholdContract{} = c) do
    cond do
      not founder?(h, c.actor) ->
        {:error, Error.new(:gaia_not_the_founder, :gaia_household_contract_not_founder)}

      h.contract != nil ->
        {:error, Error.new(:gaia_household_contract_invalid, :gaia_household_contract_exists)}

      not prose?(c.prose) ->
        {:error, Error.new(:gaia_household_contract_invalid, :gaia_household_contract_prose)}

      true ->
        with {:ok, bundle} <- fixed_bundle(h, c.bundle, :founding) do
          founding(h, c, bundle)
        end
    end
  end

  def execute(%{} = h, %Commands.SignHouseholdContract{} = c) do
    member = Members.member(h, c.actor)

    cond do
      is_nil(member) ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_sign_not_member)}

      is_nil(h.contract) or c.version != h.contract.version ->
        {:error, Error.new(:gaia_household_contract_invalid, :gaia_household_sign_not_in_force)}

      Map.get(h.signatures, member) == c.version ->
        []

      true ->
        {kind, id} = member

        %Events.HouseholdContractSigned{
          actor: c.actor,
          at: c.at,
          id: c.id,
          member_kind: kind,
          member_id: id,
          version: c.version
        }
    end
  end

  # ---- ballots (gaia#29 to #31) ----

  def execute(%{} = h, %Commands.OpenHouseholdBallot{} = c) do
    cond do
      is_nil(Members.member(h, c.actor)) ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_ballot_not_member)}

      barred?(h, c.actor, :witnesses_post) ->
        {:error, Error.new(:gaia_witnesses_post_off, :gaia_household_open_witnesses_post)}

      is_nil(h.contract) ->
        {:error, Error.new(:gaia_ballot_invalid, :gaia_household_ballot_no_contract)}

      # A thread holds one ballot, its bundle fixed when it opened: a
      # second opening on it is a change to the bundle, and is refused.
      MapSet.member?(h.threads, c.thread) ->
        {:error, Error.new(:gaia_ballot_fixed, :gaia_household_ballot_thread_taken)}

      not (is_integer(c.term_days) and c.term_days >= 1 and c.term_days <= @term_days_max) ->
        {:error, Error.new(:gaia_ballot_invalid, :gaia_household_ballot_term)}

      true ->
        with {:ok, bundle} <- fixed_bundle(h, c.bundle, :ballot) do
          %Events.HouseholdBallotOpened{
            actor: c.actor,
            at: c.at,
            id: c.id,
            ballot: h.next_ballot,
            thread: c.thread,
            bundle: bundle,
            term_days: c.term_days,
            closes_at: DateTime.add(c.at, c.term_days * 86_400, :second),
            note: c.note
          }
        end
    end
  end

  def execute(%{} = h, %Commands.VoteHouseholdBallot{} = c) do
    member = Members.member(h, c.actor)
    ballot = Map.get(h.ballots, c.ballot)

    cond do
      is_nil(member) ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_vote_not_member)}

      barred?(h, c.actor, :witnesses_vote) ->
        {:error, Error.new(:gaia_witnesses_vote_off, :gaia_household_vote_witnesses_vote)}

      is_nil(ballot) ->
        {:error, Error.new(:gaia_no_such_ballot, :gaia_household_vote_no_ballot)}

      ballot.closed or DateTime.compare(c.at, ballot.closes_at) != :lt ->
        {:error, Error.new(:gaia_ballot_closed, :gaia_household_vote_closed)}

      c.vote not in ["yes", "no"] ->
        {:error, Error.new(:gaia_ballot_invalid, :gaia_household_vote_word)}

      Map.has_key?(ballot.votes, member) ->
        {:error, Error.new(:gaia_ballot_voted, :gaia_household_vote_twice)}

      true ->
        {kind, id} = member

        %Events.HouseholdBallotVoted{
          actor: c.actor,
          at: c.at,
          id: c.id,
          ballot: c.ballot,
          member_kind: kind,
          member_id: id,
          vote: c.vote
        }
    end
  end

  def execute(%{} = h, %Commands.CloseHouseholdBallot{} = c) do
    case Map.get(h.ballots, c.ballot) do
      nil ->
        {:error, Error.new(:gaia_no_such_ballot, :gaia_household_close_no_ballot)}

      %{closed: true} ->
        []

      ballot ->
        # A ballot every eligible member has carried closes at once, its term
        # waived (gaia#54); anything less waits for the term.
        if DateTime.compare(c.at, ballot.closes_at) == :lt and not unanimous?(h, ballot),
          do: {:error, Error.new(:gaia_ballot_open, :gaia_household_close_term_runs)},
          else: close(h, c, ballot)
    end
  end

  # ---- apply ----

  def apply(%{} = h, %Events.HouseholdContractProposed{} = e),
    do: %{
      h
      | contract: %{
          version: e.version,
          prose: e.prose,
          rules: e.rules || [],
          settings: Members.stringly(e.settings || %{})
        }
    }

  def apply(%{} = h, %Events.HouseholdContractSigned{} = e),
    do: Members.signed(h, {e.member_kind, e.member_id}, e.version)

  def apply(%{} = h, %Events.HouseholdBallotOpened{} = e),
    do: %{
      h
      | next_ballot: e.ballot + 1,
        threads: MapSet.put(h.threads, e.thread),
        ballots:
          Map.put(h.ballots, e.ballot, %{
            bundle: Enum.map(e.bundle || [], &Members.stringly/1),
            closes_at: e.closes_at,
            votes: %{},
            closed: false
          })
    }

  def apply(%{} = h, %Events.HouseholdBallotVoted{} = e),
    do: %{
      h
      | ballots:
          Map.update!(h.ballots, e.ballot, fn b ->
            %{b | votes: Map.put(b.votes, {e.member_kind, e.member_id}, e.vote)}
          end)
    }

  def apply(%{} = h, %Events.HouseholdBallotClosed{} = e),
    do: %{h | ballots: Map.update!(h.ballots, e.ballot, &%{&1 | closed: true})}

  def apply(%{} = h, %Events.HouseholdContractAmended{} = e),
    do: %{
      h
      | contract: %{
          version: e.version,
          prose: e.prose,
          rules: e.rules,
          settings: Members.stringly(e.settings || %{})
        }
    }

  # ---- helpers ----

  @doc "Whether a bundle is one or more rules or settings, each as the contract holds it (gaia#29)."
  @spec bundle?(term()) :: boolean()
  def bundle?(bundle) when is_list(bundle) and bundle != [] and length(bundle) <= @bundle_max,
    do: Enum.all?(bundle, &item?/1)

  def bundle?(_other), do: false

  defp item?(%{"rule" => rule} = item) when map_size(item) == 1,
    do: is_binary(rule) and String.trim(rule) != "" and String.length(rule) <= @rule_max

  defp item?(%{"setting" => "house_domains", "value" => value} = item) do
    map_size(item) == 2 and is_binary(value) and byte_size(value) <= @prose_max and
      not is_nil(HouseDomains.decode(value))
  end

  defp item?(%{"setting" => key, "value" => value} = item) when map_size(item) == 2,
    do: is_binary(key) and Regex.match?(@setting_key, key) and value?(value)

  defp item?(_other), do: false

  defp value?(v) when is_boolean(v) or is_integer(v), do: true
  defp value?(v) when is_binary(v), do: String.length(v) <= @value_max
  defp value?(_other), do: false

  defp barred?(h, %{kind: :witness}, setting), do: not Map.fetch!(HouseSettings.shape(h), setting)
  defp barred?(_h, _actor, _setting), do: false

  defp founder?(h, actor), do: match?(%{kind: :witness}, actor) and actor.id == h.founder

  defp prose?(p), do: is_binary(p) and String.trim(p) != "" and String.length(p) <= @prose_max

  defp founding(h, c, bundle) do
    [
      %Events.HouseholdContractProposed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        version: 1,
        prose: c.prose,
        rules: for(%{"rule" => r} <- bundle, do: r),
        settings: settings_of(bundle),
        note: c.note
      },
      # Proposing is the founder's signature.
      %Events.HouseholdContractSigned{
        actor: c.actor,
        at: c.at,
        id: c.id,
        member_kind: "witness",
        member_id: h.founder,
        version: 1
      }
    ]
  end

  # Validate before adding consequences. Never amend a bundle during replay.
  defp fixed_bundle(_h, empty, :founding) when empty in [nil, []], do: {:ok, []}

  defp fixed_bundle(h, bundle, origin) do
    cond do
      not bundle?(bundle) or
          (origin == :founding and Map.has_key?(settings_of(bundle), "house_domains")) ->
        {:error, Error.new(:gaia_ballot_invalid, :gaia_household_ballot_bundle)}

      key = invalid_setting(bundle) ->
        {:error,
         Error.new(:gaia_house_settings_invalid, :gaia_household_ballot_settings, setting: key)}

      key = repeated_setting(bundle) ->
        {:error,
         Error.new(:gaia_ballot_setting_repeated, :gaia_household_ballot_duplicate, setting: key)}

      true ->
        participation_bundle(stored_settings(h), bundle, origin)
    end
  end

  # Merge the stored values, even when the no-resident floor is active.
  defp stored_settings(h), do: Map.merge(HouseSettings.defaults(), Members.settings(h))

  defp unchanged?(%{"setting" => key, "value" => value}, stored), do: stored[key] == value
  defp unchanged?(%{"rule" => _}, _stored), do: false

  # Respect explicit values when adding consequences so a request to
  # leave posting on alongside read off is refused even if posting is on.
  defp participation_bundle(stored, bundle, origin) do
    changes = settings_of(bundle)

    additions =
      if changes["witnesses_read"] == false do
        for key <- ~w(witnesses_post witnesses_vote),
            stored[key] != false,
            not Map.has_key?(changes, key),
            do: %{"setting" => key, "value" => false}
      else
        []
      end

    fixed = Enum.reject(bundle, &unchanged?(&1, stored)) ++ additions

    cond do
      inconsistent?(stored, fixed) ->
        {:error, Error.new(:gaia_witnesses_read_required, :gaia_household_bundle_witnesses_read)}

      origin == :ballot and fixed == [] ->
        {:error, Error.new(:gaia_ballot_no_changes, :gaia_household_ballot_no_changes)}

      length(fixed) > @bundle_max ->
        {:error, Error.new(:gaia_ballot_invalid, :gaia_household_fixed_bundle_size)}

      true ->
        {:ok, fixed}
    end
  end

  defp inconsistent?(stored, bundle) do
    merged = Map.merge(stored, settings_of(bundle))

    merged["witnesses_read"] == false and
      (merged["witnesses_post"] != false or merged["witnesses_vote"] != false)
  end

  defp settings_of(bundle),
    do: for(%{"setting" => k, "value" => v} <- bundle, into: %{}, do: {k, v})

  # A ballot may change the house's settings, never leave it without a
  # way to talk (gaia#69): each setting in its bounds, `conversation`
  # sheet or round_robin, a retired `beats` refused.
  defp invalid_setting(bundle) do
    Enum.find_value(bundle, fn
      %{"setting" => k, "value" => v} -> unless HouseSettings.setting_ok?(k, v), do: k
      _rule -> nil
    end)
  end

  defp repeated_setting(bundle) do
    keys = for %{"setting" => k} <- bundle, do: k
    List.first(keys -- Enum.uniq(keys))
  end

  # Before the amendment, only those eligible now count for either
  # unanimity or a majority. Earlier votes remain in the record (gaia#79).
  defp electorate(h) do
    if HouseSettings.shape(h).witnesses_vote,
      do: Members.members(h),
      else: Enum.map(h.residents, &{"resident", &1})
  end

  defp unanimous?(h, ballot) do
    members = electorate(h)
    members != [] and Enum.all?(members, &(Map.get(ballot.votes, &1) == "yes"))
  end

  defp close(h, c, ballot) do
    closed = close_event(h, c, c.ballot, ballot, nil)

    if closed.passed do
      amended = amendment(h, c, ballot)
      updated = __MODULE__.apply(h, amended)
      [closed, amended | invalidated_ballots(updated, c)]
    else
      closed
    end
  end

  # A carry can overtake another vote, never rewrite its fixed bundle (gaia#31).
  defp invalidated_ballots(h, c) do
    stored = stored_settings(h)

    for {number, %{closed: false} = ballot} <- h.ballots,
        number != c.ballot,
        reason = invalid_reason(stored, ballot.bundle),
        do: close_event(h, c, number, ballot, reason)
  end

  defp invalid_reason(stored, bundle) do
    cond do
      inconsistent?(stored, bundle) ->
        "the bundle is no longer consistent with witnesses_read"

      item = Enum.find(bundle, &unchanged?(&1, stored)) ->
        "#{item["setting"]} no longer changes anything"

      true ->
        nil
    end
  end

  defp close_event(h, c, number, ballot, reason) do
    members = MapSet.new(electorate(h))
    counted = Map.filter(ballot.votes, fn {m, _vote} -> MapSet.member?(members, m) end)
    yes = Enum.count(counted, fn {_m, v} -> v == "yes" end)
    no = Enum.count(counted, fn {_m, v} -> v == "no" end)
    size = MapSet.size(members)
    passed = is_nil(reason) and yes * 2 > size

    note =
      if reason do
        "Closed as failed after ballot ##{c.ballot} carried. This ballot is no longer valid because #{reason}."
      else
        close_note(passed, yes, no, size, DateTime.compare(c.at, ballot.closes_at) == :lt)
      end

    %Events.HouseholdBallotClosed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      ballot: number,
      passed: passed,
      yes: yes,
      no: no,
      members: size,
      note: note <> electorate_note(h, passed)
    }
  end

  defp electorate_note(h, passed) do
    cond do
      passed and Enum.empty?(h.residents) ->
        " These witness settings bind nobody until a resident joins."

      not HouseSettings.shape(h).witnesses_vote ->
        " Witnesses were not in the electorate."

      true ->
        ""
    end
  end

  defp close_note(true, yes, _no, size, true),
    do:
      "Carried unanimously, #{yes} yes of #{size} members, before its term ended: the rest of the term waived."

  defp close_note(passed, yes, no, size, _early),
    do:
      "#{if passed, do: "Carried", else: "Failed"}: #{yes} yes and #{no} no of #{size} members, #{size - yes - no} not voting."

  defp amendment(h, c, ballot) do
    rules = for %{"rule" => rule} <- ballot.bundle, do: rule
    settings = settings_of(ballot.bundle)

    %Events.HouseholdContractAmended{
      actor: c.actor,
      at: c.at,
      id: c.id,
      version: h.contract.version + 1,
      ballot: c.ballot,
      prose: h.contract.prose,
      rules: h.contract.rules ++ rules,
      settings: Map.merge(h.contract.settings, settings),
      bundle: ballot.bundle,
      note: "Ballot ##{c.ballot} carried; its bundle is version #{h.contract.version + 1}."
    }
  end
end
