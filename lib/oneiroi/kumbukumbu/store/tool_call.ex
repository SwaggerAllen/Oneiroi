defmodule Oneiroi.Kumbukumbu.Store.Finding do
  @moduledoc "A disclosure judge's verdict by its decision (kumbukumbu#253 to #255): folded from her conversation's stream, never the restricted words."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_finding" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:decision, :string, primary_key: true)
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:verdict, :string)
    field(:reasons, :string)
    field(:audience, :string)
    field(:policy_version, :integer)
    field(:fragment_refs, {:array, :string}, default: [])
    field(:sources, {:array, :map})
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.FindingSession do
  @moduledoc "A conversation whose verdicts from before the finding table have been read once from its stream (kumbukumbu#254)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_finding_session" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.ToolCall do
  @moduledoc "One tool call of a turn (kumbukumbu#257): its record, the texts named by digest in the turn context's store."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_tool_call" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:session_key, :string)
    field(:runtime, :string)
    field(:model, :string)
    field(:outcome, :string)
    field(:record, :map)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.ToolCallMissing do
  @moduledoc "A turn whose call records could not be kept (kumbukumbu#257): the view says so."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_tool_call_missing" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:session_key, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
