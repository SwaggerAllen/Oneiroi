# The memory aggregate's rows (`memory-<resident_id>`): bookmarks and
# their proposals, tags and taggings, revisions, house letters, and the
# labels derived for her records.

defmodule Oneiroi.Kumbukumbu.MemoryStore.Bookmark do
  @moduledoc "A moment with a span (spec §6.3): the resident's line and summary, the anchor turn, the pin and the weight."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_bookmark" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:session_key, :string)
    field(:anchor_ref, :string)
    field(:anchor_at, :utc_datetime_usec)
    field(:turns_back, :integer, default: 1)
    field(:line, :string)
    field(:summary, :string)
    field(:added_by_kind, :string)
    field(:added_by_id, :string)
    field(:added_by_model, :string)
    field(:proposed_by_kind, :string)
    field(:proposed_by_id, :string)
    field(:pinned_by_kind, :string)
    field(:pinned_by_id, :string)
    field(:pinned_at, :utc_datetime_usec)
    field(:pin_evidences, :integer)
    field(:register, :string)
    field(:authored_citations, {:array, :map})
    field(:weight, :float, default: 1.0)
    # The timeline's weight (kumbukumbu#51), hers.
    field(:importance, :integer, default: 0)
    field(:status, :string)
    field(:weighed_at, :utc_datetime_usec)
    field(:last_indexed_at, :utc_datetime_usec)
    field(:last_recalled_at, :utc_datetime_usec)
    field(:created_at, :utc_datetime_usec)
    field(:tags, {:array, :string}, virtual: true, default: [])
    # Set on the witness's reads alone (kumbukumbu#62): the bookmark
    # was made in a private session she has not shared, and its words
    # are withheld.
    field(:private, :boolean, virtual: true, default: false)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.BookmarkProposal do
  @moduledoc "The witness's proposed bookmark, open until the resident accepts or declines it."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_bookmark_proposal" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:ref, :string, primary_key: true)
    field(:session_key, :string)
    field(:anchor_ref, :string)
    field(:line, :string)
    field(:note, :string)
    field(:state, :string, default: "open")
    field(:proposed_by_kind, :string)
    field(:proposed_by_id, :string)
    field(:decided_note, :string)
    field(:bookmark_number, :integer)
    field(:proposed_at, :utc_datetime_usec)
    field(:decided_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.Tag do
  @moduledoc "One tag of the closed set: proposed, active or retired."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_tag" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:slug, :string, primary_key: true)
    field(:state, :string)
    field(:proposed_by_kind, :string)
    field(:proposed_by_id, :string)
    field(:note, :string)
    field(:created_at, :utc_datetime_usec)
    field(:decided_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.Tagging do
  @moduledoc "A tag on a target of any record kind (spec §6.3)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_tagging" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:tag, :string, primary_key: true)
    field(:target_kind, :string, primary_key: true)
    field(:target_id, :string, primary_key: true)
    field(:applied_by_kind, :string)
    field(:applied_by_id, :string)
    field(:applied_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.Revision do
  @moduledoc "A correction to memory (F13): who made it, why, to what, and whether it holds, is proposed or was declined."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_revision" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:target_kind, :string)
    field(:target_id, :string)
    field(:kind, :string)
    field(:text, :string)
    field(:note, :string)
    field(:state, :string)
    field(:by_kind, :string)
    field(:by_id, :string)
    field(:at, :utc_datetime_usec)
    field(:decided_at, :utc_datetime_usec)
    field(:decision_note, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.HouseLetter do
  @moduledoc "A letter between conversations of the resident (kumbukumbu#44), and which conversations have read it."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_house_letter" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:from_name, :string)
    field(:from_session, :string)
    field(:to_name, :string)
    field(:to_session, :string)
    field(:in_reply_to, :integer)
    field(:text, :string)
    field(:keepsake, :string)
    field(:link, :map)
    # The writing turn and its labels (kumbukumbu#84); nil before.
    field(:turn_ref, :string)
    field(:labels, {:array, :map})
    # Sealed to its parties (kumbukumbu#93): a letter between residents
    # unless sent open; `parties` its two residents, nil on the dyad's.
    field(:sealed, :boolean, default: false)
    field(:parties, {:array, :string})
    # Wakes nobody (kumbukumbu#98): a forward's receipt.
    field(:quiet, :boolean, default: false)
    field(:by_kind, :string)
    field(:sent_at, :utc_datetime_usec)
    field(:read_by, {:array, :string}, default: [])
    # The work runs' keys that read it (kumbukumbu#137): a letter to a run
    # is read for its key alone.
    field(:read_sessions, {:array, :string}, default: [])
    field(:read_at, :utc_datetime_usec)
    # The work run it came from, or the ended run it was meant for
    # (kumbukumbu#136, #138); nil on every other letter.
    field(:run, :map)
    field(:meant_for, :map)
    # The answer one of the four senders wrote (kumbukumbu#140):
    # `%{"kind", "number", "path"}`, recorded at write; nil on every other
    # letter. On a notice (kumbukumbu#141), the number of the late answer
    # it reports.
    field(:answer, :map)
    field(:notice_of, :integer)
    # The step a letter is for (kumbukumbu#169), `%{"household", "task",
    # "act"}`; its `to_session` is its effective key, the latest routing
    # (`LetterRouted`) else the key it was sent to.
    field(:step, :map)
    field(:routed_at, :utc_datetime_usec)
    # The notice that reported this letter as a late answer
    # (kumbukumbu#142), read from the notices when the letters are read.
    field(:noticed_as, :integer, virtual: true)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.DerivedLabel do
  @moduledoc "A record's labels derived again from what it came from (kumbukumbu#101): preferred over the copy kept at write time."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_derived_label" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:record_id, :string, primary_key: true)
    field(:labels, {:array, :map})
    field(:edges, {:array, :map})
    field(:derived_at, :utc_datetime_usec)
    # Set when she classified the record herself (kumbukumbu#110): the
    # labels pass leaves the row alone from then on.
    field(:classified_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.RecordProposal do
  @moduledoc "The witness's classification proposal on one of her records, waiting on her answer (kumbukumbu#135)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_record_proposal" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:record_id, :string, primary_key: true)
    field(:person, :string)
    field(:domain, :string)
    field(:note, :string)
    field(:proposed_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
