defmodule Oneiroi.Seshat.Sources do
  @moduledoc """
  What comes from outside or is asked of the reader: the oracle, research,
  digests, external copies, the reader and her reading library
  (`systems/seshat/sources.md`). A nested boundary of Seshat's (plan 3.7):
  this module only declares it.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Tables,
      Oneiroi.SimaQian
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :sources

  alias Oneiroi.Seshat.Sources.BookHistoryWorker
  alias Oneiroi.Seshat.Sources.Books
  alias Oneiroi.Seshat.Sources.Digests
  alias Oneiroi.Seshat.Sources.Errors
  alias Oneiroi.Seshat.Sources.Externals
  alias Oneiroi.Seshat.Sources.IndexWorker
  alias Oneiroi.Seshat.Sources.Oracles
  alias Oneiroi.Seshat.Sources.Researches

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `oban_queues` registry (apsu#93): its queues and the nightly index, gathered by
  # `Oneiroi.Seshat.oban_queues/0`.
  def oban_queues,
    do: [
      {:seshat_nightly, cron: [{"15 3 * * *", Oneiroi.Seshat.Sources.IndexWorker}]},
      # A book's history file and the index run it starts, after the
      # reading's reply (seshat#142).
      {:seshat_books, []}
    ]

  @doc false
  # The system's `ports` registry (apsu#93): the ports this subsystem
  # implements for a sibling, found by `Citations.Ports` at run time.
  def ports,
    do: [{Oneiroi.Seshat.Citations.SourcesPort, Oneiroi.Seshat.Sources.CitationPort}]

  @doc "Delegates to `Sources.BookHistoryWorker.run/1`."
  defexport(book_history_worker_run(map), do: BookHistoryWorker.run(map))

  @doc "A book's contents and her place in it: each chapter with its title, path and state (`read`, `exposed`, `unread`), the one she is at marked, and `next`, the chapter a read with no unit named would give (nil when every chapter is read). Records nothing (seshat#127's contents read)."
  defexport(books_contents(resident_id, slug), do: Books.contents(resident_id, slug))

  @doc "A book imported from an EPUB's bytes, by its witness: parsed, its chapters written under `books/<slug>/` in one commit with its manifest and an empty history. `attrs`: `rights` (required, one of `rights/0`), `caveat` and `source` (what the file was called), both optional. The same edition again is refused with where it is."
  defexport(books_import(resident_id, bytes, attrs, actor),
    do: Books.import(resident_id, bytes, attrs, actor)
  )

  @doc "Her books, by title."
  defexport(books_list(resident_id), do: Books.list(resident_id))

  @doc "A peek (seshat#98): her `library_read` of a chapter she has not read is recorded as exposure, which marks nothing read, moves nothing and leaves the chapter dark. Any other path, or a chapter read already, records nothing. Answers `:exposed` or `:ok`."
  defexport(books_peek(resident_id, path, actor), do: Books.peek(resident_id, path, actor))

  @doc "`book_read` (seshat#98, seshat#127): a chapter of a book, and the read stamped once its words are built. With no unit, the next unread chapter from her place (else the first unread), and her place moves to it unless `advance` is false. With a unit, that chapter, and her place moves only when `advance` is true."
  defexport(books_read(resident_id, slug, unit, advance, actor, opts),
    do: Books.read(resident_id, slug, unit, advance, actor, opts)
  )

  @doc "The rights notes a book is imported under: public-domain, house-shareable, purchased-drm-free."
  defexport(books_rights(), do: Books.rights())

  @doc "Marks a chapter she read unread again (seshat#127): her act, recorded as its own event and a history row, never a row removed. It moves her place never; the chapter is unread again (exposed when a peek is on record) and dark to search until she reads it. A chapter not read is refused by name. Answers the contents as they stand after."
  defexport(books_unread(resident_id, slug, unit, actor),
    do: Books.unread(resident_id, slug, unit, actor)
  )

  @doc "Writes digest `number` (`%{summary, items: [%{source, title, link, notes}]}`) and records it answered; the file's path."
  defexport(digests_answer(resident_id, number, found, actor),
    do: Digests.answer(resident_id, number, found, actor)
  )

  @doc "Asks the reader for a digest; `{:ok, number, :asked}`, or `{:ok, number, :open}` when one was already open and this names it."
  defexport(digests_ask(resident_id, session_key, actor),
    do: Digests.ask(resident_id, session_key, actor)
  )

  @doc "The digests, newest first; `status:` narrows."
  defexport(digests_digests(resident_id, opts), do: Digests.digests(resident_id, opts))

  @doc "Records digest `number` as failed, with the reason, and tells the conversation that asked."
  defexport(digests_fail(resident_id, number, reason, actor),
    do: Digests.fail(resident_id, number, reason, actor)
  )

  @doc "Asks the reader for a fresh copy of source `number`; `:ok`, or `:waiting` when one is already asked."
  defexport(externals_ask_fetch(resident_id, session_key, number, actor),
    do: Externals.ask_fetch(resident_id, session_key, number, actor)
  )

  @doc "A source's citation, for the resident's slug."
  defexport(externals_citation(slug, x), do: Externals.citation(slug, x))

  @doc "Commissions the source a URL names and asks the reader for its first copy; `{:ok, number, :new | :known}`. A source already commissioned is answered with its number, and nothing is asked again."
  defexport(externals_commission(resident_id, session_key, url, actor),
    do: Externals.commission(resident_id, session_key, url, actor)
  )

  @doc "One external source by number, or nil."
  defexport(externals_external(resident_id, number), do: Externals.external(resident_id, number))

  @doc "The external sources, newest first; `status:` narrows."
  defexport(externals_externals(resident_id, opts), do: Externals.externals(resident_id, opts))

  @doc "Records that the reader could not fetch source `number`, and tells the conversation that asked."
  defexport(externals_fail(resident_id, number, reason, actor),
    do: Externals.fail(resident_id, number, reason, actor)
  )

  @doc "Keeps the copy the reader brought of source `number` (`%{text, title, commit}`): written whole under external/ with its provenance, recorded, and the conversation that asked told whether it differs from the copy before. The path."
  defexport(externals_fetched(resident_id, number, copy, actor),
    do: Externals.fetched(resident_id, number, copy, actor)
  )

  @doc "The copy of a cited source, whole or the section an anchor names (`ExternalCopy.read/3`)."
  defexport(externals_read(resident_id, kind, ref), do: Externals.read(resident_id, kind, ref))

  @doc "Writes the answer to question `number` at oracle/<number>-<slug>.md, attributed to `actor` (the resident, with the model that read), then records it answered; returns the path."
  defexport(oracles_answer(resident_id, number, content, measured, actor),
    do: Oracles.answer(resident_id, number, content, measured, actor)
  )

  @doc "Writes the answer to question `number` at oracle/<number>-<slug>.md, attributed to `actor` (the resident, with the model that read), then records it answered; returns the path."
  defexport(oracles_answer(resident_id, number, content, measured, actor, opts),
    do: Oracles.answer(resident_id, number, content, measured, actor, opts)
  )

  @doc "Dispatches named questions, each `%{question, sources}`; returns their numbers, in order."
  defexport(oracles_dispatch(resident_id, session_key, questions, actor),
    do: Oracles.dispatch(resident_id, session_key, questions, actor)
  )

  @doc "Records question `number` as failed, with the reason in words."
  defexport(oracles_fail(resident_id, number, reason, actor),
    do: Oracles.fail(resident_id, number, reason, actor)
  )

  @doc "One question by number, or nil."
  defexport(oracles_oracle(resident_id, number), do: Oracles.oracle(resident_id, number))

  @doc "The oracle's questions, newest first, narrowed by `source:`, `read:`, `used:`, `status:`, `asked_by:`, `q:`, `limit:`."
  defexport(oracles_oracles(resident_id, opts), do: Oracles.oracles(resident_id, opts))

  @doc "Writes the notes for question `number` (`%{summary, sources: [%{url, title, notes}]}`) under research/, records it answered, and tells the conversation that asked; the folder's path."
  defexport(researches_answer(resident_id, number, found, actor),
    do: Researches.answer(resident_id, number, found, actor)
  )

  @doc "Asks the reader's research pass a named question, with the pages to start from; its number."
  defexport(researches_ask(resident_id, session_key, question, urls, actor),
    do: Researches.ask(resident_id, session_key, question, urls, actor)
  )

  @doc "Asks the reader's research pass a named question, with the pages to start from; its number."
  defexport(researches_ask(resident_id, session_key, question, urls, actor, ledger),
    do: Researches.ask(resident_id, session_key, question, urls, actor, ledger)
  )

  @doc "Records question `number` as failed, with the reason in words, and tells the conversation that asked."
  defexport(researches_fail(resident_id, number, reason, actor),
    do: Researches.fail(resident_id, number, reason, actor)
  )

  @doc "One research question by number, or nil."
  defexport(researches_research(resident_id, number),
    do: Researches.research(resident_id, number)
  )

  @doc "The research questions, newest first; `status:` narrows."
  defexport(researches_researches(resident_id, opts),
    do: Researches.researches(resident_id, opts)
  )

  @doc "Runs an index job as `Sources.IndexWorker` does, for its one-release shim."
  defexport(index_worker_run(args), do: IndexWorker.run(args))
end
