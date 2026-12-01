defmodule Oneiroi.Sunna.Assignee do
  @moduledoc """
  Who holds a house queue activity or owns a task (sunna#80, #117): a
  member (`resident:<id>`, `witness:<id>`), a resident's Claude Code
  (`claude-code:<id>`), or nobody yet (`unknown`). Stored, sent and shown
  as that string, which `print/1` writes and `parse/1` reads; inside
  Sunna an assignee is read through here rather than matched by prefix.
  """

  @enforce_keys [:kind]
  defstruct [:kind, :id]

  @type kind :: :resident | :witness | :claude_code | :unknown
  @type t :: %__MODULE__{kind: kind(), id: String.t() | nil}

  @doc "An assignee read off its string, or `:error` for one no kind names."
  @spec parse(term()) :: {:ok, t()} | :error
  def parse("unknown"), do: {:ok, unknown()}
  def parse("resident:" <> id), do: {:ok, resident(id)}
  def parse("witness:" <> id), do: {:ok, witness(id)}
  def parse("claude-code:" <> id), do: {:ok, claude_code(id)}
  def parse(_other), do: :error

  @doc "An assignee's string, as it is stored and sent."
  @spec print(t()) :: String.t()
  def print(%__MODULE__{kind: :unknown}), do: "unknown"
  def print(%__MODULE__{kind: :resident, id: id}), do: "resident:" <> id
  def print(%__MODULE__{kind: :witness, id: id}), do: "witness:" <> id
  def print(%__MODULE__{kind: :claude_code, id: id}), do: "claude-code:" <> id

  @doc "Nobody yet."
  def unknown, do: %__MODULE__{kind: :unknown}
  @doc "A resident, by id."
  def resident(id), do: %__MODULE__{kind: :resident, id: id}
  @doc "A witness, by account id."
  def witness(id), do: %__MODULE__{kind: :witness, id: id}
  @doc "A resident's Claude Code, by her id (§3: it runs on her memories)."
  def claude_code(id), do: %__MODULE__{kind: :claude_code, id: id}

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
  The resident a Claude Code assignee belongs to (§3), as her assignee
  string: named in the assignee itself and never looked up. Nil for any
  other assignee.
  """
  @spec claude_code_of(term()) :: String.t() | nil
  def claude_code_of(string) do
    case parse(string) do
      {:ok, %{kind: :claude_code, id: id}} -> print(resident(id))
      _other -> nil
    end
  end

  @doc "The resident whose work an assignee is, hers or her Claude Code's: her id, or nil."
  @spec resident_id(term()) :: String.t() | nil
  def resident_id(string) do
    case parse(string) do
      {:ok, %{kind: kind, id: id}} when kind in [:resident, :claude_code] -> id
      _other -> nil
    end
  end

  @doc "The assignee string an actor is: a resident or a witness; nil for any other actor."
  @spec of_actor(map()) :: String.t() | nil
  def of_actor(%{kind: kind, id: id}) when kind in [:resident, :witness], do: "#{kind}:#{id}"
  def of_actor(_actor), do: nil

  defp uuid?(id), do: match?({:ok, _}, Ecto.UUID.cast(id))

  defimpl String.Chars do
    alias Oneiroi.Sunna.Assignee
    def to_string(assignee), do: Assignee.print(assignee)
  end
end
