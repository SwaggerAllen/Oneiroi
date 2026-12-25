defmodule Oneiroi.Seshat.Sources.BookHistoryWorker do
  @moduledoc """
  A book's history file, written after the reading that changed it
  (seshat#142): a reading, a peek or an unread records its row and
  answers, and this job renders `books/<slug>/history.md` from the rows,
  writes it and so runs her index, which lights a chapter read for the
  first time. The write and the index run once took minutes on a large
  repository, past the caller's wait, while the row had long landed.

  `Books` queues it, a moment out (it names this module by an atom, as
  this module calls it). One job waits a resident and book: a second
  reading while it waits joins it, and the job renders whatever rows stand when it runs. A
  write that fails is logged and caught up by the next reading's job
  (seshat#127), so the job never retries the write itself. The writer
  is the actor whose reading queued it.
  """
  use Oneiroi.Worker,
    queue: :seshat_books,
    max_attempts: 1,
    unique: [period: 60, keys: [:resident_id, :slug], states: [:available, :scheduled]]

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Sources.Books

  def run(%{"resident_id" => resident_id, "slug" => slug, "actor" => actor}),
    do: Books.write_history(resident_id, slug, Actor.from_map(actor))
end
