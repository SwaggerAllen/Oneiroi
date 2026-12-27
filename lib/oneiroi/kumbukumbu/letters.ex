defmodule Oneiroi.Kumbukumbu.Letters do
  @moduledoc """
  The letters subsystem's boundary (`systems/kumbukumbu/letters.md`):
  envelopes, reacts and work runs' letters. Its events ride the memory
  and conversation streams, in the parent's event namespace.
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu.Conversation,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.Error
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :letters

  alias Oneiroi.Derived
  alias Oneiroi.Kumbukumbu.Letters.LetterEnvelopes
  alias Oneiroi.Kumbukumbu.Letters.ReactRules
  alias Oneiroi.Kumbukumbu.Letters.Reacts

  defexport(letter_envelopes_columns(arg1), span: false, do: LetterEnvelopes.columns(arg1))

  defexport(letter_envelopes_compute(arg1, arg2, arg3),
    span: false,
    do: LetterEnvelopes.compute(arg1, arg2, arg3)
  )

  defexport(letter_envelopes_fold(arg1, arg2), span: false, do: LetterEnvelopes.fold(arg1, arg2))

  defexport(letter_envelopes_fold(arg1, arg2, arg3),
    span: false,
    do: LetterEnvelopes.fold(arg1, arg2, arg3)
  )

  @doc "Her letters' envelopes for `keys` as the derived cache holds them (kumbukumbu/letters#2), else `fallback`'s."
  defexport(letter_envelopes_fetch(resident_id, keys, fallback),
    do: Derived.fetch(LetterEnvelopes, resident_id, keys, fallback)
  )

  defexport(letter_envelopes_key, span: false, do: LetterEnvelopes.key())

  @doc "The envelopes of the answers waiting at a work run's key, read in one statement (kumbukumbu/letters#2)."
  defexport(letter_envelopes_waiting(resident_id, key, kinds, repo),
    do: LetterEnvelopes.waiting(resident_id, key, kinds, repo)
  )

  defexport(letter_envelopes_read_sessions(arg1), do: LetterEnvelopes.read_sessions(arg1))
  defexport(letter_envelopes_routed(arg1), span: false, do: LetterEnvelopes.routed(arg1))
  defexport(lift(arg1, arg2, arg3), do: Reacts.lift(arg1, arg2, arg3))
  defexport(list(arg1), do: Reacts.list(arg1))
  defexport(list(arg1, arg2), do: Reacts.list(arg1, arg2))
  defexport(react(arg1, arg2, arg3, arg4), do: Reacts.react(arg1, arg2, arg3, arg4))

  defexport(react_rules_dyad_glyph(arg1, arg2),
    span: false,
    do: ReactRules.dyad_glyph(arg1, arg2)
  )

  defexport(react_rules_house_line(arg1), span: false, do: ReactRules.house_line(arg1))
  defexport(react_rules_seen, span: false, do: ReactRules.seen())
  defexport(react_rules_shown(arg1), span: false, do: ReactRules.shown(arg1))
  defexport(react_rules_sidecar(arg1, arg2), span: false, do: ReactRules.sidecar(arg1, arg2))
  defexport(react_rules_validate(arg1), span: false, do: ReactRules.validate(arg1))
  defexport(record_lifted(arg1, arg2), do: Reacts.record_lifted(arg1, arg2))
  defexport(tell(arg1, arg2, arg3), do: Reacts.tell(arg1, arg2, arg3))

  # A system registry (apsu#93): its projector, gathered by
  # `Oneiroi.Kumbukumbu`.
  @doc false
  def children, do: [Oneiroi.Kumbukumbu.Letters.Projectors.Reacts]

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_react_invalid,
       "a react is one emoji, or a short run of them, on the other party's message in a turn, a house letter that exists, or a document of the library (kumbukumbu#61)",
       remedy:
         "name the conversation and turn, the letter's number, or the document's path, and give an emoji"},
      # A react's glyph (kumbukumbu#167), one kind a clause, each naming it.
      {:kumbukumbu_react_glyph_normal,
       "a react's glyph is text, normalized to NFC before anything else (kumbukumbu#167 clause 1)",
       remedy: "send the emoji as UTF-8 text"},
      {:kumbukumbu_react_glyph_bounds,
       "a react's glyph is 1 to 4 grapheme clusters and at most 64 bytes (kumbukumbu#167 clause 2)",
       remedy: "send one emoji, or a short run of at most four"},
      {:kumbukumbu_react_glyph_codepoint,
       "a react's glyph holds no white space, control, bidi control, U+2060 to U+2064, U+FEFF, private-use or unassigned code point (kumbukumbu#167 clause 3)",
       remedy: "send the emoji alone, without spaces or invisible characters"},
      {:kumbukumbu_react_glyph_format,
       "a format character stands in a react's glyph only as a joiner between two pictographs or as a subdivision flag's tags after 🏴 (kumbukumbu#167 clause 4)",
       remedy:
         "send the emoji sequence as it is written, with no joiner at either end and no other invisible character"},
      {:kumbukumbu_react_glyph_mark,
       "no cluster of a react's glyph begins with a combining mark or a format character (kumbukumbu#167 clause 5)",
       remedy: "send the emoji whole, its marks after the character they belong to"},
      {:kumbukumbu_react_glyph_emoji,
       "a react is an emoji: every cluster an emoji sequence under UTS #51 (an emoji character, a modifier, keycap, flag, tag or ZWJ sequence); letters, digits, punctuation and other symbols are refused (kumbukumbu#167 clause 7; a keycap is a symbol, clause 6)",
       remedy: "send an emoji; a digit or # is an emoji only as its keycap, as 1️⃣ or #️⃣"}
    ]
  end
end
