defmodule Oneiroi.Apsu.Docs.TreeTest do
  @moduledoc """
  The one section reader (apsu#71): every numbered heading with its
  words, level, line and body, which headings carry a number, and the
  `docs` check's set of numbers taken off them, unchanged.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Docs.Tree

  @text """
  # Title

  ## 1 First

  One's body.

  ### 1.1 Deeper

  Inside one.

  ## Unnumbered

  Not one's.

  ## 2. Second

  Two's body.

  ## 2 Second again

  The other two.

  ## 3 Last

  Runs to the end.
  """

  test "two headings sharing a number are both returned, in document order" do
    assert {:many, [a, b]} = Tree.section_at(@text, "2")
    assert {a.words, a.line} == {"Second", 15}
    assert {b.words, b.line} == {"Second again", 19}
    assert Tree.section_at(@text, "9") == :none
    assert {:one, %{words: "Deeper", level: 3}} = Tree.section_at(@text, "1.1")
  end

  test "a body runs past a deeper heading and ends at an unnumbered one of the same level" do
    {:one, one} = Tree.section_at(@text, "1")
    body = Tree.section_text(@text, one)

    assert body =~ "One's body." and body =~ "### 1.1 Deeper" and body =~ "Inside one."
    refute body =~ "Unnumbered"
    assert String.starts_with?(body, "## 1 First")
  end

  test "the last section runs to the end" do
    {:one, last} = Tree.section_at(@text, "3")
    assert Tree.section_text(@text, last) == "## 3 Last\n\nRuns to the end."
  end

  test "the set of numbers on the spec is the reader's set from before the section reader" do
    spec = File.read!(Path.expand("../../../../design/oneiroi-spec.md", __DIR__))

    before =
      for {line, _n} <- Tree.lines(spec),
          [_all, number] <- [Regex.run(~r/^#+\s+(\d+(?:\.\d+)*)[.\s]/, line)],
          into: MapSet.new(),
          do: number

    assert MapSet.size(before) > 10
    assert Tree.sections(spec) == before
  end
end
