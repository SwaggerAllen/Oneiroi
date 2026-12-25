defmodule Oneiroi.Seshat.Words.Values do
  @moduledoc """
  The values a house file's front matter holds, and the checks on what a
  member writes: one line of text, an instant, a positive number, a short
  commit, and the bounds on a title and a text. Pure.
  """

  alias Oneiroi.Seshat.Error

  @title_max 200
  @text_max 64_000

  @doc "A value as one line, its line breaks folded to spaces and trimmed; nil when blank."
  @spec one_line(term()) :: String.t() | nil
  def one_line(nil), do: nil

  def one_line(v),
    do: v |> to_string() |> String.replace(~r/\s*\n\s*/, " ") |> String.trim() |> blank()

  @doc "A string trimmed, nil when nothing is left; any other value as a string."
  @spec blank(term()) :: String.t() | nil
  def blank(nil), do: nil

  def blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))

  def blank(v), do: to_string(v)

  @doc "A positive integer as it is; anything else nil."
  @spec positive_integer(term()) :: pos_integer() | nil
  def positive_integer(n) when is_integer(n) and n > 0, do: n

  def positive_integer(_), do: nil

  @doc "An instant as ISO 8601 to the second; nil stays nil, anything else as a string."
  @spec iso(DateTime.t() | term()) :: String.t() | nil
  def iso(nil), do: nil

  def iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  def iso(other), do: to_string(other)

  @doc "A front matter field when it has a value: `[{key, value}]`, else `[]`."
  @spec optional_field(term(), term()) :: [{term(), term()}]
  def optional_field(_key, nil), do: []

  def optional_field(key, value), do: [{key, value}]

  @doc "A commit's short form, its first twelve characters."
  @spec short_sha(String.t()) :: String.t()
  def short_sha(sha), do: String.slice(sha, 0, 12)

  @doc ~s(The note naming a draft by its commit, `", draft <short>"`; "" for none.)
  @spec draft_suffix(String.t() | nil) :: String.t()
  def draft_suffix(nil), do: ""

  def draft_suffix(sha), do: ", draft #{short_sha(sha)}"

  @doc "Whether a title may be written: present and at most #{@title_max} characters."
  @spec check_title(String.t() | nil) :: :ok | {:error, Error.t()}
  def check_title(nil),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_title_missing)}

  def check_title(title) do
    if String.length(title) <= @title_max,
      do: :ok,
      else: {:error, Error.new(:seshat_household_invalid, :seshat_household_title_long)}
  end

  @doc "Whether a text may be written: at most #{@text_max} characters, and not blank unless `optional?`."
  @spec check_text(String.t(), boolean()) :: :ok | {:error, Error.t()}
  def check_text(text, optional?) do
    cond do
      String.length(text) > @text_max ->
        {:error, Error.new(:seshat_household_invalid, :seshat_household_text_long)}

      String.trim(text) == "" and not optional? ->
        {:error, Error.new(:seshat_household_invalid, :seshat_household_text_missing)}

      true ->
        :ok
    end
  end
end
