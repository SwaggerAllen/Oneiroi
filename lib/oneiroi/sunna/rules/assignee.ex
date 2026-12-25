defmodule Oneiroi.Sunna.Rules.Assignee do
  @moduledoc """
  Who holds a house queue activity or owns a task (sunna#80, #117): a
  member (`resident:<id>`, `witness:<id>`), a resident's coder
  (`coder:<id>`, sunna#217: her coding role, naming no runtime), or nobody
  yet (`unknown`). Stored, sent and shown as that string, which `print/1`
  writes and `parse/1` reads; inside Sunna an assignee is read through
  here rather than matched by prefix.

  The old spelling `claude-code:<id>` reads as her coder (sunna#217): the
  stored events are upcast to `coder:<id>` (`Oneiroi.Sunna.Events.CoderAlias`),
  and a new write naming it is taken at the edge only within the
  deprecation window (`alias/2`).
  """

  @enforce_keys [:kind]
  defstruct [:kind, :id]

  @type kind :: :resident | :witness | :coder | :unknown
  @type t :: %__MODULE__{kind: kind(), id: String.t() | nil}

  @doc "An assignee read off its string, or `:error` for one no kind names."
  @spec parse(term()) :: {:ok, t()} | :error
  def parse("unknown"), do: {:ok, unknown()}
  def parse("resident:" <> id), do: {:ok, resident(id)}
  def parse("witness:" <> id), do: {:ok, witness(id)}
  def parse("coder:" <> id), do: {:ok, coder(id)}
  def parse("claude-code:" <> id), do: {:ok, coder(id)}
  def parse(_other), do: :error

  @doc "An assignee's string, as it is stored and sent."
  @spec print(t()) :: String.t()
  def print(%__MODULE__{kind: :unknown}), do: "unknown"
  def print(%__MODULE__{kind: :resident, id: id}), do: "resident:" <> id
  def print(%__MODULE__{kind: :witness, id: id}), do: "witness:" <> id
  def print(%__MODULE__{kind: :coder, id: id}), do: "coder:" <> id

  @doc "Nobody yet."
  def unknown, do: %__MODULE__{kind: :unknown}
  @doc "A resident, by id."
  def resident(id), do: %__MODULE__{kind: :resident, id: id}
  @doc "A witness, by account id."
  def witness(id), do: %__MODULE__{kind: :witness, id: id}
  @doc "A resident's coder, by her id (§3: it runs on her memories; sunna#217)."
  def coder(id), do: %__MODULE__{kind: :coder, id: id}

  @doc "Whether a string is an assignee the queue knows: `unknown`, or a kind with a UUID."
  @spec valid?(term()) :: boolean()
  def valid?(string) do
    case parse(string) do
      {:ok, %{kind: :unknown}} -> true
      {:ok, %{id: id}} -> uuid?(id)
      :error -> false
    end
  end

  @doc "Whether a string names a member: a resident or a witness, with a UUID."
  @spec member?(term()) :: boolean()
  def member?(string) do
    case parse(string) do
      {:ok, %{kind: kind, id: id}} when kind in [:resident, :witness] -> uuid?(id)
      _other -> false
    end
  end

  @doc "Whether a string is `unknown`: nobody holds it yet."
  @spec unknown?(term()) :: boolean()
  def unknown?(string), do: parse(string) == {:ok, unknown()}

  @doc """
  The resident a coder assignee belongs to (§3), as her assignee
  string: named in the assignee itself and never looked up. Nil for any
  other assignee.
  """
  @spec coder_of(term()) :: String.t() | nil
  def coder_of(string) do
    case parse(string) do
      {:ok, %{kind: :coder, id: id}} -> print(resident(id))
      _other -> nil
    end
  end

  @doc "The resident whose work an assignee is, hers or her coder's: her id, or nil."
  @spec resident_id(term()) :: String.t() | nil
  def resident_id(string) do
    case parse(string) do
      {:ok, %{kind: kind, id: id}} when kind in [:resident, :coder] -> id
      _other -> nil
    end
  end

  @doc "The assignee string an actor is: a resident or a witness; nil for any other actor."
  @spec of_actor(map()) :: String.t() | nil
  def of_actor(%{kind: kind, id: id}) when kind in [:resident, :witness], do: "#{kind}:#{id}"
  def of_actor(_actor), do: nil

  defp uuid?(id), do: match?({:ok, _}, Ecto.UUID.cast(id))

  defimpl String.Chars do
    alias Oneiroi.Sunna.Rules.Assignee
    def to_string(assignee), do: Assignee.print(assignee)
  end
end
