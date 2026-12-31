defmodule Oneiroi.Seshat.Library.PieceReviews do
  @moduledoc """
  The writing gate's service (seshat#42): what waits for the witness's
  review, his decision, what waits for the reader, and the reader's
  reports, the Substack draft it made or why it failed and the URL once the witness
  published it.

  A piece waits for review while its frontmatter says `status: review`
  and the witness has not decided this version (its hash): a declined
  piece she rewrites and marks for review again comes back.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.PiecesRouter
  alias Oneiroi.Seshat.Store

  @doc "The pieces waiting on the witness, and those on their way out: for review, approved (the reader drafts), drafted (he publishes)."
  def pieces(resident_id) do
    docs = Documents.list(resident_id)
    reviews = reviews(resident_id)

    # Her kinds read once, not once a document: `Kinds.named/2` reads the
    # gates and her own kinds' descriptors on every call, and a library of
    # 1,353 documents made each needs-you read some 2,700 queries
    # (2026-11-12, when four at once preceded the web service's
    # out-of-memory restart).
    flows = Map.new(Kinds.all(resident_id), &{&1.kind, Kinds.approval(&1)})

    # Every kind whose definition says its documents wait on him
    # (seshat#49), marked as its approval flow says.
    for_review =
      for d <- docs,
          flow = flows[d.kind],
          flow != nil and flow["marked_by"] == "status" and d.status == flow["status"],
          not decided?(reviews[d.path], d.hash),
          do: %{
            path: d.path,
            kind: d.kind,
            ask: flow["ask"],
            title: d.title,
            written_at: d.written_at,
            last: last(reviews[d.path])
          }

    reviews_without_pending = Map.drop(reviews, Enum.map(for_review, & &1.path))

    %{
      for_review: for_review,
      not_drafted: out_in(reviews_without_pending, docs, "not_drafted"),
      approved: out_in(reviews, docs, "approved"),
      drafted: out_in(reviews, docs, "drafted")
    }
  end

  @doc """
  The witness approves or declines the version of the piece he read,
  with a note: the version the file holds when he decides, its hash read
  from the file and never from the row, which an index run brings up to
  date after the write (seshat#42, seshat/library#5).
  """
  def review(resident_id, path, decision, note, %Actor{} = actor) do
    with %{} <- Enum.find(Documents.list(resident_id), &(&1.path == path)) || none(path),
         {:ok, words, _sha} <- file_words(resident_id, path) do
      dispatch(%Commands.ReviewPiece{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        path: path,
        decision: decision,
        note: note,
        hash: Documents.hash(words)
      })
    end
  end

  defp file_words(resident_id, path) do
    case Oneiroi.SimaQian.repo_read({:resident, resident_id}, path) do
      {:ok, _words, _sha} = read -> read
      {:error, %{kind: :sima_qian_repos_absent}} -> none(path)
      {:error, _unread} = failed -> failed
    end
  end

  @doc "What waits for the reader: approved pieces to draft, with their title, copy and the approval's time, which with the path names the draft (seshat/library#11), and drafted ones to watch for publication."
  def for_reader(resident_id) do
    %{approved: approved, drafted: drafted} = pieces(resident_id)

    to_draft =
      for p <- approved,
          {:ok, body} <- [Citations.publish_copy(resident_id, p.path)],
          do: %{path: p.path, title: p.title, body: body, decided_at: p.decided_at}

    %{
      to_draft: to_draft,
      to_watch:
        for(
          p <- drafted,
          do: %{path: p.path, title: p.title, draft_url: p.draft_url, decided_at: p.decided_at}
        )
    }
  end

  @doc "The reader exhausted the tries for one approval."
  def failed(resident_id, path, decided_at, reason, %Actor{} = actor),
    do:
      dispatch(%Commands.FailPieceDraft{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        path: path,
        decided_at: decided_at,
        reason: reason
      })

  @doc "The reader made the Substack draft."
  def drafted(resident_id, path, draft_url, %Actor{} = actor),
    do:
      dispatch(%Commands.DraftPiece{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        path: path,
        draft_url: draft_url
      })

  @doc "The reader found the drafted piece published at a URL: recorded as published, the frontmatter given the URL."
  def published(resident_id, path, url, %Actor{} = actor) do
    case reviews(resident_id)[path] do
      %{state: "drafted"} -> Documents.record_published(resident_id, path, url, actor)
      _other -> {:error, Error.new(:seshat_not_approved, :seshat_pieces_published_not_drafted)}
    end
  end

  defp reviews(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(from(p in Store.PieceReview, where: ^tenant(), select: p))
    end)
    |> Map.new(&{&1.path, &1})
  end

  defp decided?(nil, _hash), do: false
  defp decided?(review, hash), do: review.hash == hash

  defp last(nil), do: nil
  defp last(r), do: %{state: r.state, note: r.note, decided_at: r.decided_at}

  defp unpublished?(docs, r) do
    case Enum.find(docs, &(&1.path == r.path)) do
      %{published_at: %DateTime{} = at} -> DateTime.compare(at, r.decided_at) == :lt
      %{} -> true
      nil -> false
    end
  end

  # Only a kind whose flow goes on to the reader's draft goes out
  # (seshat#49): a signed-off design stops at his decision.
  defp out_in(reviews, docs, state),
    do:
      for(
        r <- Map.values(reviews),
        r.state == state,
        to_reader?(r.path),
        unpublished?(docs, r),
        do: out(r, docs)
      )

  defp to_reader?(path) do
    case Kinds.kind_of(path) do
      %{} = kind -> match?(%{"then" => "substack_draft"}, Kinds.approval(kind))
      nil -> false
    end
  end

  defp out(r, docs) do
    doc = Enum.find(docs, &(&1.path == r.path))

    piece = %{
      path: r.path,
      title: doc && doc.title,
      state: r.state,
      note: r.note,
      draft_url: r.draft_url,
      decided_at: r.decided_at
    }

    if r.state == "not_drafted",
      do: Map.merge(piece, Map.take(r, [:failed_reason, :failed_at])),
      else: piece
  end

  defp none(path),
    do: {:error, Error.new(:seshat_no_such_document, :seshat_pieces_no_such_document, path: path)}

  defp dispatch(command),
    do: with({:ok, _events} <- PiecesRouter.dispatch_sited(command), do: :ok)
end
