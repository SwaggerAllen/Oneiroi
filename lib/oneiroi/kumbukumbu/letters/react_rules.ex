defmodule Oneiroi.Kumbukumbu.Letters.ReactRules do
  @moduledoc """
  The react rules every surface shares (kumbukumbu#167): the glyph's
  validation and normalization, a react's line in a thread's
  `reacts.md` (seshat#161), and the told-lines' shapes (brain#189) from
  what the caller hands over: the reacts, and the glosses where there
  are any. Nothing here reads the library or a ledger, so the dyad's
  reacts (kumbukumbu#56), the household's (seshat#160) and the
  vocabulary's parser (brain#73) all call it.

  The validator checks a write and nothing else (a forward write
  boundary): a react already recorded is read, shown and told as it was
  stored, never checked again here.
  """

  alias Oneiroi.Kumbukumbu.Error

  # Clause 3: refused anywhere. White space (Unicode's White_Space),
  # controls, the bidi controls, U+2060 to U+2064, U+FEFF, private use
  # and unassigned code points.
  @refused ~r/[\p{Zs}\p{Zl}\p{Zp}\x{0009}-\x{000D}\x{0085}\p{Cc}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}\x{2060}-\x{2064}\x{FEFF}\p{Co}\p{Cn}]/u

  # Clause 7, by UTS #51's grammar, one element: a keycap (clause 6), a
  # flag, a tag sequence, a modifier sequence, or an emoji character
  # other than the ASCII digits, `#` and `*`, with an optional U+FE0F.
  @element "(?:[0-9#*]\\x{FE0F}?\\x{20E3}" <>
             "|\\p{Regional_Indicator}\\p{Regional_Indicator}" <>
             "|\\x{1F3F4}[\\x{E0020}-\\x{E007E}]+\\x{E007F}" <>
             "|\\p{Emoji_Modifier_Base}\\x{FE0F}?\\p{Emoji_Modifier}" <>
             "|(?![0-9#*])\\p{Emoji}\\x{FE0F}?)"

  @cluster Regex.compile!("\\A#{@element}(?:\\x{200D}#{@element})*\\z", "u")

  @pictographic ~r/\A\p{Extended_Pictographic}\z/u

  @max_clusters 4
  @max_bytes 64

  @doc """
  The glyph checked by kumbukumbu#167's clauses 1 to 7 in order, and
  normalized: `{:ok, nfc}`, the form stored, compared and counted, or
  the refusal of the first clause that fired, naming it. No glossary is
  consulted (clause 9).
  """
  @spec validate(term()) :: {:ok, String.t()} | {:error, Error.t()}
  def validate(glyph) when is_binary(glyph) do
    with {:ok, nfc} <- normalized(glyph),
         :ok <- bounded(nfc),
         :ok <- no_refused(nfc),
         :ok <- formats(nfc),
         :ok <- no_mark_leads(nfc),
         :ok <- emoji_only(nfc),
         do: {:ok, nfc}
  end

  def validate(_none),
    do:
      {:error,
       Error.new(:kumbukumbu_react_glyph_normal, :kumbukumbu_react_rules_not_text,
         named: "it is no text"
       )}

  @doc "Whether the glyph passes (`validate/1` without its refusal)."
  @spec valid?(term()) :: boolean()
  def valid?(glyph), do: match?({:ok, _}, validate(glyph))

  # 1. NFC; text that is not UTF-8 is no glyph.
  defp normalized(glyph) do
    case String.valid?(glyph) && :unicode.characters_to_nfc_binary(glyph) do
      nfc when is_binary(nfc) ->
        {:ok, nfc}

      _not_text ->
        {:error,
         Error.new(:kumbukumbu_react_glyph_normal, :kumbukumbu_react_rules_not_utf8,
           named: "it is not valid UTF-8"
         )}
    end
  end

  # 2. One to four extended grapheme clusters, at most 64 bytes.
  defp bounded(nfc) do
    clusters = length(String.graphemes(nfc))

    cond do
      nfc == "" ->
        {:error,
         Error.new(:kumbukumbu_react_glyph_bounds, :kumbukumbu_react_rules_empty,
           named: "it is empty"
         )}

      clusters > @max_clusters ->
        {:error,
         Error.new(:kumbukumbu_react_glyph_bounds, :kumbukumbu_react_rules_clusters,
           named: "it is #{clusters} clusters"
         )}

      byte_size(nfc) > @max_bytes ->
        {:error,
         Error.new(:kumbukumbu_react_glyph_bounds, :kumbukumbu_react_rules_bytes,
           named: "it is #{byte_size(nfc)} bytes"
         )}

      true ->
        :ok
    end
  end

  # 3. The code points refused anywhere.
  defp no_refused(nfc) do
    case Regex.run(@refused, nfc) do
      nil ->
        :ok

      [cp] ->
        {:error,
         Error.new(:kumbukumbu_react_glyph_codepoint, :kumbukumbu_react_rules_codepoint,
           named: "it holds #{u(cp)}"
         )}
    end
  end

  # 4. A format character (Cf) only as a joiner between two pictographs
  # (each optionally with a variation selector or a skin-tone modifier)
  # or as a subdivision flag's tags, closed, after U+1F3F4.
  defp formats(nfc) do
    cps = String.codepoints(nfc)

    cps
    |> Enum.with_index()
    |> Enum.find_value(:ok, fn {cp, i} ->
      if format?(cp) and not allowed_format?(cps, i),
        do:
          {:error,
           Error.new(:kumbukumbu_react_glyph_format, :kumbukumbu_react_rules_format,
             named: "it holds #{u(cp)} out of place"
           )}
    end)
  end

  defp format?(cp), do: Regex.match?(~r/\A\p{Cf}\z/u, cp)

  defp allowed_format?(cps, i) do
    case Enum.at(cps, i) do
      "\u{200D}" -> i > 0 and pictograph_before?(cps, i - 1) and pictograph?(Enum.at(cps, i + 1))
      <<cp::utf8>> when cp in 0xE0020..0xE007F -> tag_run?(cps, i)
      _other -> false
    end
  end

  # What sits before a joiner: a pictograph, or one followed by its
  # variation selector or skin-tone modifier.
  defp pictograph_before?(cps, i) do
    case Enum.at(cps, i) do
      <<cp::utf8>> when cp == 0xFE0F or cp in 0x1F3FB..0x1F3FF ->
        i > 0 and pictograph?(Enum.at(cps, i - 1))

      cp ->
        pictograph?(cp)
    end
  end

  defp pictograph?(nil), do: false
  defp pictograph?(cp), do: Regex.match?(@pictographic, cp)

  # A tag character stands in a run that follows U+1F3F4 and is closed
  # by U+E007F, with at least one tag before the close.
  defp tag_run?(cps, i) do
    {before, rest} = Enum.split(cps, i)
    tags = before |> Enum.reverse() |> Enum.take_while(&tag?/1)
    base = Enum.at(before, length(before) - length(tags) - 1)
    after_tags = Enum.drop_while(rest, &tag?/1)

    base == "\u{1F3F4}" and length(before) > length(tags) and
      List.first(after_tags) == "\u{E007F}" and
      (Enum.at(cps, i) != "\u{E007F}" or tags != [])
  end

  defp tag?(<<cp::utf8>>), do: cp in 0xE0020..0xE007E
  defp tag?(_other), do: false

  # 5. A cluster never begins with a combining mark or a format character.
  defp no_mark_leads(nfc) do
    nfc
    |> String.graphemes()
    |> Enum.find_value(:ok, fn cluster ->
      [first | _] = String.codepoints(cluster)

      if Regex.match?(~r/\A[\p{M}\p{Cf}]\z/u, first),
        do:
          {:error,
           Error.new(:kumbukumbu_react_glyph_mark, :kumbukumbu_react_rules_mark,
             named: "a cluster begins with #{u(first)}"
           )}
    end)
  end

  # 6 and 7. Every cluster an emoji sequence as UTS #51 defines one,
  # whether or not it is on the recommended list; a keycap is a symbol.
  defp emoji_only(nfc) do
    nfc
    |> String.graphemes()
    |> Enum.find_value(:ok, fn cluster ->
      if not Regex.match?(@cluster, cluster),
        do:
          {:error,
           Error.new(:kumbukumbu_react_glyph_emoji, :kumbukumbu_react_rules_emoji,
             named: "#{inspect(cluster)} is no emoji"
           )}
    end)
  end

  defp u(<<cp::utf8, _::binary>>),
    do: "U+" <> String.pad_leading(Integer.to_string(cp, 16), 4, "0")

  # ---- the inline line (clause 8) ----

  # Her reply's last line: `react: <glyph>`, or `react: <glyph> #<n>` on
  # letter n. The glyph is the first token; a second is a target only
  # when it is exactly `#` and ASCII digits.
  @line ~r/(?:\A|\n)[ \t]*react:[ \t]*(\S+)(?:[ \t]+#(\d+))?[ \t]*\z/u

  @doc """
  The inline line at the end of a reply (clause 8): `{line, glyph, letter
  or nil}`, or nil when the text ends in no such line. A lone token of
  the shape `#<digits>` is no glyph: the line stays as text.
  """
  @spec inline(String.t()) :: {String.t(), String.t(), pos_integer() | nil} | nil
  def inline(text) when is_binary(text) do
    case Regex.run(@line, text) do
      [line, glyph | rest] ->
        if Regex.match?(~r/\A#\d+\z/, glyph),
          do: nil,
          else: {line, glyph, letter(rest)}

      _none ->
        nil
    end
  end

  defp letter([n]) when n != "", do: String.to_integer(n)
  defp letter(_none), do: nil

  # ---- the told-lines (brain#189) ----

  @seen "seen, never signed off; nothing here closes anything"

  @doc "The words every told-line carries: a react is seen, never signed off."
  def seen, do: @seen

  @doc """
  A react as the dyad's line tells it: its glyph, and its gloss labelled
  as the vocabulary between the two of them, or bare when the
  vocabulary lacks the glyph (or the glyph no longer passes, brain#189).
  """
  @spec dyad_glyph(String.t(), %{String.t() => String.t()}) :: String.t()
  def dyad_glyph(glyph, glosses) do
    case Map.get(glosses, glyph) do
      meaning when is_binary(meaning) -> "#{glyph} (between you two: #{meaning})"
      nil -> glyph
    end
  end

  @named_threads 3

  @doc """
  The house line for one author (brain#189), bounded: `threads` is
  `[{title, [glyph]}]`, most recent first; the first three are named
  with each glyph and its count, the rest counted. No gloss: a house
  react is its glyph and nothing else.
  """
  @spec house_line([{String.t(), [String.t()]}]) :: String.t()
  def house_line(threads) do
    {named, rest} = Enum.split(threads, @named_threads)

    more =
      case length(rest) do
        0 -> ""
        1 -> "; and 1 more thread"
        n -> "; and #{n} more threads"
      end

    "Reacted on your house posts since you last spoke (#{@seen}): " <>
      Enum.map_join(named, "; ", fn {title, glyphs} -> "#{title}: #{counts(glyphs)}" end) <>
      more <> "."
  end

  defp counts(glyphs) do
    glyphs
    |> Enum.frequencies()
    |> Enum.sort_by(fn {glyph, n} -> {-n, Enum.find_index(glyphs, &(&1 == glyph))} end)
    |> Enum.map_join(" ", fn
      {glyph, 1} -> glyph
      {glyph, n} -> "#{glyph}×#{n}"
    end)
  end

  # ---- a thread's reacts.md (seshat#161) ----

  @doc """
  A thread's `reacts.md`, from its reacts in number order: a line each,
  `- <post> <glyph> by <name> (<member id>) at <iso instant> [#<number>]`,
  the post `trunk` or `reply-<n>`. Rewritten whole, never parsed back
  as a record (a react is the ledger's).
  """
  @spec sidecar(String.t(), [map()]) :: String.t()
  def sidecar(title, reacts) do
    "# Reacts on #{title}\n\nRendered from the house's reacts ledger, a line a react; never edited by hand.\n\n" <>
      Enum.map_join(reacts, "", &(sidecar_line(&1) <> "\n"))
  end

  @doc "One react's line in `reacts.md`."
  @spec sidecar_line(map()) :: String.t()
  def sidecar_line(r),
    do:
      "- #{post_label(r.post)} #{r.glyph} by #{r.by_name} (#{r.by_id}) at #{iso(r.at)} [##{r.number}]"

  @line_shape ~r/\A- (trunk|reply-(\d+)) (\S+) by (.+) \(([^()\s]+)\) at (\S+) \[#(\d+)\]\z/u

  @doc """
  The reacts a `reacts.md` shows, for a read that places each under its
  post (seshat#161): a display of the file as it stood, never the
  ledger. A line not of the shape is skipped.
  """
  @spec shown(String.t() | nil) :: [map()]
  def shown(text) when is_binary(text) do
    for line <- String.split(text, "\n"),
        [_, label, reply, glyph, name, id, at, n] <- [Regex.run(@line_shape, line)] do
      %{
        number: String.to_integer(n),
        post: if(label == "trunk", do: "trunk", else: String.to_integer(reply)),
        glyph: glyph,
        by: name,
        by_id: id,
        at: at
      }
    end
  end

  def shown(_absent), do: []

  defp post_label("trunk"), do: "trunk"
  defp post_label(n) when is_integer(n), do: "reply-#{n}"

  defp iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp iso(at), do: to_string(at)
end
