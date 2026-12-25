defmodule Oneiroi.Brain.Toolkit.Args do
  @moduledoc """
  A tool call's arguments read the one way every tool reads them, and
  the prefix every answer to a call that did nothing starts with. Each
  of these was copied into the tool modules, with the copies starting
  to differ; where two readings really differ (a number written `#12`,
  text kept trimmed), each has its own name here rather than a copy of
  its own.
  """

  alias Oneiroi.Brain.Toolkit.Page

  @not_done "Not done: "

  @doc "The prefix of every answer to a call that did nothing, so the model and the fixture's report both read it as not done."
  @spec not_done() :: String.t()
  def not_done, do: @not_done

  @doc "A whole number, given as one or as its digits; anything else is nil."
  @spec integer(term()) :: integer() | nil
  def integer(n) when is_integer(n), do: n

  def integer(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _other -> nil
    end
  end

  def integer(_other), do: nil

  @doc "A number as `integer/1` reads it, or as a task is written, `#12`."
  @spec numbered(term()) :: integer() | nil
  def numbered(s) when is_binary(s), do: integer(String.trim_leading(s, "#"))
  def numbered(other), do: integer(other)

  @doc "An integer given as one, or the default for anything else."
  @spec integer_or(term(), integer()) :: integer()
  def integer_or(n, _default) when is_integer(n), do: n
  def integer_or(_other, default), do: default

  @doc "Text as given, or nil when there is none or it is only space."
  @spec blank(term()) :: String.t() | nil
  def blank(nil), do: nil
  def blank(text), do: if(String.trim(to_string(text)) == "", do: nil, else: to_string(text))

  @doc "Text trimmed, or nil when there is none, it is only space, or it is not text."
  @spec trimmed(term()) :: String.t() | nil
  def trimmed(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  def trimmed(_v), do: nil

  @doc """
  A page's `from`, an offset from 0: none is 0, and anything that is not
  a whole number from 0 is refused by name (brain#135).
  """
  @spec offset(term()) :: {:ok, non_neg_integer()} | String.t()
  def offset(nil), do: {:ok, 0}
  def offset(""), do: {:ok, 0}

  def offset(from) do
    case integer(from) do
      n when is_integer(n) and n >= 0 -> {:ok, n}
      _other -> Page.bad_from(from)
    end
  end

  @doc "A day the model names, YYYY-MM-DD, or none; a day it misspells answers in words, naming the argument."
  @spec day(term(), String.t()) :: {:ok, Date.t() | nil} | String.t()
  def day(nil, _name), do: {:ok, nil}
  def day("", _name), do: {:ok, nil}

  def day(text, name) do
    case Date.from_iso8601(to_string(text)) do
      {:ok, date} -> {:ok, date}
      {:error, _reason} -> @not_done <> "#{name} is a day written YYYY-MM-DD."
    end
  end
end
