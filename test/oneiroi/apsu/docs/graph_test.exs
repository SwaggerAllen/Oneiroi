defmodule Oneiroi.Apsu.Docs.GraphTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Oneiroi.Decision
  alias Oneiroi.Apsu.Docs.Graph

  # Two docs of systems no roster has, so nothing here is a citation the
  # `docs` check resolves.
  @alpha ~S"""
  ---
  paths:
    - lib/alpha/**
  ---
  # Alpha

  ## #1 Owns

  The alpha things.

  ## Standing decisions

  - **#2 Alpha writes rows.** Every row is written once.
    A second line of the same decision.
  - **#3 Rows are read by number.** (Superseded by #4: rows are read by key.) A read names its number.
  - **#4 Rows are read by key.** Supersedes #3. Keys are strings; see PR #5 and #6; #11 for eleven.
  - **#5 Keys are short.** Amends #4's keys: at most eight characters.
  - **#11 Eleven.** Cited by number alone.
  - **#117 One hundred seventeen.** Nothing cites it bare.
  - **#7 Old rule.** *Retired by beta#3.*

  ## Settings

  Prose that is not a decision.
  """

  @beta ~S"""
  # Beta

  - **#2 Beta reads alpha's rows.** Supersedes alpha#2. Reads alpha#117 and alpha#4, #5, never screen:alpha#11.
  - **#3 Old rules go.** Retires alpha#7. Ranges: alpha#2 to #4 are read here.
  """

  @reasons ~S"""
  # alpha: reasons

  ## #4
  A number changes; a key does not.

  ## #5
  Short keys fit.
  """

  defp graph, do: Graph.build(%{"alpha" => @alpha, "beta" => @beta}, %{"alpha" => @reasons})

  describe "the index" do
    test "lists every decision in the doc's order, with its title, retired and superseded marked" do
      {:ok, text} = Graph.report(graph(), ["alpha"], root: "unused")

      assert text ==
               Enum.join(
                 [
                   "alpha#1 Owns",
                   "alpha#2 (superseded) Alpha writes rows.",
                   "alpha#3 (superseded) Rows are read by number.",
                   "alpha#4 Rows are read by key.",
                   "alpha#5 Keys are short.",
                   "alpha#11 Eleven.",
                   "alpha#117 One hundred seventeen.",
                   "alpha#7 (retired) Old rule."
                 ],
                 "\n"
               )
    end
  end

  describe "a decision's text" do
    test "a bold item runs to the next decision, its wrapped lines included" do
      {:ok, d} = Graph.fetch(graph(), {"alpha", 2})
      assert d.title == "Alpha writes rows."
      assert d.line == 13
      assert d.text =~ "A second line of the same decision."
      refute d.text =~ "#3"
    end

    test "a heading runs to the next heading, and a bold item stops at a heading" do
      {:ok, owns} = Graph.fetch(graph(), {"alpha", 1})
      assert owns.text == "## #1 Owns\n\nThe alpha things."

      {:ok, last} = Graph.fetch(graph(), {"alpha", 7})
      refute last.text =~ "Prose that is not a decision"
    end

    test "its reason is its entry in the sibling" do
      assert Graph.reason(graph(), {"alpha", 4}) == {3, "A number changes; a key does not."}
      assert Graph.reason(graph(), {"alpha", 2}) == nil
    end
  end

  describe "citations" do
    test "a bare id is its own doc's, a qualified one anywhere, and #11 is not #117" do
      g = graph()
      assert Graph.cited_by(g, {"alpha", 11}) == [{"alpha", 4}]
      assert Graph.cited_by(g, {"alpha", 117}) == [{"beta", 2}]
    end

    test "a bare id continuing a qualified list is the list's, a range takes every number" do
      g = graph()
      assert {"beta", 2} in Graph.cited_by(g, {"alpha", 5})
      assert {"beta", 3} in Graph.cited_by(g, {"alpha", 3})
      refute {"beta", 5} in g.cites[{"beta", 2}]
    end

    test "a PR's number and a screen's id are no decision" do
      g = graph()
      refute {"alpha", 5} in g.cites[{"alpha", 4}]
      refute {"alpha", 6} in g.cites[{"alpha", 4}]
      refute {"beta", 2} in Graph.cited_by(g, {"alpha", 11})
    end
  end

  describe "changes" do
    test "a clause names what a decision changes, and a marker what changes it" do
      g = graph()
      assert Graph.changes(g, {"alpha", 4}) == [{{"alpha", 3}, "supersedes"}]
      assert Graph.changed_by(g, {"alpha", 3}) == [{{"alpha", 4}, "supersedes"}]
      assert Graph.changed_by(g, {"alpha", 4}) == [{{"alpha", 5}, "amends"}]
    end

    test "across systems" do
      g = graph()
      assert Graph.changed_by(g, {"alpha", 2}) == [{{"beta", 2}, "supersedes"}]
      assert Graph.changed_by(g, {"alpha", 7}) == [{{"beta", 3}, "retires"}]
      assert Graph.status(g, {"alpha", 7}) == :retired
    end

    test "a partial change does not mark the decision" do
      assert Graph.status(graph(), {"alpha", 4}) == nil
    end
  end

  describe "the chain" do
    test "follows what changes it to the tip, oldest first" do
      assert Graph.chain(graph(), {"alpha", 3}) == [{"alpha", 3}, {"alpha", 4}, {"alpha", 5}]

      {:ok, text} = Graph.report(graph(), ["alpha#3"], root: "unused", chain: true)
      assert text =~ "chain: alpha#3 -> alpha#4 -> alpha#5"
      assert text =~ "Rows are read by number."
      assert text =~ "Keys are short."
    end
  end

  describe "errors" do
    test "an unknown id, system or argument is one line" do
      assert Graph.report(graph(), ["alpha#99"], root: "unused") ==
               {:unknown, "alpha#99: no such decision in systems/alpha.md"}

      assert Graph.report(graph(), ["gamma#1"], root: "unused") ==
               {:unknown, "gamma: no such system (no systems/gamma.md)"}

      assert {:unknown, "Alpha!: " <> _rest} = Graph.report(graph(), ["Alpha!"], root: "unused")
    end
  end

  describe "search" do
    test "ranks by distinct words matched, title matches above text-only ones, ties by system and number" do
      {:ok, text} = Graph.search(graph(), ["ROWS", "key"])

      assert String.split(text, "\n") == [
               "alpha#4 Rows are read by key.",
               "alpha#3 (superseded) Rows are read by number.",
               "alpha#2 (superseded) Alpha writes rows.",
               "alpha#5 Keys are short.",
               "beta#2 Beta reads alpha's rows."
             ]
    end

    test "a word matches the start of a word, never its middle" do
      assert Graph.search(graph(), ["ead"]) == {:ok, "no decision matches: ead"}

      assert Graph.search(graph(), ["numb"]) ==
               {:ok, "alpha#3 (superseded) Rows are read by number.\nalpha#11 Eleven."}
    end

    test "--system narrows it to one doc, and an unknown one is refused by name" do
      assert Graph.search(graph(), ["rows"], system: "beta") ==
               {:ok, "beta#2 Beta reads alpha's rows."}

      assert Graph.search(graph(), ["rows"], system: "gamma") ==
               {:unknown, "gamma: no such system (no systems/gamma.md)"}

      assert Graph.search(graph(), ["nothing"], system: "beta") ==
               {:ok, "no decision in systems/beta.md matches: nothing"}
    end

    test "prints at most 30 lines, the last saying how many more" do
      items = Enum.map_join(1..40, "\n", &"- **##{&1} Rule #{&1} of many.** Text.")
      g = Graph.build(%{"many" => "# Many\n\n" <> items <> "\n"}, %{})

      {:ok, text} = Graph.search(g, ["many"])
      lines = String.split(text, "\n")

      assert length(lines) == 30
      assert Enum.take(lines, 2) == ["many#1 Rule 1 of many.", "many#2 Rule 2 of many."]
      assert List.last(lines) == "... 11 more: add words or --system <name>"

      {:ok, text} = Graph.search(g, ["many"], system: "many")
      assert text |> String.split("\n") |> List.last() == "... 11 more: add words"
    end

    test "the task refuses a search with no words, or with --chain, and --system without search" do
      for args <- [["search"], ["search", "rows", "--chain"], ["alpha", "--system", "alpha"]] do
        assert_raise Mix.Error, ~r/^usage: /, fn -> Decision.run(args) end
      end
    end
  end

  describe "the files" do
    @describetag :tmp_dir

    test "a decision with its neighbours, read from a tree", %{tmp_dir: root} do
      write(root, "systems/alpha.md", @alpha)
      write(root, "systems/alpha.reasons.md", @reasons)
      write(root, "systems/beta.md", @beta)
      write(root, "systems/README.md", "# Systems\n\n- **#1 Not a decision of any system.**\n")
      write(root, "lib/alpha/rows.ex", "# alpha#11 rows\n# alpha#117 and alpha#11\n# xalpha#11\n")
      write(root, "test/alpha_test.exs", "# (alpha#11)\n")
      write(root, "client/src/node_modules/x.js", "// alpha#11\n")
      write(root, "lib/alpha/blob.bin", <<0xFF, 0xFE>>)

      g = Graph.load(root)
      refute Map.has_key?(g.systems, "README")

      assert Graph.code_citations(root, [{"alpha", 11}, {"alpha", 117}]) == %{
               {"alpha", 11} => ["lib/alpha/rows.ex:1,2", "test/alpha_test.exs:1"],
               {"alpha", 117} => ["lib/alpha/rows.ex:2"]
             }

      {:ok, text} = Graph.report(g, ["alpha#4"], root: root)

      assert text ==
               Enum.join(
                 [
                   "== alpha#4 (systems/alpha.md:16)",
                   "- **#4 Rows are read by key.** Supersedes #3. Keys are strings; see PR #5 and #6; #11 for eleven.",
                   "",
                   "reason (systems/alpha.reasons.md:3):",
                   "A number changes; a key does not.",
                   "",
                   "changes:",
                   "  alpha#3 [supersedes] (superseded) Rows are read by number.",
                   "changed by:",
                   "  alpha#5 [amends] Keys are short.",
                   "cited by:",
                   "  alpha#3 (superseded) Rows are read by number.",
                   "  alpha#5 Keys are short.",
                   "  beta#2 Beta reads alpha's rows.",
                   "  beta#3 Old rules go.",
                   "code: none"
                 ],
                 "\n"
               )
    end
  end

  defp write(root, path, text) do
    path = Path.join(root, path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, text)
  end
end
