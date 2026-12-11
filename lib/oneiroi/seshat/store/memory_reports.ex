# The memory door's rows (seshat#134 to #141, gaia#68), folded from
# `memory-reports-<resident_id>`: the dyad's alone, under her resident scope.

defmodule Oneiroi.Seshat.Store.MemoryFiling do
  @moduledoc "One filing (seshat#134): its private part and the platform report as it was sent."
  use Ecto.Schema
  @primary_key false
  schema "seshat_memory_filing" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:key, :string)
    field(:kind, :string)
    field(:subject, :string)
    field(:record_kind, :string)
    field(:how, :string)
    field(:base, :string)
    field(:version, :string)
    field(:old, :string)
    field(:new, :string)
    field(:reason, :string)
    field(:other, :string)
    field(:account, :string)
    field(:what, :string)
    field(:looked, {:array, :map})
    field(:found, :string)
    field(:report, :map)
    field(:notice_to, :string)
    field(:proposal, :integer)
    field(:proposer, :map)
    field(:filed_by, :string)
    field(:filed_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.MemoryProposal do
  @moduledoc "The witness's correction of what is hers (seshat#137), waiting on her answer."
  use Ecto.Schema
  @primary_key false
  schema "seshat_memory_proposal" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:subject, :string)
    field(:record_kind, :string)
    field(:how, :string)
    field(:base, :string)
    field(:old, :string)
    field(:new, :string)
    field(:reason, :string)
    field(:other, :string)
    field(:account, :string)
    field(:proposed_by, :string)
    field(:proposed_at, :utc_datetime_usec)
    field(:state, :string)
    field(:filing, :integer)
    field(:answer_note, :string)
    field(:answered_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.MemoryNotice do
  @moduledoc """
  A durable notice (seshat#139): one per correction to the other party,
  one per write of his to a document of hers (seshat#137). Unread until
  its recipient opens it or what it names; its read state is its two
  parties' alone.
  """
  use Ecto.Schema
  @primary_key false
  schema "seshat_memory_notice" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:id, :string, primary_key: true)
    field(:kind, :string)
    field(:to, :string)
    field(:filing, :integer)
    field(:subject, :string)
    field(:record_kind, :string)
    field(:reason, :string)
    field(:path, :string)
    field(:hash, :string)
    field(:at, :utc_datetime_usec)
    field(:read_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.MemoryConsent do
  @moduledoc "A domain owner's standing consent to a restricted subject's account reaching the platform (gaia#68)."
  use Ecto.Schema
  @primary_key false
  schema "seshat_memory_consent" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:person, :string, primary_key: true)
    field(:domain, :string, primary_key: true)
    field(:given, :boolean)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
