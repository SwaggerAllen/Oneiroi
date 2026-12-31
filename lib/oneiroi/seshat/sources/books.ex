defmodule Oneiroi.Seshat.Sources.Books do
  @moduledoc """
  The resident's reading library (seshat#98; Lily's
  `design/reading-library-build.md` @8f033e7f411e, Scarlett's
  requirements). One import is one folder, `books/<slug>/`: the
  manifest (the book's facts and its chapters), each chapter a document,
  and `history.md`, what she read and peeked at, rendered from its rows
  after every reading by a job (`BookHistoryWorker`, seshat#142), never
  on the reading's reply.

  **Three states, from the history, never from her place.** A chapter is
  unread (no row), exposed (a peek: `library_read` by its path) or read
  (`book_read`); its latest read or unread row decides read, so a
  chapter she marks unread again (`unread/4`, seshat#127) is unread, or
  exposed when a peek is on record. Her place (`current`) moves only when
  a read advances it, in either direction, and says where she is, not
  what she has read: reading chapter 40 out of order marks chapter 40 and
  nothing else.

  **The stamp is last** (seshat#127). A read builds its answer's words
  first (`read/6`'s `page:`) and records the read after, so words that
  fail to build mark nothing and a mark the record refuses still answers
  the words; a chapter that pages is marked by the page reaching its end.

  **The unread floor.** A chapter not read is dark to every search: the
  index embeds it nowhere (`Tables.dark_chapters/0`), so no search, recall
  or citation hands it to her. Reading it by its path always works and is
  recorded as exposure, which leaves it dark. `book_read` lights it: the
  read row, then the index again, run by the history's job after the
  reply; marking it unread darkens it at once, its chunks dropped before
  the reply. The repository carries every chapter
  whatever its state, so the export does too.

  **Hers.** Nothing under `books/` is published or copied to the house
  (`Published`, `Household`); the book itself is shared only by promotion, which
  waits for the citation traversal and is not built.
  """

  alias Oneiroi.Seshat.Library

  # Its file is rendered from rows (`Oneiroi.SimaQian.RowsFile`).
  @behaviour Oneiroi.SimaQian.RowsFile

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Sources.Epub
  alias Oneiroi.Seshat.Tables
  require Logger

  @rights ~w(public-domain house-shareable purchased-drm-free)

  # The history's job (seshat#142), named as an atom: it calls back into
  # this module to write the file, and a module reference both ways would
  # be a cycle. A moment out, so a burst of readings is one write.
  @history_worker :"Elixir.Oneiroi.Seshat.Sources.BookHistoryWorker"
  @history_delay 2

  @doc "The rights notes a book is imported under: public-domain, house-shareable, purchased-drm-free."
  def rights, do: @rights

  # ---- import ----

  @doc """
  A book imported from an EPUB's bytes, by its witness: parsed, its
  chapters written under `books/<slug>/` in one commit with its manifest
  and an empty history. `attrs`: `rights` (required, one of `rights/0`),
  `caveat` and `source` (what the file was called), both optional. The
  same edition again is refused with where it is.
  """
  def import(resident_id, bytes, attrs, %Actor{kind: :witness} = actor) do
    rights = attrs["rights"]

    with :ok <- rights_ok(rights),
         {:ok, epub} <- Epub.parse(bytes),
         slug = slug_for(resident_id, epub.title),
         units = units(epub.chapters),
         {:ok, _events} <-
           Library.router_dispatch_recorded(%Commands.ImportBook{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             slug: slug,
             title: epub.title,
             author: epub.author,
             identifier: epub.identifier,
             rights: rights,
             caveat: blank(attrs["caveat"]),
             units: Enum.map(units, & &1.id),
             titles: Enum.map(units, & &1.title)
           }),
         {:ok, _written} <-
           Library.documents_write_all(
             resident_id,
             files(slug, epub, units, attrs, rights),
             actor,
             "Import a book: #{epub.title}"
           ) do
      imported(resident_id, slug)
    end
  end

  def import(_resident_id, _bytes, _attrs, _actor),
    do: {:error, Error.new(:seshat_book_invalid, :seshat_books_import_witness)}

  # The book's row, waited for when its read copy is late (seshat/library#7):
  # still unread after the wait, the import is answered as recorded.
  defp imported(resident_id, slug) do
    case readable(fn -> book_row(resident_id, slug) end) do
      nil ->
        {:error,
         Error.caught(:seshat_recorded_late, :seshat_books_import_late, :consistency_timeout,
           path: "books/#{slug}"
         )}

      book ->
        {:ok, book}
    end
  end

  defp book_row(resident_id, slug), do: Scope.resident(resident_id, fn -> Tables.book(slug) end)

  # What `read` answers once its read copy has caught up, for at most
  # SESHAT_LATE_ROW_WAIT_MS (seshat/library#7).
  defp readable(read), do: Oneiroi.Awaited.readable(read, Library.late_row_wait_ms())

  defp rights_ok(rights) when rights in @rights, do: :ok

  defp rights_ok(_rights),
    do: {:error, Error.new(:seshat_book_invalid, :seshat_books_import_rights)}

  # The title's words as a folder name; a second book of the same title
  # (another edition) takes the next number.
  defp slug_for(resident_id, title) do
    base =
      title
      |> String.downcase()
      |> String.normalize(:nfd)
      |> String.replace(~r/[^a-z0-9]+/u, "-")
      |> String.trim("-")
      |> String.slice(0, 60)
      |> String.trim("-")
      |> case do
        "" -> "book"
        slug -> slug
      end

    taken = MapSet.new(Scope.resident(resident_id, fn -> Tables.books() end), & &1.slug)

    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(fn
      1 -> base
      n -> "#{base}-#{n}"
    end)
    |> Enum.find(&(not MapSet.member?(taken, &1)))
  end

  # Each chapter a unit, numbered in reading order; one too large for a
  # document is split at its paragraphs into parts.
  defp units(chapters) do
    limit = Config.fetch!(:seshat, :document_bytes) - 2_048
    width = max(3, chapters |> length() |> Integer.to_string() |> String.length())

    chapters
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {chapter, i} ->
      id = i |> Integer.to_string() |> String.pad_leading(width, "0")
      title = chapter.title || "Section #{i}"

      text =
        if String.starts_with?(chapter.text, "#"),
          do: chapter.text,
          else: "# #{title}\n\n" <> chapter.text

      parts(id, title, split(text, limit))
    end)
  end

  defp parts(id, title, [one]), do: [%{id: id, title: title, text: one}]

  defp parts(id, title, parts) do
    for {part, n} <- Enum.with_index(parts, 1),
        do: %{id: "#{id}-#{n}", title: "#{title} (part #{n})", text: part}
  end

  defp split(text, limit) when byte_size(text) <= limit, do: [text]

  defp split(text, limit) do
    text
    |> String.split("\n\n")
    |> Enum.reduce([""], &gather(&1, &2, limit))
    |> Enum.reverse()
  end

  defp gather(para, ["" | done], _limit), do: [para | done]

  defp gather(para, [current | done], limit) do
    if byte_size(current) + byte_size(para) + 2 > limit,
      do: [para, current | done],
      else: [current <> "\n\n" <> para | done]
  end

  defp files(slug, epub, units, attrs, rights) do
    chapters = for u <- units, do: {"books/#{slug}/chapters/#{u.id}.md", u.text <> "\n"}

    [
      {"books/#{slug}/manifest.md", manifest(slug, epub, units, attrs, rights)},
      {path(slug), history_text(epub.title, nil, units_of(units), [])}
      | chapters
    ]
  end

  defp units_of(units), do: Enum.map(units, &{&1.id, &1.title})

  defp manifest(slug, epub, units, attrs, rights) do
    facts =
      [
        {"Author", epub.author},
        {"Publisher", epub.publisher},
        {"Date", epub.date},
        {"Language", epub.language},
        {"Identifier", epub.identifier},
        {"Source", blank(attrs["source"])},
        {"Rights", rights_line(rights, blank(attrs["caveat"]))},
        {"Imported", Clock.now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()}
      ]
      |> Enum.reject(&is_nil(elem(&1, 1)))
      |> Enum.map_join("\n", fn {k, v} -> "- #{k}: #{v}" end)

    contents =
      Enum.map_join(units, "\n", fn u ->
        "#{u.id}. #{u.title}: `books/#{slug}/chapters/#{u.id}.md`"
      end)

    """
    # #{epub.title}

    #{facts}

    A book in your library, imported by your witness. Read it with book_read (slug: #{slug}): with no chapter named it gives you the next chapter you have not read, marked read once its last page is answered; with contents: true, the contents alone, marking nothing; book_unread marks a chapter unread again. A chapter you have not read stays out of every search until you read it with book_read; reading it by its path works, and is recorded in history.md as a peek, not a read.

    ## Chapters

    #{contents}
    """
  end

  defp rights_line(rights, nil), do: rights
  defp rights_line(rights, caveat), do: "#{rights} (#{caveat})"

  # ---- reading ----

  @doc "Her books, by title."
  def list(resident_id), do: Scope.resident(resident_id, fn -> Tables.books() end)

  @doc """
  A book's contents and her place in it: each chapter with its title,
  path and state (`read`, `exposed`, `unread`), the one she is at marked,
  and `next`, the chapter a read with no unit named would give (nil when
  every chapter is read). Records nothing (seshat#127's contents read).
  """
  def contents(resident_id, slug) do
    with {:ok, book} <- fetch(resident_id, slug) do
      rows = reads(resident_id, slug)
      {:ok, %{book: book, chapters: toc(book, rows), next: next_unread(book, rows)}}
    end
  end

  @doc """
  `book_read` (seshat#98, seshat#127): a chapter of a book, and the read
  stamped once its words are built. With no unit, the next unread chapter
  from her place (else the first unread), and her place moves to it
  unless `advance` is false. With a unit, that chapter, and her place
  moves only when `advance` is true.

  `page:` builds the answer's words from the chapter, before anything is
  recorded: a function of the read (`book`, `unit`, `path`, `content`,
  `advance`) answering `{:ok, page}`, where `page.last` says whether it
  reaches the chapter's end; anything else is answered as it stands and
  marks nothing, and so does a raise. The default is the whole chapter,
  last. Only a last page is stamped. `stamp: false` (a trial) records
  nothing.

  Answers the read with `page`, `marked` (`:read`; `:later`, a page short
  of the end; `:none`, not stamping; or `{:refused, error}`, the record
  refused the mark, the words answered all the same) and the contents as
  they stand after it; or `done` when nothing is left unread and no unit
  was named.
  """
  def read(resident_id, slug, unit, advance, %Actor{} = actor, opts \\ []) do
    with {:ok, book} <- fetch(resident_id, slug) do
      before = reads(resident_id, slug)
      # §1: advance defaults to true when no unit is named, false when one is.
      advance = if is_nil(advance), do: is_nil(unit), else: advance == true
      unit = unit || next_unread(book, before)

      cond do
        is_nil(unit) ->
          {:ok, %{book: book, chapters: toc(book, before), done: true}}

        unit not in book.units ->
          {:error,
           Error.new(:seshat_book_no_such, :seshat_books_read_unit, path: "books/#{slug}")}

        true ->
          deliver(resident_id, book, unit, advance, before, actor, opts)
      end
    end
  end

  # The words first, the stamp last (seshat#127): the page is built from
  # the chapter before anything is recorded, and only a last page, built,
  # is stamped.
  defp deliver(resident_id, book, unit, advance, before, actor, opts) do
    path = chapter_path(book.slug, unit)
    page_of = Keyword.get(opts, :page, &whole/1)

    with {:ok, %{content: content}} <- Library.documents_read(resident_id, path),
         read = %{book: book, unit: unit, path: path, content: content, advance: advance},
         {:ok, page} <- page_of.(read) do
      marked =
        cond do
          not Keyword.get(opts, :stamp, true) -> :none
          not page.last -> :later
          true -> mark(resident_id, book, unit, advance, before, actor)
        end

      book =
        if marked == :read,
          do: Scope.resident(resident_id, fn -> Tables.book(book.slug) end),
          else: book

      {:ok,
       Map.merge(read, %{
         book: book,
         page: page,
         marked: marked,
         chapters: toc(book, reads(resident_id, book.slug)),
         done: false
       })}
    end
  end

  defp whole(read), do: {:ok, %{text: read.content, last: true}}

  # The mark, after the words: a refusal or a raise of the read's record
  # is answered beside them, never in their place.
  defp mark(resident_id, book, unit, advance, before, actor) do
    case record(resident_id, book, unit, "read", advance, "book_read", before, actor) do
      :ok -> :read
      {:error, e} -> {:refused, e}
    end
  rescue
    exception ->
      {:refused,
       Error.caught(:seshat_dispatch_failed, :seshat_books_mark_raised, exception,
         path: chapter_path(book.slug, unit)
       )}
  end

  @doc """
  Marks a chapter she read unread again (seshat#127): her act, recorded as
  its own event and a history row, never a row removed. It moves her
  place never; the chapter is unread again (exposed when a peek is on
  record) and dark to search until she reads it. A chapter not read is
  refused by name. Answers the contents as they stand after.
  """
  def unread(resident_id, slug, unit, %Actor{} = actor) do
    with {:ok, book} <- fetch(resident_id, slug),
         :ok <- in_book(book, unit),
         before = reads(resident_id, slug),
         :ok <- was_read(before, book, unit),
         {:ok, _events} <-
           Library.router_dispatch_recorded(%Commands.UnreadBookUnit{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             slug: slug,
             unit: unit,
             via: "book_unread"
           }),
         _ = held(resident_id, slug, unit, "unread", before),
         _ = darken(resident_id, book, unit),
         :ok <- history_soon(resident_id, slug, actor) do
      contents(resident_id, slug)
    end
  end

  defp in_book(book, unit) do
    if unit in book.units,
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_book_no_such, :seshat_books_unread_unit, path: "books/#{book.slug}")}
  end

  defp was_read(rows, book, unit) do
    if read?(rows, unit),
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_book_not_read, :seshat_books_unread_not_read,
           path: chapter_path(book.slug, unit)
         )}
  end

  # Unread again, the chapter goes back under the floor before the reply
  # (seshat#142): its chunks dropped, so no search finds it from now, and
  # its index row cleared, so the next run (the history's job) finds it
  # dark and keeps none.
  defp darken(resident_id, book, unit) do
    path = chapter_path(book.slug, unit)

    Scope.resident(resident_id, fn ->
      :ok = Tables.replace_chunks(path, [])
      Tables.update_document(path, indexed_at: nil)
    end)
  end

  @doc """
  A peek (seshat#98): her `library_read` of a chapter she has not read is
  recorded as exposure, which marks nothing read, moves nothing and leaves
  the chapter dark. Any other path, or a chapter read already, records
  nothing. Answers `:exposed` or `:ok`.
  """
  def peek(resident_id, path, %Actor{} = actor) do
    with [_, slug, unit] <- Regex.run(~r{\Abooks/([^/]+)/chapters/([^/]+)\.md\z}, path),
         {:ok, book} <- fetch(resident_id, slug),
         true <- unit in book.units,
         before = reads(resident_id, slug),
         false <- read?(before, unit),
         :ok <- record(resident_id, book, unit, "exposure", false, "library_read", before, actor) do
      :exposed
    else
      _not_a_dark_chapter -> :ok
    end
  end

  # The row first; a first read lights the chapter for the index (its
  # embedding cleared, so the next run embeds it); then the history file,
  # whose write runs the index, queued for after the reply (seshat#142).
  defp record(resident_id, book, unit, mode, advance, via, before, actor) do
    with {:ok, _events} <-
           Library.router_dispatch_recorded(%Commands.ReadBookUnit{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             slug: book.slug,
             unit: unit,
             mode: mode,
             advance: advance,
             via: via
           }) do
      _ = held(resident_id, book.slug, unit, mode, before)
      _ = light(resident_id, book, unit, mode, before)
      history_soon(resident_id, book.slug, actor)
    end
  end

  # The history file follows the rows (seshat#127, seshat#142): the
  # reading answers once its row is recorded, and the file's render, its
  # write and the index run that write starts go to a job, one waiting a
  # resident and book. A job that cannot be queued is logged and caught
  # up by the next reading's, never answered in the reading's place.
  defp history_soon(resident_id, slug, actor) do
    args = %{"resident_id" => resident_id, "slug" => slug, "actor" => Map.from_struct(actor)}

    case Jobs.enqueue(@history_worker, args, schedule_in: @history_delay) do
      {:ok, _job} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "seshat: books/#{slug}/history.md was not queued after a reading",
          [component: "seshat"] ++ Oneiroi.Error.metadata(reason)
        )

        :ok
    end
  end

  @doc """
  Writes a book's history file from its rows, and with it runs the index
  (seshat#142, `BookHistoryWorker`'s run). A write that fails is logged
  and caught up by the next reading's (seshat#127): answers `:ok` either
  way.
  """
  @spec write_history(String.t(), String.t(), Actor.t()) :: :ok
  def write_history(resident_id, slug, %Actor{} = actor) do
    case render_history(resident_id, slug, actor) do
      {:error, reason} ->
        Logger.warning(
          "seshat: books/#{slug}/history.md was not written after a reading",
          [component: "seshat"] ++ Oneiroi.Error.metadata(reason)
        )

        :ok

      _written ->
        :ok
    end
  rescue
    exception ->
      failure =
        Error.caught(:seshat_dispatch_failed, :seshat_books_history_raised, exception,
          path: path(slug)
        )

      Logger.error(
        "seshat: books/#{slug}/history.md was not written after a reading: " <>
          Exception.format(:error, exception, __STACKTRACE__),
        error_kind: failure.kind,
        error_site: failure.site
      )

      :ok
  end

  # A first read clears the chapter's embedding, so the next index run
  # (the history's write) embeds it.
  defp light(resident_id, book, unit, "read", before) do
    if read?(before, unit),
      do: :ok,
      else:
        Scope.resident(resident_id, fn ->
          Tables.update_document(chapter_path(book.slug, unit), indexed_at: nil)
        end)
  end

  defp light(_resident_id, _book, _unit, _mode, _before), do: :ok

  defp render_history(resident_id, slug, actor) do
    book = Scope.resident(resident_id, fn -> Tables.book(slug) end)

    Library.rows_files_write(
      __MODULE__,
      resident_id,
      slug,
      {book, reads(resident_id, slug)},
      actor
    )
  end

  @doc "Where a book's reading history is: `books/<slug>/history.md`."
  @spec path(String.t()) :: String.t()
  @impl Oneiroi.SimaQian.RowsFile
  def path(slug), do: "books/#{slug}/history.md"

  @doc "A book's reading history from its row and its reads."
  @spec render(String.t(), {map(), [map()]}) :: String.t()
  @impl Oneiroi.SimaQian.RowsFile
  def render(_slug, {book, rows}),
    do: history_text(book.title, book, Enum.zip(book.units, book.titles), rows)

  defp history_text(title, book, units, rows) do
    titles = Map.new(units)
    read = units |> Enum.map(&elem(&1, 0)) |> Enum.filter(&read?(rows, &1)) |> MapSet.new()

    place =
      case book do
        %{current: unit} when is_binary(unit) ->
          "Your place: #{unit}. #{titles[unit]} (since #{day(book.read_at)})."

        _not_started ->
          "Not started."
      end

    lines =
      rows
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {r, i} ->
        what =
          case r do
            %{mode: "read", advanced: true} ->
              "read; your place moved here"

            %{mode: "read"} ->
              "read"

            %{mode: "exposure"} ->
              "peeked at by its path (exposure: not read, still out of search)"

            %{mode: "unread"} ->
              "marked unread again (out of search until read)"
          end

        "| #{i} | #{day(r.at)} | #{r.unit} | #{titles[r.unit]} | #{what} |"
      end)

    table =
      if rows == [],
        do: "Nothing read yet.",
        else: "| # | When | Chapter | Title | What |\n| --- | --- | --- | --- | --- |\n" <> lines

    """
    # Reading history: #{title}

    #{place} Read: #{MapSet.size(read)} of #{map_size(titles)} chapters.

    Rendered from the record after every reading; not written by hand.

    #{table}
    """
  end

  defp day(nil), do: "—"
  defp day(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp fetch(resident_id, slug) when is_binary(slug) do
    case Scope.resident(resident_id, fn -> Tables.book(slug) end) do
      nil ->
        {:error,
         Error.new(:seshat_book_no_such, :seshat_books_fetch_absent, path: "books/#{slug}")}

      book ->
        {:ok, book}
    end
  end

  defp fetch(_resident_id, _slug),
    do: {:error, Error.new(:seshat_book_no_such, :seshat_books_fetch_slug)}

  defp reads(resident_id, slug),
    do: Scope.resident(resident_id, fn -> Tables.book_reads(slug) end)

  # The reads once they hold the row just recorded, one more of `unit`
  # in `mode` than `before`: the contents answered after a reading come
  # from them, and a read copy behind would answer the reading undone
  # (seshat/library#7). On time they hold it at once.
  defp held(resident_id, slug, unit, mode, before) do
    count = fn rows -> Enum.count(rows, &(&1.unit == unit and &1.mode == mode)) end
    want = count.(before) + 1
    readable(fn -> count.(reads(resident_id, slug)) >= want end)
  end

  # Read when its latest read or unread row is a read (seshat#127).
  defp read?(rows, unit) do
    rows
    |> Enum.filter(&(&1.unit == unit and &1.mode in ["read", "unread"]))
    |> List.last()
    |> case do
      %{mode: "read"} -> true
      _never_or_unread -> false
    end
  end

  defp exposed?(rows, unit), do: Enum.any?(rows, &(&1.unit == unit and &1.mode == "exposure"))

  # From her place, its own chapter included: it is unread only when she
  # has marked it so (seshat#127), and then it is the one to read.
  defp next_unread(book, rows) do
    at = Enum.find_index(book.units, &(&1 == book.current)) || 0
    {_before, after_place} = Enum.split(book.units, at)

    Enum.find(after_place, &(not read?(rows, &1))) ||
      Enum.find(book.units, &(not read?(rows, &1)))
  end

  defp toc(book, rows) do
    for {unit, title} <- Enum.zip(book.units, book.titles) do
      state =
        cond do
          read?(rows, unit) -> "read"
          exposed?(rows, unit) -> "exposed"
          true -> "unread"
        end

      %{
        unit: unit,
        title: title,
        path: chapter_path(book.slug, unit),
        state: state,
        here: unit == book.current
      }
    end
  end

  defp chapter_path(slug, unit), do: "books/#{slug}/chapters/#{unit}.md"

  defp blank(nil), do: nil

  defp blank(text),
    do: if(String.trim(to_string(text)) == "", do: nil, else: String.trim(to_string(text)))
end
