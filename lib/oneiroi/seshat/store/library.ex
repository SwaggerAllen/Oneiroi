# The library aggregate's rows (`library-<resident_id>`) and what the
# index derives from its files: documents, their moves, versions and
# leases, the chunks, references and index runs, and discussions.

defmodule Oneiroi.Seshat.Store.Document do
  @moduledoc "A registered document: its kind from its path, its provenance, and what the index last read of it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_document" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:kind, :string)
    field(:origin, :string)
    field(:title, :string)
    field(:status, :string)
    field(:hash, :string)
    field(:bytes, :integer)
    # Its author's classification (seshat#102); nil until classified.
    field(:class_person, :string)
    field(:class_domain, :string)
    field(:classified_at, :utc_datetime_usec)
    # The witness's proposal waiting on her (seshat#103); nil when none.
    field(:proposed_person, :string)
    field(:proposed_domain, :string)
    field(:proposed_note, :string)
    field(:proposed_at, :utc_datetime_usec)
    field(:versions, :integer, default: 0)
    field(:embedded_with, :string)
    field(:chunks, :integer, default: 0)
    field(:indexed_at, :utc_datetime_usec)
    field(:missing_at, :utc_datetime_usec)
    field(:registered_at, :utc_datetime_usec)
    field(:written_at, :utc_datetime_usec)
    field(:written_by_kind, :string)
    field(:published_url, :string)
    field(:published_at, :utc_datetime_usec)
    field(:source_repo, :string)
    field(:source_commit, :string)
    field(:source_path, :string)
    field(:source_blob, :string)
    field(:note, :string)
    field(:noted_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.DocumentMove do
  @moduledoc "Where a document moved from and to (seshat#39): a citation of the old path follows it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_document_move" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:from_path, :string, primary_key: true)
    field(:to_path, :string)
    field(:moved_at, :utc_datetime_usec)
    field(:moved_by_kind, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.DocumentVersion do
  @moduledoc "One recorded version of a path (seshat#54): the act, its hash, who and when, and the writer's note."
  use Ecto.Schema
  @primary_key false
  schema "seshat_document_version" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:event_number, :integer, primary_key: true)
    field(:act, :string)
    field(:hash, :string)
    field(:bytes, :integer)
    field(:actor_kind, :string)
    field(:actor_id, :string)
    field(:note, :string)
    field(:at, :utc_datetime_usec)
    # The writing turn and its ledger (seshat#100), on a written version.
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:ledger, {:array, :map})
    field(:composed_for, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Lease do
  @moduledoc "The witness's edit lease on a path (seshat#55): coordination state, never an event."
  use Ecto.Schema
  @primary_key false
  schema "seshat_lease" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:holder_id, :binary_id)
    field(:state, :string)
    field(:acquired_at, :utc_datetime_usec)
    field(:renewed_at, :utc_datetime_usec)
    field(:draft, :string)
    field(:waiting_at, :utc_datetime_usec)
    field(:taken_at, :utc_datetime_usec)
    field(:kept_at, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Chunk do
  @moduledoc "One chunk of a document with its vector."
  use Ecto.Schema
  @primary_key false
  schema "seshat_chunk" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:ordinal, :integer, primary_key: true)
    field(:text, :string)
    field(:embedding, Pgvector.Ecto.Vector)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Reference do
  @moduledoc "A citation edge from a document to a target, resolved when read."
  use Ecto.Schema
  @primary_key false
  schema "seshat_reference" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:from_path, :string, primary_key: true)
    field(:ordinal, :integer, primary_key: true)
    field(:from_kind, :string)
    field(:target, :string)
    field(:slug, :string)
    field(:kind, :string)
    field(:ref, :string)
    field(:resolved, :boolean)
    field(:reason, :string)
    field(:label, :string)
    field(:resolved_at, :utc_datetime_usec)
    field(:checked_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.IndexRun do
  @moduledoc "One index run: what it scanned, embedded and found missing, or why it failed."
  use Ecto.Schema
  @primary_key false
  schema "seshat_index_run" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:id, :binary_id, primary_key: true)
    field(:sequence, :integer, read_after_writes: true)
    field(:at, :utc_datetime_usec)
    field(:outcome, :string)
    field(:reason, :string)
    field(:model, :string)
    field(:scanned, :integer, default: 0)
    field(:embedded, :integer, default: 0)
    field(:chunks, :integer, default: 0)
    field(:missing, :integer, default: 0)
    field(:by_kind, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Discussion do
  @moduledoc "A session linked to a piece."
  use Ecto.Schema
  @primary_key false
  schema "seshat_discussion" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:opened_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
