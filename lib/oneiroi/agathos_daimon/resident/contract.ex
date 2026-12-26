defmodule Oneiroi.AgathosDaimon.Resident.Contract do
  @moduledoc """
  The dyad contract (spec §6.12), a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): a version
  proposed by one party and agreed or declined by the other, renewed by
  either, a switch moved toward safety by either alone
  (agathos-daimon#38), and the terms' shape, the domains' disclosure
  policies among them (agathos-daimon#53).

  Writes `contract`; reads the parties.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident.Parties
  alias Oneiroi.AgathosDaimon.Switches

  # The contract's closed terms are the switch registry's keys
  # (`Oneiroi.AgathosDaimon.Switches`, agathos-daimon#34), read at run
  # time so the aggregate takes no compile-time edge on the catalogue.
  @prose_limit 4_000

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.ProposeContract,
      Commands.MoveSwitchToSafety,
      Commands.AgreeContract,
      Commands.DeclineContract,
      Commands.RenewContract
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.DyadContractProposed,
      Events.DyadContractAgreed,
      Events.DyadContractDeclined,
      Events.DyadContractRenewed,
      Events.SwitchMovedToSafety
    ]

  # ---- execute ----

  def execute(%{contract: contract} = r, %Commands.ProposeContract{} = c) do
    cond do
      not Parties.party?(r, c.actor) ->
        {:error,
         Error.new(
           :agathos_daimon_not_a_party,
           :agathos_daimon_resident_propose_contract_not_a_party
         )}

      not terms_ok?(c.terms) ->
        {:error,
         Error.new(
           :agathos_daimon_terms_invalid,
           :agathos_daimon_resident_propose_contract_terms_invalid
         )}

      not prose_ok?(c.prose) ->
        {:error,
         Error.new(
           :agathos_daimon_prose_invalid,
           :agathos_daimon_resident_propose_contract_prose_invalid
         )}

      true ->
        contract_proposed(
          %{c | terms: Switches.draft(c.terms, contract.in_force)},
          contract.version + 1
        )
    end
  end

  # Toward safety, either party alone (agathos-daimon#38): the switch's
  # declared safe value, never the other way.
  def execute(%{} = r, %Commands.MoveSwitchToSafety{} = c) do
    cond do
      not Parties.party?(r, c.actor) ->
        {:error,
         Error.new(:agathos_daimon_not_a_party, :agathos_daimon_resident_switch_safe_not_a_party)}

      Switches.mutual_only?(c.key) ->
        {:error, Error.new(:agathos_daimon_mutual_only, :agathos_daimon_resident_mutual_switch)}

      is_nil(Switches.safe(c.key)) ->
        {:error,
         Error.new(:agathos_daimon_terms_invalid, :agathos_daimon_resident_switch_safe_unknown)}

      true ->
        %Events.SwitchMovedToSafety{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          key: c.key,
          value: Switches.safe(c.key)
        }
    end
  end

  def execute(%{} = r, %Commands.AgreeContract{} = c) do
    with :ok <- decidable(r, c) do
      %Events.DyadContractAgreed{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        version: c.version
      }
    end
  end

  def execute(%{} = r, %Commands.DeclineContract{} = c) do
    with :ok <- decidable(r, c) do
      %Events.DyadContractDeclined{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        version: c.version
      }
    end
  end

  # Renewal is either party's, of the version in force and no other
  # (spec §6.12, P5): a version proposed and not yet agreed is answered,
  # not renewed, and a replaced one is history.
  def execute(%{contract: %{in_force: in_force}} = r, %Commands.RenewContract{} = c) do
    cond do
      not Parties.party?(r, c.actor) ->
        {:error,
         Error.new(
           :agathos_daimon_not_a_party,
           :agathos_daimon_resident_renew_contract_not_a_party
         )}

      is_nil(in_force) or in_force.version != c.version ->
        {:error,
         Error.new(
           :agathos_daimon_not_in_force,
           :agathos_daimon_resident_renew_contract_not_in_force
         )}

      true ->
        %Events.DyadContractRenewed{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          version: c.version
        }
    end
  end

  # ---- apply ----

  def apply(%{contract: contract} = r, %Events.DyadContractProposed{} = e) do
    open = %{version: e.version, by: e.actor.kind, terms: e.terms, prose: e.prose}
    %{r | contract: %{contract | version: e.version, open: open}}
  end

  def apply(
        %{contract: %{open: %{version: v} = open} = contract} = r,
        %Events.DyadContractAgreed{version: v}
      ),
      do: %{r | contract: %{contract | in_force: Map.delete(open, :by), open: nil}}

  def apply(
        %{contract: %{open: %{version: v}} = contract} = r,
        %Events.DyadContractDeclined{version: v}
      ),
      do: %{r | contract: %{contract | open: nil}}

  def apply(%{} = r, %Events.DyadContractAgreed{}), do: r
  def apply(%{} = r, %Events.SwitchMovedToSafety{}), do: r
  def apply(%{} = r, %Events.DyadContractDeclined{}), do: r
  # The renewal's date is the row's; the aggregate keeps no instants.
  def apply(%{} = r, %Events.DyadContractRenewed{}), do: r

  # ---- helpers ----

  defp contract_proposed(c, version) do
    %Events.DyadContractProposed{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      version: version,
      terms: c.terms,
      prose: c.prose
    }
  end

  # A proposal is decided by the other party of the dyad, never its
  # proposer, and only while it is the open one.
  defp decidable(%{contract: %{open: open}} = r, c) do
    cond do
      not Parties.party?(r, c.actor) ->
        {:error,
         Error.new(
           :agathos_daimon_not_a_party,
           :agathos_daimon_resident_decide_contract_not_a_party
         )}

      is_nil(open) or open.version != c.version ->
        {:error,
         Error.new(
           :agathos_daimon_no_such_version,
           :agathos_daimon_resident_decide_contract_no_such_version,
           version: c.version
         )}

      open.by == c.actor.kind ->
        {:error,
         Error.new(
           :agathos_daimon_own_proposal,
           :agathos_daimon_resident_decide_contract_own_proposal
         )}

      true ->
        :ok
    end
  end

  defp terms_ok?(terms) when is_map(terms) do
    keys = Switches.keys()

    Enum.all?(terms, fn
      # Domain walls are retired (agathos-daimon#58, superseding #45): an
      # empty list is read as none, as older terms carry it; any wall is
      # refused.
      {"domain_walls", walls} -> walls == []
      # The domains' disclosure policies (agathos-daimon#76): the
      # catalogue and its filters, set in the dyad's contract.
      {"domain_policies", policies} -> policies_ok?(policies)
      {k, v} -> is_binary(k) and k in keys and is_boolean(v)
    end)
  end

  defp terms_ok?(_terms), do: false

  @slug ~r/\A[a-z][a-z0-9-]{1,31}\z/
  @person ~r/\A(account|resident):[0-9a-fA-F-]{36}\z/

  @policies 100
  # Who a write reaches (agathos-daimon#76, kumbukumbu/domains#13): no
  # `dyad` and no `conversation` (nothing inside the dyad is decided), no
  # `thread` (too short-lived to hold a grant) and no `export` (her whole
  # record, from which nothing is kept).
  @audience_kinds ~w(person household workspace correspondent publication processor researcher)

  defp policies_ok?(policies) when is_list(policies) and length(policies) <= @policies,
    do: Enum.all?(policies, &policy_ok?/1)

  defp policies_ok?(_policies), do: false

  # One domain of one person (or the common room, "*" and "common-room"),
  # its default, and the audiences allowed and denied by name.
  defp policy_ok?(%{"domain" => %{"person" => p, "domain" => d}} = policy) do
    domain? = (person?(p) and slug?(d)) or (p == "*" and d == "common-room")

    domain? and policy["default"] in ["allow", "deny"] and
      description_ok?(Map.get(policy, "description")) and
      audiences_ok?(Map.get(policy, "allow", [])) and audiences_ok?(Map.get(policy, "deny", []))
  end

  defp policy_ok?(_policy), do: false

  # What a domain covers, in a line or two (agathos-daimon#62): what a
  # tag is decided by when a slug alone is not enough.
  @description_limit 300
  defp description_ok?(nil), do: true

  defp description_ok?(d),
    do: is_binary(d) and String.length(d) <= @description_limit

  defp audiences_ok?(list) when is_list(list) and length(list) <= @policies,
    do: Enum.all?(list, &audience_ok?/1)

  defp audiences_ok?(_list), do: false

  defp audience_ok?(%{"kind" => k, "id" => id}),
    do: k in @audience_kinds and is_binary(id) and id != "" and String.length(id) <= 200

  defp audience_ok?(_audience), do: false

  defp person?(p), do: is_binary(p) and Regex.match?(@person, p)
  defp slug?(d), do: is_binary(d) and Regex.match?(@slug, d)

  defp prose_ok?(prose), do: is_binary(prose) and String.length(prose) <= @prose_limit
end
