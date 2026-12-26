defmodule Oneiroi.Kumbukumbu.ConversationStore.ToolCall do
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

defmodule Oneiroi.Kumbukumbu.ConversationStore.ToolCallMissing do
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
