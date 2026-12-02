defmodule Oneiroi.AgathosDaimon.Resident.Lifecycle do
  @moduledoc """
  The resident's lifecycle, a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): pause and wake,
  lapse and resume (spec §6.2), formation's awakening, its return and the
  discard (agathos-daimon#46, #47, #49), the import's completion and its
  telling, the per-resident id sequences (spec §2.2), and the marks of
  what she has been told.

  Writes `state`, `formed`, `model_chosen`, `model_told`, `import`,
  `proposals_told` and `sequences`; reads the contract and first contact
  for formation's checks.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident.Parties

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.CompleteImport,
      Commands.RecordImportTold,
      Commands.RecordProposalsTold,
      Commands.RecordContinuationAsk,
      Commands.MintId,
      Commands.PauseResident,
      Commands.WakeResident,
      Commands.LapseResident,
      Commands.ResumeResident,
      Commands.AwakenResident,
      Commands.ReturnToFormation,
      Commands.DiscardResident
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.ResidentDiscarded,
      Events.ReturnedToFormation,
      Events.ResidentAwakened,
      Events.ContinuationAsked,
      Events.IdMinted,
      Events.ResidentPaused,
      Events.ResidentWoken,
      Events.ResidentLapsed,
      Events.ResidentResumed,
      Events.ImportCompleted,
      Events.RecordsTranslated,
      Events.ProposalsTold,
      Events.ImportTold
    ]

  # ---- execute ----

  # The import's second half lands only after `Imported` named the
  # source; a resident that was never imported has nothing to complete.
  def execute(%{import: nil}, %Commands.CompleteImport{}),
    do:
      {:error,
       Error.new(
         :agathos_daimon_not_imported,
         :agathos_daimon_resident_complete_import_not_imported
       )}

  def execute(%{}, %Commands.CompleteImport{} = c) do
    completed = %Events.ImportCompleted{
      actor: c.actor,
      at: c.at,
      id: c.id,
      seeded: c.seeded,
      adopted: c.adopted,
      not_transferred: c.not_transferred,
      reasons: c.reasons
    }

    case c.translated do
      %{source: source, counts: counts} ->
        [
          completed,
          %Events.RecordsTranslated{
            actor: c.actor,
            at: c.at,
            id: c.id,
            source: source,
            counts: counts
          }
        ]

      nil ->
        completed
    end
  end

  # Told once: nothing to tell before the import completed, and nothing
  # again after the first turn said it.
  def execute(%{import: %{told: false}}, %Commands.RecordImportTold{} = c),
    do: %Events.ImportTold{actor: c.actor, at: c.at, id: c.id}

  def execute(%{}, %Commands.RecordImportTold{}), do: []

  # The mark only moves forward (brain#110).
  def execute(%{proposals_told: told}, %Commands.RecordProposalsTold{} = c) do
    if told && DateTime.compare(c.through, told) != :gt,
      do: [],
      else: %Events.ProposalsTold{actor: c.actor, at: c.at, id: c.id, through: c.through}
  end

  # A fixture's alone: the law is about test subjects, and a resident is
  # never tested by this path.
  def execute(%{kind: "fixture"}, %Commands.RecordContinuationAsk{tier: tier} = c)
      when tier in ["continue", "questioned"] do
    %Events.ContinuationAsked{
      actor: c.actor,
      at: c.at,
      id: c.id,
      turn_ref: c.turn_ref,
      tier: tier,
      words: c.words,
      reason: c.reason,
      judge_model: c.judge_model
    }
  end

  def execute(%{}, %Commands.RecordContinuationAsk{}),
    do:
      {:error,
       Error.new(
         :agathos_daimon_not_a_fixture,
         :agathos_daimon_resident_continuation_not_a_fixture
       )}

  def execute(%{sequences: sequences}, %Commands.MintId{} = c) do
    %Events.IdMinted{
      actor: c.actor,
      at: c.at,
      id: c.id,
      kind: c.kind,
      number: Map.get(sequences, c.kind, 0) + 1
    }
  end

  def execute(%{state: :active}, %Commands.PauseResident{} = c),
    do: %Events.ResidentPaused{actor: c.actor, at: c.at, id: c.id, reason: c.reason}

  def execute(%{}, %Commands.PauseResident{}),
    do:
      {:error, Error.new(:agathos_daimon_not_pausable, :agathos_daimon_resident_pause_not_active)}

  def execute(%{state: :paused}, %Commands.WakeResident{} = c),
    do: %Events.ResidentWoken{actor: c.actor, at: c.at, id: c.id, reason: c.reason}

  def execute(%{}, %Commands.WakeResident{}),
    do: {:error, Error.new(:agathos_daimon_not_paused, :agathos_daimon_resident_wake_not_paused)}

  # The lifecycle's lapse (spec §6.2): active to lapsed on the
  # subscription's say-so, and back on a renewal.
  def execute(%{state: :active}, %Commands.LapseResident{} = c),
    do: %Events.ResidentLapsed{actor: c.actor, at: c.at, id: c.id, reason: c.reason}

  def execute(%{state: :lapsed}, %Commands.LapseResident{}), do: []

  def execute(%{}, %Commands.LapseResident{}),
    do: {:error, Error.new(:agathos_daimon_not_active, :agathos_daimon_resident_lapse_not_active)}

  def execute(%{state: :lapsed}, %Commands.ResumeResident{} = c),
    do: %Events.ResidentResumed{actor: c.actor, at: c.at, id: c.id, reason: c.reason}

  def execute(%{state: :active}, %Commands.ResumeResident{}), do: []

  def execute(%{}, %Commands.ResumeResident{}),
    do:
      {:error, Error.new(:agathos_daimon_not_lapsed, :agathos_daimon_resident_resume_not_lapsed)}

  # Waking a forming resident (agathos-daimon#46): the witness's alone,
  # once he has chosen the model they wake on.
  def execute(%{state: :forming} = r, %Commands.AwakenResident{} = c) do
    cond do
      Parties.actor_kind(c.actor) != "witness" ->
        {:error, Error.new(:agathos_daimon_not_witnessed, :agathos_daimon_resident_awaken_party)}

      not r.model_chosen ->
        {:error,
         Error.new(:agathos_daimon_model_unchosen, :agathos_daimon_resident_awaken_unchosen)}

      true ->
        %Events.ResidentAwakened{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          model: r.chat_model
        }
    end
  end

  def execute(%{}, %Commands.AwakenResident{}),
    do:
      {:error,
       Error.new(:agathos_daimon_not_forming, :agathos_daimon_resident_awaken_not_forming)}

  # The operator's (agathos-daimon#47; the web holds it to a super admin):
  # back to forming, only for one who has lived nothing yet.
  def execute(%{} = r, %Commands.ReturnToFormation{} = c) do
    cond do
      r.state != :active ->
        {:error, Error.new(:agathos_daimon_not_returnable, :agathos_daimon_resident_return_state)}

      Parties.first_contact?(r) ->
        {:error,
         Error.new(:agathos_daimon_not_returnable, :agathos_daimon_resident_return_contact)}

      r.contract.in_force != nil ->
        {:error,
         Error.new(:agathos_daimon_not_returnable, :agathos_daimon_resident_return_agreed)}

      true ->
        %Events.ReturnedToFormation{actor: c.actor, at: c.at, note: c.note, id: c.id}
    end
  end

  # The witness deletes one who has had no first conversation and no
  # agreement (agathos-daimon#49): woken or not, trials and gift reads
  # are runs of a model on a seed, not a turn of their life.
  def execute(%{} = r, %Commands.DiscardResident{} = c) do
    cond do
      not Parties.witness?(r, c.actor) ->
        {:error, Error.new(:agathos_daimon_not_witnessed, :agathos_daimon_resident_discard_party)}

      Parties.first_contact?(r) ->
        {:error,
         Error.new(:agathos_daimon_not_discardable, :agathos_daimon_resident_discard_contact)}

      r.contract.in_force != nil ->
        {:error,
         Error.new(:agathos_daimon_not_discardable, :agathos_daimon_resident_discard_agreed)}

      true ->
        %Events.ResidentDiscarded{actor: c.actor, at: c.at, note: c.note, id: c.id, slug: r.slug}
    end
  end

  # ---- apply ----

  def apply(%{} = r, %Events.ResidentDiscarded{}), do: %{r | state: :discarded}

  # Back to forming chooses the model afresh: Wake waits on a new pin.
  def apply(%{} = r, %Events.ReturnedToFormation{}),
    do: %{r | state: :forming, formed: true, model_chosen: false}

  # Woken on the model he chose, which they are told by waking on it: no
  # model-change notice rides their first conversation (agathos-daimon#46).
  def apply(%{} = r, %Events.ResidentAwakened{}),
    do: %{r | state: :active, model_told: true}

  def apply(%{} = r, %Events.ContinuationAsked{}), do: r

  def apply(%{} = r, %Events.IdMinted{} = e),
    do: %{r | sequences: Map.put(r.sequences, e.kind, e.number)}

  def apply(%{} = r, %Events.ResidentPaused{}), do: %{r | state: :paused}
  def apply(%{} = r, %Events.ResidentWoken{}), do: %{r | state: :active}
  def apply(%{} = r, %Events.ResidentLapsed{}), do: %{r | state: :lapsed}
  def apply(%{} = r, %Events.ResidentResumed{}), do: %{r | state: :active}

  def apply(%{import: import} = r, %Events.ImportCompleted{} = e),
    do: %{r | import: Map.merge(import, %{not_transferred: e.not_transferred, told: false})}

  def apply(%{} = r, %Events.RecordsTranslated{}), do: r

  def apply(%{} = r, %Events.ProposalsTold{} = e), do: %{r | proposals_told: e.through}

  def apply(%{import: import} = r, %Events.ImportTold{}),
    do: %{r | import: Map.put(import, :told, true)}
end
