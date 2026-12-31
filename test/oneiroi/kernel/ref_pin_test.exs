defmodule Oneiroi.RefPinTest do
  @moduledoc """
  One pin rule for a stored citation (apsu#100): the shared
  table `test/fixtures/ref/pins.json`, which the client's `splitPin` is
  held to as well (`client/src/next/shell/pin.test.ts`), and the rule's
  properties over generated texts.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Oneiroi.Ref

  @pins "../../fixtures/ref/pins.json"
        |> Path.expand(__DIR__)
        |> File.read!()
        |> Jason.decode!()

  test "the shared table: every case read as the client reads it" do
    for %{"text" => text, "unpinned" => unpinned, "pin" => pin, "why" => why} <- @pins["cases"] do
      assert {text, Ref.split_pin(text)} == {text, {unpinned, pin}}, why
      assert Ref.pin_of(text) == pin, why
      assert Ref.unpinned(text) == unpinned, why
    end
  end

  test "the screen's case: an address with an @ in its path keeps its path" do
    assert Ref.pin_of("https://example.com/notes/@lily/today@fed4321") == "fed4321"
    assert Ref.pin_of(nil) == nil
  end

  defp commit, do: StreamData.string(Enum.concat(?0..?9, ?a..?f), min_length: 7, max_length: 40)

  defp text,
    do: StreamData.string(Enum.concat([?a..?z, ?A..?Z, ?0..?9, ~c"@:/.#?=&%-_ "]), max_length: 30)

  property "a commit written after any text is read back as its pin, the text before it as the citation" do
    check all(base <- text(), pin <- commit()) do
      assert Ref.split_pin(Ref.pinned(base, pin)) == {base, pin}
    end
  end

  property "a pin with an anchor after it keeps the anchor on the unpinned citation" do
    check all(
            base <- text(),
            pin <- commit(),
            anchor <- StreamData.string(:alphanumeric, min_length: 1, max_length: 12)
          ) do
      assert Ref.split_pin("#{base}@#{pin}##{anchor}") == {"#{base}##{anchor}", pin}
    end
  end

  property "a text whose last @ is not followed by a commit has no pin and is its own citation" do
    check all(
            base <- text(),
            tail <-
              StreamData.string(Enum.concat([?a..?z, ?A..?Z, ?0..?9, ~c":/.?=&%-_"]),
                max_length: 45
              ),
            not Regex.match?(
              ~r/\A[0-9a-f]{7,40}(?:#[A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?)?\z/,
              tail
            )
          ) do
      text = base <> "@" <> tail
      assert Ref.split_pin(text) == {text, nil}
    end
  end

  property "only the last @ decides: an @ earlier in the text, a server's or a path's, never changes the pin" do
    check all(before <- text(), base <- text(), pin <- commit()) do
      cited = before <> "@" <> String.replace(base, "@", "")
      assert Ref.split_pin(cited <> "@" <> pin) == {cited, pin}
    end
  end
end
