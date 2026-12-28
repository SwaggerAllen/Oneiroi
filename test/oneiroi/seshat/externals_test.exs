defmodule Oneiroi.Seshat.ExternalsTest do
  @moduledoc """
  External sources (seshat#46): a web page or a GitHub document,
  commissioned by either party, fetched by the reader when asked and
  never on a clock, kept whole under external/ with its URL, instant and
  digest; cited as `<slug>:web/<key>#<anchor>` or
  `<slug>:doc/github/<owner>/<repo>/<path>#<slug>`, resolved to the
  section its anchor names; a fresh copy said changed or not, and since
  when.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Sources.ExternalCopy
  alias Oneiroi.Seshat.Sources.Externals
  alias Oneiroi.Seshat.Tables

  @page """
  # How Does Your House Remember? {#top}

  Memory is a house with rooms.

  ## Hot and cold {#hot-and-cold}

  Some memories stay warm, near the hearth.

  ## The attic

  Others are boxed and labelled, and found by the label.
  """

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    # The index mints the references, and indexes on the witness's key.
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok,
     id: resident.id,
     slug: resident.slug,
     key: key,
     witness: actor,
     lily: Actor.new(:resident, resident.id, "fake/model"),
     reader: Actor.new(:hands, "reader")}
  end

  defp tool(name, args, ctx),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: "t",
        resident: ctx.lily
      })

  # The reader's POST of a copy indexes the library, and the index copies
  # frontmatter words onto the document row: a long title (kept to 300
  # characters) and a long page heading both land whole (2026-12-12, 500).
  test "a copy whose title and page heading run past 255 characters is kept, and indexed with its title",
       ctx do
    title = String.duplicate("A very long title ", 20) |> String.trim()
    heading = String.duplicate("Heading ", 50) |> String.trim()
    assert String.length(title) > 300
    url = "https://ducktyping.substack.com/p/long"
    assert {:ok, 1, :new} = Seshat.commission_external(ctx.id, nil, url, ctx.witness)

    assert {:ok, path} =
             Seshat.external_fetched(
               ctx.id,
               1,
               %{text: "# #{heading}\n\nWords.\n", title: title},
               ctx.reader
             )

    assert %{title: kept} = Enum.find(Seshat.documents(ctx.id), &(&1.path == path))
    assert kept =~ "A very long title"
    assert String.length(kept) > 255
    assert %{status: "fetched", path: ^path} = Seshat.external(ctx.id, 1)
  end

  # The reader's POST of a copy indexes her library, and every changed
  # file of it: a house task's short form, `T<n>`, in a file of hers named
  # no scope, and its row's empty slug refused the whole run, so every
  # fetch answered 500 (2026-12-28). With no house of hers, the short form
  # is kept with no scope and reads "no house" (seshat/citations#3, apsu#92); a
  # citation longer than 255 characters is kept whole.
  @abstract """
  # Exploring the Limits of Transfer Learning with a Unified Text-to-Text Transformer

  [View PDF](https://arxiv.org/pdf/1910.10683) · Submitted on 23 Oct 2019

  > Abstract: We introduce T5, a unified framework that converts all
  > text-based language problems into a text-to-text format. See also
  > T5.1.1 and the C4 corpus.

  | Model | Params |
  |---|---|
  | T5-Small | 60M |
  | T5-11B | 11B |

  Cite as: arXiv:1910.10683 [cs.LG]
  """

  test "a copy is fetched while her library holds a house task's short form and a long citation, each kept",
       ctx do
    long = "#{ctx.slug}:writing/" <> String.duplicate("a-very-long-name-", 16)
    assert String.length(long) > 255
    note = "On T5, the model of the paper, and on T12 of no house. See #{long}.\n"
    assert {:ok, %{indexed: true}} = Seshat.write(ctx.id, "writing/reading.md", note, ctx.lily)

    url = "https://arxiv.org/abs/1910.10683"
    assert {:ok, 1, :new} = Seshat.commission_external(ctx.id, nil, url, ctx.witness)

    assert {:ok, path} =
             Seshat.external_fetched(ctx.id, 1, %{text: @abstract, title: "T5"}, ctx.reader)

    assert %{status: "fetched", path: ^path} = Seshat.external(ctx.id, 1)
    assert [%{outcome: "ok"} | _] = Seshat.index_runs(ctx.id, 10)
    # The copy is other people's words and mints nothing (seshat#46).
    assert Seshat.references(ctx.id, path) == []

    refs = ctx.id |> Seshat.references("writing/reading.md") |> Map.new(&{&1.target, &1})
    assert %{resolved: false, reason: "no house"} = refs["T5"]
    assert %{resolved: false, reason: "no house"} = refs["T12"]
    assert %{resolved: false} = refs[long]

    stored = Scope.resident(ctx.id, fn -> Tables.references("writing/reading.md") end)
    assert %{slug: nil, kind: "task", identity: "5"} = Enum.find(stored, &(&1.target == "T5"))
  end

  # A page's NUL byte, which Postgres text cannot hold, once refused the
  # index run (seshat/library#4): the index keeps the words without it,
  # so the copy is indexed and searchable, and the repository keeps the
  # page's bytes as fetched, its hash theirs, so the next run finds it
  # unchanged.
  test "a copy with a NUL byte is indexed and searchable without it, and kept byte for byte",
       ctx do
    url = "https://en.wikisource.org/wiki/Page"
    assert {:ok, 1, :new} = Seshat.commission_external(ctx.id, nil, url, ctx.witness)
    page = "# A page\n\nWords with a " <> <<0>> <> " byte in them.\n"

    assert {:ok, path} =
             Seshat.external_fetched(ctx.id, 1, %{text: page, title: "A page"}, ctx.reader)

    assert %{status: "fetched", path: ^path} = Seshat.external(ctx.id, 1)
    assert [%{outcome: "ok", refused: refused} | _] = Seshat.index_runs(ctx.id, 10)
    assert refused == %{}

    assert %{chunks: chunks, indexed_at: %DateTime{}} =
             Enum.find(Seshat.documents(ctx.id), &(&1.path == path))

    assert chunks > 0

    assert {:ok, hits, _} = Seshat.search(ctx.id, "words with a byte in them", ctx.lily)
    assert %{text: text} = Enum.find(hits, &(&1.path == path))
    assert text =~ "Words with a  byte in them."
    refute text =~ <<0>>

    {:ok, dir} = Oneiroi.SimaQian.repository_dir(ctx.id)
    assert dir |> Path.join(path) |> File.read!() =~ "Words with a " <> <<0>> <> " byte"

    # Unchanged on the next run: nothing embedded again.
    assert {:ok, %{embedded: 0}} = Seshat.index(ctx.id, ctx.witness)
  end

  test "a URL names a page by its digest, or a GitHub file by its path at its ref" do
    assert {:ok,
            %{kind: "web", key: key, url: "https://ducktyping.substack.com/p/house", ref: nil}} =
             Externals.locate("https://ducktyping.substack.com/p/house#hot")

    assert key == Externals.web_key("https://ducktyping.substack.com/p/house")
    assert String.length(key) == 16

    assert {:ok,
            %{kind: "doc", key: "github/SwaggerAllen/Oneiroi/design/oneiroi-spec.md", ref: "main"}} =
             Externals.locate(
               "https://github.com/SwaggerAllen/Oneiroi/blob/main/design/oneiroi-spec.md#5-the-brain"
             )

    assert {:ok, %{kind: "doc", key: "github/o/r/docs/a.md", ref: "abc123"}} =
             Externals.locate("https://raw.githubusercontent.com/o/r/abc123/docs/a.md")

    assert :error = Externals.locate("ftp://example.org/x")
    assert :error = Externals.locate("not a url")
  end

  test "an anchor names a heading by slug or id, else the nearest heading, else a passage" do
    assert {:heading,
            "## Hot and cold {#hot-and-cold}\n\nSome memories stay warm, near the hearth."} =
             ExternalCopy.section(@page, "hot-and-cold")

    assert {:heading, "## The attic" <> _} = ExternalCopy.section(@page, "the-attic")
    assert {:near, "## The attic" <> _} = ExternalCopy.section(@page, "attic")

    assert {:passage, "Some memories stay warm, near the hearth."} =
             ExternalCopy.section(@page, "near-the-hearth")

    assert {:missing, @page} = ExternalCopy.section(@page, "basement")
    assert {:whole, @page} = ExternalCopy.section(@page, nil)
  end

  test "commissioned once by either party, fetched by the reader, kept whole, cited by section, refetched only when asked",
       ctx do
    url = "https://ducktyping.substack.com/p/house"
    key = Externals.web_key(url)
    cite = "#{ctx.slug}:web/#{key}"

    assert tool("external_add", %{url: url}, ctx) =~ "Commissioned external source #1: #{cite}."
    assert tool("external_add", %{url: url <> "#again"}, ctx) =~ "Already commissioned as #1"
    assert {:ok, 1, :known} = Seshat.commission_external(ctx.id, nil, url, ctx.witness)
    assert [%{status: "asked", commissioned_by: "resident"}] = Seshat.externals(ctx.id, [])
    assert tool("external_read", %{number: 1}, ctx) =~ "Not done"

    # The resident cannot bring a copy: a source's words are the reader's to fetch.
    assert {:error, %{kind: :seshat_external_not_allowed}} =
             Seshat.external_fetched(ctx.id, 1, %{text: "made up", title: "x"}, ctx.lily)

    assert {:ok, path} =
             Seshat.external_fetched(
               ctx.id,
               1,
               %{text: @page, title: "How Does Your House Remember?"},
               ctx.reader
             )

    # Named for a person browsing the folder (seshat#74); the key still leads.
    assert path == "external/web/#{key}-how-does-your-house-remember.md"

    assert {:ok, %{content: content}} = Seshat.read(ctx.id, path)
    assert content =~ "source: #{url}"
    assert content =~ "content_hash: sha256:"
    assert content =~ "Others are boxed and labelled"

    assert [%{text: letter, answer: answer}] = Kumbukumbu.inbox(ctx.id, ctx.key)
    assert letter =~ "the first copy is kept at #{path}"
    # Its kind recorded as it was written (kumbukumbu#140).
    assert %{"kind" => "external", "number" => 1, "path" => ^path} = answer

    # A second copy without a fetch asked is no record.
    assert {:ok, :not_asked} =
             Seshat.external_fetched(ctx.id, 1, %{text: "x", title: "x"}, ctx.reader)

    read = tool("external_read", %{citation: cite <> "#hot-and-cold"}, ctx)
    assert read =~ "the copy fetched"
    assert read =~ "the section its anchor names"
    assert read =~ "Some memories stay warm"
    refute read =~ "attic"

    assert tool("external_list", %{}, ctx) =~
             "#1 #{cite} · How Does Your House Remember? · copy of"

    # Cited in her writing, it resolves to the section and its copy.
    {:ok, _} =
      Seshat.write(
        ctx.id,
        "writing/rooms.md",
        "# Rooms\n\nAs Drake has it (#{cite}#hot-and-cold).",
        ctx.lily
      )

    assert {:ok, %{references: [ref]}} = Seshat.review(ctx.id, "writing/rooms.md")
    assert ref.resolved
    assert ref.label =~ "How Does Your House Remember? § Hot and cold"
    assert ref.label =~ "(copy of "

    # Nothing refetches on its own; asked, the new copy says whether it differs.
    Clock.Fake.advance(86_400)
    assert tool("external_fetch", %{number: 1}, ctx) =~ "Asked the reader for a fresh copy of #1"
    assert tool("external_fetch", %{number: 1}, ctx) =~ "already waits"

    {:ok, _} =
      Seshat.external_fetched(
        ctx.id,
        1,
        %{text: @page, title: "How Does Your House Remember?"},
        ctx.reader
      )

    assert Enum.any?(
             Kumbukumbu.inbox(ctx.id, ctx.key),
             &(&1.text =~ "the same words as the copy of")
           )

    {:ok, _} = Seshat.fetch_external(ctx.id, ctx.key, 1, ctx.lily)

    {:ok, _} =
      Seshat.external_fetched(
        ctx.id,
        1,
        %{text: @page <> "\nA new room.\n", title: "t"},
        ctx.reader
      )

    assert Enum.any?(
             Kumbukumbu.inbox(ctx.id, ctx.key),
             &(&1.text =~ "its words differ from the copy of")
           )

    assert %{fetches: 3, previous_hash: "sha256:" <> _} = Seshat.external(ctx.id, 1)

    # A failure is said, with the reason, and the copy before stands.
    {:ok, _} = Seshat.fetch_external(ctx.id, ctx.key, 1, ctx.lily)
    :ok = Seshat.external_failed(ctx.id, 1, "the page answered 503", ctx.reader)
    assert tool("external_list", %{}, ctx) =~ "the last fetch failed: the page answered 503"
    assert tool("external_read", %{number: 1}, ctx) =~ "A new room."

    # The read contract (brain#135): the header, and an offset that does
    # not read refused with the offset and the total.
    read = tool("external_read", %{number: 1}, ctx)

    [_, total] =
      Regex.run(
        ~r/\A\[source external_read · path: \S+ · from: 0 · next_from: end · total: (\d+) characters\]\n/,
        read
      )

    assert tool("external_read", %{number: 1, from: 9_999_999}, ctx) =~
             "Not done: from 9999999 is past the end of "

    assert tool("external_read", %{number: 1, from: 9_999_999}, ctx) =~
             "it has #{total} characters"

    assert tool("external_read", %{number: 1, from: -4}, ctx) =~
             "Not done: from -4 is not an offset"
  end

  test "a GitHub document keeps its commit, and its citation names the file", ctx do
    url = "https://github.com/SwaggerAllen/Oneiroi/blob/main/design/conventions.md"

    assert tool("external_add", %{url: url}, ctx) =~
             "#{ctx.slug}:doc/github/SwaggerAllen/Oneiroi/design/conventions.md"

    sha = String.duplicate("a1", 20)

    {:ok, "external/doc/github/SwaggerAllen/Oneiroi/design/conventions.md"} =
      Seshat.external_fetched(
        ctx.id,
        1,
        %{text: "# Conventions\n\n## Clock\n\nInject it.\n", title: "Conventions", commit: sha},
        ctx.reader
      )

    read =
      tool(
        "external_read",
        %{citation: "#{ctx.slug}:doc/github/SwaggerAllen/Oneiroi/design/conventions.md#clock"},
        ctx
      )

    assert read =~ "commit #{sha}"
    assert read =~ "Inject it."

    assert {:error, %{kind: :seshat_external_invalid}} =
             Seshat.commission_external(ctx.id, nil, "nope", ctx.lily)
  end

  # seshat#74 (the witness, 2026-11-14: the external folder should read):
  # a copy kept under its key alone, as every copy was before, takes its
  # name at its next fetch, the file moved rather than left behind, and a
  # later copy with another title never moves it again.
  test "a copy kept under its key alone takes its title's name at the next fetch, and keeps it",
       ctx do
    url = "https://example.com/p/lucky-one"
    key = Externals.web_key(url)
    cite = "#{ctx.slug}:web/#{key}"
    assert tool("external_add", %{url: url}, ctx) =~ "Commissioned external source #1"

    # No title: the key alone, as before.
    {:ok, bare} = Seshat.external_fetched(ctx.id, 1, %{text: @page, title: ""}, ctx.reader)
    assert bare == "external/web/#{key}.md"

    assert tool("external_fetch", %{number: 1}, ctx) =~ "Asked the reader"

    {:ok, named} =
      Seshat.external_fetched(
        ctx.id,
        1,
        %{text: @page, title: "I Don't Want to Be the Lucky One Who Got Out"},
        ctx.reader
      )

    assert named == "external/web/#{key}-i-dont-want-to-be-the-lucky-one-who-got-out.md"
    assert {:ok, _} = Seshat.read(ctx.id, named)
    assert {:error, _} = Seshat.read(ctx.id, bare)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(ctx.id)
    refute File.exists?(Path.join(dir, bare))

    # The citation still resolves, by its key.
    assert tool("external_read", %{citation: cite}, ctx) =~ "Others are boxed and labelled"

    # A later copy under another title keeps the name it has.
    assert tool("external_fetch", %{number: 1}, ctx) =~ "Asked the reader"

    assert {:ok, ^named} =
             Seshat.external_fetched(ctx.id, 1, %{text: @page, title: "Retitled"}, ctx.reader)
  end

  test "the nightly pass names the copies kept under their keys before names came, the citation unmoved",
       ctx do
    url = "https://example.com/p/no-that-is-love"
    key = Externals.web_key(url)
    cite = "#{ctx.slug}:web/#{key}"
    assert tool("external_add", %{url: url}, ctx) =~ "Commissioned external source #1"

    {:ok, named} =
      Seshat.external_fetched(ctx.id, 1, %{text: @page, title: "No, That's Love"}, ctx.reader)

    # As every copy was kept before seshat#74: under the key alone.
    bare = "external/web/#{key}.md"
    platform = Actor.platform()
    {:ok, _} = Documents.move(ctx.id, named, bare, platform, core: true)
    assert [%{path: ^bare}] = Seshat.externals(ctx.id, [])

    assert [^named] = Externals.name_copies(ctx.id, platform)
    assert [%{path: ^named}] = Seshat.externals(ctx.id, [])
    assert tool("external_read", %{citation: cite}, ctx) =~ "Others are boxed and labelled"

    # Idempotent: named, nothing moves again.
    assert [] = Externals.name_copies(ctx.id, platform)
  end
end
