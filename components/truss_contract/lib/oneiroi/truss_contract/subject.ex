defmodule Oneiroi.TrussContract.Subject do
  @moduledoc """
  A permission prompt's subject, exactly one of two shapes (truss#4): a
  primary's, naming its session key and the platform's turn ref; or a
  secondary's, naming its delegation and the secondary runtime's own
  session and turn ids or none. A shape carrying the other's fields, or
  missing its own, is malformed; the `role` key says which shape it is.
  """

  alias Oneiroi.TrussContract.Field
  alias __MODULE__.{Primary, Secondary}

  @type t :: Primary.t() | Secondary.t()

  @doc "Reads a subject object."
  @spec from_map(term()) :: {:ok, t()} | {:error, String.t()}
  def from_map(%{"role" => "primary"} = map), do: Field.object(Primary, Map.delete(map, "role"))

  def from_map(%{"role" => "secondary"} = map),
    do: Field.object(Secondary, Map.delete(map, "role"))

  def from_map(map) when is_map(map), do: {:error, "has no role primary|secondary"}
  def from_map(_value), do: {:error, "is not an object"}

  @doc "Writes a subject object."
  @spec to_map(t()) :: map()
  def to_map(%{__struct__: Primary} = subject),
    do: Map.put(Field.to_object(Primary, subject), "role", "primary")

  def to_map(%{__struct__: Secondary} = subject),
    do: Map.put(Field.to_object(Secondary, subject), "role", "secondary")
end

defmodule Oneiroi.TrussContract.Subject.Primary do
  @moduledoc "A primary coder's subject: its session key and the platform's turn ref."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:session_key, :turn_id]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: nil

  @impl true
  def fields do
    [
      session_key: :key,
      turn_id: :key
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end

defmodule Oneiroi.TrussContract.Subject.Secondary do
  @moduledoc "A secondary run's subject: its delegation and the runtime's own ids."
  @behaviour Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Field

  defstruct [:delegation_id, :worker_session_id, :worker_turn_id]
  @type t :: %__MODULE__{}

  @impl true
  def type, do: nil

  @impl true
  def fields do
    [
      delegation_id: :uuid,
      worker_session_id: {:null, {:string, 128}},
      worker_turn_id: {:null, {:string, 128}}
    ]
  end

  @impl true
  def from_map(map), do: Field.object(__MODULE__, map)

  @impl true
  def to_map(message), do: Field.to_object(__MODULE__, message)
end
