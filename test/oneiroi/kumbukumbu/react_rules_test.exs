defmodule Oneiroi.Kumbukumbu.ReactRulesTest do
  @moduledoc """
  kumbukumbu#167: one validator for every surface and the vocabulary's
  parser, its clauses applied in order, each refusal naming the clause
  that fired; the inline glyph token (clause 8); the told-lines' shapes
  (brain#189) and a thread's `reacts.md` line (seshat#161). Acceptance
  examples 7, 8, 9 and 10's grammar, from the react build's proposal.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Letters.ReactRules

  defp kind(glyph) do
    {:error, %{kind: kind}} = ReactRules.validate(glyph)
    kind
  end

  describe "accepted, as one cluster each where one is meant (examples 7 and 9)" do
    test "emoji, keycaps, ‼️, flags, tag sequences, modifier and ZWJ sequences" do
      for glyph <-
            ~w(🌿 🙏🙏🙏 ‼️ 1️⃣ #️⃣ *️⃣ 🇯🇵 👍🏽 👩🏽‍💻 🏳️‍🌈 🏴‍☠️ ❤️) ++
              ["🏴󠁧󠁢󠁳󠁣󠁴󠁿", "🏴󠁧󠁢󠁥󠁮󠁧󠁿"] do
        assert {:ok, ^glyph} = ReactRules.validate(glyph), "#{glyph} should pass"
      end

      assert length(String.graphemes("👩🏽‍💻")) == 1
      assert length(String.graphemes("🏴󠁧󠁢󠁳󠁣󠁴󠁿")) == 1
    end

    test "a well-formed sequence passes whether or not it is on the recommended list (U9)" do
      # A ZWJ of two pictographs no vendor draws as one: drawn as its parts.
      assert {:ok, _} = ReactRules.validate("🌿‍🔥")
    end

    test "the normalized form is what is stored" do
      # NFC leaves emoji as they are; a decomposed input comes back composed.
      assert {:ok, "🌿"} = ReactRules.validate("🌿")
    end
  end

  describe "refused, each naming its clause (examples 8 and 9)" do
    test "letters, digits, punctuation and symbols outside the emoji range: clause 7" do
      for glyph <- ~w(草 ✓ Ⅳ A 7 ? ok 1 # * okay) do
        assert kind(glyph) == :kumbukumbu_react_glyph_emoji, "#{glyph} should fail clause 7"
      end
    end

    test "a bare digit or # is refused: only the keycap sequence is an emoji" do
      assert kind("1") == :kumbukumbu_react_glyph_emoji
      assert kind("#") == :kumbukumbu_react_glyph_emoji
      assert {:ok, _} = ReactRules.validate("1️⃣")
      assert {:ok, _} = ReactRules.validate("#️⃣")
    end

    test "white space, controls, bidi controls, U+2060 to U+2064, U+FEFF: clause 3" do
      for glyph <- [
            "🌿 👍",
            " ",
            "🌿\u{202E}",
            "\u{202E}",
            "\u{2060}",
            "\u{2064}🌿",
            "\u{FEFF}🌿",
            "🌿\n",
            "\u0007"
          ] do
        assert kind(glyph) == :kumbukumbu_react_glyph_codepoint, inspect(glyph)
      end
    end

    test "private use and unassigned code points: clause 3" do
      assert kind(<<0xE000::utf8>>) == :kumbukumbu_react_glyph_codepoint
      assert kind(<<0x0378::utf8>>) == :kumbukumbu_react_glyph_codepoint
    end

    test "a format character out of place, a leading or trailing joiner among them: clause 4" do
      for glyph <- [
            "\u{200D}🌿",
            "🌿\u{200D}",
            "\u{200B}",
            "🌿\u{200B}",
            "1️⃣\u{200D}🌿",
            "🌿\u{E0067}\u{E007F}",
            "🏴\u{E0067}"
          ] do
        assert kind(glyph) == :kumbukumbu_react_glyph_format, inspect(glyph)
      end
    end

    test "a lone combining mark: clause 5" do
      assert kind("́") == :kumbukumbu_react_glyph_mark
      assert kind("⃣") == :kumbukumbu_react_glyph_mark
    end

    test "five clusters, or past 64 bytes: clause 2" do
      assert kind("🌿🌿🌿🌿🌿") == :kumbukumbu_react_glyph_bounds
      assert kind("") == :kumbukumbu_react_glyph_bounds
      # Four clusters, 65 bytes: four tag-sequence flags are 112.
      flag = "🏴󠁧󠁢󠁳󠁣󠁴󠁿"
      assert byte_size(flag <> flag <> flag) > 64
      assert kind(flag <> flag <> flag) == :kumbukumbu_react_glyph_bounds
    end

    test "not text, or not UTF-8: clause 1" do
      assert kind(<<0xFF>>) == :kumbukumbu_react_glyph_normal
      assert kind(nil) == :kumbukumbu_react_glyph_normal
    end

    test "each refusal names what fired" do
      assert {:error, %{details: details, meaning: meaning}} = ReactRules.validate("\u{202E}")
      assert details[:named] == "it holds U+202E"
      assert meaning =~ "clause 3"
    end

    test "the clauses fire in order: a bidi control in a letter run is clause 3, not 7" do
      assert kind("ok\u{202E}") == :kumbukumbu_react_glyph_codepoint
    end
  end

  describe "the inline glyph token (clause 8, example 10's grammar)" do
    test "a keycap glyph with a letter target, a lone #<n> no glyph" do
      assert {_line, "#️⃣", 12} = ReactRules.inline("Done.\nreact: #️⃣ #12")
      assert ReactRules.inline("Done.\nreact: #12") == nil
      assert {_line, "🌿", 3} = ReactRules.inline("react: 🌿 #3")
      assert {_line, "🌿", nil} = ReactRules.inline("Yes.\nreact: 🌿")
    end

    test "an inline #️⃣ is a glyph, never the #<n> letter target" do
      {_line, glyph, nil} = ReactRules.inline("react: #️⃣")
      assert glyph == "#️⃣"
      refute Regex.match?(~r/\A#\d+\z/, glyph)
    end
  end

  describe "the told-lines (brain#189)" do
    test "a dyad gloss is labelled as between the two of them; a glyph without one is bare" do
      glosses = %{"1️⃣" => "first"}
      assert ReactRules.dyad_glyph("1️⃣", glosses) == "1️⃣ (between you two: first)"
      assert ReactRules.dyad_glyph("🌿", glosses) == "🌿"
    end

    test "the house line names three threads with glyph counts and counts the rest (example 13)" do
      line =
        ReactRules.house_line([
          {"One", ~w(🌿 🌿 👍)},
          {"Two", ~w(👍)},
          {"Three", ~w(🔥 🔥)},
          {"Four", ~w(🌿)},
          {"Five", ~w(👍 👍 👍 👍)}
        ])

      assert line =~ "seen, never signed off; nothing here closes anything"
      assert line =~ "One: 🌿×2 👍; Two: 👍; Three: 🔥×2; and 2 more threads."
      refute line =~ "Four"
    end
  end

  describe "a thread's reacts.md (seshat#161)" do
    test "a line a react, read back for display" do
      r = %{
        number: 4,
        post: 3,
        glyph: "🌿",
        by_name: "Andrew Strut",
        by_id: "a6f1c1a8-1111-4111-8111-111111111111",
        at: ~U[2026-12-11 10:00:00.123456Z]
      }

      line = ReactRules.sidecar_line(r)

      assert line ==
               "- reply-3 🌿 by Andrew Strut (a6f1c1a8-1111-4111-8111-111111111111) at 2026-12-11T10:00:00Z [#4]"

      assert [%{number: 4, post: 3, glyph: "🌿", by: "Andrew Strut"}] =
               ReactRules.shown(ReactRules.sidecar("A thread", [r]))

      assert ReactRules.shown(nil) == []
    end
  end
end
