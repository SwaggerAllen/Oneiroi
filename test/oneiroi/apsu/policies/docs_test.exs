defmodule Oneiroi.Apsu.Policies.DocsTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Docs.Glob
  alias Oneiroi.Apsu.Docs.Tree
  alias Oneiroi.Apsu.Policies.Docs

  @undeclared "is declared by no config/0 (listed proposed in systems/README.md if a decision transfer proposes it, or retired if a decision retired it)"

  @cites "a standing doc cites only decision ids, repository files and pull requests (apsu#55)"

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

  defp check(dir, overrides \\ %{}, systems \\ @systems, floors \\ %{}) do
    write_tree!(dir, overrides)

    tracked =
      dir
      |> Path.join("**")
      |> Path.wildcard(match_dot: true)
      |> Enum.filter(&File.regular?/1)
      |> Enum.map(&Path.relative_to(&1, dir))

    Docs.check(dir, %{tracked: tracked, systems: systems, floors: floors})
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
               "systems/alpha.md:16: docs: ALPHA_GONE #{@undeclared}"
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

    # apsu#62: the proposed list. The fixture's README ends at line 11, so
    # an appended block's first entry is at line 14; alpha's line 16 is
    # its #3 rule.
    defp propose!(dir, entries) do
      full = Path.join(dir, "systems/README.md")

      File.write!(
        full,
        File.read!(full) <> "\n```oneiroi:proposed-settings\n" <> entries <> "```\n"
      )
    end

    defp name_new!(dir),
      do: edit!(dir, "systems/alpha.md", "- **#3 A rule.**", "- **#3 A rule, `ALPHA_NEW`.**")

    @declaring [
      %{
        doc: "alpha",
        slug: "alpha",
        module: Oneiroi.Alpha,
        settings: ["ALPHA_LIMIT", "ALPHA_NEW"]
      },
      %{doc: "beta", slug: "beta", module: Oneiroi.Beta, settings: []}
    ]

    test "a setting listed proposed by a well-formed entry may be named", %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\n")
      assert check(dir) == []
    end

    test "with no entry, the undeclared report names both lists", %{dir: dir} do
      name_new!(dir)
      assert [problem] = check(dir)
      assert problem == "systems/alpha.md:16: docs: ALPHA_NEW #{@undeclared}"
      assert problem =~ "listed proposed in systems/README.md"
      assert problem =~ "or retired"
    end

    test "an entry whose setting a config/0 declares is reported, naming the system",
         %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\n")

      assert check(dir, %{}, @declaring) == [
               "systems/README.md:14: docs: ALPHA_NEW is listed proposed and alpha's config/0 declares it; take the entry off"
             ]
    end

    test "with the entry taken off, the declared setting is held as any is", %{dir: dir} do
      name_new!(dir)
      assert check(dir, %{}, @declaring) == []

      edit!(dir, "systems/alpha.md", "- **#3 A rule, `ALPHA_NEW`.**", "- **#3 A rule.**")

      assert check(dir, %{}, @declaring) == [
               "systems/alpha.md: docs: names no ALPHA_NEW, which alpha's config/0 declares"
             ]
    end

    test "a name listed both proposed and retired is reported", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "- **#3 A rule.**", "- **#3 A rule, once `ALPHA_OLD`.**")
      propose!(dir, "ALPHA_OLD alpha#3\n")

      assert check(dir) == [
               "systems/README.md:14: docs: ALPHA_OLD is listed both proposed and retired"
             ]
    end

    test "an entry no setting doc names is an orphan", %{dir: dir} do
      propose!(dir, "ALPHA_NEW alpha#3\n")

      assert check(dir) == [
               "systems/README.md:14: docs: ALPHA_NEW is listed proposed and no setting doc names it outside the proposed and retired lists"
             ]
    end

    test "an entry beginning with no system's spine is reported", %{dir: dir} do
      propose!(dir, "GAMMA_LIMIT alpha#3\n")

      assert check(dir) == [
               "systems/README.md:14: docs: GAMMA_LIMIT is listed proposed and begins with no system's spine, so no doc's naming of it is read"
             ]
    end

    test "an entry citing no decision is the Citations rule's alone, and still exempts",
         %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#9\n")

      assert check(dir) == [
               "systems/README.md:14: docs: alpha#9 names no decision of systems/alpha.md"
             ]
    end

    test "an entry exempts its name in a screen doc and the spec too", %{dir: dir} do
      propose!(dir, "ALPHA_NEW alpha#3\n")

      assert check(dir, %{
               "screens/inbox.md" =>
                 "---\npaths: []\n---\n\n# inbox\n\n## #1 Shows `ALPHA_NEW`\n",
               "design/oneiroi-spec.md" =>
                 "# spec\n\n## 6. Systems\n\n### 6.3 memory\n\nBounded by `ALPHA_NEW`.\n"
             }) == []
    end

    test "a README with no proposed block reads as an empty list", %{dir: dir} do
      name_new!(dir)
      without = check(dir)
      assert without == ["systems/alpha.md:16: docs: ALPHA_NEW #{@undeclared}"]

      propose!(dir, "")
      assert check(dir) == without
    end

    test "a transfer's tree and then its build's tree are clean", %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\n")
      assert check(dir) == []

      assert [_entry_left_in] = check(dir, %{}, @declaring)

      edit!(dir, "systems/README.md", "ALPHA_NEW alpha#3\n", "")
      assert check(dir, %{}, @declaring) == []
    end

    test "README prose outside both blocks names an entry's setting", %{dir: dir} do
      edit!(dir, "systems/README.md", "# Unowned\n", "# Unowned\n\nBounded by `ALPHA_NEW`.\n")
      propose!(dir, "ALPHA_NEW alpha#3\n")
      assert check(dir) == []
    end

    test "a malformed entry is reported at its line and exempts nothing", %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW\nALPHA_NEW alpha#3 alpha#1\nALPHA_NEW ALPHA_OTHER\n")

      malformed =
        "is listed proposed but is not one setting name and one decision citation, so it exempts nothing"

      assert check(dir) == [
               "systems/README.md:14: docs: `ALPHA_NEW` #{malformed}",
               "systems/README.md:15: docs: `ALPHA_NEW alpha#3 alpha#1` #{malformed}",
               "systems/README.md:16: docs: `ALPHA_NEW ALPHA_OTHER` #{malformed}",
               "systems/README.md:14: docs: ALPHA_NEW #{@undeclared}",
               "systems/README.md:15: docs: ALPHA_NEW #{@undeclared}",
               "systems/README.md:16: docs: ALPHA_NEW #{@undeclared}",
               "systems/README.md:16: docs: ALPHA_OTHER #{@undeclared}",
               "systems/alpha.md:16: docs: ALPHA_NEW #{@undeclared}"
             ]
    end

    # apsu#66: a name listed twice. Each repeat is reported at its own
    # line naming the first entry's; the first stays the entry.
    defp again(name, first, n),
      do:
        "systems/README.md:#{n}: docs: #{name} is listed proposed again (lines #{first} and #{n}); keep one entry"

    defp repeats(problems), do: Enum.filter(problems, &(&1 =~ "listed proposed again"))

    test "a repeat citing the same decision is reported at its line, naming the first",
         %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_NEW alpha#3\n")
      assert check(dir) == [again("ALPHA_NEW", 14, 15)]
    end

    test "a repeat citing another decision is the same single report", %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_NEW beta#3\n")
      assert check(dir) == [again("ALPHA_NEW", 14, 15)]
    end

    test "a repeat's citation is still the Citations rule's", %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_NEW alpha#9\n")

      assert Enum.sort(check(dir)) ==
               Enum.sort([
                 again("ALPHA_NEW", 14, 15),
                 "systems/README.md:15: docs: alpha#9 names no decision of systems/alpha.md"
               ])
    end

    test "a name listed three times draws two reports, each naming the first", %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_NEW alpha#3\nALPHA_NEW beta#3\n")

      assert check(dir) == [again("ALPHA_NEW", 14, 15), again("ALPHA_NEW", 14, 16)]
      refute again("ALPHA_NEW", 15, 16) in check(dir)
    end

    test "declared, the first entry draws the declared report once; deleted, no repeat is left",
         %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_NEW beta#3\n")

      declared =
        "ALPHA_NEW is listed proposed and alpha's config/0 declares it; take the entry off"

      assert check(dir, %{}, @declaring) == [
               again("ALPHA_NEW", 14, 15),
               "systems/README.md:14: docs: #{declared}"
             ]

      edit!(dir, "systems/README.md", "ALPHA_NEW alpha#3\n", "")

      assert check(dir, %{}, @declaring) == ["systems/README.md:14: docs: #{declared}"]
      assert repeats(check(dir, %{}, @declaring)) == []
    end

    test "an orphan listed twice is one orphan report, at the first, and the repeat",
         %{dir: dir} do
      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_NEW alpha#3\n")

      assert check(dir) == [
               again("ALPHA_NEW", 14, 15),
               "systems/README.md:14: docs: ALPHA_NEW is listed proposed and no setting doc names it outside the proposed and retired lists"
             ]
    end

    test "a malformed line is never the first entry: the well-formed line after it is",
         %{dir: dir} do
      name_new!(dir)
      propose!(dir, "ALPHA_NEW\nALPHA_NEW alpha#3\n")

      assert check(dir) == [
               "systems/README.md:14: docs: `ALPHA_NEW` is listed proposed but is not one setting name and one decision citation, so it exempts nothing"
             ]

      assert repeats(check(dir)) == []
    end

    test "proposed and retired is the both-lists report, never a repeat", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "- **#3 A rule.**", "- **#3 A rule, once `ALPHA_OLD`.**")
      propose!(dir, "ALPHA_OLD alpha#3\n")

      assert check(dir) == [
               "systems/README.md:14: docs: ALPHA_OLD is listed both proposed and retired"
             ]

      assert repeats(check(dir)) == []
    end

    test "two names sharing one citation are not a repeat", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.**",
        "- **#3 A rule, `ALPHA_NEW` and `ALPHA_MORE`.**"
      )

      propose!(dir, "ALPHA_NEW alpha#3\nALPHA_MORE alpha#3\n")
      assert check(dir) == []
    end

    test "a block with no repeated name, and no block, report no repeat", %{dir: dir} do
      name_new!(dir)
      assert repeats(check(dir)) == []
      assert check(dir) == ["systems/alpha.md:16: docs: ALPHA_NEW #{@undeclared}"]

      propose!(dir, "ALPHA_NEW alpha#3\n")
      assert check(dir) == []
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

  # apsu#55 and the lightening's test matrix. The lightening is an edit,
  # not a function: each case is the doc before and after it, both run
  # through `Docs.check/2`. What has a token form the check reports in the
  # before and not the after; what has none (an attribution, a house
  # quotation, a story) is held by the after's text, and the check is shown
  # not to lean on it.
  describe "internal citations" do
    test "each internal family is reported by its line; the repository forms are clean", %{
      dir: dir
    } do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        """
        - **#3 A rule.** Cited by beta#3 and spec §6.3.
          As letter #12 asked.
          See reply #2.
          After lily:design/y.md.
          In house/strut:thread/z@abc.
          Held by alpha#3, `design/oneiroi-spec.md` and PR #5.\
        """
      )

      assert check(dir) == [
               "systems/alpha.md:17: docs: letter #12 is a house letter; #{@cites}",
               "systems/alpha.md:18: docs: reply #2 is a thread reply; #{@cites}",
               "systems/alpha.md:19: docs: lily:design/y.md is a resident library citation; #{@cites}",
               "systems/alpha.md:20: docs: house/strut:thread/z@abc is a household path; #{@cites}"
             ]
    end

    test "the section-pointer family: a house document's sections, decisions and tests", %{
      dir: dir
    } do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        """
        - **#3 A rule.** Cited by beta#3 and spec §6.3.
          Scoped by Delta §5.
          As decision 11 of the design said.
          Closed by T-C10.
          Under `design/conventions.md` §14, spec §6.3 and §6.4, conventions §14.\
        """
      )

      assert check(dir, %{"design/conventions.md" => "# conventions\n"}) == [
               "systems/alpha.md:17: docs: §5 is a section pointer into a document outside the repository; #{@cites}",
               "systems/alpha.md:18: docs: decision 11 is a numbered decision of a house document; #{@cites}",
               "systems/alpha.md:19: docs: T-C10 is a test id of a house document; #{@cites}"
             ]
    end

    test "a design path git does not track is the resident's, not the repository's", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "and spec §6.3.",
        "and design/oneiroi-spec.md, design/gone.md."
      )

      assert check(dir) == [
               "systems/alpha.md:16: docs: design/gone.md is a design path git does not track; #{@cites}"
             ]
    end

    test "a form that only looks like one is reworded, and the reworded form is clean", %{
      dir: dir
    } do
      edit!(dir, "systems/alpha.md", "and spec §6.3.", "and the spec's §6.")

      assert check(dir) == [
               "systems/alpha.md:16: docs: §6 is a section pointer into a document outside the repository; #{@cites}"
             ]

      edit!(dir, "systems/alpha.md", "and the spec's §6.", "and spec §6.3.")

      edit!(
        dir,
        "systems/alpha.md",
        "Cited by beta#3",
        "Cited as `succession/<slug>-<n>:thread/<id>`, `<slug>:bookmark/42`, system:alpha#3, https://example.com/a, and by beta#3"
      )

      assert check(dir) == []
    end

    test "the head, the epigraph and heading prose are scanned; the siblings are not", %{
      dir: dir
    } do
      edit!(
        dir,
        "systems/alpha.md",
        "# alpha\n",
        "# alpha\n\n> \"The words.\" — Lily, in the house thread, reply #8\n"
      )

      edit!(
        dir,
        "systems/alpha.md",
        "## #2 Standing decisions\n",
        "## #2 Standing decisions\n\nPer letter #4.\n"
      )

      sibling = "# alpha: reasons\n\n## #3\nAs letter #12 and T-C2 held.\n"

      assert check(dir, %{"systems/alpha.reasons.md" => sibling}) == [
               "systems/alpha.md:10: docs: reply #8 is a thread reply; #{@cites}",
               "systems/alpha.md:18: docs: letter #4 is a house letter; #{@cites}"
             ]

      assert Docs.internal_citations_in(sibling, MapSet.new()) == [
               {4, "letter #12", "a house letter"},
               {4, "T-C2", "a test id of a house document"}
             ]
    end
  end

  describe "the lightening, before and after" do
    # These trees are docs written before the pointer rule (apsu#77), so
    # they run under a floor above every number in them, as the
    # repository's own old decisions do until the sweep.
    defp lightened(dir, overrides \\ %{}),
      do: check(dir, overrides, @systems, %{"alpha" => 99, "beta" => 99})

    test "decision shape: the rule stays byte for byte, the attribution and story go", %{
      dir: dir
    } do
      rule = "Every hold carries an ask, at most 500 characters."

      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        "- **#3 A rule.** (The witness, 2026-11-06.) #{rule} It came up when a hold sat a day unread."
      )

      assert lightened(dir) == []

      edit!(dir, "systems/alpha.md", " (The witness, 2026-11-06.)", "")
      edit!(dir, "systems/alpha.md", " It came up when a hold sat a day unread.", "")
      after_text = File.read!(Path.join(dir, "systems/alpha.md"))

      assert after_text =~ "- **#3 A rule.** #{rule}\n"
      refute after_text =~ "The witness"
      assert Map.has_key?(Tree.decision_ids(after_text), 3)
      assert lightened(dir) == []

      # The opening is the citation target: lose it and `alpha#3` breaks.
      edit!(dir, "systems/alpha.md", "- **#3 A rule.**", "- **A rule.**")

      assert "lib/oneiroi/alpha/store.ex:1: docs: alpha#3 names no decision of systems/alpha.md" in check(
               dir
             )
    end

    test "a reason moves to the sibling under its id, the sibling's text untouched", %{dir: dir} do
      existing = "# alpha: reasons\n\n## #3\nA rule nobody reads is no rule.\n"
      moved = "\nAn ask past 500 characters is a letter, not an ask.\n"
      assert lightened(dir, %{"systems/alpha.reasons.md" => existing}) == []

      assert lightened(dir, %{"systems/alpha.reasons.md" => existing <> moved}) == []
      after_text = File.read!(Path.join(dir, "systems/alpha.reasons.md"))
      assert String.starts_with?(after_text, existing)
      assert after_text =~ ~r/## #3\n.*\n\nAn ask past 500/
    end

    test "full retirement in the same system: one line, its clause byte for byte", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        """
        - **#3 A rule.** Cited by beta#3 and spec §6.3.
        - **#5 The old rule.** (Retired by alpha#9.)
        - **#9 The new rule.** It holds.\
        """
      )

      text = File.read!(Path.join(dir, "systems/alpha.md"))
      assert text =~ "\n- **#5 The old rule.** (Retired by alpha#9.)\n"
      assert Map.has_key?(Tree.decision_ids(text), 5)
      assert lightened(dir, %{"lib/oneiroi/alpha/x.ex" => "# alpha#5, alpha#9\n"}) == []
    end

    test "full retirement across systems keeps the replacement whole", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.\n- **#5 The old rule.** (Retired by beta#2.)"
      )

      assert lightened(dir) == [
               "systems/alpha.md:17: docs: beta#2 names no decision of systems/beta.md"
             ]

      edit!(
        dir,
        "systems/beta.md",
        "- **#3 Another rule** (alpha#3).",
        "- **#2 The new rule.**\n- **#3 Another rule** (alpha#3)."
      )

      assert lightened(dir) == []
    end

    test "a bare replacement is not a citation the audit reads, so it is left whole for a human",
         %{
           dir: dir
         } do
      whole = "- **#5 The old rule.** (Retired by #99.) The witness's rule, word for word."

      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.\n" <> whole
      )

      assert lightened(dir) == []
      assert File.read!(Path.join(dir, "systems/alpha.md")) =~ whole
    end

    test "a retirement with a remainder keeps every operative sentence and the clause", %{
      dir: dir
    } do
      partial =
        "- **#5 The arm.** (Retired by alpha#9: the arm; the run left behind stays.) The run left behind stays open until it ends."

      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.\n#{partial}\n- **#9 The new rule.**"
      )

      assert lightened(dir) == []
      assert File.read!(Path.join(dir, "systems/alpha.md")) =~ partial <> "\n"
    end

    test "successive amendments keep both pointers, and each must resolve", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        """
        - **#3 A rule.** Cited by beta#3 and spec §6.3.
        - **#5 A rule twice amended.** (Amended by alpha#7 and alpha#8.) It holds, as amended.
        - **#7 The first amendment.**\
        """
      )

      assert lightened(dir) == [
               "systems/alpha.md:17: docs: alpha#8 names no decision of systems/alpha.md"
             ]

      edit!(
        dir,
        "systems/alpha.md",
        "- **#7 The first amendment.**",
        "- **#7 The first amendment.**\n- **#8 The second.**"
      )

      assert lightened(dir) == []
    end

    test "structural preservation: headings, Owns, declarations and the deps line", %{dir: dir} do
      text = File.read!(Path.join(dir, "systems/alpha.md"))
      assert lightened(dir) == []

      for line <- [
            "## #1 Owns",
            "The table `alpha_thing` and its setting `ALPHA_LIMIT`.",
            "## #4 Depends on",
            "Boundary deps, as `lib/oneiroi/alpha.ex` declares them: none."
          ] do
        assert text =~ line
      end

      edit!(dir, "systems/alpha.md", "declares them: none.", "declares them: none (as of today).")
      assert lightened(dir) != []
    end

    test "a house quotation, attributional or operative, has no token: the after holds it", %{
      dir: dir
    } do
      edit!(
        dir,
        "systems/alpha.md",
        "- **#3 A rule.** Cited by beta#3 and spec §6.3.",
        ~s|- **#3 A rule.** (Lily: "keep it short.") "A hold is answered within the day."|
      )

      assert lightened(dir) == []

      edit!(dir, "systems/alpha.md", ~s| (Lily: "keep it short.")|, "")

      edit!(
        dir,
        "systems/alpha.md",
        ~s("A hold is answered within the day."),
        "A hold is answered within the day."
      )

      after_text = File.read!(Path.join(dir, "systems/alpha.md"))
      refute after_text =~ "Lily"
      refute after_text =~ ~s(")
      assert lightened(dir) == []
    end

    test "an epigraph keeps its words and speaker and loses its pointer; a published one stays",
         %{dir: dir} do
      house = ~s(> "From the mingled spit they made Kvasir." — Lily, retelling the Skáldskaparmál)
      published = ~s(> "Every door has two faces." — Ovid, *Fasti* 1.135)

      edit!(
        dir,
        "systems/alpha.md",
        "# alpha\n",
        "# alpha\n\n#{house} in the house thread, reply #8\n"
      )

      edit!(dir, "systems/beta.md", "# beta\n", "# beta\n\n#{published}\n")

      assert lightened(dir) == [
               "systems/alpha.md:10: docs: reply #8 is a thread reply; #{@cites}"
             ]

      edit!(dir, "systems/alpha.md", " in the house thread, reply #8", "")
      assert File.read!(Path.join(dir, "systems/alpha.md")) =~ house <> "\n"
      assert File.read!(Path.join(dir, "systems/beta.md")) =~ published <> "\n"
      assert lightened(dir) == []
    end

    test "a head quotation is told in the doc's own words", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        "# alpha\n",
        ~s|# alpha\n\nNamed in the house (Andrew, reply #6: "imbue home with stories").\n|
      )

      assert lightened(dir) == [
               "systems/alpha.md:10: docs: reply #6 is a thread reply; #{@cites}"
             ]

      edit!(
        dir,
        "systems/alpha.md",
        ~s|Named in the house (Andrew, reply #6: "imbue home with stories").|,
        "Named by Andrew, so the house's systems carry stories."
      )

      refute File.read!(Path.join(dir, "systems/alpha.md")) =~ ~s(")
      assert lightened(dir) == []
    end

    test "heading prose loses its quotation and citation; the deps line stays byte for byte", %{
      dir: dir
    } do
      deps = "Boundary deps, as `lib/oneiroi/alpha.ex` declares them: none."

      edit!(
        dir,
        "systems/alpha.md",
        "## #4 Depends on\n",
        ~s(## #4 Depends on\n\nNothing else, as letter #4 put it: "none at all".\n)
      )

      assert lightened(dir) == [
               "systems/alpha.md:20: docs: letter #4 is a house letter; #{@cites}"
             ]

      edit!(
        dir,
        "systems/alpha.md",
        ~s(Nothing else, as letter #4 put it: "none at all".),
        "Nothing else."
      )

      assert File.read!(Path.join(dir, "systems/alpha.md")) =~ "\n" <> deps <> "\n"
      assert lightened(dir) == []
    end

    test "a dependency is restated and its acceptance named by repository test paths", %{
      dir: dir
    } do
      edit!(
        dir,
        "systems/alpha.md",
        "# alpha\n",
        "# alpha\n\nThe requirement is lily:design/y.md; its §11 tests close the build.\n"
      )

      edit!(
        dir,
        "systems/alpha.md",
        "Cited by beta#3",
        "Within §4.2 of the document; cited by beta#3"
      )

      assert lightened(dir) == [
               "systems/alpha.md:10: docs: lily:design/y.md is a resident library citation; #{@cites}",
               "systems/alpha.md:10: docs: §11 is a section pointer into a document outside the repository; #{@cites}",
               "systems/alpha.md:18: docs: §4.2 is a section pointer into a document outside the repository; #{@cites}"
             ]

      edit!(
        dir,
        "systems/alpha.md",
        "The requirement is lily:design/y.md; its §11 tests close the build.",
        "Custody answers nothing before a grant; `test/oneiroi/alpha/custody_test.exs` closes the build."
      )

      edit!(
        dir,
        "systems/alpha.md",
        "Within §4.2 of the document;",
        "For a read of one resident only;"
      )

      edit!(dir, "systems/README.md", "design/**\n", "design/**\ntest/**\n")
      assert lightened(dir, %{"test/oneiroi/alpha/custody_test.exs" => "# alpha#3\n"}) == []
    end

    test "an acceptance gap is not claimed, and no test is written for it", %{dir: dir} do
      edit!(dir, "systems/alpha.md", "Cited by beta#3", "Closed by T-C2; cited by beta#3")

      assert lightened(dir) == [
               "systems/alpha.md:16: docs: T-C2 is a test id of a house document; #{@cites}"
             ]

      before = Path.wildcard(Path.join(dir, "test/**"))
      edit!(dir, "systems/alpha.md", "Closed by T-C2; cited by beta#3", "Cited by beta#3")
      assert lightened(dir) == []
      assert Path.wildcard(Path.join(dir, "test/**")) == before
    end
  end

  describe "pointers (apsu#77)" do
    @rule "- **#3 A rule.** Cited by beta#3 and spec §6.3."

    defp pointers!(dir, items, reasons) do
      edit!(dir, "systems/alpha.md", @rule, Enum.join([@rule | items], "\n"))
      check(dir, %{"systems/alpha.reasons.md" => "# alpha: reasons\n\n" <> reasons})
    end

    defp pointer_problems(problems), do: Enum.filter(problems, &(&1 =~ "(apsu#77)"))

    test "a pure pointer answering a supersession, its text's PR named, is clean", %{dir: dir} do
      assert pointers!(
               dir,
               [
                 "- **#6 Old.** Superseded by alpha#7.",
                 "- **#7 New.** Supersedes alpha#6. The whole rule.",
                 "- **#8 Gone.** Retired. Nothing replaced it."
               ],
               "## #6\nWhy.\nText until PR #12.\n\n## #8\nWhy not.\nText until PR #13.\n"
             ) == []
    end

    test "a pointer that says more than its line is reported", %{dir: dir} do
      problems =
        pointers!(
          dir,
          ["- **#6 Old.** (Superseded by beta#3.) The old text kept beside it."],
          "## #6\nText until PR #12.\n"
        )

      assert pointer_problems(problems) == [
               "systems/alpha.md:17: docs: alpha#6 is a pointer and says more than its pointer line; a decision is live or a pointer, never both (apsu#77)"
             ]
    end

    test "a whole supersession its target does not answer with a pointer back is reported", %{
      dir: dir
    } do
      problems =
        pointers!(
          dir,
          [
            "- **#6 Old.** Still live text.",
            "- **#7 New.** Supersedes alpha#6. The whole rule.",
            "- **#8 Elsewhere.** Superseded by beta#3.",
            "- **#9 Newer.** Supersedes alpha#8.",
            "- **#10 Partly.** Supersedes in part alpha#3, which stays live."
          ],
          "## #8\nText until PR #12.\n"
        )

      assert pointer_problems(problems) == [
               "systems/alpha.md:18: docs: alpha#7 supersedes alpha#6, which is not a pointer back to it (`Superseded by alpha#7.`) (apsu#77)",
               "systems/alpha.md:20: docs: alpha#9 supersedes alpha#8, which is not a pointer back to it (`Superseded by alpha#9.`) (apsu#77)"
             ]
    end

    test "an (Amended by note is reported at its line", %{dir: dir} do
      problems =
        pointers!(
          dir,
          ["- **#6 A rule.** Its text.", "  (Amended by beta#3: more.) And on."],
          ""
        )

      assert pointer_problems(problems) == [
               "systems/alpha.md:18: docs: alpha#6 carries an (Amended by ...) note; what changes a decision is computed by mix oneiroi.decision, and a change is a new decision citing it (apsu#77)"
             ]
    end

    test "a proposed successor leaves what it supersedes live, and the check waits for its build (apsu#90)",
         %{dir: dir} do
      assert pointers!(
               dir,
               [
                 "- **#6 Old.** Still the built rule.",
                 "- **#7 New.** (Proposed by task #9's decision transfer, not built.) Supersedes alpha#6. The whole rule."
               ],
               ""
             )
             |> pointer_problems() == []
    end

    test "once the proposed mark is gone, what it supersedes must be a pointer back (apsu#90)",
         %{dir: dir} do
      problems =
        pointers!(
          dir,
          [
            "- **#6 Old.** Still the built rule.",
            "- **#7 New.** (Proposed by task #9's decision transfer; built by task #9.) Supersedes alpha#6. The whole rule."
          ],
          ""
        )

      assert pointer_problems(problems) == [
               "systems/alpha.md:18: docs: alpha#7 supersedes alpha#6, which is not a pointer back to it (`Superseded by alpha#7.`) (apsu#77)"
             ]
    end

    test "a pointer answering a built successor that once was proposed is clean (apsu#90)", %{
      dir: dir
    } do
      assert pointers!(
               dir,
               [
                 "- **#6 Old.** Superseded by alpha#7.",
                 "- **#7 New.** (Proposed by task #9's decision transfer; built by task #9.) Supersedes alpha#6. The whole rule."
               ],
               "## #6\nWhy.\nText until PR #12.\n"
             )
             |> pointer_problems() == []
    end

    test "a pointer whose reason names no PR its text stood until is reported", %{dir: dir} do
      problems = pointers!(dir, ["- **#6 Old.** Retired by beta#3."], "## #6\nWhy.\n")

      assert pointer_problems(problems) == [
               "systems/alpha.md:17: docs: alpha#6 is a pointer and its reasons entry has no `Text until PR #N.` line (apsu#77)"
             ]
    end

    test "a decision at or under its system's floor is not read; one above it is", %{dir: dir} do
      edit!(
        dir,
        "systems/alpha.md",
        @rule,
        Enum.join(
          [
            @rule,
            "- **#6 Old.** (Superseded by beta#3.) Kept text (Amended by beta#3).",
            "- **#7 Newer.** (Amended by beta#3.)"
          ],
          "\n"
        )
      )

      floored = fn floor ->
        dir |> check(%{}, @systems, %{"alpha" => floor}) |> pointer_problems()
      end

      assert floored.(7) == []
      assert [_seven] = floored.(6)
      assert length(floored.(0)) == 4
    end

    test "a swept system has no floor, and a floor left is a positive number" do
      refute Map.has_key?(Docs.floors(), "apsu")
      assert Enum.all?(Docs.floors(), fn {_name, n} -> is_integer(n) and n > 0 end)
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
