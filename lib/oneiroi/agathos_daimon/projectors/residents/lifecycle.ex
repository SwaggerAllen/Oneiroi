defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Lifecycle do
  @moduledoc """
  The registry row's life, a part of the residents projection
  (`Oneiroi.AgathosDaimon.Projectors.Residents`, agathos-daimon#66): the
  row inserted at creation (a replay's slug suffixed, a fork's state its
  own), formation and its admission, the tombstone that drops every row of
  a discarded resident, pause, wake, lapse and resume, a fork's mark, the
  import's marks, and the told marks.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows

  alias Oneiroi.AgathosDaimon.Store.{
    Adapter,
    Contract,
    GiftRead,
    IdentityFile,
    Resident,
    SelfLetter,
    SelfLetterReceipt,
    SoulEdit,
    SoulLine,
    StateLine,
    SwitchOverride
  }

  @discarded [
    Adapter,
    Contract,
    GiftRead,
    IdentityFile,
    SelfLetter,
    SelfLetterReceipt,
    SoulEdit,
    SoulLine,
    StateLine,
    SwitchOverride
  ]

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  # A succession's fork copy is a fork from its first fold
  # (agathos-daimon#63): its replay carries `fork_of`, and no fold after
  # moves its state, so no tick or wake finds it active between the
  # replay and its `ForkMarked`.
  def fold(multi, %Events.ResidentCreated{} = e, metadata) do
    fork_of = Map.get(metadata, "fork_of")

    Multi.insert(multi, :resident, %Resident{
      id: e.id,
      resident_id: e.id,
      account_id: e.witness_account_id,
      # A succession's cutover puts her own events back under her own id
      # (sima-qian#68): her slug, unsuffixed. An import keeps her slug
      # when it was free here (agathos-daimon#7 as amended by
      # sima-qian#88), decided once at the import and carried on the
      # events; otherwise it is derived.
      slug:
        if(
          Rows.imported?(metadata) and not Rows.cutover?(metadata) and
            not Rows.slug_kept?(metadata),
          do: e.slug <> "-" <> String.slice(e.id, 0, 8),
          else: e.slug
        ),
      name: e.name,
      state: if(fork_of, do: "fork", else: "active"),
      fork_of: fork_of,
      custody: "account:" <> e.witness_account_id,
      created_at: e.at,
      # Created active, she is schedulable from now (agathos-daimon#82); a
      # fork never is.
      schedulable_since: if(fork_of, do: nil, else: e.at)
    })
  end

  def fold(multi, %Events.FixtureDeclared{} = e, _metadata),
    do: Rows.set(multi, e.id, kind: "fixture")

  # Formation (agathos-daimon#46): forming until woken, then the
  # witness's alone until the first agreement is in force.
  def fold(multi, %Events.FormationBegun{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "forming", admission: "forming")

  def fold(multi, %Events.ReturnedToFormation{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "forming", admission: "forming")

  # A tombstone (agathos-daimon#49): every row of theirs goes, the slug is
  # free again, and the event in the log is what remains.
  def fold(multi, %Events.ResidentDiscarded{} = e, _metadata) do
    id = e.id

    @discarded
    |> Enum.reduce(multi, fn schema, multi ->
      Multi.delete_all(
        multi,
        {:discarded, schema},
        from(x in schema, where: x.resident_id == ^id)
      )
    end)
    |> Multi.delete_all(:discarded, from(r in Resident, where: r.id == ^id))
  end

  def fold(multi, %Events.ResidentAwakened{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "active", admission: "witness_only", model_told: true)

  def fold(multi, %Events.ResidentPaused{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "paused")

  def fold(multi, %Events.ResidentWoken{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "active", schedulable_since: e.at)

  def fold(multi, %Events.ResidentLapsed{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "lapsed")

  def fold(multi, %Events.ResidentResumed{} = e, _metadata),
    do: Rows.set(multi, e.id, state: "active", schedulable_since: e.at)

  def fold(multi, %Events.ForkMarked{} = e, _metadata) do
    Multi.update_all(multi, :fork, from(r in Resident, where: r.id == ^e.id),
      set: [state: "fork", fork_of: e.source]
    )
  end

  def fold(multi, %Events.Imported{} = e, _metadata) do
    Rows.set(multi, e.id,
      import_source: e.source,
      import_root: e.root,
      import_attestation: e.attestation
    )
  end

  # Told already until the import completes: a resident rebuilt from
  # records alone has its history and nothing to be oriented to.
  def fold(multi, %Events.ImportCompleted{} = e, _metadata) do
    Rows.set(multi, e.id,
      import_not_transferred: e.not_transferred,
      import_reasons: e.reasons,
      import_told: false,
      schedulable_since: e.at
    )
  end

  def fold(multi, %Events.RecordsTranslated{} = e, _metadata) do
    Rows.set(multi, e.id,
      import_translated: %{"source" => e.source, "counts" => stringify(e.counts)}
    )
  end

  def fold(multi, %Events.ProposalsTold{} = e, _metadata),
    do: Rows.set(multi, e.id, proposals_told_through: e.through)

  def fold(multi, %Events.ImportTold{} = e, _metadata),
    do: Rows.set(multi, e.id, import_told: true)

  def fold(multi, %Events.IdMinted{}, _metadata), do: multi

  # Keys as the codec returns them, whichever way the event arrived.
  defp stringify(counts) when is_map(counts),
    do: Map.new(counts, fn {k, v} -> {to_string(k), v} end)

  defp stringify(_none), do: %{}
end
