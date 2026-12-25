defmodule Oneiroi.Apsu.Policies.DocsSubsystemsTest do
  @moduledoc """
  The `docs` check across a split system's top file and subsystem files
  (apsu#91), on fixture trees: ownership, ids per namespace, the legacy
  ceiling, the rendered list, the stub, citations, pointers, settings,
  tables and Boundary deps.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Policies.Docs

  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-docs-sub-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    write_tree!(dir, base())
    {:ok, dir: dir}
  end

  @systems [
    %{doc: "alpha", slug: "alpha", module: Oneiroi.Alpha, settings: ["ALPHA_LIMIT"]},
    %{doc: "beta", slug: "beta", module: Oneiroi.Beta, settings: []}
  ]

  defp base do
    %{
      "systems/alpha.md" => """
      ---
      paths:
        - lib/oneiroi/alpha.ex
      legacy: 5
      ---

      # alpha

      ## Subsystems

      <!-- oneiroi:subsystems -->
      - **rows**: The rows alpha keeps. (`systems/alpha/rows.md`)
      <!-- /oneiroi:subsystems -->

      ## #1 Owns

      Its boundary.

      - **#2 A system-wide rule.** Every subsystem keeps it; see alpha/rows#2.
      - **#5 Old rows.** Superseded by alpha#3.

      ## #4 Depends on

      The union of its subsystems' Depends on.
      """,
      "systems/alpha.reasons.md" => "# alpha: reasons\n\n## #5\nText until PR #1.\n",
      "systems/alpha/rows.md" => """
      ---
      paths:
        - lib/oneiroi/alpha/**
        - priv/repo/migrations/*_alpha.exs
      scope: The rows alpha keeps.
      ---

      # alpha/rows

      ## #1 Owns

      The table `alpha_thing` and its setting `ALPHA_LIMIT`.

      - **alpha#3 Rows are written once.** Supersedes alpha#5. See #2 and alpha#2.
      - **#2 Rows are read by key.** Extends alpha#3.

      ## #3 Depends on

      Boundary deps, as `Oneiroi.Alpha.Rows` declares them: none.
      """,
      "systems/alpha/rows.reasons.md" => "# alpha/rows: reasons\n\n## alpha#3\nOnce is enough.\n",
      "systems/alpha/rows.families.md" =>
        "- **#2 A table row, never a decision.**\n- **#2 Nor this.**\n",
      "systems/beta.md" => """
      ---
      paths:
        - lib/oneiroi/beta.ex
      ---

      # beta

      - **#3 Another rule** (alpha#3, alpha/rows#2).

      ## #5 Depends on

      Boundary deps, as `lib/oneiroi/beta.ex` declares them: alpha.
      """,
      "systems/README.md" => """
      # Unowned

      ```oneiroi:unowned
      systems/*.md
      systems/*/*.md
      design/**
      ```
      """,
      "design/oneiroi-spec.md" => "# spec\n",
      "lib/oneiroi/alpha.ex" => """
      defmodule Oneiroi.Alpha do
        use Boundary, deps: [Oneiroi, Jason]
      end
      """,
      "lib/oneiroi/alpha/store.ex" => "# the store (alpha#3, alpha/rows#2)\n",
      "lib/oneiroi/beta.ex" => """
      defmodule Oneiroi.Beta do
        use Boundary, deps: [Oneiroi, Oneiroi.Alpha]
      end
      """,
      "priv/repo/migrations/1_alpha.exs" => """
      defmodule M do
        def change do
          projection :alpha_thing, scope: :resident do
            add(:x, :text)
          end
        end
      end
      """
    }
  end

  defp write_tree!(dir, files) do
    for {path, body} <- files do
      full = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, body)
    end
  end

  defp check(dir, overrides \\ %{}) do
    write_tree!(dir, overrides)

    tracked =
      dir
      |> Path.join("**")
      |> Path.wildcard(match_dot: true)
      |> Enum.filter(&File.regular?/1)
      |> Enum.map(&Path.relative_to(&1, dir))

    Docs.check(dir, %{tracked: tracked, systems: @systems, floors: %{}})
  end

  defp edit!(dir, path, from, to) do
    full = Path.join(dir, path)
    body = File.read!(full)
    assert String.contains?(body, from), from
    File.write!(full, String.replace(body, from, to))
  end

  @rows "systems/alpha/rows.md"
  @top "systems/alpha.md"

  test "a split system whose files agree with the tree is clean, an appendix beside them unread",
       %{dir: dir} do
    assert check(dir) == []
  end

  describe "file maps" do
    test "a file is owned by exactly one of the top file or a subsystem", %{dir: dir} do
      edit!(
        dir,
        @top,
        "  - lib/oneiroi/alpha.ex\n",
        "  - lib/oneiroi/alpha.ex\n  - lib/oneiroi/alpha/**\n"
      )

      assert check(dir) == [
               "lib/oneiroi/alpha/store.ex: docs: claimed by alpha and alpha/rows alike"
             ]
    end

    test "a subsystem file without a file map is reported", %{dir: dir} do
      edit!(
        dir,
        @rows,
        "paths:\n  - lib/oneiroi/alpha/**\n  - priv/repo/migrations/*_alpha.exs\n",
        ""
      )

      problems = check(dir)

      assert "#{@rows}:1: docs: a system doc carries its file map as paths: front matter" in problems

      assert Enum.any?(
               problems,
               &(&1 =~ "lib/oneiroi/alpha/store.ex: docs: in no system's file map")
             )
    end
  end

  describe "ids per namespace" do
    test "a legacy id defined in the top file and a subsystem file alike is numbered twice", %{
      dir: dir
    } do
      edit!(dir, @top, "- **#5 Old rows.**", "- **#3 Twice.**\n- **#5 Old rows.**")

      assert Enum.any?(
               check(dir),
               &(&1 =~
                   ~r/^systems\/alpha\/rows\.md:\d+: docs: alpha#3 is numbered twice \(systems\/alpha\.md:\d+ and here\)/)
             )
    end

    test "a subsystem's own number used twice in its file is reported; the same number in two namespaces is not",
         %{dir: dir} do
      edit!(
        dir,
        @rows,
        "- **#2 Rows are read by key.**",
        "- **#2 Rows are read by key.**\n- **#2 Again.**"
      )

      assert [twice] = check(dir)
      assert twice =~ "alpha/rows#2 is numbered twice (lines"
    end

    test "a legacy id past the top file's legacy ceiling, a foreign opening and a missing ceiling are reported",
         %{dir: dir} do
      edit!(
        dir,
        @rows,
        "- **#2 Rows",
        "- **alpha#9 A new rule numbered as a legacy one.**\n- **beta#7 Filed here.**\n- **#2 Rows"
      )

      problems = check(dir)
      assert Enum.any?(problems, &(&1 =~ "alpha#9 is past alpha's legacy numbers (legacy: 5)"))
      assert Enum.any?(problems, &(&1 =~ "beta#7 is opened in alpha/rows's file"))

      edit!(dir, @top, "legacy: 5\n", "")

      assert Enum.any?(
               check(dir),
               &(&1 =~ "#{@top}:1: docs: a split system's top file says legacy:")
             )
    end
  end

  describe "the rendered list" do
    test "a scope that changed is drift until rendered", %{dir: dir} do
      edit!(dir, @rows, "scope: The rows alpha keeps.", "scope: The rows, kept.")
      assert [drift] = check(dir)
      assert drift =~ "#{@top}:11: docs: its subsystem list is not the render"
    end

    test "a split system without the markers, and a subsystem without a scope, are reported", %{
      dir: dir
    } do
      edit!(dir, @top, "<!-- oneiroi:subsystems -->\n", "")
      edit!(dir, @top, "<!-- /oneiroi:subsystems -->\n", "")

      assert Enum.any?(
               check(dir),
               &(&1 =~ "has subsystem files and no <!-- oneiroi:subsystems --> list")
             )

      write_tree!(dir, base())
      edit!(dir, @rows, "scope: The rows alpha keeps.\n", "")
      problems = check(dir)

      assert "#{@rows}:1: docs: a subsystem file carries its one-line scope: in its front matter" in problems
    end

    test "the split's stub is reported until it is written", %{dir: dir} do
      edit!(dir, @rows, "# alpha/rows\n", "# alpha/rows\n\n<!-- oneiroi:stub: write it -->\n")
      assert [stub] = check(dir)
      assert stub =~ "the split's stub is still here"
    end

    test "a subsystem file with no top file is reported", %{dir: dir} do
      write_tree!(dir, %{"systems/gamma/rows.md" => "---\npaths: []\nscope: x\n---\n"})

      assert Enum.any?(
               check(dir),
               &(&1 =~ "a subsystem file of gamma, which has no systems/gamma.md")
             )
    end
  end

  describe "citations" do
    test "a subsystem's id it does not define, or a subsystem with no file, is reported", %{
      dir: dir
    } do
      write_tree!(dir, %{
        "lib/oneiroi/alpha/more.ex" => "# alpha/rows#9 and alpha/none#1 and alpha#3\n"
      })

      assert check(dir) == [
               "lib/oneiroi/alpha/more.ex:1: docs: alpha/rows#9 names no decision of systems/alpha/rows.md",
               "lib/oneiroi/alpha/more.ex:1: docs: alpha/none#1 names no decision of systems/alpha/none.md"
             ]
    end

    test "internal citations in a subsystem file are reported", %{dir: dir} do
      edit!(dir, @rows, "Extends alpha#3.", "Extends alpha#3, as letter #12 asked.")
      assert [letter] = check(dir)
      assert letter =~ "#{@rows}:" and letter =~ "letter #12 is a house letter"
    end
  end

  describe "pointers across files" do
    test "a whole supersession in a subsystem file is answered by a pointer back in the top file",
         %{dir: dir} do
      edit!(
        dir,
        @top,
        "- **#5 Old rows.** Superseded by alpha#3.",
        "- **#5 Old rows.** Still live."
      )

      assert [finding] = check(dir)
      assert finding =~ "alpha#3 supersedes alpha#5, which is not a pointer back to it"
    end
  end

  describe "settings and tables" do
    test "a setting or a table named in a subsystem file is named in the system's docs", %{
      dir: dir
    } do
      assert check(dir) == []
      edit!(dir, @rows, "The table `alpha_thing` and its setting `ALPHA_LIMIT`.", "Rows.")
      problems = check(dir)
      assert Enum.any?(problems, &(&1 =~ "names no ALPHA_LIMIT"))
      assert Enum.any?(problems, &(&1 =~ "names no alpha_thing"))
    end
  end

  describe "Boundary deps" do
    test "a subsystem without its line is reported, and the union of other systems is the export's",
         %{dir: dir} do
      edit!(dir, @rows, "declares them: none.", "declares them: beta.")
      assert [union] = check(dir)

      assert union =~
               "#{@top}: docs: the union of its subsystems' Depends on: its Boundary deps line lists [\"beta\"]"

      edit!(dir, @rows, "Boundary deps, as `Oneiroi.Alpha.Rows` declares them: beta.", "")
      assert ["#{@rows}: docs: its Depends on carries no" <> _] = check(dir)
    end

    test "a subsystem's line is checked against its nested boundary once that module exists", %{
      dir: dir
    } do
      write_tree!(dir, %{
        "lib/oneiroi/alpha/rows.ex" => """
        defmodule Oneiroi.Alpha.Rows do
          use Boundary, deps: [Oneiroi.Beta]
        end
        """
      })

      assert [nested] = check(dir)

      assert nested =~
               "#{@rows}: docs: its Boundary deps line lists []; its nested boundary's deps are [\"beta\"]"
    end

    test "a nested boundary's dep on its own parent is listed, and is no dep of the system's",
         %{dir: dir} do
      write_tree!(dir, %{
        "lib/oneiroi/alpha/rows.ex" => """
        defmodule Oneiroi.Alpha.Rows do
          use Boundary, deps: [Oneiroi.Alpha]
        end
        """
      })

      edit!(dir, @rows, "declares them: none.", "declares them: alpha.")
      assert [] = check(dir)
    end

    test "a line naming neither a system nor a sibling subsystem is reported", %{dir: dir} do
      edit!(dir, @rows, "declares them: none.", "declares them: alpha/rows, gamma.")

      assert [
               "#{@rows}: docs: its Boundary deps line lists gamma, which is no system and no subsystem of alpha"
             ] =
               check(dir)
    end
  end
end
