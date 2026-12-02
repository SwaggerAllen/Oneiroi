defmodule Oneiroi.Apsu.Policies.DocsTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Docs.Glob
  alias Oneiroi.Apsu.Policies.Docs

  # Each test writes a small tree of its own and runs the check on it with
  # a roster of two systems; never `File.cd!/2`, the cwd is process-global.
  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-docs-#{System.unique_integer([:positive])}")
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
        - lib/oneiroi/alpha/**
        - lib/oneiroi/alpha.ex
        - priv/repo/migrations/*_alpha.exs
      ---

      # alpha

      ## #1 Owns

      The table `alpha_thing` and its setting `ALPHA_LIMIT`.

      ## #2 Standing decisions

      - **#3 A rule.** Cited by beta#3 and spec §6.3.

      ## #4 Depends on

      Boundary deps, as `lib/oneiroi/alpha.ex` declares them: none.
      """,
      "systems/beta.md" => """
      ---
      paths:
        - lib/oneiroi/beta.ex
      ---

      # beta

      - **#3 Another rule** (alpha#3).

      ## #5 Depends on

      Boundary deps, as `lib/oneiroi/beta.ex` declares them: alpha.
      """,
      "systems/README.md" => """
      # Unowned

      ```oneiroi:unowned
      systems/*.md
      screens/**
      design/**
      ```

      ```oneiroi:retired-settings
      ALPHA_OLD alpha#3
      ```
      """,
      "screens/inbox.md" => "---\npaths: []\n---\n\n# inbox\n\n## #1 Shows\n",
      "design/oneiroi-spec.md" => "# spec\n\n## 6. Systems\n\n### 6.3 memory\n",
      "lib/oneiroi/alpha.ex" => """
      defmodule Oneiroi.Alpha do
        use Boundary, deps: [Oneiroi, Jason]
      end
      """,
      "lib/oneiroi/alpha/store.ex" => "# the store (alpha#3)\n",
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

          projection :alpha_gone, scope: :resident do
          end

          drop(table(:alpha_gone))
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

    Docs.check(dir, %{tracked: tracked, systems: @systems})
  end

  defp edit!(dir, path, from, to) do
    full = Path.join(dir, path)
    body = File.read!(full)
    assert String.contains?(body, from)
    File.write!(full, String.replace(body, from, to))
  end

  test "a tree whose documents agree with it is clean", %{dir: dir} do
    assert check(dir) == []
  end

  describe "file maps" do
    test "a glob matching nothing is reported at its line", %{dir: dir} do
      edit!(
        dir,
        "systems/beta.md",
        "  - lib/oneiroi/beta.ex\n",
        "  - lib/oneiroi/beta.ex\n  - lib/gone/**\n"
      )

      assert check(dir) == ["systems/beta.md:4: docs: lib/gone/** matches no file git tracks"]
    end

    test "a file in no map and not listed unowned is reported", %{dir: dir} do
      assert check(dir, %{"bin/dev" => "#!/bin/sh\n"}) ==
               [
                 "bin/dev: docs: in no system's file map and not listed unowned in systems/README.md"
               ]
    end

    test "a file listed unowned needs no map", %{dir: dir} do
      edit!(dir, "systems/README.md", "design/**\n", "design/**\nbin/**\n")
      assert check(dir, %{"bin/dev" => "#!/bin/sh\n"}) == []
    end

    test "two globs claiming one file collide", %{dir: dir} do
      edit!(
        dir,
        "systems/beta.md",
        "  - lib/oneiroi/beta.ex\n",
        "  - lib/oneiroi/beta.ex\n  - lib/oneiroi/alpha/*.ex\n"
      )

      assert check(dir) == ["lib/oneiroi/alpha/store.ex: docs: claimed by alpha and beta alike"]
    end

    test "an exact path is the narrower claim over a glob", %{dir: dir} do
      edit!(
        dir,
        "systems/beta.md",
        "  - lib/oneiroi/beta.ex\n",
        "  - lib/oneiroi/beta.ex\n  - lib/oneiroi/alpha/store.ex\n"
      )

      assert check(dir) == []
    end

    test "a screen's glob must match, though a screen owns nothing", %{dir: dir} do
      assert check(dir, %{
               "screens/home.md" => "---\npaths:\n  - client/src/home/**\n---\n# home\n"
             }) ==
               ["screens/home.md:3: docs: client/src/home/** matches no file git tracks"]
    end

    test "a system doc without a file map is reported", %{dir: dir} do
      edit!(dir, "systems/beta.md", "---\npaths:\n  - lib/oneiroi/beta.ex\n---\n", "")

      assert "systems/beta.md:1: docs: a system doc carries its file map as paths: front matter" in check(
               dir
             )
    end
  end

  test "a number used twice in one doc is reported", %{dir: dir} do
    edit!(dir, "systems/beta.md", "## #5 Depends on", "## #3 Depends on")

    assert check(dir) == [
             "systems/beta.md:10: docs: #3 is numbered twice (lines 8 and 10); numbers are never reused"
           ]
  end

  describe "citations" do
    test "a decision its doc does not define is reported, in code as in docs", %{dir: dir} do
      assert check(dir, %{"lib/oneiroi/alpha/x.ex" => "# alpha#9 and gamma#1 (no such doc)\n"}) ==
               ["lib/oneiroi/alpha/x.ex:1: docs: alpha#9 names no decision of systems/alpha.md"]
    end

    test "a prefixed citation reads that kind's doc", %{dir: dir} do
      screen = %{"screens/alpha.md" => "---\npaths: []\n---\n# alpha\n\n## #1 Shows\n"}
      code = %{"lib/oneiroi/alpha/x.ex" => "# system:alpha#3, alpha#1, screen:alpha#3\n"}

      assert check(dir, Map.merge(screen, code)) ==
               [
                 "lib/oneiroi/alpha/x.ex:1: docs: screen:alpha#3 names no decision of screens/alpha.md"
               ]
    end

    test "a spec section the spec has not is reported", %{dir: dir} do
      assert check(dir, %{"lib/oneiroi/alpha/x.ex" => "# spec §6.3 holds, spec §6.4 does not\n"}) ==
               [
                 "lib/oneiroi/alpha/x.ex:1: docs: spec §6.4 names no section of design/oneiroi-spec.md"
               ]
    end
  end

  describe "settings" do
    test "a setting no config/0 declares is reported", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "- **#3 A rule.**", "- **#3 A rule, `ALPHA_GONE`.**")

      assert check(dir) == [
               "systems/alpha.md:16: docs: ALPHA_GONE is declared by no config/0 (named retired in systems/README.md if a decision retired it)"
             ]
    end

    test "a setting listed retired may still be named", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "- **#3 A rule.**", "- **#3 A rule, once `ALPHA_OLD`.**")
      assert check(dir) == []
    end

    test "a retired setting declared again is reported", %{dir: dir} do
      edit!(dir, "systems/README.md", "ALPHA_OLD alpha#3", "ALPHA_LIMIT alpha#3")

      assert check(dir) == [
               "systems/README.md:10: docs: ALPHA_LIMIT is listed retired and declared again"
             ]
    end

    test "a declared setting its own doc never names is reported", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "and its setting `ALPHA_LIMIT`", "")

      assert check(dir) == [
               "systems/alpha.md: docs: names no ALPHA_LIMIT, which alpha's config/0 declares"
             ]
    end
  end

  describe "tables" do
    test "a table its migrations make and keep is named in the doc", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "The table `alpha_thing`", "The table")

      assert check(dir) == [
               "systems/alpha.md: docs: names no alpha_thing, a table its migrations make"
             ]
    end
  end

  describe "Boundary deps" do
    test "a line that differs from the export module's deps is reported", %{dir: dir} do
      edit!(dir, "systems/beta.md", "declares them: alpha.", "declares them: none.")

      assert check(dir) == [
               ~s(systems/beta.md: docs: its Boundary deps line lists []; the export module's deps are ["alpha"])
             ]
    end

    test "a Depends on without the line is reported", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "Boundary deps, as `lib/oneiroi/alpha.ex` declares them: none.",
        ""
      )

      assert check(dir) == [
               "systems/alpha.md: docs: its Depends on carries no `Boundary deps, as ... declares them: ...` line"
             ]
    end
  end

  test "the files are the ones git tracks", %{dir: dir} do
    git!(dir, ["init", "-q"])
    git!(dir, ["add", "systems/alpha.md"])
    assert Docs.tracked(dir) == {:ok, ["systems/alpha.md"]}
  end

  test "a tree that is not a repository is reported, not guessed at" do
    dir = Path.join(System.tmp_dir!(), "oneiroi-docs-bare-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    assert {:problem, "docs: git ls-files failed under " <> _rest} = Docs.tracked(dir)
  end

  test "this repository's documents agree with it" do
    assert Docs.run("systems/*.md") == []
  end

  describe "globs" do
    test "match as the file maps write them" do
      assert Regex.match?(Glob.compile("lib/x/**"), "lib/x/a/b.ex")
      refute Regex.match?(Glob.compile("lib/x/**"), "lib/xy.ex")
      assert Regex.match?(Glob.compile("a/**/b.ex"), "a/b.ex")
      assert Regex.match?(Glob.compile("a/**/b.ex"), "a/c/d/b.ex")
      assert Regex.match?(Glob.compile("m/*_sunna.exs"), "m/1_sunna.exs")
      refute Regex.match?(Glob.compile("m/*_sunna.exs"), "m/x/1_sunna.exs")
      assert Regex.match?(Glob.compile("m/*[0-9]_ethos.exs"), "m/20_ethos.exs")
      refute Regex.match?(Glob.compile("m/*[0-9]_ethos.exs"), "m/2_kumbukumbu_ethos.exs")
      assert Regex.match?(Glob.compile("c/{a,b}.ts"), "c/b.ts")
      assert Regex.match?(Glob.compile(".github/x.yml"), ".github/x.yml")
      refute Regex.match?(Glob.compile("a.b"), "axb")
    end

    test "an exact path is a literal" do
      assert Glob.literal?("lib/oneiroi/brain.ex")
      refute Glob.literal?("lib/oneiroi/*.ex")
      refute Glob.literal?("m/*[0-9]_ethos.exs")
    end
  end

  defp git!(dir, args) do
    {_out, 0} = System.cmd("git", ["-C", dir | args], stderr_to_stdout: true)
  end
end
