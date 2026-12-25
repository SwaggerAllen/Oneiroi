defmodule Oneiroi.Seshat.Words.Paths do
  @moduledoc """
  The paths of a house's repository (seshat#59): a thread's, a reply's, a
  household document's, and the slug a title gives a path. Pure.
  """

  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds

  @contract "CONTRACT.md"

  @doc "Whether a path is a post's: a thread's trunk or one of its replies."
  @spec post_path?(String.t()) :: boolean()
  def post_path?(path), do: Regex.match?(~r{\Athreads/[^/]+/(trunk\.md|replies/[^/]+)\z}, path)

  @doc "A reply's path in a thread: its number padded to four digits, then the writer's slug."
  @spec reply_path(String.t(), non_neg_integer(), String.t()) :: String.t()
  def reply_path(thread, number, name),
    do:
      Path.join([
        thread,
        "replies",
        "#{String.pad_leading(Integer.to_string(number), 4, "0")}-#{slug(name)}.md"
      ])

  @doc "A path in the household's repository: plain segments under a household kind's folder (`Kinds.normalize/1` holds the shape)."
  @spec household_path(term()) :: {:ok, String.t()} | {:error, Error.t()}
  def household_path(name) do
    with {:ok, path} <- Kinds.normalize(to_string(name)) do
      if Enum.any?(Kinds.household(), &(&1.kind == Kinds.kind_of(path).kind)),
        do: {:ok, path},
        else:
          {:error,
           Error.new(:seshat_household_invalid, :seshat_household_kind_not_hosted, path: path)}
    end
  end

  @doc "`threads/<id>` from itself, its trunk's path, a reply's, or the id alone; nil for anything else."
  @spec thread_path(term()) :: String.t() | nil
  def thread_path(name) when is_binary(name) do
    case String.split(String.trim(name), "/", trim: true) do
      ["threads", id | _] ->
        if segment?(id), do: "threads/" <> id

      [id] ->
        if segment?(id) and id not in [@contract, "contract", "beats", "sheet"],
          do: "threads/" <> id

      _ ->
        nil
    end
  end

  def thread_path(_other), do: nil

  defp segment?(s), do: Regex.match?(~r/\A[a-z0-9][a-z0-9-]{0,99}\z/, s)

  @doc "The refusal for a thread that is not there, naming it."
  @spec no_thread(term()) :: {:error, Error.t()}
  def no_thread(name),
    do:
      {:error,
       Error.new(:seshat_household_no_such_thread, :seshat_household_thread_absent,
         path: to_string(name)
       )}

  @doc "A text as a path's slug: lower case, runs of anything else one hyphen, at most 60 characters; \"post\" when nothing is left."
  @spec slug(String.t()) :: String.t()
  def slug(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "-")
    |> String.trim("-")
    |> String.slice(0, 60)
    |> String.trim("-")
    |> case do
      "" -> "post"
      s -> s
    end
  end
end
