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
                   "alpha#3 (superseded by alpha#4) Rows are read by number.",
                   "alpha#4 Rows are read by key.",
                   "alpha#5 Keys are short.",
                   "alpha#11 Eleven.",
                   "alpha#117 One hundred seventeen.",
                   "alpha#7 (retired by beta#3) Old rule."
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

  # Pointers (apsu#77): a decision that is only its pointer line.
  @gamma ~S"""
  # Gamma

  - **#1 Old rule.** Superseded by gamma#2.
  - **#2 New rule.** Supersedes gamma#1. The rule as it stands.
  - **#3 Gone.** Retired.
  - **#4 Gone by a rule.** *Retired by gamma#2 with the rest.*
  - **#5 Both.** (Superseded by gamma#2.) The old text kept beside it.
  - **#6 Part.** Superseded in part by gamma#2. Still in force.
  - **#7 Qualified.** Superseded by gamma#2 as to its form. Still in force.
  - **#8 Retired, then more.** Retired.
    A second line that says more.

  ## #9 Heading pointer

  Superseded by gamma#2 and gamma#10.

  - **#10 Another.** Supersedes gamma#9. Also live.
  - **#11 To a subsystem.** Superseded by gamma/part#1.
  """

  @gamma_reasons ~S"""
  # gamma: reasons

  ## #1
  Keys replaced numbers. Text until PR #12.

  ## #9
  No PR named.
  """

  defp gamma, do: Graph.build(%{"gamma" => @gamma}, %{"gamma" => @gamma_reasons})

  describe "pointers" do
    test "a pure pointer reads its status and its target, with nothing extra" do
      g = gamma()

      assert %{status: :superseded, to: [{"gamma", 2}], line: "Superseded by gamma#2.", extra: ""} =
               Graph.pointer(g, {"gamma", 1})

      assert %{status: :retired, to: [], extra: ""} = Graph.pointer(g, {"gamma", 3})
      assert %{status: :retired, to: [{"gamma", 2}], extra: ""} = Graph.pointer(g, {"gamma", 4})

      assert %{status: :superseded, to: [{"gamma", 2}, {"gamma", 10}], extra: ""} =
               Graph.pointer(g, {"gamma", 9})

      assert Graph.status(g, {"gamma", 3}) == :retired

      # A subsystem's decision is a pointer's target too (apsu#91).
      assert %{status: :superseded, line: "Superseded by gamma/part#1.", extra: ""} =
               Graph.pointer(g, {"gamma", 11})
    end

    test "a pointer to a subsystem's decision reads its qualified target" do
      g =
        Graph.build(
          %{
            "gamma" => "# Gamma\n\n- **#1 Old rule.** Superseded by gamma/part#2.\n",
            "gamma/part" => "# Part\n\n- **#2 New rule.** Supersedes gamma#1. The rule.\n"
          },
          %{"gamma" => "", "gamma/part" => ""}
        )

      assert %{status: :superseded, to: [{"gamma/part", 2}], extra: ""} =
               Graph.pointer(g, {"gamma", 1})
    end

    test "a pointer with more text says what it says beyond its line" do
      g = gamma()

      assert %{status: :superseded, extra: "The old text kept beside it."} =
               Graph.pointer(g, {"gamma", 5})

      assert %{status: :retired, extra: "A second line that says more."} =
               Graph.pointer(g, {"gamma", 8})
    end

    test "a supersession in part, or qualified after its ids, is no pointer, and a live rule none" do
      g = gamma()
      assert Graph.pointer(g, {"gamma", 6}) == nil
      assert Graph.pointer(g, {"gamma", 7}) == nil
      assert Graph.pointer(g, {"gamma", 2}) == nil
    end

    test "the index marks a pointer with what it points to" do
      {:ok, text} = Graph.report(gamma(), ["gamma"], root: "unused")
      lines = String.split(text, "\n")
      assert "gamma#1 (superseded by gamma#2) Old rule." in lines
      assert "gamma#3 (retired) Gone." in lines
      assert "gamma#4 (retired by gamma#2) Gone by a rule." in lines
      assert "gamma#9 (superseded by gamma#2, gamma#10) Heading pointer" in lines
      assert "gamma#2 New rule." in lines
    end

    test "what a decision's own text supersedes whole" do
      g = gamma()
      assert Graph.supersedes(g, {"gamma", 2}) == [{"gamma", 1}]
      assert Graph.supersedes(g, {"gamma", 1}) == []
    end

    test "the reason's Text until line" do
      assert Graph.text_until(gamma(), {"gamma", 1}) == 12
      assert Graph.text_until(gamma(), {"gamma", 9}) == nil
      assert Graph.text_until(gamma(), {"gamma", 3}) == nil
    end

    test "the chain shows its pointers with their marks" do
      {:ok, text} = Graph.report(gamma(), ["gamma#1"], root: "unused", chain: true)
      assert text =~ "chain: gamma#1 -> gamma#2"
      assert text =~ "== gamma#1 (superseded by gamma#2) (systems/gamma.md:3)\n"
      assert text =~ "== gamma#2 (systems/gamma.md:4)\n"
      refute text =~ "-- its text"
    end

    test "--text reads each pointer's old text through the git reader given" do
      old = "# Gamma\n\n- **#1 Old rule.** Rows are read by number.\n"

      git = fn
        ["log", "--merges" | _rest] -> {:ok, "abc123\n"}
        ["show", "abc123^:systems/gamma.md"] -> {:ok, old}
      end

      {:ok, text} = Graph.report(gamma(), ["gamma#1"], root: "unused", text: true, git: git)
      assert text =~ "chain: gamma#1 -> gamma#2"
      assert text =~ "-- its text until PR #12:\n- **#1 Old rule.** Rows are read by number."

      refute text =~
               "== gamma#2 (systems/gamma.md:4)\n- **#2 New rule.** Supersedes gamma#1. The rule as it stands.\n--"
    end

    test "--text says in one line why there is no text, and never fails" do
      none = fn _args -> :error end

      assert Graph.old_text(gamma(), {"gamma", 9}, none) ==
               {:none, "its reason names no `Text until PR #N.`"}

      assert Graph.old_text(gamma(), {"gamma", 1}, none) ==
               {:none, "PR #12's commit is not in this checkout's history"}

      empty = fn
        ["log" | _rest] -> {:ok, ""}
      end

      assert Graph.old_text(gamma(), {"gamma", 1}, empty) ==
               {:none, "PR #12's commit is not in this checkout's history"}

      unreadable = fn
        ["log" | _rest] -> {:ok, "abc\n"}
        ["show" | _rest] -> :error
      end

      assert Graph.old_text(gamma(), {"gamma", 1}, unreadable) ==
               {:none, "systems/gamma.md cannot be read before PR #12"}

      missing = fn
        ["log" | _rest] -> {:ok, "abc\n"}
        ["show" | _rest] -> {:ok, "# Gamma\n"}
      end

      assert Graph.old_text(gamma(), {"gamma", 1}, missing) ==
               {:none, "gamma#1 is not in systems/gamma.md before PR #12"}
    end
  end

  @delta ~S"""
  # Delta

  - **#1 Rows are read by number.** A read names its number.
  - **#2 Old rows go.** Rows older than a year are dropped.
  - **#3 Rows are read by key.** (Proposed by task #9's decision transfer, not built.) Supersedes #1. Keys are strings.
  - **#4 Nothing is dropped.** (Proposed by task #9's decision transfer, not built.) Retires #2.
  - **#5 Built rule.** (Proposed by task #8's decision transfer; built by task #8.) Supersedes #6.
  - **#6 Replaced rule.** Superseded by #5.
  - **#7 A built rule with a note.** (Proposed amendment by #3, not built: keys.) Supersedes #8.
  - **#8 Older.** Superseded by #7.
  """

  defp delta, do: Graph.build(%{"delta" => @delta}, %{})

  describe "proposed decisions (apsu#90)" do
    test "a decision marked proposed and not built is proposed; a built mark or a note on a built rule is not" do
      g = delta()
      assert Graph.proposed?(g, {"delta", 3})
      assert Graph.proposed?(g, {"delta", 4})
      refute Graph.proposed?(g, {"delta", 5})
      refute Graph.proposed?(g, {"delta", 7})
      refute Graph.proposed?(g, {"delta", 1})
    end

    test "what a proposed decision changes whole stays live, marked as pending" do
      g = delta()
      assert Graph.status(g, {"delta", 1}) == nil
      assert Graph.status(g, {"delta", 2}) == nil
      assert Graph.pending(g, {"delta", 1}) == [{{"delta", 3}, "supersedes"}]
      assert Graph.pending(g, {"delta", 2}) == [{{"delta", 4}, "retires"}]

      {:ok, text} = Graph.report(g, ["delta"], root: "unused")
      lines = String.split(text, "\n")

      assert "delta#1 (to be superseded by delta#3 (proposed)) Rows are read by number." in lines
      assert "delta#2 (to be retired by delta#4 (proposed)) Old rows go." in lines
      assert "delta#3 (proposed) Rows are read by key." in lines
      assert "delta#6 (superseded by delta#5) Replaced rule." in lines
    end

    test "once built, its change takes effect" do
      g = delta()
      assert Graph.pending(g, {"delta", 6}) == []
      assert Graph.status(g, {"delta", 6}) == :superseded
      assert Graph.status(g, {"delta", 8}) == :superseded

      built =
        Graph.build(
          %{
            "delta" =>
              String.replace(@delta, "(Proposed by task #9's decision transfer, not built.) ", "")
          },
          %{}
        )

      assert Graph.status(built, {"delta", 1}) == :superseded
      assert Graph.status(built, {"delta", 2}) == :retired
      assert Graph.pending(built, {"delta", 1}) == []
    end

    test "the chain and a decision's neighbours show the proposed successor and the pending note" do
      {:ok, text} = Graph.report(delta(), ["delta#1"], root: "unused", chain: true)
      assert text =~ "chain: delta#1 -> delta#3"
      assert text =~ "== delta#1 (to be superseded by delta#3 (proposed)) (systems/delta.md:3)\n"
      assert text =~ "== delta#3 (proposed) (systems/delta.md:5)\n"

      {:ok, text} = Graph.report(delta(), ["delta#1"], root: "unused", code_dirs: [])
      assert text =~ "  delta#3 [supersedes] (proposed) Rows are read by key."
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
               "alpha#3 (superseded by alpha#4) Rows are read by number.",
               "alpha#2 (superseded) Alpha writes rows.",
               "alpha#5 Keys are short.",
               "beta#2 Beta reads alpha's rows."
             ]
    end

    test "a word matches the start of a word, never its middle" do
      assert Graph.search(graph(), ["ead"]) == {:ok, "no decision matches: ead"}

      assert Graph.search(graph(), ["numb"]) ==
               {:ok, "alpha#3 (superseded by alpha#4) Rows are read by number.\nalpha#11 Eleven."}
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
      for args <- [
            ["search"],
            ["search", "rows", "--chain"],
            ["search", "rows", "--text"],
            ["alpha", "--system", "alpha"]
          ] do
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
                   "  alpha#3 [supersedes] (superseded by alpha#4) Rows are read by number.",
                   "changed by:",
                   "  alpha#5 [amends] Keys are short.",
                   "cited by:",
                   "  alpha#3 (superseded by alpha#4) Rows are read by number.",
                   "  alpha#5 Keys are short.",
                   "  beta#2 Beta reads alpha's rows.",
                   "  beta#3 Old rules go.",
                   "code: none"
                 ],
                 "\n"
               )
    end
  end

  describe "--text against a repository" do
    @describetag :tmp_dir

    test "a merge commit, else a squash commit, names the PR; the text is read before it", %{
      tmp_dir: root
    } do
      git!(root, ["init", "-q", "-b", "main"])
      write(root, "systems/gamma.md", "# Gamma\n\n- **#1 Old rule.** Rows are read by number.\n")
      commit!(root, "start")

      git!(root, ["checkout", "-q", "-b", "feature"])
      write(root, "systems/gamma.md", @gamma)
      write(root, "systems/gamma.reasons.md", @gamma_reasons)
      commit!(root, "point gamma#1")
      git!(root, ["checkout", "-q", "main"])

      git!(root, [
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@t",
        "merge",
        "-q",
        "--no-ff",
        "-m",
        "Merge pull request #12 from x/feature",
        "feature"
      ])

      {:ok, text} = Graph.report(Graph.load(root), ["gamma#1"], root: root, text: true)
      assert text =~ "-- its text until PR #12:\n- **#1 Old rule.** Rows are read by number."

      write(root, "systems/gamma.reasons.md", String.replace(@gamma_reasons, "PR #12", "PR #13"))
      commit!(root, "Squashed change (#13)")
      write(root, "systems/gamma.md", @gamma <> "\n- **#11 Later.** Text.\n")
      commit!(root, "after")

      {:ok, text} = Graph.report(Graph.load(root), ["gamma#1"], root: root, text: true)
      assert text =~ "-- its text until PR #13:\n- **#1 Old rule.** Superseded by gamma#2."

      write(root, "systems/gamma.reasons.md", String.replace(@gamma_reasons, "PR #12", "PR #99"))
      {:ok, text} = Graph.report(Graph.load(root), ["gamma#1"], root: root, text: true)
      assert text =~ "-- its text: PR #99's commit is not in this checkout's history"
    end
  end

  defp git!(root, args) do
    {_out, 0} = System.cmd("git", ["-C", root | args], stderr_to_stdout: true)
  end

  defp commit!(root, message) do
    git!(root, ["add", "-A"])
    git!(root, ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", message])
  end

  defp write(root, path, text) do
    path = Path.join(root, path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, text)
  end
end
