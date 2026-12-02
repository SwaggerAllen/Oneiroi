# What the library commissions from outside, on its stream: the oracle's
# asks, research, external copies and digests.

defmodule Oneiroi.Seshat.Store.Oracle do
  @moduledoc "One question put to the oracle (seshat#34): what, of which sources, by whom, and how it settled."
  use Ecto.Schema

  @primary_key false
  schema "seshat_oracle" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:question, :string)
    field(:sources, {:array, :string}, default: [])
    field(:read, {:array, :string}, default: [])
    field(:used, {:array, :string}, default: [])
    field(:session_key, :string)
    field(:asked_by, :string)
    field(:status, :string)
    field(:path, :string)
    field(:confidence, :string)
    field(:model, :string)
    field(:reason, :string)
    field(:dispatched_at, :utc_datetime_usec)
    field(:settled_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Research do
  @moduledoc "One question for the reader's research pass (seshat#38): what, from which pages, by whom, and how it settled."
  use Ecto.Schema

  @primary_key false
  schema "seshat_research" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:question, :string)
    field(:urls, {:array, :string}, default: [])
    field(:sources, {:array, :string}, default: [])
    field(:session_key, :string)
    # The asking turn's ledger (kumbukumbu#84): what its answers inherit.
    field(:ledger, {:array, :map})
    field(:asked_by, :string)
    field(:status, :string)
    field(:path, :string)
    field(:reason, :string)
    field(:asked_at, :utc_datetime_usec)
    field(:settled_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.External do
  @moduledoc "A source outside the house, commissioned for citing (seshat#46): what it is, where it is fetched from, and its latest copy."
  use Ecto.Schema

  @primary_key false
  schema "seshat_external" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:kind, :string)
    field(:key, :string)
    field(:url, :string)
    field(:ref, :string)
    field(:title, :string)
    field(:status, :string)
    field(:path, :string)
    field(:content_hash, :string)
    field(:previous_hash, :string)
    field(:commit, :string)
    field(:bytes, :integer)
    field(:fetches, :integer, default: 0)
    field(:reason, :string)
    field(:session_key, :string)
    field(:commissioned_by, :string)
    field(:commissioned_at, :utc_datetime_usec)
    field(:asked_at, :utc_datetime_usec)
    field(:fetched_at, :utc_datetime_usec)
    field(:previous_fetched_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Digest do
  @moduledoc "A digest asked of the reader (seshat#40): since when, by whom, and how it settled."
  use Ecto.Schema
  @primary_key false
  schema "seshat_digest" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:session_key, :string)
    field(:since, :utc_datetime_usec)
    field(:asked_by, :string)
    field(:status, :string)
    field(:path, :string)
    field(:items, :integer)
    field(:reason, :string)
    field(:asked_at, :utc_datetime_usec)
    field(:settled_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
