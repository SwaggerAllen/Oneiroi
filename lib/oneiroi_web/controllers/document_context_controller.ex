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
  alias Oneiroi.Ref
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias OpenApiSpex.Reference

  tags(["documents"])

  operation(:show,
    summary:
      "Around one document, by its citation (<slug>:<path> for a resident's, house/<slug>:doc/<path> for the house's, a pin allowed): its thread in her own threads (mine), its thread in the house (house, for a house document or her file's shared copy), the tasks it belongs to, and the review of it open for the caller",
    parameters: [
      citation: [in: :query, type: :string, required: true],
      review: [
        in: :query,
        type: :string,
        required: false,
        description:
          "one review activity, `<task>.<act>` (sunna/queue#3): the context answers for it alone, or for no review with the hold saying why, never another review of the document"
      ]
    ],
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
    named = blank(params["review"])

    case Seshat.house_citation(key) do
      {:ok, _} ->
        case Seshat.household_participation(actor) do
          {:ok, _} -> context(conn, citation, key, actor, household, named)
          {:error, e} -> error(conn, 403, e)
        end

      :error ->
        context(conn, citation, key, actor, household, named)
    end
  end

  defp blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  defp blank(_none), do: nil

  # A read naming no activity: the first open review of the document
  # for the caller, as sunna#110 has it. A read naming one: that
  # activity alone, or no review with its hold (sunna/queue#3).
  defp context(conn, citation, key, actor, household, nil) do
    open_review = if(household, do: review(household, Sunna.queue_me(actor), key))
    answer(conn, citation, key, actor, household, open_review, nil, nil)
  end

  defp context(conn, citation, key, actor, household, named) do
    case bind(conn, household, Sunna.queue_me(actor), named, key) do
      {:ok, binding} ->
        card = card(household, binding.task, binding.act)
        answer(conn, citation, key, actor, household, card, binding, binding.revision)

      {:none, hold} ->
        answer(conn, citation, key, actor, household, nil, none(named, hold), nil)
    end
  end

  defp bind(_conn, nil, _me, named, _key),
    do:
      {:none,
       %{
         kind: "no_such_activity",
         words: "you are in no household, so #{named} is no review of yours"
       }}

  defp bind(conn, household, me, named, key) do
    case Integer.parse(named) do
      {task, "." <> _} when task > 0 ->
        Oneiroi.Brain.queue_review_binding(household, me, task, named, key, readers(conn))

      _not_an_activity ->
        {:none, %{kind: "no_such_activity", words: "#{named} names no activity (<task>.<act>)"}}
    end
  end

  defp none(named, hold),
    do: %{
      activity: named,
      hold: hold,
      revision: nil,
      readable: false,
      unreadable: nil,
      own_page: false,
      authorizes: nil,
      state: nil,
      controls: nil
    }

  defp readers(conn), do: Gaia.witnessed_residents(actor(conn).id)

  defp card(household, task, act) do
    household
    |> Sunna.queue_activities(%{task: task})
    |> Enum.find(&(&1.act == act))
  end

  defp answer(conn, citation, key, _actor, household, open_review, binding, bound_revision) do
    actor = actor(conn)
    {mine, house_path, resident} = place(conn, key)

    json(conn, %{
      citation: key,
      # The revision the screen shows (sunna#110, #112): a named review's
      # as its decision reads it (sunna/queue#3); an open review's by its
      # own artifact; else the screen's.
      revision:
        if(is_map(binding) and not Map.has_key?(binding, :hold),
          do: bound_revision,
          else: revision(household, (open_review && open_review.artifact) || citation)
        ),
      # The named review's binding (sunna/queue#3): its revision, whether
      # the screen can display it, what approving authorizes and each
      # decision's hold; or the hold saying why there is none here.
      binding: binding && binding_view(binding),
      # Where a refusal of the review it answers may go (sunna/queue#32):
      # the bound one's, else the open review's, by the route's own check.
      returns: returns(household, actor, key, open_review, binding),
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

  defp binding_view(%{hold: _} = none), do: none

  defp binding_view(b),
    do: %{
      activity: b.act,
      hold: nil,
      revision: b.revision,
      readable: b.readable,
      unreadable: b.unreadable,
      own_page: b.own_page,
      authorizes: b.authorizes,
      state: b.state,
      controls: b.controls
    }

  defp returns(_household, _actor, _key, _review, %{returns: returns}), do: returns

  defp returns(household, actor, key, %{type: "review", task: task, act: act}, nil)
       when is_binary(household) do
    case Sunna.queue_review_read(household, task, act, Sunna.queue_me(actor), key) do
      {:ok, read} -> Sunna.queue_review_returns(read)
      {:none, _hold} -> nil
    end
  end

  defp returns(_household, _actor, _key, _review, _binding), do: nil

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
    case Ref.pin_of(citation) do
      nil -> current(household, citation)
      pin -> pin
    end
  end

  # Through the brain's queue_head/2 for every kind it reads, a pull
  # request's head among them (sunna#113): one reading for the screen,
  # the decision and the merge.
  defp current(household, citation) do
    if household,
      do: Oneiroi.Brain.queue_head(household, citation),
      else: pr_head(Ref.pull_request(citation, nil))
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
