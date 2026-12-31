defmodule Oneiroi.Seshat.Household.ReviewThreadWorker do
  @moduledoc """
  A review's decision posted into its document's thread (seshat#110;
  design/document-threads.md §4): the activity's name, the outcome, the
  pin it was made on, who made it, and the note, as the platform's line.
  The thread is the house's once the document is shared there (a house
  document, or her file with its copy on the house's shelf), else the
  one in its resident's own threads (seshat#106). A document the
  platform cannot read (a PR, a page) has no thread, and nothing is
  posted. A succession workspace's queue (sunna#135) posts in that
  workspace: its own documents (`succession/<slug>-<n>:doc/…`) and the
  copies promoted into it, its roster naming who decided.

  A house queue task's decision goes in the task's thread and nowhere
  else (seshat#131, amending #110): never its document's thread, the
  house's or hers. `event`, when the handler gives it, keys the line so
  a replayed handler writes it once.
  """
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Household.Documents
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Household.Threads
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Sunna

  @actor Actor.new(:job, "review_thread")

  def run(%{"household_id" => h, "task" => n, "act" => act_id} = args) do
    w = Workspace.keyed(h)

    with %{layers: layers} <- Sunna.queue_task(h, n),
         %{} = act <- Enum.find(List.flatten(layers), &(&1.act_id == act_id)),
         citation when is_binary(citation) <- act.artifact do
      in_thread(w, n, citation, line(w, act, args), args["event"])
    else
      _nothing -> :ok
    end
  end

  @doc false
  def line(%Space{} = w, act, args) do
    who = who(w, args["actor_kind"], args["actor_id"]) || "a member"
    pin = if args["pin"], do: " on @#{String.slice(args["pin"], 0, 12)}", else: ""

    "#{act.name || act.type}: #{outcome(args["outcome"])}#{pin}, by #{who}.#{note(args["note"])}"
  end

  defp outcome("approved"), do: "approved"
  defp outcome("changes"), do: "changes asked"
  defp outcome("declined"), do: "declined"
  defp outcome(other), do: to_string(other)

  defp who(w, "witness", id), do: Workspace.member_name(w, Actor.new(:witness, id))
  defp who(w, "resident", id), do: Workspace.member_name(w, Actor.new(:resident, id))
  defp who(_w, _kind, _id), do: nil

  defp note(text) when is_binary(text) do
    if String.trim(text) == "", do: "", else: "\n\n" <> text
  end

  defp note(_text), do: ""

  defp in_thread(%Space{kind: :household} = w, n, _citation, text, event) do
    case TaskThreads.line(w.id, n, event && "review:#{event}", text) do
      {:error, _} = failed -> failed
      _written_or_none -> :ok
    end
  end

  defp in_thread(w, _n, citation, text, _event), do: post(w, citation, text)

  defp post(w, citation, text) do
    case own_document(w, citation) do
      {:ok, path} -> ok(Documents.platform_note(w, path, text))
      :error -> post_hers(w, citation, text)
    end
  end

  # A document of the queue's own workspace: the house's by its house
  # citation, a succession's by its own (seshat#116).
  defp own_document(%Space{kind: :succession}, citation) do
    case Citations.succession(citation) do
      {:ok, %{path: path}} -> {:ok, path}
      _other -> :error
    end
  end

  defp own_document(%Space{}, citation) do
    case Citations.house(citation) do
      {:ok, %{path: path}} -> {:ok, path}
      :error -> :error
    end
  end

  defp post_hers(w, citation, text) do
    with [slug, rest] <- String.split(Ref.unpinned(citation), ":", parts: 2),
         id when is_binary(id) <- resident(w, slug) do
      path = if Path.extname(rest) == "", do: rest <> ".md", else: rest
      copy = Path.join(["shared", slug, path])

      if shared?(w, copy),
        do: ok(Documents.platform_note(w, copy, text)),
        else: ok(Threads.post(@actor, id, %{"doc" => path, "content" => text}))
    else
      _not_hers -> :ok
    end
  end

  defp shared?(w, copy) do
    case Workspace.file_view(w) do
      {:ok, view} -> Workspace.has_file?(view, copy)
      _none -> false
    end
  end

  defp resident(%Space{members: members}, slug) do
    Enum.find_value(members, fn
      %{kind: "resident", id: id} ->
        case AgathosDaimon.fetch(id) do
          {:ok, %{slug: ^slug}} -> id
          _other -> nil
        end

      _witness ->
        nil
    end)
  end

  defp ok({:ok, _}), do: :ok
  defp ok(other), do: other
end
