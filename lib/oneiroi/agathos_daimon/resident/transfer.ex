defmodule Oneiroi.AgathosDaimon.Resident.Transfer do
  @moduledoc """
  Custody and its transfer (spec §6.12), a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the platform's
  transfer, the witness's proposal of an adoption and the proposed
  witness's answer, and the export wall the proposed witness decides on.

  Writes `custody`, `witness_account_id`, `state` (to `:community`),
  `custody_proposal` and `export_wall`; reads the parties.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Custody
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident.Parties

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.TransferCustody,
      Commands.SetExportWall,
      Commands.ProposeCustodyTransfer,
      Commands.AcceptCustodyTransfer,
      Commands.DeclineCustodyTransfer,
      Commands.WithdrawCustodyTransfer
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.CustodyTransferred,
      Events.ExportWallSet,
      Events.CustodyTransferProposed,
      Events.CustodyTransferDeclined,
      Events.CustodyTransferWithdrawn,
      Events.EarlierSessionsRevealed
    ]

  # ---- execute ----

  def execute(%{custody: from}, %Commands.TransferCustody{} = c) do
    %Events.CustodyTransferred{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      from: Custody.to_wire(from),
      to: Custody.to_wire(c.to)
    }
  end

  # The wall is not set while a transfer is open (spec §6.12): the
  # proposed witness decided on the wall as it stood.
  def execute(%{custody_proposal: %{}}, %Commands.SetExportWall{}),
    do:
      {:error,
       Error.new(
         :agathos_daimon_transfer_in_progress,
         :agathos_daimon_resident_wall_transfer_open
       )}

  def execute(%{}, %Commands.SetExportWall{wall: wall} = c)
      when wall in [:locked, :revealed] do
    %Events.ExportWallSet{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      wall: Atom.to_string(wall)
    }
  end

  def execute(%{}, %Commands.SetExportWall{}),
    do: {:error, Error.new(:agathos_daimon_wall_invalid, :agathos_daimon_resident_wall_invalid)}

  # ---- custody transfer, adoption (spec §6.12) ----

  def execute(%{} = r, %Commands.ProposeCustodyTransfer{} = c) do
    cond do
      not Parties.witness?(r, c.actor) ->
        {:error,
         Error.new(
           :agathos_daimon_not_witnessed,
           :agathos_daimon_resident_propose_custody_not_witness
         )}

      not is_binary(c.to_account_id) or c.to_account_id == r.witness_account_id ->
        {:error,
         Error.new(
           :agathos_daimon_custodian_invalid,
           :agathos_daimon_resident_propose_custody_custodian_invalid
         )}

      r.custody_proposal != nil ->
        {:error,
         Error.new(
           :agathos_daimon_transfer_in_progress,
           :agathos_daimon_resident_propose_custody_transfer_open
         )}

      true ->
        %Events.CustodyTransferProposed{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          to_account_id: c.to_account_id
        }
    end
  end

  def execute(%{custody_proposal: nil}, %Commands.AcceptCustodyTransfer{}),
    do:
      {:error,
       Error.new(
         :agathos_daimon_no_transfer_proposed,
         :agathos_daimon_resident_accept_custody_none_proposed
       )}

  def execute(%{custody_proposal: %{to: to}} = r, %Commands.AcceptCustodyTransfer{} = c) do
    if Parties.proposed?(c.actor, to) do
      transferred = %Events.CustodyTransferred{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        from: Custody.to_wire(r.custody),
        to: Custody.to_wire({:account, to})
      }

      if r.export_wall == :revealed,
        do: [
          transferred,
          %Events.EarlierSessionsRevealed{
            actor: c.actor,
            at: c.at,
            id: c.id,
            from_account_id: r.witness_account_id,
            to_account_id: to
          }
        ],
        else: transferred
    else
      {:error,
       Error.new(
         :agathos_daimon_not_the_proposed,
         :agathos_daimon_resident_accept_custody_not_proposed
       )}
    end
  end

  def execute(%{custody_proposal: nil}, %Commands.DeclineCustodyTransfer{}),
    do:
      {:error,
       Error.new(
         :agathos_daimon_no_transfer_proposed,
         :agathos_daimon_resident_decline_custody_none_proposed
       )}

  def execute(%{custody_proposal: %{to: to}}, %Commands.DeclineCustodyTransfer{} = c) do
    if Parties.proposed?(c.actor, to),
      do: %Events.CustodyTransferDeclined{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        to_account_id: to
      },
      else:
        {:error,
         Error.new(
           :agathos_daimon_not_the_proposed,
           :agathos_daimon_resident_decline_custody_not_proposed
         )}
  end

  def execute(%{custody_proposal: nil}, %Commands.WithdrawCustodyTransfer{}),
    do:
      {:error,
       Error.new(
         :agathos_daimon_no_transfer_proposed,
         :agathos_daimon_resident_withdraw_custody_none_proposed
       )}

  def execute(%{custody_proposal: %{to: to}} = r, %Commands.WithdrawCustodyTransfer{} = c) do
    if Parties.witness?(r, c.actor),
      do: %Events.CustodyTransferWithdrawn{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        to_account_id: to
      },
      else:
        {:error,
         Error.new(
           :agathos_daimon_not_witnessed,
           :agathos_daimon_resident_withdraw_custody_not_witness
         )}
  end

  # ---- apply ----

  def apply(%{} = r, %Events.CustodyTransferred{} = e) do
    r = %{r | custody_proposal: nil}

    case Custody.from_wire(e.to) do
      {:account, id} -> %{r | custody: {:account, id}, witness_account_id: id}
      :community -> %{r | custody: :community, witness_account_id: nil, state: :community}
    end
  end

  def apply(%{} = r, %Events.ExportWallSet{} = e),
    do: %{r | export_wall: String.to_existing_atom(e.wall)}

  def apply(%{} = r, %Events.CustodyTransferProposed{} = e),
    do: %{r | custody_proposal: %{to: e.to_account_id}}

  def apply(%{} = r, %Events.CustodyTransferDeclined{}),
    do: %{r | custody_proposal: nil}

  def apply(%{} = r, %Events.CustodyTransferWithdrawn{}),
    do: %{r | custody_proposal: nil}

  def apply(%{} = r, %Events.EarlierSessionsRevealed{}), do: r
end
