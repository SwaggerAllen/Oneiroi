defmodule Oneiroi.Apsu.Docs.SubsystemsTest do
  @moduledoc """
  Subsystem files (apsu#91), read off fixture trees: the two id forms,
  a legacy id resolved where it now lives, a subsystem's own namespace,
  the index, the sub-index and search, the rendered list, and the split
  with its check.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Docs.Graph
  alias Oneiroi.Apsu.Docs.Split
  alias Oneiroi.Apsu.Docs.Subsystems
  alias Oneiroi.Apsu.Docs.Tree

  # A split system of no roster: its top file keeps #1, #2 and #6; its
  # rows subsystem holds legacy #3 and #5 and its own #1 and #2.
  @top ~S"""
  ---
  paths:
    - lib/alpha.ex
  legacy: 6
  ---
  # Alpha

  ## Subsystems

  <!-- oneiroi:subsystems -->
  - **rows**: The rows alpha keeps. (`systems/alpha/rows.md`)
  <!-- /oneiroi:subsystems -->

  ## #1 Owns

  Nothing but the boundary.

  - **#2 A system-wide rule.** Every subsystem keeps it.
  - **#6 Old keys.** Superseded by alpha#5.
  """

  @rows ~S"""
  ---
  paths:
    - lib/alpha/rows/**
  scope: The rows alpha keeps.
  ---
  # alpha/rows

  ## #1 Owns

  The rows.

  - **alpha#3 Rows are written once.** Reads alpha#2; see #2 here.
  - **alpha#5 Keys are short.** Supersedes alpha#6.
  - **#2 Rows are read by key.** Extends alpha#3.
  """

  @rows_reasons ~S"""
  # alpha/rows: reasons

  ## alpha#3
  A row written twice is two rows.

  ## #2
  A key does not change.
  """

  @beta ~S"""
  # Beta

  - **#1 Beta reads rows.** Cites alpha/rows#2 and alpha#3, never alpha/rows#9.
  """

  defp graph,
    do:
      Graph.build(
        %{"alpha" => @top, "alpha/rows" => @rows, "beta" => @beta},
        %{"alpha/rows" => @rows_reasons}
      )

  describe "the files" do
    test "a path under systems/ is a top file, a subsystem file, a reasons sibling or an appendix" do
      assert Tree.doc_path("systems/sunna.md") == {:top, "sunna"}
      assert Tree.doc_path("systems/sunna/queue.md") == {:sub, "sunna/queue"}
      assert Tree.doc_path("systems/sunna.reasons.md") == :reasons
      assert Tree.doc_path("systems/sunna/queue.reasons.md") == :reasons
      assert Tree.doc_path("systems/brain/tools.families.md") == :appendix
      # Tolerated until brain's split renames it.
      assert Tree.doc_path("systems/brain/tool-families.md") == :appendix
      assert Tree.doc_path("systems/README.md") == nil
      assert Tree.doc_path("systems/a/b/c.md") == nil
      assert Tree.doc_path("screens/chat.md") == nil
    end

    test "a subsystem file reads both id forms; a top file only the bare one, as always" do
      assert Tree.decision_refs(@rows, "alpha/rows") == %{
               {"alpha/rows", 1} => [8],
               {"alpha", 3} => [12],
               {"alpha", 5} => [13],
               {"alpha/rows", 2} => [14]
             }

      top = "- **#1 One.**\n- **alpha#3 Not a definition here.**\n"
      assert Tree.decision_refs(top, "alpha") == %{{"alpha", 1} => [1]}
      assert Tree.foreign_ids(top, "alpha") == []

      foreign = "- **beta#4 Filed in the wrong namespace.**\n- **alpha/other#1 Nor here.**\n"
      assert Tree.decision_refs(foreign, "alpha/rows") == %{}
      assert Tree.foreign_ids(foreign, "alpha/rows") == [{"beta#4", 1}, {"alpha/other#1", 2}]
    end

    test "front matter scalars are read with their lines" do
      assert Tree.front(@rows, "scope") == {:ok, "The rows alpha keeps.", 4}
      assert Tree.front(@top, "legacy") == {:ok, "6", 4}
      assert Tree.front(@beta, "scope") == :none
    end
  end

  describe "the graph" do
    test "a legacy id resolves in the subsystem file that now holds it, with its reason there" do
      assert {:ok, d} = Graph.fetch(graph(), {"alpha", 3})
      assert d.path == "systems/alpha/rows.md" and d.doc == "alpha/rows"
      assert d.title == "Rows are written once."
      assert {_line, "A row written twice is two rows."} = Graph.reason(graph(), {"alpha", 3})
    end

    test "a bare id in a subsystem file is its own namespace's; a qualified one anywhere" do
      g = graph()
      assert {"alpha/rows", 2} in g.cites[{"alpha", 3}]
      assert {"alpha", 2} in g.cites[{"alpha", 3}]
      assert Graph.cited_by(g, {"alpha/rows", 2}) == [{"alpha", 3}, {"beta", 1}]
      assert {_line, "A key does not change."} = Graph.reason(g, {"alpha/rows", 2})
    end

    test "changes and pointers work across a top file and its subsystem files" do
      g = graph()
      assert Graph.changed_by(g, {"alpha", 6}) == [{{"alpha", 5}, "supersedes"}]
      assert Graph.status(g, {"alpha", 6}) == :superseded

      assert %{status: :superseded, to: [{"alpha", 5}], extra: ""} =
               Graph.pointer(g, {"alpha", 6})

      assert Graph.changed_by(g, {"alpha", 3}) == [{{"alpha/rows", 2}, "extends"}]
    end

    test "the system's index is its top file's, then its subsystems; a subsystem's is its file's" do
      assert {:ok, index} = Graph.report(graph(), ["alpha"], root: "unused")

      assert index ==
               Enum.join(
                 [
                   "alpha#1 Owns",
                   "alpha#2 A system-wide rule.",
                   "alpha#6 (superseded by alpha#5) Old keys.",
                   "subsystems:",
                   "  alpha/rows: The rows alpha keeps. (systems/alpha/rows.md, 4 decisions)"
                 ],
                 "\n"
               )

      assert {:ok, sub} = Graph.report(graph(), ["alpha/rows"], root: "unused")

      assert sub ==
               Enum.join(
                 [
                   "alpha/rows#1 Owns",
                   "alpha#3 Rows are written once.",
                   "alpha#5 Keys are short.",
                   "alpha/rows#2 Rows are read by key."
                 ],
                 "\n"
               )
    end

    test "both id forms are arguments, and a missing one is named where it was looked for" do
      assert Graph.parse("alpha/rows#2") == {:ref, {"alpha/rows", 2}}
      assert Graph.parse("alpha/rows") == {:system, "alpha/rows"}

      assert {:ok, text} =
               Graph.report(graph(), ["alpha#3", "alpha/rows#2"], root: "unused", chain: true)

      assert text =~ "== alpha#3 (systems/alpha/rows.md:12)"
      assert text =~ "chain: alpha/rows#2"

      assert Graph.report(graph(), ["alpha#4"], root: "unused") ==
               {:unknown, "alpha#4: no such decision in systems/alpha.md or its subsystem files"}

      assert Graph.report(graph(), ["alpha/rows#9"], root: "unused") ==
               {:unknown, "alpha/rows#9: no such decision in systems/alpha/rows.md"}
    end

    test "search covers every file and prints qualified ids; --system takes the whole system" do
      assert {:ok, keys} = Graph.search(graph(), ["key"], system: "alpha")

      assert keys ==
               "alpha#5 Keys are short.\nalpha#6 (superseded by alpha#5) Old keys.\nalpha/rows#2 Rows are read by key."

      assert {:ok, "no decision in systems/beta.md matches: key"} =
               Graph.search(graph(), ["key"], system: "beta")

      assert {:ok, hits} = Graph.search(graph(), ["rows"])
      assert hits =~ "alpha#3 Rows are written once."
      assert hits =~ "beta#1 Beta reads rows."

      assert {:ok, "alpha#3 Rows are written once."} =
               Graph.search(graph(), ["written"], system: "alpha/rows")
    end

    @tag :tmp_dir
    test "a tree with a subsystem file loads, an appendix beside it is no doc", %{tmp_dir: root} do
      files = %{
        "systems/alpha.md" => @top,
        "systems/alpha/rows.md" => @rows,
        "systems/alpha/rows.reasons.md" => @rows_reasons,
        "systems/alpha/rows.families.md" => "- **#1 A table row, no decision.**\n"
      }

      for {path, text} <- files do
        File.mkdir_p!(Path.dirname(Path.join(root, path)))
        File.write!(Path.join(root, path), text)
      end

      g = Graph.load(root)
      assert Map.keys(g.systems) |> Enum.sort() == ["alpha", "alpha/rows"]
      assert {_line, "A row written twice is two rows."} = Graph.reason(g, {"alpha", 3})
    end
  end

  describe "the rendered list" do
    test "renders in name order, into its markers, and reads its files back" do
      entries = [
        %{ns: "alpha/zed", scope: "Last."},
        %{ns: "alpha/rows", scope: "The rows alpha keeps."}
      ]

      assert Subsystems.render(entries) ==
               "- **rows**: The rows alpha keeps. (`systems/alpha/rows.md`)\n- **zed**: Last. (`systems/alpha/zed.md`)"

      assert {:ok, rendered} = Subsystems.render_into(@top, entries)
      assert Subsystems.files(rendered) == ["systems/alpha/rows.md", "systems/alpha/zed.md"]
      assert {:ok, ^rendered} = Subsystems.render_into(rendered, entries)
      assert {:missing, _why} = Subsystems.render_into(@beta, entries)
      assert {:error, _line, _why} = Subsystems.block("<!-- oneiroi:subsystems -->\n- x\n")
    end
  end

  describe "the split" do
    @source ~S"""
    ---
    paths:
      - lib/gamma.ex
      - lib/gamma/**
    ---
    # Gamma

    ## #1 Owns

    The things.

    ## #2 Decisions

    - **#3 Things are counted.** See #4 and PR #5; beta#2, #6 are beta's. Task #8, UTS #51 and `Work · #9` are no decisions.
    - **#4 Counts are kept.** Supersedes #7. Ranges: #3 to #4.
    - **#5 A system-wide rule.** It stays.
    - **#7 Old counts.** Superseded by gamma#4.

    ## #8 Depends on

    Boundary deps, as `lib/gamma.ex` declares them: none.
    """

    @source_reasons ~S"""
    # gamma: reasons

    ## #3
    Counting is cheap; see #5.

    ## #4
    Kept counts survive.

    ## #7
    Text until PR #9.
    """

    @plan ~S"""
    # gamma's split
    top_paths:
      - lib/gamma.ex
    subsystems:
      counts:
        scope: Counting things and keeping the counts.
        paths:
          - lib/gamma/counts/**
        decisions: [3, 4, 7]
    """

    defp split! do
      {:ok, plan} = Split.parse_plan(@plan)
      source = %{top: @source, reasons: @source_reasons}
      {:ok, files} = Split.split("gamma", source, plan, names: ["beta"])
      {plan, source, files}
    end

    test "the plan's subset is read, and a line outside it named" do
      assert {:ok, %{top_paths: ["lib/gamma.ex"], subsystems: [sub]}} = Split.parse_plan(@plan)

      assert sub == %{
               name: "counts",
               scope: "Counting things and keeping the counts.",
               paths: ["lib/gamma/counts/**"],
               decisions: [3, 4, 7]
             }

      assert {:error, 3, _why} = Split.parse_plan("subsystems:\n  counts:\n    colour: red\n")

      assert {:error, _line, "#3 is in two subsystems"} =
               Split.parse_plan(
                 "subsystems:\n  a:\n    scope: A.\n    paths:\n      - x\n    decisions: [3]\n  b:\n    scope: B.\n    paths:\n      - y\n    decisions:\n      - 3\n"
               )
    end

    test "moves each decision and its reason byte for byte, its bare ids qualified, and splits the front matter" do
      {_plan, _source, files} = split!()
      counts = files["systems/gamma/counts.md"]

      assert counts =~ "scope: Counting things and keeping the counts.\n"
      assert counts =~ "  - lib/gamma/counts/**\n"
      assert counts =~ "<!-- oneiroi:stub"

      assert counts =~
               "- **gamma#3 Things are counted.** See gamma#4 and PR #5; beta#2, #6 are beta's. Task #8, UTS #51 and `Work · #9` are no decisions.\n"

      assert counts =~
               "- **gamma#4 Counts are kept.** Supersedes gamma#7. Ranges: gamma#3 to gamma#4.\n"

      assert counts =~ "- **gamma#7 Old counts.** Superseded by gamma#4.\n"

      reasons = files["systems/gamma/counts.reasons.md"]
      assert reasons =~ "## gamma#3\nCounting is cheap; see gamma#5."
      assert reasons =~ "## gamma#7\nText until PR #9."

      top = files["systems/gamma.md"]
      assert top =~ "paths:\n  - lib/gamma.ex\nlegacy: 8\n---"
      refute top =~ "lib/gamma/**"
      assert top =~ "- **#5 A system-wide rule.** It stays."
      refute top =~ "Things are counted"
      assert Subsystems.files(top) == ["systems/gamma/counts.md"]
      assert top =~ "## #8 Depends on"

      assert files["systems/gamma.reasons.md"] == "# gamma: reasons\n"
    end

    test "verifies: every old decision resolves with its text and reason, apart from the qualified ids" do
      {_plan, source, files} = split!()
      assert Split.verify("gamma", source, files, names: ["beta"]) == []

      g =
        Graph.build(
          Map.new(
            for({p, t} <- files, {k, ns} <- [Tree.doc_path(p)], k in [:top, :sub], do: {ns, t})
          ),
          %{}
        )

      assert {:ok, %{path: "systems/gamma/counts.md"}} = Graph.fetch(g, {"gamma", 3})
      assert {:ok, %{path: "systems/gamma.md"}} = Graph.fetch(g, {"gamma", 5})
    end

    test "verify names a decision whose text, reason or place drifted" do
      {_plan, source, files} = split!()

      edited =
        Map.update!(files, "systems/gamma/counts.md", &String.replace(&1, "PR #5", "PR #6"))

      assert ["gamma#3: its text in systems/gamma/counts.md is not the old text" <> _] =
               Split.verify("gamma", source, edited, names: ["beta"])

      unqualified =
        Map.update!(
          files,
          "systems/gamma/counts.md",
          &String.replace(&1, "See gamma#4", "See #4")
        )

      assert [_one] = Split.verify("gamma", source, unqualified, names: ["beta"])

      reason =
        Map.update!(
          files,
          "systems/gamma/counts.reasons.md",
          &String.replace(&1, "cheap", "dear")
        )

      assert ["gamma#3: its reason in systems/gamma/counts.reasons.md is not the old reason" <> _] =
               Split.verify("gamma", source, reason, names: ["beta"])

      lost =
        Map.update!(
          files,
          "systems/gamma.md",
          &String.replace(&1, "- **#5 A system-wide rule.** It stays.\n", "")
        )

      assert ["gamma#5: in no file of the split"] =
               Split.verify("gamma", source, lost, names: ["beta"])
    end

    test "a plan id the file does not define, or a subsystem file that exists, writes nothing" do
      {:ok, plan} = Split.parse_plan(String.replace(@plan, "[3, 4, 7]", "[3, 40]"))

      assert {:refused, "gamma#40: no such decision in systems/gamma.md"} =
               Split.split("gamma", %{top: @source, reasons: nil}, plan)

      {:ok, plan} = Split.parse_plan(@plan)

      assert {:refused, "systems/gamma/counts.md already exists" <> _} =
               Split.split("gamma", %{top: @source, reasons: nil}, plan,
                 existing: ["systems/gamma/counts.md"]
               )
    end
  end
end
