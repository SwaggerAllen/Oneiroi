# The house's read model's rows (seshat#162), folded from the space's file
# events by `Projectors.HouseModel`: a house's or a succession workspace's
# files as rows, keyed by space (`space_kind`
# `household` or `workspace`, and `space_id`). Platform-scoped, read
# under `Scope.platform/1` by name; the membership check in
# `Household.Core.workspace/2` stays the gate.

defmodule Oneiroi.Seshat.Store.HouseSpace do
  @moduledoc "A space's head as the read model has it, and when it was imported (seshat#162, #163)."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_space" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    field(:head_sha, :string)
    field(:head_seq, :integer, default: 0)
    field(:imported_at, :utc_datetime_usec)
    # When its units were last folded whole (seshat/household#5).
    field(:units_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseCommit do
  @moduledoc "A commit the read model knows (seshat#162, #164): its dense `seq` in the space, its sha, when, and the paths it changed."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_commit" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    field(:seq, :integer, primary_key: true)
    field(:sha, :string)
    field(:at, :utc_datetime_usec)
    field(:paths, {:array, :string}, default: [])
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseThread do
  @moduledoc """
  A thread as a listing shows it (seshat#162): its trunk's front matter
  and its replies' aggregates. `posted_at` and `last_reply_at` are the
  front matter's text as written; `sort_at` is the later as an instant.
  """
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_thread" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    # `threads/<id>`.
    field(:path, :string, primary_key: true)
    field(:title, :string)
    field(:by, :string)
    field(:by_id, :string)
    field(:posted_at, :string)
    # `house`, `task` or `work_doc` (seshat#128).
    field(:thread_kind, :string, default: "house")
    field(:task, :integer)
    field(:doc, :string)
    field(:replies, :integer, default: 0)
    field(:last_reply_at, :string)
    field(:last_reply_number, :integer)
    # Every poster's `by_id`, the trunk's first.
    field(:posters, {:array, :string}, default: [])
    field(:sort_at, :utc_datetime_usec)
    field(:seq, :integer)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HousePost do
  @moduledoc "A thread's trunk (number 0) or a reply (seshat#162): its front matter as parsed, its whole text, and the fields read off it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_post" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:thread, :string)
    field(:number, :integer)
    field(:blob_sha, :string)
    # The front matter as parsed (`Words.front_matter/1`), for queries;
    # `text` is the file's whole text as the repository holds it.
    field(:meta, :map, default: %{})
    field(:text, :string, default: "")
    field(:by, :string)
    field(:by_id, :string)
    field(:by_kind, :string)
    field(:at, :utc_datetime_usec)
    field(:vote, :string)
    field(:in_reply_to, :string)
    field(:doc_commit, :string)
    field(:last_commit, :string)
    # The commit that wrote it.
    field(:seq, :integer)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseFile do
  @moduledoc """
  Any other file at the head (seshat#162): a document, a root render, a
  descriptor, `reacts.md`, a task's index document. `kind` is its shelf
  kind, or `house`, `descriptor` or `reacts`.
  """
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_file" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:kind, :string)
    field(:blob_sha, :string)
    # The front matter as parsed (`Words.front_matter/1`), for queries;
    # `text` is the file's whole text as the repository holds it.
    field(:meta, :map, default: %{})
    field(:text, :string, default: "")
    field(:title, :string)
    field(:by_id, :string)
    field(:posted_at, :utc_datetime_usec)
    field(:edited_at, :utc_datetime_usec)
    field(:edited_by_id, :string)
    # The commit that last changed it: a document's draft (seshat#83).
    field(:last_commit, :string)
    field(:seq, :integer)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseReactsRev do
  @moduledoc "A thread's `reacts.md` as it stood after a commit that wrote it (seshat#161, #164)."
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_reacts_rev" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    field(:thread, :string, primary_key: true)
    field(:seq, :integer, primary_key: true)
    field(:text, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.HouseUnit do
  @moduledoc """
  A house's unit as its shelf has it now (seshat/household#5): a shelf
  document, a house thread's trunk or one of its replies, at the revision
  the read model holds, with its classification's state, domains and
  labels. Folded by `Projectors.HouseModel` with the rows it is derived
  from, in the same transaction. `fields` is the unit's row as
  `Household.Units` builds it, its words apart in `text`; `cite_key`
  is what follows `house/<slug>:` in its citation, `stamp` its
  passages' key under the model and chunk bound `basis` names.
  """
  use Ecto.Schema
  @primary_key false
  schema "seshat_house_unit" do
    field(:space_kind, :string, primary_key: true)
    field(:space_id, :binary_id, primary_key: true)
    field(:unit, :string, primary_key: true)
    field(:path, :string)
    field(:kind, :string)
    field(:revision, :string)
    field(:cite_key, :string)
    field(:author_id, :string)
    field(:state, :string)
    field(:current, :boolean)
    field(:labels, {:array, :map}, default: [])
    field(:text, :string, default: "")
    field(:fields, :map, default: %{})
    field(:stamp, :string)
    field(:basis, :string)
    field(:chunked, :boolean)
  end

  @type t :: %__MODULE__{}
end
