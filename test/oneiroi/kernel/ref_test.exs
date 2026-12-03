defmodule Oneiroi.RefTest do
  @moduledoc """
  The reference grammar (`Oneiroi.Ref`): every form it parses and
  builds, and the fixture the client's copy is held to
  (`client/src/next/chat/cite.test.ts` reads the same file), so the two
  cannot drift apart unseen.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Ref

  @grammar "../../fixtures/ref/grammar.json"
           |> Path.expand(__DIR__)
           |> File.read!()
           |> Jason.decode!()

  @corpus "../../fixtures/ref/corpus.json"
          |> Path.expand(__DIR__)
          |> File.read!()
          |> Jason.decode!()

  defp pattern, do: Ref.pattern(Ref.record_kinds() ++ ~w(writing keepsake))

  test "the fixture the client reads is the server's grammar" do
    assert Ref.record_kinds() == @grammar["record_kinds"]
    assert Ref.root_kinds() == @grammar["root_kinds"]
    slug = @grammar["slug"]

    for %{"text" => text, "citations" => cited} <- @grammar["texts"] do
      found =
        for %{slug: ^slug, kind: kind, ref: ref} <- Ref.extract(text, pattern()),
            do: %{"kind" => kind, "ref" => ref}

      assert found == cited, text
    end

    for %{"kind" => kind, "ref" => ref, "path" => path} <- @grammar["document_paths"],
        do: assert(Ref.document_path(kind, ref) == path)
  end

  test "the corpus: shapes from a resident's own documents, read as the server reads them" do
    slug = @corpus["slug"]

    for %{"text" => text, "citations" => cited} <- @corpus["texts"] do
      found =
        for %{slug: ^slug, kind: kind, ref: ref} <- Ref.extract(text, pattern()),
            do: %{"kind" => kind, "ref" => ref}

      assert found == cited, text
    end
  end

  test "extract: a resident's, a house's and a succession's, in order, each once, numbered" do
    text =
      "lily:bookmark/3 then house/strut:thread/t-1@abcdef1 and succession/lily-2:doc/a/b.md, " <>
        "lily:bookmark/3 again, house/strut:doc/x.md."

    assert [
             %{slug: "lily", kind: "bookmark", ref: "3", target: "lily:bookmark/3", ordinal: 1},
             %{
               slug: "house/strut",
               kind: "thread",
               ref: "t-1@abcdef1",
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

    assert Kinds.citable() ==
             ~w(bookmark position prediction date figure transcript habit seed soul commitment web doc)

    assert Kinds.unlabelled() ==
             ~w(position prediction date figure habit soul commitment web doc)

    assert Kinds.taggable() == @grammar["taggable_kinds"]
    assert Kinds.classifiable() == @grammar["classifiable_kinds"]
    assert Ref.record_kinds() == Kinds.citable()
    assert %{owner: :eunomia, id: :number, taggable: true} = Kinds.row("position")
    assert Kinds.row("nothing") == nil
    assert Kinds.owned_by(:ethos) == ~w(habit seed commitment)
    assert length(Kinds.all()) == 21

    # C0's columns (kumbukumbu#128, janus#123).
    assert Kinds.raw() == ~w(bookmark journal transcript letter scene thread)

    assert Kinds.c0(:row) ==
             ~w(position prediction date figure habit seed commitment web doc memory)

    assert Kinds.c0(:record) == ~w(bookmark transcript letter self_letter)
    assert Kinds.c0(:file) == ~w(journal scene)
    assert Kinds.c0(:line) == ~w(soul)
  end
end
