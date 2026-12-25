defmodule Oneiroi.Seshat.MemoryReports.MemoryReportCheck do
  @moduledoc """
  What a memory report's account (and an other's text) may not hold
  (gaia#67): a traversal (as the language writes one, kumbukumbu#148,
  or a walk described with arrows), a citation, a path, or any of the
  private part's words: a correction's old or new words, a not-found's places,
  cited or named by hand, and where it turned up. Pure, so its nearness
  is held by its tests.

  How near counts (the build's, gaia#67): the text and each private part
  are compared lowercased, with punctuation as space. A private part is
  in the account when its whole words are (at least three characters of
  them), when any three of its words in a row are, or when any word of
  it with a digit, four characters or more, is: a date, a number or a
  name with digits read alone says what was corrected.
  """

  # A traversal, in the shapes the language writes one (kumbukumbu#148):
  # a hop's `|` between two terms, a filter block (`{memory=0.2}`,
  # `{dir=in, results=3}`, a key anywhere in the block), a selector's `*`
  # or `**` standing as a citation's element (`lily:bookmark/*`,
  # `*:transcript/**`); and a chain of places described as a walk
  # (`a -> b`, `a → b`). A `( )` or `[ ]` term holds a citation, refused
  # as one when it holds no traversal shape besides.
  @traversal ~r/(->|→|⇒|=>|>>|⟶|⟹|➔|➜|\S\s*\|\s*\S|\{[^{}]*\b(?:citation|memory|dir|results)\s*=|[:\/]\*{1,2}(?=$|[\s\/\]),|}])|(?:^|[\s\[(,|])\*{1,2}[:\/])/u
  # A citation of the resident's own (`<slug>:<kind>/<ref>`), a house's
  # or a succession's, a record's target (`bookmark/12`), and a decision
  # or pull request's (`seshat#134`, `#12` stays prose).
  @citation ~r/(\b[a-z0-9][a-z0-9-]*:[a-z_]+\/\S+|\b(?:house|succession)\/\S+:\S+|\b(?:bookmark|transcript|letter|journal|scenes?|position|prediction|date|figure|habit|seed|soul|commitment|turn|conversation)\/[\w#.\/:-]+|\b[a-z][a-z0-9_-]*#\d+)/iu
  # A path: segments joined by a slash, or a text file's name.
  @path ~r/(\b[\w.-]+\/[\w.\/-]*\w|\b[\w-]+\.(?:md|markdown|txt)\b)/u

  @typedoc "A private part, named for the refusal: `{label, words}`."
  @type part :: {String.t(), String.t() | nil}

  @doc """
  `:ok`, or `{:boundary, boundary}` naming the first boundary the text
  crosses: `"a traversal"`, `"a citation"`, `"a path"`, or the private
  part's label it holds.
  """
  @spec check(String.t() | nil, [part()]) :: :ok | {:boundary, String.t()}
  def check(text, _parts) when text in [nil, ""], do: :ok

  def check(text, parts) when is_binary(text) do
    cond do
      Regex.match?(@traversal, text) -> {:boundary, "a traversal"}
      Regex.match?(@citation, text) -> {:boundary, "a citation"}
      Regex.match?(@path, text) -> {:boundary, "a path"}
      true -> words(text, parts)
    end
  end

  defp words(text, parts) do
    norm = normalize(text)
    tokens = String.split(norm)

    case Enum.find(parts, fn {_label, words} -> holds?(norm, tokens, words) end) do
      nil -> :ok
      {label, _words} -> {:boundary, label}
    end
  end

  defp holds?(_norm, _tokens, words) when words in [nil, ""], do: false

  defp holds?(norm, tokens, words) do
    private = normalize(words)
    ptokens = String.split(private)

    whole? = String.length(private) >= 3 and phrase?(norm, private)

    run? =
      ptokens
      |> Enum.chunk_every(3, 1, :discard)
      |> Enum.any?(&phrase?(norm, Enum.join(&1, " ")))

    digits? =
      Enum.any?(ptokens, &(String.length(&1) >= 4 and Regex.match?(~r/\d/u, &1) and &1 in tokens))

    whole? or run? or digits?
  end

  # Whole words only: "2024 09 14" in "on 2024 09 14 it", never "art" in "start".
  defp phrase?(norm, phrase), do: String.contains?(" " <> norm <> " ", " " <> phrase <> " ")

  defp normalize(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}]+/u, " ")
    |> String.trim()
  end
end
