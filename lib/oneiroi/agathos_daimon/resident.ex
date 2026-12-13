defmodule Oneiroi.AgathosDaimon.Resident do
  @moduledoc """
  The resident aggregate on `resident-<id>`. Pure (conventions §6): no
  clock, no randomness, no ids but the ones its own counters mint.

  The counters are the per-resident id sequences (spec §2.2): one per
  kind, held in state, so an event that mints a citeable id carries it
  and a replay reproduces every number. Two residents cannot interleave
  because each holds its own.

  One stream and one state, its clauses split by concern
  (agathos-daimon#65): this module holds the state, the stream's birth
  (creation, import, a fork's mark, a succession) and the gate every
  other command passes (a discarded or absent resident refuses it), then
  hands each command to the part that decides it and each event to the
  part that folds it:

  - `Resident.Lifecycle`: pause, wake, lapse, resume, formation's
    awakening, return and discard, the import's completion and telling,
    the id sequences and the told marks;
  - `Resident.Runtime`: the model pin, the adapters, the timezone;
  - `Resident.Contract`: the dyad contract and the switches' safety;
  - `Resident.Transfer`: custody, its transfer and the export wall;
  - `Resident.Files`: the identity files, their proposals, first
    contact and a gift's read;
  - `Resident.Soul`: the soul lines and their annotation;
  - `Resident.Letters`: the letters to the next self and the state store;
  - `Resident.Records`: the export, backup and remote bookkeeping.

  Each part names what it handles (`handles/0`, `folds/0`), and
  `Resident.Parties` is what they share. The parts read the state as a
  map and never name this module, so the edges run one way.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident.Contract
  alias Oneiroi.AgathosDaimon.Resident.Files
  alias Oneiroi.AgathosDaimon.Resident.Letters
  alias Oneiroi.AgathosDaimon.Resident.Lifecycle
  alias Oneiroi.AgathosDaimon.Resident.Parties
  alias Oneiroi.AgathosDaimon.Resident.Records
  alias Oneiroi.AgathosDaimon.Resident.Runtime
  alias Oneiroi.AgathosDaimon.Resident.Soul
  alias Oneiroi.AgathosDaimon.Resident.Transfer

  defstruct [
    :id,
    :name,
    :slug,
    :witness_account_id,
    :custody,
    :export_wall,
    :import,
    :remote,
    kind: "resident",
    state: :absent,
    sequences: %{},
    exported_through: 0,
    # The witness's proposals told her through this instant (brain#110).
    proposals_told: nil,
    # What the backup remote's host last said it is (sima-qian#65).
    remote_check: nil,
    last_backup: nil,
    files: %{},
    # Identity files she has taken out of her prefix (agathos-daimon#50).
    retired: MapSet.new(),
    # The live soul lines in the file's order, `{number, text}`: what a
    # write of `SOUL.md` is diffed against (spec §6.17, P39).
    soul: [],
    first_contact: nil,
    proposals: %{},
    chat_model: nil,
    model_told: true,
    adapters: %{},
    # Her coders' roles as her witness set them (sunna#218), nil while
    # derived; and each limited secondary, since when.
    coders: nil,
    coder_limits: %{},
    timezone: "Etc/UTC",
    contract: %{version: 0, in_force: nil, open: nil},
    # Formation (agathos-daimon#46): whether the creation flow made them,
    # and whether the witness has chosen a chat model since.
    formed: false,
    model_chosen: false,
    custody_proposal: nil,
    # The letters to the next self (spec §12, P41): number => :undelivered | :delivered.
    letters: %{},
    # The letters the export has carried (sima-qian#3), by number.
    exported_letters: MapSet.new(),
    # The keys of the state store's lines (agathos-daimon#32).
    state_keys: MapSet.new()
  ]

  @type t :: %__MODULE__{}

  # The parts, in no order that matters: each command and each event
  # belongs to exactly one (`test/oneiroi/agathos_daimon/resident_parts_test.exs`).
  @parts [Lifecycle, Runtime, Contract, Transfer, Files, Soul, Letters, Records]

  @doc "The parts the aggregate's clauses are split into (agathos-daimon#65)."
  @spec parts() :: [module()]
  def parts, do: @parts

  @doc "The roles an adapter takes (spec §8)."
  @spec roles() :: [String.t()]
  def roles, do: Runtime.roles()

  @doc "The identity files a witness may write."
  @spec files() :: [String.t()]
  def files, do: Files.files()

  @doc "The kinds a read's note takes (agathos-daimon#40)."
  @spec note_kinds() :: [String.t()]
  def note_kinds, do: Files.note_kinds()

  @doc "Whether the resident has had first contact; before it the files are given, after it proposed."
  @spec first_contact?(t()) :: boolean()
  def first_contact?(%__MODULE__{} = r), do: Parties.first_contact?(r)

  # ---- execute: the stream's birth ----

  def execute(%__MODULE__{state: :absent}, %Commands.CreateResident{} = c) do
    created = %Events.ResidentCreated{
      actor: c.actor,
      at: c.at,
      id: c.id,
      name: c.name,
      slug: c.slug,
      witness_account_id: c.witness_account_id
    }

    case c.kind || "resident" do
      "resident" ->
        if c.forming == true,
          do: [created, %Events.FormationBegun{actor: c.actor, at: c.at, id: c.id}],
          else: created

      "fixture" ->
        [created, %Events.FixtureDeclared{actor: c.actor, at: c.at, id: c.id}]

      _other ->
        {:error,
         Error.new(:agathos_daimon_kind_invalid, :agathos_daimon_resident_create_kind_invalid,
           kind: c.kind
         )}
    end
  end

  def execute(%__MODULE__{id: id}, %Commands.CreateResident{}),
    do:
      {:error,
       Error.new(:agathos_daimon_resident_exists, :agathos_daimon_resident_create_exists, id: id)}

  # An import writes the source's own events first; this command lands
  # after them on a stream that already holds a resident.
  def execute(%__MODULE__{state: s}, %Commands.ImportResident{} = c) when s != :absent do
    %Events.Imported{
      actor: c.actor,
      at: c.at,
      id: c.id,
      source: c.source,
      attestation: c.attestation,
      root: c.root,
      sequence: c.sequence
    }
  end

  # A fork copy is marked once, after its replay (agathos-daimon#63).
  def execute(%__MODULE__{state: :fork}, %Commands.MarkFork{}), do: []

  def execute(%__MODULE__{state: s}, %Commands.MarkFork{} = c) when s != :absent do
    %Events.ForkMarked{
      actor: c.actor,
      at: c.at,
      id: c.id,
      source: c.source,
      sequence: c.sequence,
      commit: c.commit,
      note: c.note
    }
  end

  def execute(%__MODULE__{state: s}, %Commands.RecordSuccession{} = c) when s != :absent,
    do: %Events.SuccessionRecorded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      episode: c.episode,
      model: c.model,
      note: c.note
    }

  # ---- execute: the gate ----

  # Deleted before a first turn (agathos-daimon#49): nothing reaches them.
  def execute(%__MODULE__{state: :discarded}, %command{}),
    do:
      {:error,
       Error.new(:agathos_daimon_discarded, :agathos_daimon_resident_discarded, command: command)}

  def execute(%__MODULE__{state: :absent}, %command{}),
    do:
      {:error,
       Error.new(:agathos_daimon_no_such_resident, :agathos_daimon_resident_absent,
         command: command
       )}

  # ---- execute: the parts ----

  def execute(%__MODULE__{} = r, %command{} = c), do: part!(command, :handles).execute(r, c)

  # ---- apply: the stream's birth ----

  def apply(%__MODULE__{} = r, %Events.ResidentCreated{} = e) do
    %{
      r
      | id: e.id,
        name: e.name,
        slug: e.slug,
        witness_account_id: e.witness_account_id,
        custody: {:account, e.witness_account_id},
        state: :active
    }
  end

  def apply(%__MODULE__{} = r, %Events.FixtureDeclared{}), do: %{r | kind: "fixture"}

  def apply(%__MODULE__{} = r, %Events.FormationBegun{}), do: %{r | state: :forming, formed: true}

  def apply(%__MODULE__{} = r, %Events.ForkMarked{}), do: %{r | state: :fork}
  def apply(%__MODULE__{} = r, %Events.SuccessionRecorded{}), do: r

  def apply(%__MODULE__{} = r, %Events.Imported{} = e),
    do: %{r | import: %{source: e.source, attestation: e.attestation, root: e.root, told: true}}

  # ---- apply: the parts ----

  def apply(%__MODULE__{} = r, %event{} = e), do: part!(event, :folds).apply(r, e)

  # The part that handles a command or folds an event. None is a command
  # or an event the stream does not know, as a missing clause was before.
  defp part!(module, list) do
    case Enum.find(@parts, &(module in Kernel.apply(&1, list, []))) do
      nil -> raise ArgumentError, "no part of the resident aggregate takes #{inspect(module)}"
      part -> part
    end
  end
end
