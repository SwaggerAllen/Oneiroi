defmodule OneiroiWeb.Params do
  @moduledoc """
  Reading numbers off a request, once for every controller.

  A path segment and a query value arrive as text, a JSON body's number
  as an integer; each reader takes both. What a value that is not a
  whole number becomes is the caller's to say, as `default`, because
  the controllers this replaced said different things (`nil`, `0`, the
  value as given) and every response stays what it was. A malformed
  number in the path never reaches them: `OneiroiWeb.Plugs.Ids` refuses
  it by name first (apsu#43).
  """

  @doc """
  The whole number `value` spells, or `default` when it spells none.

      iex> OneiroiWeb.Params.integer("12", nil)
      12
      iex> OneiroiWeb.Params.integer(12, nil)
      12
      iex> OneiroiWeb.Params.integer("12a", 0)
      0
      iex> OneiroiWeb.Params.integer(nil, :none)
      :none
  """
  @spec integer(term(), default) :: integer() | default when default: term()
  def integer(value, default) do
    case parse(value) do
      {:ok, n} -> n
      :error -> default
    end
  end

  @doc """
  A whole number above zero, or `nil`.

      iex> OneiroiWeb.Params.positive("3")
      3
      iex> OneiroiWeb.Params.positive("0")
      nil
  """
  @spec positive(term()) :: pos_integer() | nil
  def positive(value) do
    case parse(value) do
      {:ok, n} when n > 0 -> n
      _other -> nil
    end
  end

  @doc """
  `{:ok, n}` for an integer or the text of one, written whole; `:error`
  for anything else, `nil`, `""`, `"1.5"` and `"12a"` included.
  """
  @spec parse(term()) :: {:ok, integer()} | :error
  def parse(n) when is_integer(n), do: {:ok, n}

  def parse(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} -> {:ok, n}
      _other -> :error
    end
  end

  def parse(_other), do: :error
end
