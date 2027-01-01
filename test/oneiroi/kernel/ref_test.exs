defmodule Oneiroi.RefTest do
  @moduledoc """
  The reference grammar (`Oneiroi.Ref`): every form it parses and
  builds, and the fixture the client's copy is held to
  (`client/src/next/chat/cite.test.ts` reads the same file), so the two
  cannot drift apart unseen.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Ref
  alias Oneiroi.Ref.Grammar

  @grammar "../../fixtures/ref/grammar.json"
           |> Path.expand(__DIR__)
           |> File.read!()
           |> Jason.decode!()

  @corpus "../../fixtures/ref/corpus.json"
          |> Path.expand(__DIR__)
          |> File.read!()
          |> Jason.decode!()

  defp pattern, do: Ref.pattern(Ref.record_kinds() ++ @grammar["document_kinds"])

  defp shape(o, text) do
    canonical =
      case Grammar.canonical(o, @grammar["server"]) do
        {:ok, c} -> c
        {:refused, _} -> nil
      end

    shaped = %{
      "string" => o.string,
      "form" => Atom.to_string(o.form),
      "spelling" => Atom.to_string(o.spelling),
      "at" => text |> binary_part(0, o.at) |> String.codepoints() |> length(),
      "kind" => o.kind,
      "ref" => o.ref,
      "scope" => o.scope,
      "server" => o.server,
      "identity" => o.identity,
      "pin" => o.pin,
      "anchor" => o.anchor,
      "canonical" => canonical,
      "count" => o.count
    }

    if o.malformed, do: Map.put(shaped, "malformed", o.malformed), else: shaped
  end

  test "20. A folder, read alike" do
    assert Grammar.version() == 6
    assert @grammar["grammar_version"] == 6

    text = "lily:folder/work/influencer/task-12/@a1b2c3d"
    assert [o] = Ref.extract(text, pattern())
    assert o.spelling == :short
    assert [%{spelling: :canonical}] = Ref.extract("lily@home.example:folder/work/x/", pattern())

    assert %{
             kind: "folder",
             ref: "work/influencer/task-12/",
             pin: "a1b2c3d",
             identity: "folder/work/influencer/task-12/"
           } = o

    assert {:ok, "lily@home.example:folder/work/influencer/task-12/@a1b2c3d"} =
             Ref.canonical(o, @grammar["server"])

    assert [%{malformed: "malformed pin"}] = Ref.extract("lily:folder/x/@xyz", pattern())

    assert [%{spelling: :canonical, malformed: "malformed pin"}] =
             Ref.extract("lily@home.example:folder/x/@xyz", pattern())

    assert [%{spelling: :short, identity: "folder/x.md"}] =
             Ref.extract("lily@home.example:folder/x", pattern())

    assert [] = Ref.extract("`#{text}`", pattern())
  end

  test "21. Disagreement fails" do
    assert Grammar.version() == @grammar["grammar_version"]

    for entry <- @grammar["texts"] do
      %{"text" => text, "citations" => cited} = entry
      agree(text, pattern(), cited)
      if cited == [], do: assert(is_binary(entry["why"]), text)
    end

    for entry <- @corpus["texts"] do
      %{"text" => text, "occurrences" => cited} = entry
      agree(text, Ref.pattern(~w(writing keepsake)), cited)
    end

    examples = Enum.flat_map(@grammar["texts"], & &1["citations"])

    kinds =
      Ref.record_kinds() ++
        Ref.root_kinds() ++ Grammar.house_kinds() ++ Grammar.code_kinds() ++ Grammar.rule_kinds()

    for kind <- Enum.uniq(kinds) do
      assert Enum.any?(examples, &(&1["kind"] == kind)), "No shared text for kind #{kind}"
    end

    assert Enum.sort(Enum.map(Grammar.spellings(), &Atom.to_string/1)) ==
             Enum.sort(Enum.uniq(Enum.map(examples, & &1["spelling"])))
  end

  defp agree(text, kinds, cited) do
    found = Ref.extract(text, kinds, pulls_repo: @grammar["pulls_repo"])
    assert length(found) == length(cited), "#{text}: number of occurrences"

    for {o, expected} <- Enum.zip(found, cited) do
      actual = shape(o, text)
      shared = Map.delete(expected, "bare")

      for field <- Enum.uniq(Map.keys(shared) ++ Map.keys(actual)) do
        assert Map.fetch(actual, field) == Map.fetch(shared, field),
               "#{text}: #{field} for #{expected["string"]}"
      end
    end
  end

  test "the shared table: every parser's reading, the server's held to it (apsu#65)" do
    assert Ref.record_kinds() == @grammar["record_kinds"]
    assert Ref.root_kinds() == @grammar["root_kinds"]
    assert Grammar.house_kinds() == @grammar["house_kinds"]
    assert Grammar.code_kinds() == @grammar["code_kinds"]

    for %{"kind" => kind, "ref" => ref, "path" => path} <- @grammar["document_paths"],
        do: assert(Ref.document_path(kind, ref) == path)

    assert Grammar.queue_kinds() == @grammar["queue_kinds"]

    assert Enum.map(Grammar.decision_documents(), fn {dir, name} -> "#{dir}/#{name}" end) ==
             @grammar["decision_documents"]

    for %{"kind" => kind, "ref" => ref, "exact" => exact} <- @grammar["refs"],
        do: assert(Grammar.exact_ref?(kind, ref) == exact, "#{kind}/#{ref}")
  end

  test "the decision table is the tree's: every systems/ and screens/ document but a README and a reasons sibling (apsu#70)" do
    root = Path.expand("../../..", __DIR__)

    tree =
      for dir <- ~w(systems screens),
          file <- Path.wildcard(Path.join([root, dir, "*.md"])),
          name = Path.basename(file, ".md"),
          name != "README" and not String.ends_with?(name, ".reasons"),
          do: "#{dir}/#{name}"

    assert Enum.sort(tree) == @grammar["decision_documents"]
  end

  test "a decision's short form is stored as written and needs the repository named (seshat#169)" do
    [o] = Ref.extract("see sunna#151.", pattern())
    assert %{kind: "decision", ref: "systems/sunna/151", scope: nil, identity: nil} = o
    assert Grammar.canonical(o, "home.example") == {:ok, "sunna#151"}

    # A name both directories held, unprefixed, would be plain text; the
    # prefix is read for a name its directory holds alone too.
    assert [%{ref: "systems/sunna/151"}] = Ref.extract("system:sunna#151", pattern())
    assert [] = Ref.extract("screen:sunna#151", pattern())

    assert [] =
             Ref.extract("sunna#0151 lily:bookmark/1#sunna", pattern())
             |> Enum.filter(&(&1.kind == "decision"))
  end

  # A subsystem's name spelled in two parts: the `docs` check resolves
  # every decision citation in the tree, and sunna has no queue file yet.
  @sub "sunna/" <> "queue"

  test "a subsystem's decision is its system's document's, unprefixed (apsu#91)" do
    assert [o] = Ref.extract("see #{@sub}#3.", pattern(), pulls_repo: "o/r")

    assert %{
             kind: "decision",
             ref: "systems/sunna/queue/3",
             identity: "o/r/systems/sunna/queue/3"
           } = o

    assert Grammar.canonical(o, "home.example") == {:ok, "#{@sub}#3"}

    for prose <- ["nosuch/queue#3", "system:#{@sub}#3", "screen:#{@sub}#3", "x/#{@sub}#3"],
        do:
          assert(
            Ref.extract(prose, pattern()) |> Enum.filter(&(&1.kind == "decision")) == [],
            prose
          )
  end

  test "T<n> is a house task's short form, stored as written; its house the caller's or the reader's (apsu#92)" do
    assert [o] = Ref.extract("Waiting on T12.", pattern())
    assert %{form: :house, kind: "task", ref: "12", scope: nil, spelling: :short_task} = o
    assert Grammar.canonical(o, nil) == {:ok, "T12"}

    assert [%{scope: "house/strut"}] = Ref.extract("T12", pattern(), house: "strut")

    for prose <- ["T012", "AT12", "T12x", "T-1", "T12/3", "`T12`", "lily:writing/T12"],
        do:
          assert(Ref.extract(prose, pattern()) |> Enum.filter(&(&1.kind == "task")) == [], prose)
  end

  test "a bare #n where one citation is expected is refused as ambiguous, naming the forms (apsu#92)" do
    assert {:ambiguous, words} = Ref.ambiguous_number(" #9 ")
    assert words =~ "#9 is ambiguous"
    for form <- ["T9", "PR #9", "letter #9", "<system>#9"], do: assert(words =~ form)

    for other <- ["T9", "sunna#9", "#9a", "9", "PR #9", nil],
        do: assert(Ref.ambiguous_number(other) == :ok, inspect(other))

    assert Ref.extract("#9", pattern()) == []
  end

  test "the corpus: shapes from a resident's own documents, with no known difference left" do
    slug = @corpus["slug"]

    for %{"text" => text, "citations" => cited} = entry <- @corpus["texts"] do
      refute Map.has_key?(entry, "client"), text

      found =
        for %{scope: ^slug} = o <-
              Ref.extract(text, Ref.pattern(Ref.record_kinds() ++ ~w(writing keepsake))),
            do:
              if(o.pin,
                do: %{"kind" => o.kind, "ref" => o.ref, "pin" => o.pin},
                else: %{"kind" => o.kind, "ref" => o.ref}
              )

      assert found == cited, text
    end
  end

  test "extract: a resident's, a house's and a succession's, in order, each distinct string once with its count" do
    text =
      "lily:bookmark/3 then house/strut:thread/t-1@abcdef1 and succession/lily-2:doc/a/b.md, " <>
        "lily:bookmark/3 again, house/strut:doc/x.md."

    assert [
             %{
               slug: "lily",
               kind: "bookmark",
               ref: "3",
               target: "lily:bookmark/3",
               count: 2,
               ordinal: 1
             },
             %{
               slug: "house/strut",
               kind: "thread",
               ref: "t-1",
               pin: "abcdef1",
               target: "house/strut:thread/t-1@abcdef1",
               ordinal: 2
             },
             %{
               slug: "succession/lily-2",
               kind: "doc",
               ref: "a/b.md",
               target: "succession/lily-2:doc/a/b.md",
               ordinal: 3
             },
             %{slug: "house/strut", kind: "doc", ref: "x.md", ordinal: 4}
           ] = Ref.extract(text, pattern())
  end

  test "canonical: the server is needed, and its absence is named, never guessed (apsu#64)" do
    [own, code] = Ref.extract("lily:design/x and github/o/r:pr/3", pattern())
    assert Grammar.canonical(own, nil) == {:refused, :server_name_absent}
    assert Grammar.canonical(code, nil) == {:ok, "github/o/r:pr/3"}

    [legacy] = Ref.extract("github:pr/3", pattern())
    assert legacy.scope == nil
    assert Grammar.canonical(legacy, nil) == {:refused, :no_repository}

    assert {:ok, %{kind: "pr", identity: "o/r/3"}} =
             Grammar.parse(" github:pr/3 ", pattern(), pulls_repo: "o/r")

    assert Grammar.parse("lily:bookmark/1 lily:bookmark/2", pattern()) == :error
    assert Grammar.server?("home.example")
    refute Grammar.server?("localhost")
    refute Grammar.server?("Home.Example")
  end

  test "a pull request in any spelling is one target, stored in its full form (sunna#212)" do
    full = {:ok, %{repo: "o/r", number: 7, full: "github/o/r:pr/7"}}
    assert Ref.pull_request("github/o/r:pr/7", nil) == full
    assert Ref.pull_request(" https://github.com/o/r/pull/7 ", nil) == full
    assert Ref.pull_request("github:pr/7", "o/r") == full
    assert Ref.pull_request("github:pr/7", nil) == :error
    assert Ref.pull_request("github/o/r:file/a.ex@abcdef0", "o/r") == :error
    assert Ref.pull_request("lily:design/x.md", "o/r") == :error
    assert Ref.pull_request(nil, "o/r") == :error

    for spelling <- ["github/o/r:pr/7", "https://github.com/o/r/pull/7", "github:pr/7"],
        do: assert(Ref.pull_request?(spelling), spelling)

    refute Ref.pull_request?("github:pr/x")
    refute Ref.pull_request?("see github/o/r:pr/7")
  end

  test "the whole forms: a house's, a succession's, a housemate's, and the split" do
    assert {:ok, %{house: "strut", kind: "thread", ref: "t-1", path: "threads/t-1", at: nil}} =
             Ref.parse_house(" house/strut:thread/t-1 ")

    assert {:ok, %{kind: "doc", path: "a.md", at: "abcdef1"}} =
             Ref.parse_house("house/strut:doc/a.md@abcdef1")

    assert Ref.parse_house("lily:bookmark/1") == :error
    assert Ref.parse_house(nil) == :error

    assert {:ok, %{succession: "lily-2", kind: "thread", path: "threads/t"}} =
             Ref.parse_succession("succession/lily-2:thread/t")

    assert Ref.parse_succession("succession/lily:thread/t") == :error

    assert Ref.parse_housemate("scarlett:writing/a.md@abcdef1") ==
             {:ok, "scarlett", "writing/a.md", "abcdef1"}

    assert Ref.parse_housemate("scarlett:writing/a.md") == {:ok, "scarlett", "writing/a.md", nil}
    assert Ref.parse_housemate("house:writing/a.md") == :error
    assert Ref.parse_housemate(3) == :error
    assert Ref.housemate("scarlett", "writing/a.md", "abcdef1") == "scarlett:writing/a.md@abcdef1"

    assert Ref.split("lily:bookmark/8") == {:ok, "lily", "bookmark/8"}
    assert Ref.split("not a citation") == :error
  end

  test "the built forms: a citation, a house's, a succession's, a pin, a target" do
    assert Ref.format("lily", "bookmark", 8) == "lily:bookmark/8"
    assert Ref.house("strut", "doc", "a.md") == "house/strut:doc/a.md"
    assert Ref.succession("lily-2", "thread", "t") == "succession/lily-2:thread/t"
    assert Ref.pinned("a.md", nil) == "a.md"
    assert Ref.pinned("a.md", "abcdef1") == "a.md@abcdef1"
    assert Ref.target("bookmark", 8) == "bookmark/8"
    assert Ref.target("journal", ["2026-11-01", 3]) == "journal/2026-11-01/3"
    assert Ref.target("transcript", ["k", nil]) == "transcript/k/"
    assert Ref.parse_target("bookmark/8") == {:ok, "bookmark", "8"}
    assert Ref.parse_target("bookmark/") == :error
    assert Ref.document_path("journal", ~D[2026-11-01]) == "journal/2026-11-01.md"
  end

  test "bookmark numbers carry the slug they were cited under; names_kind? reads any form" do
    assert Ref.bookmark_numbers("after lily:bookmark/3 and scarlett:bookmark/8x, x:bookmark/") ==
             [{"lily", 3}, {"scarlett", 8}]

    assert Ref.names_kind?("house/strut:thread/t-1", ~w(thread))
    assert Ref.names_kind?("lily:bookmark/1", ~w(transcript bookmark))
    refute Ref.names_kind?("lily:writing/a", ~w(transcript bookmark))
  end

  test "the kind table yields exactly the lists each site held by hand (kumbukumbu#127)" do
    alias Oneiroi.Ref.Kinds

    # As memory.ex, citations.ex and label_propagation.ex wrote them.
    assert Kinds.taggable() ==
             ~w(bookmark conversation turn position prediction date figure document journal habit seed)

    assert Kinds.classifiable() == ~w(journal letter self_letter)

    # A letter and a letter to her next self are citable by apsu#70; an
    # outside message and a drafted reply by apsu#71.
    assert Kinds.citable() ==
             ~w(bookmark position prediction date figure transcript habit seed noun alias observation statement candidate soul commitment web doc letter self_letter message reply_draft)

    assert Kinds.unlabelled() ==
             ~w(position prediction date figure habit soul commitment web doc message reply_draft)

    assert Kinds.taggable() == @grammar["taggable_kinds"]
    assert Kinds.classifiable() == @grammar["classifiable_kinds"]
    assert Ref.record_kinds() == Kinds.citable()
    assert %{owner: :eunomia, id: :number, taggable: true} = Kinds.row("position")
    assert Kinds.row("nothing") == nil
    assert Kinds.owned_by(:ethos) == ~w(habit seed commitment)
    assert length(Kinds.all()) == 28

    # C0's columns (kumbukumbu#128, janus#123).
    assert Kinds.raw() == ~w(bookmark journal transcript letter scene thread)

    assert Kinds.c0(:row) ==
             ~w(position prediction date figure habit seed noun alias observation statement candidate commitment web doc memory)

    assert Kinds.c0(:record) == ~w(bookmark transcript letter self_letter)
    assert Kinds.c0(:file) == ~w(journal scene)
    assert Kinds.c0(:line) == ~w(soul)
  end
end
