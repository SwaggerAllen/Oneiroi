defmodule Oneiroi.Sunna.QueueAutoMerge do
  @moduledoc """
  The queue's half of the platform's merge of a task's pull request into
  staging (sunna#182): which merge's reviews it looks at, and parts (a)
  and (b) of the gate, read off the task's rows. Parts (c) and (d), CI
  and what GitHub says of the pull request, and the merge itself, are
  the brain's, which reads GitHub (brain#169).

  (a) The review's layer is open and every other review before it, in
  earlier layers and in its own, is done: approved or waived (sunna#180),
  or imported done. (b) A review of the pull request is approved, not
  waived, by a resident who is not its author, the author being every
  resident whose implement comes before the review (her Claude Code
  counting as her); or the merge's review itself is waived or approved
  by its reviewer, the witness's sign-off (sunna#196). What the approvals
  of the pull request in the review's own layer pinned is handed on, so
  the brain merges only at that head, or at one that moved from it by
  merges alone (d, sunna#196); an approval in an earlier layer pinned a
  revision since built on, and its pin no longer matters.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRules, as: R
  alias Oneiroi.Sunna.QueueStore, as: S

  @doc """
  Every ready or active merge's review into staging naming a pull
  request, in an open task on an older doc-to-pr version, across
  households (sunna#182; one on the resolve-conflicts version is the
  merge pass's, sunna#199): household,
  task, act and the pull request's citation. Read under the platform
  scope, for the brain's tick.
  """
  @spec candidates() :: [map()]
  def candidates do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where:
            a.type == "review" and a.action == "merge" and a.destination == "staging" and
              a.view in ["ready", "active"] and t.status == "open" and
              t.resolve_conflicts == false,
          select: %{household: a.household_id, task: a.task, act: a.act_id, artifact: a.artifact}
        )
      )
      |> Enum.filter(&R.pr_citation?(&1.artifact))
    end)
  end

  @doc """
  Gate parts (a) and (b) for one merge's review (sunna#182):
  `{:ok, %{pr, pins, approvers, authors}}`, `{:held, kind, line}` naming
  what is missing, or `:none` when the activity is not a live merge's
  review into staging of a pull request.
  """
  @spec gate(String.t(), pos_integer(), String.t()) ::
          {:ok, map()} | {:held, String.t(), String.t()} | :none
  def gate(household_id, number, act_id) do
    with %{layers: layers} <- QueueReads.task(household_id, number),
         {:ok, review, layer} <- review_of(layers, act_id) do
      before = layers |> Enum.take(layer + 1) |> List.flatten()
      authors = authors(Enum.take(layers, layer) |> List.flatten())

      with :ok <- reviews_done(before, review),
           {:ok, approvers} <- approved_by_another(before, review, authors) do
        {:ok,
         %{
           pr: review.artifact,
           pins: pins(Enum.at(layers, layer), review),
           approvers: approvers,
           authors: authors
         }}
      end
    else
      _not_one -> :none
    end
  end

  defp review_of(layers, act_id) do
    layers
    |> Enum.with_index()
    |> Enum.find_value(:none, fn {layer, i} ->
      layer |> Enum.find(&(&1.act_id == act_id)) |> live_staging_merge(i)
    end)
  end

  defp live_staging_merge(
         %{type: "review", action: "merge", destination: "staging", view: view} = a,
         i
       )
       when view in ["ready", "active"] do
    if R.pr_citation?(a.artifact), do: {:ok, a, i}
  end

  defp live_staging_merge(_other, _i), do: nil

  # (a) Every other review before it, its own layer included, done.
  defp reviews_done(before, review) do
    open =
      for a <- before,
          a.type == "review",
          a.act_id != review.act_id,
          a.status != "done",
          do: a.act_id

    case open do
      [] ->
        :ok

      ids ->
        {:held, "reviews_open",
         "Waiting on #{Enum.join(ids, ", ")} to be approved or waived before it can merge."}
    end
  end

  # (b) An approval of the pull request by a resident who is not its
  # author; else the merge's review itself waived or approved by its
  # reviewer, the witness's sign-off (sunna#196). Another review's waiver
  # never counts, nor a witness's approval of another review.
  defp approved_by_another(before, review, authors) do
    approvers =
      for a <- before,
          a.type == "review",
          a.artifact == review.artifact,
          approved?(a),
          {:ok, %Assignee{kind: :resident, id: id}} <- [Assignee.parse(a.assignee)],
          id not in authors,
          do: a.assignee

    case approvers do
      [] when is_binary(review.waived_by) or is_binary(review.approved_pin) ->
        {:ok, [review.assignee]}

      [] ->
        {:held, "resident_review",
         "Waiting on a resident review by someone other than #{author_words(authors)}, or on its own reviewer's sign-off."}

      found ->
        {:ok, Enum.uniq(found)}
    end
  end

  defp approved?(a), do: is_binary(a.approved_pin) and is_nil(a.waived_by)

  # (d) What every approval of the pull request in the review's own
  # layer pinned (sunna#196).
  defp pins(own_layer, review),
    do:
      for(
        a <- own_layer,
        a.type == "review",
        a.artifact == review.artifact,
        approved?(a),
        uniq: true,
        do: a.approved_pin
      )

  # The residents whose implement comes before the review: hers, or her
  # Claude Code's.
  defp authors(earlier) do
    for a <- earlier,
        a.type == "implement",
        id = Assignee.resident_id(a.assignee),
        is_binary(id),
        uniq: true,
        do: id
  end

  defp author_words([]), do: "the pull request's author"

  defp author_words(ids),
    do: Enum.map_join(ids, " and ", &name/1)

  defp name(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _other -> "resident #{id}"
    end
  end
end
