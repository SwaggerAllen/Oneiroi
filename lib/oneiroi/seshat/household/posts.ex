defmodule Oneiroi.Seshat.Household.Posts do
  @moduledoc """
  A post (seshat#59, #60): a thread, a thread on a document, or a
  household document, through the beats' gate, with its mentions and
  the round after.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Documents
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Gate
  alias Oneiroi.Seshat.Household.Mentions
  alias Oneiroi.Seshat.Household.Replies
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Workspace

  @trunk "trunk.md"

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`.
  def post(%Actor{} = actor, attrs, opts \\ []) when is_map(attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    with {:ok, w} <- Core.workspace(actor, Keyword.get(opts, :space, :house)),
         :ok <- Core.may_post(actor, w),
         :ok <- no_ballot(w, attrs["ballot"]),
         {:ok, view} <- Core.provision(w) do
      case {attrs["kind"] || "thread", attrs["doc"]} do
        # A document has one thread in the house (seshat#109): a post on
        # one that has it is a reply there, or, with no words, the thread.
        {"thread", doc} when is_binary(doc) ->
          doc_post(actor, w, view, attrs, Documents.doc_thread(view, doc))

        {"thread", _none} ->
          post_thread(actor, w, view, attrs)
          |> Replies.rounds_after(w, actor, attrs)
          |> Mentions.mentioned(w, actor, attrs, nil)

        _document ->
          Documents.post_document(actor, w, view, attrs)
      end
    end
  end

  defp doc_post(actor, w, view, attrs, nil) do
    Documents.post_doc_thread(actor, w, view, attrs)
    |> Replies.rounds_after(w, actor, attrs)
    |> Mentions.mentioned(w, actor, attrs, nil)
  end

  defp doc_post(actor, w, _view, attrs, t), do: on_existing(actor, w, t, attrs)

  # A ballot is the house's (seshat#63); a succession's workspace runs
  # none (seshat#114).
  defp no_ballot(_w, nil), do: :ok

  defp no_ballot(w, _ballot) do
    if Workspace.runs?(w, :ballots),
      do: :ok,
      else: {:error, Error.new(:seshat_workspace_off, :seshat_workspace_no_ballots)}
  end

  defp on_existing(actor, w, t, attrs) do
    text = to_string(attrs["content"] || "")

    if String.trim(text) == "" do
      {:ok, Map.merge(t, %{existing: true, ballot: nil})}
    else
      with {:ok, r} <-
             Replies.reply(actor, t.path, %{"content" => text}, space: Workspace.space(w)),
           do: {:ok, Map.merge(t, %{existing: true, reply: r.number, ballot: nil})}
    end
  end

  defp post_thread(actor, w, _view, attrs) do
    title = Files.one_line(attrs["title"])
    text = to_string(attrs["content"] || "")
    ballot = attrs["ballot"]

    with :ok <- Files.titled(title),
         :ok <- Files.worded(text, ballot != nil) do
      Files.locked(w, fn view ->
        write_thread(actor, w, view, {title, text, ballot})
      end)
    end
  end

  defp write_thread(actor, w, view, {title, text, ballot}) do
    thread = "threads/" <> Files.fresh_id(view, title)
    by = Core.author(w, actor)

    with :ok <- Gate.gate(actor, w, view, thread, :post),
         {:ok, opened} <- Documents.open_ballot(w.id, thread, ballot, actor),
         meta = Documents.thread_meta(title, by, actor) ++ Documents.ballot_meta(opened),
         path = Path.join(thread, @trunk),
         changes = [
           {:create, path, Files.render(meta, text <> Documents.bundle_text(opened))}
           | Core.descriptor(view, Kinds.named("thread"))
         ],
         {:ok, _} <- Files.commit(view, changes, "Post: #{title}", by) do
      {:ok,
       %{path: thread, title: title, ballot: opened && Map.take(opened, [:ballot, :closes_at])}}
    end
  end
end
