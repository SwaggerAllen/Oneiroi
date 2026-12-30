defmodule Oneiroi.Sunna.MergePass.AutoMerge do
  @moduledoc """
  The queue's half of the platform's merge of a task's pull request into
  staging (sunna#182). Part (a) waits first for other reviews through
  the open layer, then for the merge review's own approval or waiver.
  That decision alone signs off on the merge, whoever the reviewer is.

  The brain checks CI and GitHub (parts (c) and (d), brain#169) against
  every approval of this pull request in the merge's layer. Only a waiver
  can leave no pins. Merges of staging alone keep approvals (sunna#196).
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue, as: S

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
              a.view in ["ready", "active"] and is_nil(t.mark) and t.status == "open" and
              t.resolve_conflicts == false,
          select: %{household: a.household_id, task: a.task, act: a.act_id, artifact: a.artifact}
        )
      )
      |> Enum.filter(&Rules.pr_citation?(&1.artifact))
    end)
  end

  @doc """
  Gate part (a) for one merge's review (sunna#182):
  `{:ok, %{pr, pins, sign_off}}`, `{:held, kind, line}` naming
  what is missing, or `:none` when the activity is not a live merge's
  review into staging of a pull request.
  """
  @spec gate(String.t(), pos_integer(), String.t()) ::
          {:ok, map()} | {:held, String.t(), String.t()} | :none
  def gate(household_id, number, act_id) do
    with %{layers: layers, task: %{mark: nil}} <- Queue.task(household_id, number),
         {:ok, review, layer} <- review_of(layers, act_id) do
      before = layers |> Enum.take(layer + 1) |> List.flatten()

      with :ok <- unwaited(household_id, number),
           :ok <- reviews_done(before, review),
           {:ok, sign_off} <- sign_off(review, household_id) do
        {:ok,
         %{
           pr: review.artifact,
           pins: pins(Enum.at(layers, layer), review),
           sign_off: sign_off
         }}
      end
    else
      _not_one -> :none
    end
  end

  @doc """
  The spin-offs a task waits on (sunna/queue#55): named apart in the
  merge's hold, which every wait shares (sunna/merge_pass#4).
  """
  @spec spin_offs(String.t(), pos_integer()) :: [pos_integer()]
  def spin_offs(household_id, number) do
    Scope.platform(fn ->
      Repo.all(
        from(w in S.TaskWait,
          where: w.household_id == ^household_id and w.task == ^number and w.spin_off == true,
          order_by: w.waits_on,
          select: w.waits_on
        )
      )
    end)
  end

  @doc """
  The waits a task's merge reads as it is evaluated (sunna/merge_pass#4):
  while any wait stands, of either kind, the platform merges its pull
  request by neither route. The one hold a spin-off's wait had is every
  wait's, naming each and saying which is a spin-off.
  """
  @spec waits_line(String.t(), pos_integer()) :: :ok | {:held, String.t(), String.t()}
  def waits_line(household_id, number) do
    case Queue.waits_on(household_id, number) do
      [] ->
        :ok

      ns ->
        spun = spin_offs(household_id, number)

        words =
          Enum.map_join(ns, ", ", fn n ->
            if n in spun, do: "its spin-off ##{n}", else: "##{n}"
          end)

        {:held, "spin_off", "waits on #{words} (sunna/queue#55)"}
    end
  end

  defp unwaited(household_id, number), do: waits_line(household_id, number)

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
    if Rules.pr_citation?(a.artifact), do: {:ok, a, i}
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

  defp sign_off(review, household_id) do
    reviewer =
      Enum.find_value(Queue.space_members(household_id), review.assignee, fn m ->
        if "#{m.kind}:#{m.id}" == review.assignee, do: m.name
      end)

    cond do
      approved?(review) ->
        {:ok, {:approved, reviewer, review.approved_pin}}

      is_binary(review.waived_by) and review.waived_by == review.assignee ->
        {:ok, {:waived, reviewer}}

      true ->
        {:held, "merge_review_open",
         "Waiting on #{review.act_id}, #{reviewer}'s #{review.name}, to be decided. Nothing merges while this review is open."}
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
end
