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
    field(:paragraph_digest, :string)
    field(:indexed_commit, :string)
    field(:indexed_path, :string)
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
    # Its lineage (seshat#144): nil on a row from before the identity
    # rebuild until the rebuild registers it.
    field(:lineage, :binary_id)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.PathHistory do
  @moduledoc "One act in a resident's path history (seshat#144): a lineage given a path or taken from one; never updated or deleted."
  use Ecto.Schema
  @primary_key false
  schema "seshat_path_history" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:position, :integer, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:lineage, :binary_id)
    field(:event, :string)
    field(:other_path, :string)
    field(:hash, :string)
    field(:commit, :string)
    field(:actor_kind, :string)
    field(:why, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HousePathHistory do
  @moduledoc "One act in a house's or a succession workspace's path history (seshat#144), at the commit that made it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_path_history" do
    field(:sequence, :integer, read_after_writes: true)
    field(:scope_kind, :string, primary_key: true)
    field(:scope_id, :string, primary_key: true)
    field(:commit, :string, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:event, :string, primary_key: true)
    field(:lineage, :binary_id)
    field(:other_path, :string)
    field(:author, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.LineageCopy do
  @moduledoc "A copy's edge (seshat#144): a lineage in its own scope copied from a source lineage at a commit; no citation follows one."
  use Ecto.Schema
  @primary_key false
  schema "seshat_lineage_copy" do
    field(:scope_kind, :string, primary_key: true)
    field(:scope_id, :string, primary_key: true)
    field(:lineage, :binary_id, primary_key: true)
    field(:commit, :string, primary_key: true)
    field(:path, :string)
    field(:act, :string)
    field(:source_scope_kind, :string)
    field(:source_scope_id, :string)
    field(:source_lineage, :binary_id)
    field(:source_path, :string)
    field(:source_commit, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseReference do
  @moduledoc "A citation occurrence in a house's or a succession workspace's document or thread post (seshat#143): no edge, no index."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_reference" do
    field(:scope_kind, :string, primary_key: true)
    field(:scope_id, :string, primary_key: true)
    field(:from_path, :string, primary_key: true)
    field(:ordinal, :integer, primary_key: true)
    field(:target, :string)
    field(:slug, :string)
    field(:kind, :string)
    field(:ref, :string)
    field(:identity, :string)
    field(:path, :string)
    field(:pin, :string)
    field(:anchor, :string)
    field(:server, :string)
    field(:count, :integer, default: 1)
    field(:binding, :string)
    field(:moment, :string)
    field(:commit, :string)
    field(:recorded_at, :utc_datetime_usec)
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
    # The occurrence (seshat#143): the target's identity beside the string
    # as written, the path a document's string names, its pin, anchor,
    # server and count; `binding` nil until it is bound (seshat#145), and
    # the moment it was bound at beside it.
    field(:identity, :string)
    field(:path, :string)
    field(:pin, :string)
    field(:anchor, :string)
    field(:server, :string)
    field(:count, :integer, default: 1)
    field(:binding, :string)
    field(:moment, :string)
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
    # The files whose index rows the store refused, path => its code (seshat/library#4).
    field(:refused, :map, default: %{})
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

defmodule Oneiroi.Seshat.Store.RecordReference do
  @moduledoc """
  An occurrence a record nobody edits holds (seshat#145, #148): a
  bookmark's, a journal row's, a scene's, a soul annotation's, a
  letter's, a queue note's or result's; bound at the event that wrote
  it, or attached afterwards with who attached it and why.
  """
  use Ecto.Schema
  @primary_key false
  schema "seshat_record_reference" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:record_kind, :string, primary_key: true)
    field(:record_id, :string, primary_key: true)
    field(:ordinal, :integer, primary_key: true)
    field(:target, :string)
    field(:slug, :string)
    field(:kind, :string)
    field(:ref, :string)
    field(:identity, :string)
    field(:path, :string)
    field(:pin, :string)
    field(:anchor, :string)
    field(:server, :string)
    field(:count, :integer, default: 1)
    field(:binding, :string)
    field(:moment, :string)
    field(:at, :utc_datetime_usec)
    field(:attached_by, :string)
    field(:note, :string)
  end

  @type t :: %__MODULE__{}
end
