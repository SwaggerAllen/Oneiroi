defmodule Oneiroi.Seshat.BooksTest do
  @moduledoc """
  The reading library (seshat#98), through its exports and the brain's
  tools, as Lily's acceptance test reads (design/reading-library-build.md
  §2): an unread chapter is dark to search; it is readable by its path and
  in the repository; that read is recorded as a peek, advancing nothing
  and leaving it dark; book_read marks it read; then search finds it.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import ExUnit.CaptureLog

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.History
  alias Oneiroi.EpubFixture
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Sources.BookHistoryWorker
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    Fake.clear()
    on_exit(fn -> File.rm_rf!(dir) end)
    her = Actor.new(:resident, resident.id)
    turn = %{resident_id: resident.id, session_key: "s", turn_ref: "t", resident: her}
    {:ok, id: resident.id, witness: actor, her: her, turn: turn, dir: dir}
  end

  @chapters [
    {"I. The Gate", ["The heron stood at the weir all morning."]},
    {"II. The Field", ["Marrowfield lay under frost, and nobody crossed it."]},
    {"III. The End", ["The lighthouse keeper was the thief all along."]}
  ]

  defp import!(ctx, opts \\ []) do
    {:ok, book} =
      Seshat.book_import(
        ctx.id,
        EpubFixture.build(@chapters, opts),
        %{"rights" => "public-domain", "source" => "field.epub"},
        ctx.witness
      )

    book
  end

  defp run(ctx, name, args), do: Tools.run(name, Jason.encode!(args), ctx.turn)

  # The history file and the index run its write starts are a job's,
  # after the reading answers (seshat#142).
  defp settle, do: drain(:seshat_books, with_scheduled: true)

  defp history(ctx), do: File.read!(Path.join(ctx.dir, "books/the-long-field/history.md"))

  defp found?(ctx, query, path) do
    {:ok, hits, :exact} = Seshat.search(ctx.id, query, ctx.her)
    Enum.any?(hits, &(&1.path == path))
  end

  test "an import is one folder: the manifest, each chapter a document, an empty history; the same edition again is refused",
       ctx do
    book = import!(ctx)
    assert book.slug == "the-long-field"
    assert book.units == ["001", "002", "003"]
    assert book.titles == ["I. The Gate", "II. The Field", "III. The End"]

    manifest = File.read!(Path.join(ctx.dir, "books/the-long-field/manifest.md"))
    assert manifest =~ "# The Long Field"
    assert manifest =~ "- Author: Ada Wren"
    assert manifest =~ "- Rights: public-domain"
    assert manifest =~ "- Source: field.epub"
    assert manifest =~ "002. II. The Field: `books/the-long-field/chapters/002.md`"

    assert File.read!(Path.join(ctx.dir, "books/the-long-field/chapters/003.md")) =~
             "The lighthouse keeper was the thief all along."

    assert File.read!(Path.join(ctx.dir, "books/the-long-field/history.md")) =~
             "Nothing read yet."

    assert {:error, %{kind: :seshat_book_imported, details: [path: "books/the-long-field"]}} =
             Seshat.book_import(
               ctx.id,
               EpubFixture.build(@chapters),
               %{"rights" => "public-domain"},
               ctx.witness
             )

    # Another edition of the same title takes the next folder.
    assert %{slug: "the-long-field-2"} = import!(ctx, identifier: "urn:other")

    # A rights note is required, and only her witness imports.
    assert {:error, %{kind: :seshat_book_invalid}} =
             Seshat.book_import(ctx.id, EpubFixture.build(@chapters), %{}, ctx.witness)

    assert {:error, %{kind: :seshat_book_invalid}} =
             Seshat.book_import(
               ctx.id,
               EpubFixture.build(@chapters),
               %{"rights" => "public-domain"},
               ctx.her
             )
  end

  test "the unread floor: dark to search, readable by its path as a peek that marks nothing, lit by book_read",
       ctx do
    import!(ctx)
    ending = "books/the-long-field/chapters/003.md"
    words = "The lighthouse keeper was the thief all along."

    # Unread: no search returns it.
    refute found?(ctx, words, ending)

    # Retrievable by its path, and in the repository (the export).
    assert File.exists?(Path.join(ctx.dir, ending))
    peek = run(ctx, "library_read", %{path: ending})
    assert peek =~ words
    assert peek =~ "recorded in the book's history as a peek"

    # The peek is exposure: nothing read, her place unmoved, still dark.
    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == nil
    assert Enum.map(chapters, & &1.state) == ["unread", "unread", "exposed"]
    refute found?(ctx, words, ending)

    settle()
    assert history(ctx) =~ "peeked at by its path"

    # book_read with no unit: the next unread, marked read, her place there.
    first = run(ctx, "book_read", %{slug: "the-long-field"})
    assert first =~ "Chapter 001, I. The Gate"

    # The read contract's header (brain#135), first, and a from past the
    # chapter's end refused with the offset and its length.
    assert first =~
             ~r/\A\[book read · path: books\/the-long-field\/chapters\/001\.md · from: 0 · next_from: end · total: \d+ characters\]\n/

    assert run(ctx, "book_read", %{slug: "the-long-field", unit: "001", from: 9_999_999}) =~
             "Not done: from 9999999 is past the end of chapter 001 (books/the-long-field/chapters/001.md): it has "

    assert first =~ "Marked read; your place is here."
    assert first =~ "The heron stood at the weir"

    # Out of order, without advancing: that chapter alone, her place kept.
    third = run(ctx, "book_read", %{slug: "the-long-field", unit: "003"})
    assert third =~ "Marked read; your place stays at 001."
    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == "001"
    assert Enum.map(chapters, & &1.state) == ["read", "unread", "read"]

    # Read, it is ordinary text: search finds it once the job has run.
    settle()
    assert found?(ctx, words, ending)
    refute found?(ctx, "Marrowfield lay under frost", "books/the-long-field/chapters/002.md")

    # The next unread is after her place; a reread moves nothing.
    assert run(ctx, "book_read", %{slug: "the-long-field"}) =~ "Chapter 002, II. The Field"

    assert run(ctx, "book_read", %{slug: "the-long-field", unit: "001"}) =~
             "your place stays at 002"

    assert run(ctx, "book_read", %{slug: "the-long-field"}) =~ "You have read every chapter."

    settle()
    history = history(ctx)
    assert history =~ "Your place: 002. II. The Field"
    assert history =~ "Read: 3 of 3 chapters."
  end

  # seshat#127, brain#165: the stamp waits for the words.

  test "the contents read marks nothing and leaves her place", ctx do
    import!(ctx)
    run(ctx, "book_read", %{slug: "the-long-field"})
    settle()
    history = history(ctx)

    contents = run(ctx, "book_read", %{slug: "the-long-field", contents: true, advance: false})
    assert contents =~ "Your place: 001. Next unread: 002 II. The Field"
    assert contents =~ "Nothing marked by this read."
    assert contents =~ "▸ ✓ 001 I. The Gate"
    refute contents =~ "Marrowfield lay under frost"

    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == "001"
    assert Enum.map(chapters, & &1.state) == ["read", "unread", "unread"]
    refute_enqueued(worker: BookHistoryWorker)
    assert history(ctx) == history

    assert run(ctx, "book_read", %{slug: "the-long-field", contents: true, unit: "002"}) =~
             "Not done: contents: true reads the contents alone"
  end

  test "a read is stamped only after its words are built: a failure between them marks nothing",
       ctx do
    import!(ctx)

    assert_raise RuntimeError, fn ->
      Seshat.book_read(ctx.id, "the-long-field", nil, nil, ctx.her,
        page: fn _read -> raise "the page failed" end
      )
    end

    assert {:refused, :no_page} =
             Seshat.book_read(ctx.id, "the-long-field", "002", true, ctx.her,
               page: fn _read -> {:refused, :no_page} end
             )

    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == nil
    assert Enum.map(chapters, & &1.state) == ["unread", "unread", "unread"]
    refute_enqueued(worker: BookHistoryWorker)
    assert history(ctx) =~ "Nothing read yet."

    refute found?(ctx, "The heron stood at the weir", "books/the-long-field/chapters/001.md")

    # Built, it is stamped, and the answer carries the words with it.
    assert {:ok, %{marked: :read, content: content, page: %{last: true}}} =
             Seshat.book_read(ctx.id, "the-long-field", nil, nil, ctx.her)

    assert content =~ "The heron stood at the weir"
  end

  test "a chapter that pages is marked by its last page, and an advancing read carries advance to it",
       ctx do
    long =
      for i <- 1..40, do: "Paragraph #{i} of the long field, walked slowly from gate to gate."

    configure(%{{:brain, :library_read_chars} => 1_000})

    {:ok, _book} =
      Seshat.book_import(
        ctx.id,
        EpubFixture.build([{"I. The Walk", long}, {"II. After", ["Short."]}]),
        %{"rights" => "public-domain"},
        ctx.witness
      )

    first = run(ctx, "book_read", %{slug: "the-long-field"})

    assert first =~
             "Not marked yet: the chapter's last page marks it read and moves your place here."

    [_, next] = Regex.run(~r/next_from: (\d+)/, first)

    assert first =~
             ~s(The next page: book with action: \"read\", slug: "the-long-field", unit: "001", advance: true, from: #{next}.)

    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == nil
    assert Enum.map(chapters, & &1.state) == ["unread", "unread"]

    # Asked again with no unit, the same chapter: it has not reached her yet.
    assert run(ctx, "book_read", %{slug: "the-long-field"}) =~ "Chapter 001, I. The Walk"

    last = read_to_end(ctx, String.to_integer(next))
    assert last =~ "Marked read; your place is here."
    assert last =~ "Paragraph 40 of the long field"

    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == "001"
    assert Enum.map(chapters, & &1.state) == ["read", "unread"]

    # A unit read without advance names no advance on its next page.
    page = run(ctx, "book_read", %{slug: "the-long-field", unit: "001"})
    assert page =~ ~s(unit: "001", from: )
    refute page =~ "advance: true"
  end

  test "a chapter page opens with the chapter's words and carries no contents, so a replayed head keeps words",
       ctx do
    long =
      for i <- 1..40, do: "Paragraph #{i} of the long field, walked slowly from gate to gate."

    chapters =
      for i <- 1..120, do: {"Letter #{i}: from the long field to the far weir", ["Short #{i}."]}

    {:ok, _book} =
      Seshat.book_import(
        ctx.id,
        EpubFixture.build([{"I. The Walk", long} | chapters]),
        %{"rights" => "public-domain"},
        ctx.witness
      )

    page = run(ctx, "book_read", %{slug: "the-long-field"})
    refute page =~ "Contents ("
    refute page =~ "Letter 7: from the long field"
    [header, rest] = String.split(page, "\n", parts: 2)
    assert header =~ ~r/\A\[book read · path: books\/the-long-field\/chapters\/001\.md · /
    assert rest =~ ~r/\A# I\. The Walk\n\nParagraph 1 of the long field/

    assert page =~
             "The Long Field, by Ada Wren (books/the-long-field/; rights: public-domain). Chapter 001, I. The Walk"

    assert page =~ "Marked read; your place is here."

    # A later turn replays the answer as its head: the head is words.
    args = Jason.encode!(%{slug: "the-long-field"})

    [_call, %{role: :tool, content: replayed}] =
      History.messages([%{role: "tool", content: "book_read(#{args}) -> " <> page}])

    assert String.length(replayed) <= Oneiroi.Config.fetch!(:brain, :history_tool_chars) + 200
    assert replayed =~ "Paragraph 1 of the long field"
    assert replayed =~ "Paragraph 10 of the long field"
  end

  test "a page fits the bound on one answer with its frame counted, and the last page still marks",
       ctx do
    bound = 1_500
    configure(%{{:brain, :tool_result_chars} => bound, {:brain, :library_read_chars} => 12_000})

    long =
      for i <- 1..60, do: "Paragraph #{i} of the long field, walked slowly from gate to gate."

    {:ok, %{slug: slug}} =
      Seshat.book_import(
        ctx.id,
        EpubFixture.build([{"I. The Walk", long}, {"II. After", ["Short."]}],
          title: "The Long Field of the Herons Who Waited at the Weir Through the Winter"
        ),
        %{"rights" => "public-domain"},
        ctx.witness
      )

    pages = pages(ctx, slug, 0, [])
    assert length(pages) > 3
    for page <- pages, do: assert(String.length(page) <= bound)

    {earlier, [last]} = Enum.split(pages, -1)
    for page <- earlier, do: assert(page =~ "Not marked yet")
    assert last =~ "Marked read; your place stays at the start."
    assert last =~ "Paragraph 60 of the long field"

    {:ok, %{chapters: [first | _]}} = Seshat.book_contents(ctx.id, slug)
    assert first.state == "read"
  end

  defp pages(ctx, slug, from, acc) do
    page = run(ctx, "book_read", %{slug: slug, unit: "001", from: from})

    case Regex.run(~r/next_from: (\d+)/, page) do
      [_, next] -> pages(ctx, slug, String.to_integer(next), [page | acc])
      nil -> Enum.reverse([page | acc])
    end
  end

  defp read_to_end(ctx, from) do
    page =
      run(ctx, "book_read", %{slug: "the-long-field", unit: "001", advance: true, from: from})

    case Regex.run(~r/next_from: (\d+)/, page) do
      [_, next] ->
        assert page =~ "Not marked yet"
        read_to_end(ctx, String.to_integer(next))

      nil ->
        page
    end
  end

  test "book_unread records her taking a read back: the history keeps both, her place stays, the chapter is dark again",
       ctx do
    import!(ctx)
    ending = "books/the-long-field/chapters/003.md"
    words = "The lighthouse keeper was the thief all along."

    run(ctx, "book_read", %{slug: "the-long-field"})
    run(ctx, "book_read", %{slug: "the-long-field", unit: "003"})
    settle()
    assert found?(ctx, words, ending)

    assert run(ctx, "book_unread", %{slug: "the-long-field", unit: "002"}) =~
             "Not done: that chapter is not read on her record"

    answer = run(ctx, "book_unread", %{slug: "the-long-field", unit: "003"})
    assert answer =~ "Marked unread: chapter 003 is unread again"
    assert answer =~ "your place stays at 001"

    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == "001"
    assert Enum.map(chapters, & &1.state) == ["read", "unread", "unread"]
    # Dark at once, before the history's job has run (seshat#142).
    refute found?(ctx, words, ending)

    settle()
    history = history(ctx)
    assert history =~ "| 2 | "
    assert history =~ "| 003 | III. The End | read |"
    assert history =~ "| 003 | III. The End | marked unread again (out of search until read) |"
    assert history =~ "Read: 1 of 3 chapters."

    # Her place's own chapter, taken back, is the next a read gives.
    run(ctx, "book_unread", %{slug: "the-long-field", unit: "001"})
    assert run(ctx, "book_read", %{slug: "the-long-field"}) =~ "Chapter 001, I. The Gate"

    # Read again, it is read and lit again.
    run(ctx, "book_read", %{slug: "the-long-field", unit: "003"})
    settle()
    assert found?(ctx, words, ending)

    # A trial records nothing.
    trial = Map.put(ctx.turn, :mode, :trial)

    {_words, _turn} =
      Tools.trial("book_unread", ~s({"slug":"the-long-field","unit":"003"}), trial)

    {:ok, %{chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert Enum.at(chapters, 2).state == "read"
  end

  # seshat#142: the reading answers on its row; the file and the index follow.

  test "a reading answers on its row alone: the history's write and the index run wait for its job",
       ctx do
    import!(ctx)
    path = "books/the-long-field/chapters/001.md"
    words = "The heron stood at the weir all morning."

    first = run(ctx, "book_read", %{slug: "the-long-field"})
    assert first =~ "Marked read; your place is here."
    assert first =~ words

    # The row is recorded and answered; the file and the index are not yet.
    {:ok, %{book: book, chapters: chapters}} = Seshat.book_contents(ctx.id, "the-long-field")
    assert book.current == "001"
    assert Enum.map(chapters, & &1.state) == ["read", "unread", "unread"]
    assert history(ctx) =~ "Nothing read yet."
    refute found?(ctx, words, path)

    assert_enqueued(
      worker: BookHistoryWorker,
      args: %{"resident_id" => ctx.id, "slug" => "the-long-field"}
    )

    # A second reading while the job waits joins it: one write, one run.
    run(ctx, "book_unread", %{slug: "the-long-field", unit: "001"})
    run(ctx, "book_read", %{slug: "the-long-field", unit: "001"})
    assert %{success: 1} = settle()

    history = history(ctx)
    assert history =~ "| 001 | I. The Gate | marked unread again (out of search until read) |"
    assert history =~ "Read: 1 of 3 chapters."
    assert found?(ctx, words, path)

    # The write is hers, as the reading was.
    assert {:ok, [%{author: author} | _]} =
             Repos.log({:resident, ctx.id}, "books/the-long-field/history.md", 1)

    {:ok, resident} = AgathosDaimon.fetch(ctx.id)
    assert author =~ resident.name
  end

  test "a history write that fails is logged and caught up by the next reading's", ctx do
    import!(ctx)
    marker = Path.join([ctx.dir, ".git", "oneiroi-archived"])

    # Her repository refuses every write while the marker stands.
    File.write!(marker, "")
    assert run(ctx, "book_read", %{slug: "the-long-field"}) =~ "Marked read; your place is here."

    log =
      capture_log(fn ->
        assert %{success: 1} = settle()
      end)

    assert log =~ "books/the-long-field/history.md was not written after a reading"
    assert history(ctx) =~ "Nothing read yet."

    # The next reading's job renders every row, the missed one with it.
    File.rm!(marker)
    run(ctx, "book_read", %{slug: "the-long-field"})
    settle()

    history = history(ctx)
    assert history =~ "| 001 | I. The Gate | read"
    assert history =~ "| 002 | II. The Field | read"
    assert history =~ "Read: 2 of 3 chapters."
  end

  test "her books listed; a book and her reading of it are never published or copied to the house",
       ctx do
    import!(ctx)

    assert run(ctx, "book_list", %{}) ==
             "Your books (book_read with a slug reads one):\nthe-long-field: The Long Field, by Ada Wren; 3 chapters, not started"

    assert {:error, %{kind: :seshat_book_private}} =
             Seshat.publish(
               ctx.id,
               "books/the-long-field/chapters/001.md",
               nil,
               "share it",
               ctx.her
             )
  end
end
