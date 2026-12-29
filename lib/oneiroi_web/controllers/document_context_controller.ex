defmodule OneiroiWeb.DocumentContextController do
  @moduledoc """
  What the one document screen shows around a document
  (design/document-threads.md §5): its thread in her own threads
  (seshat#106, #107) and in the house (seshat#109), the house queue's
  tasks it belongs to (sunna#91), and the review of it open for the
  caller, if any. The document's words are read where they always are:
  the library for hers, the household for the house's.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias OpenApiSpex.Reference

  tags(["documents"])

  operation(:show,
    summary:
      "Around one document, by its citation (<slug>:<path> for a resident's, house/<slug>:doc/<path> for the house's, a pin allowed): its thread in her own threads (mine), its thread in the house (house, for a house document or her file's shared copy), the tasks it belongs to, and the review of it open for the caller",
    parameters: [citation: [in: :query, type: :string, required: true]],
    responses: [
      ok:
        {"the context", "application/json",
         %Reference{"$ref": "#/components/schemas/DocumentContext"}}
    ]
  )

  def show(conn, params) do
    citation = to_string(params["citation"] || "") |> String.trim()
    key = Sunna.queue_doc_key(citation)
    actor = actor(conn)
    household = Gaia.household_of(actor)

    case Seshat.house_citation(key) do
      {:ok, _} ->
        case Seshat.household_participation(actor) do
          {:ok, _} -> context(conn, citation, key, actor, household)
          {:error, e} -> error(conn, 403, e)
        end

      :error ->
        context(conn, citation, key, actor, household)
    end
  end

  defp context(conn, citation, key, actor, household) do
    {mine, house_path, resident} = place(conn, key)
    open_review = if(household, do: review(household, Sunna.queue_me(actor), key))

    json(conn, %{
      citation: key,
      # The revision the screen shows (sunna#110, #112): an open review's
      # by its own artifact, as its decision reads it; else the screen's.
      revision: revision(household, (open_review && open_review.artifact) || citation),
      resident_id: resident,
      mine: mine,
      house: house_thread(actor, house_path),
      # Every thread on it in the house, each with its kind (seshat#129).
      threads: doc_threads(actor, house_path),
      tasks: if(household, do: tasks(household, key), else: []),
      review: open_review,
      # The open review's actions, from the one check its decision runs
      # (sunna/queue#22, client#53).
      review_actions: review_actions(household, open_review, actor),
      # A review of a pull request after a return reads its range-diff
      # as its main evidence where it decides (sunna#202), with the merge
      # pass's latest fact.
      merge: merge(household, open_review)
    })
  end

  defp review_actions(household, %{task: task, act: act}, actor) when is_binary(household) do
    case Sunna.queue_actions(household, task, actor) do
      %{steps: steps} -> Map.get(steps, act, [])
      nil -> nil
    end
  end

  defp review_actions(_household, _review, _actor), do: nil

  defp merge(household, %{type: "review", task: task}) when is_binary(household) do
    case Sunna.queue_task(household, task) do
      %{merge: %{} = m} -> %{latest: m.latest, range_diff: m.range_diff}
      _older -> nil
    end
  end

  defp merge(_household, _review), do: nil

  # A citation's pin when it carries one (`@<commit>`); else the document
  # as a review's decision reads it (sunna#112): the commit that last
  # changed this file, the house's or a member's, exactly the head the
  # decision is checked against; or a pull request's head.
  defp revision(household, citation) do
    case String.split(citation, "@", parts: 2) do
      [_bare, pin] when pin != "" -> pin
      _unpinned -> current(household, citation)
    end
  end

  # Through the brain's queue_head/2 for every kind it reads, a pull
  # request's head among them (sunna#113): one reading for the screen,
  # the decision and the merge.
  defp current(household, citation) do
    if household,
      do: Oneiroi.Brain.queue_head(household, citation),
      else: pr_head(Oneiroi.Ref.pull_request(citation, nil))
  end

  # A pull request named with its repository (sunna#212), through the grammar.
  defp pr_head({:ok, %{repo: repo, number: n}}),
    do: ok_or_nil(Oneiroi.Brain.pr_head(repo, Integer.to_string(n)))

  defp pr_head(:error), do: nil

  defp ok_or_nil({:ok, sha}) when is_binary(sha), do: sha
  defp ok_or_nil(_other), do: nil

  # Hers: her one thread on it, and the house thread on its shared copy.
  # The house's: its thread there.
  defp place(conn, key) do
    case Seshat.house_citation(key) do
      {:ok, %{path: path}} -> {nil, path, nil}
      :error -> hers(conn, key)
    end
  end

  defp hers(conn, key) do
    with [slug, rest] <- String.split(key, ":", parts: 2),
         id when is_binary(id) <- witnessed(conn, slug) do
      path = if Path.extname(rest) == "", do: rest <> ".md", else: rest
      {mine(conn, id, path), Path.join(["shared", slug, path]), id}
    else
      _none -> {nil, nil, nil}
    end
  end

  defp mine(conn, id, path) do
    case Seshat.thread_for_document(actor(conn), id, path) do
      {:ok, t} -> t
      _none -> nil
    end
  end

  defp witnessed(conn, slug) do
    Enum.find(Gaia.witnessed_residents(actor(conn).id), fn id ->
      match?({:ok, %{slug: ^slug}}, AgathosDaimon.fetch(id))
    end)
  end

  defp house_thread(_actor, nil), do: nil

  defp house_thread(actor, path) do
    case Seshat.household_doc_thread(actor, path) do
      {:ok, t} -> t
      _none -> nil
    end
  end

  defp doc_threads(_actor, nil), do: []

  defp doc_threads(actor, path) do
    case Seshat.household_doc_threads(actor, path) do
      {:ok, threads} -> threads
      _none -> []
    end
  end

  # A resident's file is cited with or without its `.md`.
  defp keys(key), do: Enum.uniq([key, String.replace_suffix(key, ".md", "")])

  defp tasks(household, key),
    do: keys(key) |> Enum.flat_map(&Sunna.queue_tasks_for_document(household, &1)) |> Enum.uniq()

  defp review(household, me, key) do
    wanted = keys(key)

    household
    |> Sunna.queue_activities(%{who: me, views: ["ready", "active"]})
    |> Enum.find(
      &(&1.type == "review" and is_binary(&1.artifact) and
          Sunna.queue_doc_key(&1.artifact) in wanted)
    )
  end
end
