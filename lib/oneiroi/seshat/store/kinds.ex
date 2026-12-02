# The kinds ledger's rows (`kinds-<resident_id>`, seshat#51).

defmodule Oneiroi.Seshat.Store.UserKind do
  @moduledoc "A kind of the resident's own (seshat#51): its descriptor, the folder's file projected, and who made and last changed it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_user_kind" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:descriptor, :map)
    field(:created_by, :string)
    field(:updated_by, :string)
    field(:created_at, :utc_datetime_usec)
    field(:updated_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.KindGate do
  @moduledoc "A system kind's approval gate as it stands for the resident (seshat#51), where it moved from the platform's."
  use Ecto.Schema
  @primary_key false
  schema "seshat_kind_gate" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:approvable, :boolean)
    field(:moved_by, :string)
    field(:moved_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.KindGateProposal do
  @moduledoc "A proposal to turn a system kind's gate off (seshat#51), and the other party's answer."
  use Ecto.Schema
  @primary_key false
  schema "seshat_kind_gate_proposal" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:kind, :string)
    field(:approvable, :boolean)
    field(:proposed_by, :string)
    field(:note, :string)
    field(:proposed_at, :utc_datetime_usec)
    field(:agree, :boolean)
    field(:answered_by, :string)
    field(:answer_note, :string)
    field(:answered_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
