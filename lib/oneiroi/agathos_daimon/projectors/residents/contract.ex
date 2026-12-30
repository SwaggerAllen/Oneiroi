defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Contract do
  @moduledoc """
  The dyad contract's rows (spec §6.12), a part of the residents
  projection (`Oneiroi.AgathosDaimon.Projectors.Residents`,
  agathos-daimon#66): each version proposed, superseded, agreed,
  declined or renewed; the first agreement opening a formed resident to
  the house (agathos-daimon#46); and the switches moved toward safety,
  standing over a version proposed before them (agathos-daimon#38).
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows
  alias Oneiroi.AgathosDaimon.Store

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  # A new proposal supersedes the open one, whoever made it: one open
  # version at a time, and the newest is it.
  def fold(multi, %Events.DyadContractProposed{} = e, _metadata) do
    multi
    |> Multi.update_all(
      :superseded,
      from(c in Store.Contract, where: c.resident_id == ^e.id and c.state == "proposed"),
      set: [state: "superseded", decided_at: e.at]
    )
    |> Multi.insert(
      :contract,
      %Store.Contract{
        resident_id: e.id,
        version: e.version,
        proposed_by_kind: Rows.actor_field(e.actor, :kind),
        terms: e.terms,
        prose: e.prose,
        note: e.note,
        proposed_at: e.at,
        state: "proposed"
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :version]
    )
  end

  def fold(multi, %Events.DyadContractAgreed{} = e, _metadata) do
    multi
    # The first agreement opens a resident formed through the creation
    # flow to the rest of the house (agathos-daimon#46).
    |> Multi.update_all(
      :admission,
      from(r in Store.Resident, where: r.id == ^e.id and r.admission == "witness_only"),
      # Her free time is owed from it (agathos-daimon#91).
      set: [admission: "open", schedulable_since: e.at]
    )
    |> Multi.update_all(
      :previous,
      from(c in Store.Contract, where: c.resident_id == ^e.id and c.state == "agreed"),
      set: [state: "replaced"]
    )
    |> decide_contract(e, "agreed")
    |> Multi.run(:row, fn repo, _changes -> agreed_row(repo, e) end)
  end

  def fold(multi, %Events.SwitchMovedToSafety{} = e, _metadata) do
    multi
    |> Multi.insert(
      :override,
      %Store.SwitchOverride{
        resident_id: e.id,
        key: e.key,
        value: e.value,
        set_by: Rows.actor_field(e.actor, :kind),
        note: e.note,
        set_at: e.at
      },
      on_conflict: {:replace, [:value, :set_by, :note, :set_at]},
      conflict_target: [:resident_id, :key]
    )
    |> then(fn m ->
      if e.key == "solo_sessions_private",
        do:
          Multi.update_all(m, :solo, from(r in Store.Resident, where: r.id == ^e.id),
            set: [solo_sessions_private: e.value]
          ),
        else: m
    end)
  end

  def fold(multi, %Events.DyadContractDeclined{} = e, _metadata),
    do: decide_contract(multi, e, "declined")

  def fold(multi, %Events.DyadContractRenewed{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:renewed, e.version},
      from(c in Store.Contract, where: c.resident_id == ^e.id and c.version == ^e.version),
      set: [renewed_at: e.at, renewal_note: e.note]
    )
  end

  # The agreed version's row on the registry: its number, and the solo
  # sessions' switch as the version or a later move toward safety says.
  defp agreed_row(repo, e) do
    terms =
      repo.one(
        from(c in Store.Contract,
          where: c.resident_id == ^e.id and c.version == ^e.version,
          select: c.terms
        )
      ) ||
        %{}

    # A move toward safety made after this version was proposed stands
    # over it (agathos-daimon#38); one made before, the version absorbs.
    proposed_at =
      repo.one(
        from(c in Store.Contract,
          where: c.resident_id == ^e.id and c.version == ^e.version,
          select: c.proposed_at
        )
      )

    if proposed_at,
      do:
        repo.delete_all(
          from(o in Store.SwitchOverride,
            where: o.resident_id == ^e.id and o.set_at < ^proposed_at
          )
        )

    solo =
      repo.one(
        from(o in Store.SwitchOverride,
          where: o.resident_id == ^e.id and o.key == "solo_sessions_private",
          select: o.value
        )
      )

    {:ok,
     repo.update_all(from(r in Store.Resident, where: r.id == ^e.id),
       set: [
         contract_version: e.version,
         solo_sessions_private:
           if(is_nil(solo),
             do: Map.get(terms, "solo_sessions_private", false) == true,
             else: solo
           )
       ]
     )}
  end

  defp decide_contract(multi, e, state) do
    Multi.update_all(
      multi,
      {:contract, state},
      from(c in Store.Contract, where: c.resident_id == ^e.id and c.version == ^e.version),
      set: [
        state: state,
        decided_at: e.at,
        decided_by_kind: Rows.actor_field(e.actor, :kind),
        decision_note: e.note
      ]
    )
  end
end
