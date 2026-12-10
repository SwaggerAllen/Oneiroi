defmodule Oneiroi.Sunna.QueueMergePass do
  @moduledoc """
  The queue's half of the merge pass (sunna#199): which pull requests are
  eligible, in the house queue's one order, read off the task's rows; and
  the pass's durable dirty flag and running marker, one row a household
  in `sunna_queue_merge_pass`, so no trigger is lost and a crash mid-pass
  is recovered. What GitHub says, the merge-now check and the merge are
  the brain's (brain#175).

  Eligible (sunna#199): (a) a live merge's review into staging naming a
  pull request, of an open task not archived; (b) the task on doc-to-pr's
  resolve-conflicts version (`resolve_conflicts`, sunna#207); (c) every
  activity before the merge's layer finished, every other review in its
  layer done (approved or waived), the merge's review itself approved or
  waived, and a review of the pull request approved by a resident who is
  not its author, the authors being the residents holding an implement
  or a resolve-conflicts before it (sunna#182 (b), #202), else the merge's
  review's own sign-off; (d) not escalated (sunna#203). Whether its pins
  match the head GitHub reports is the brain's to read (sunna#200).
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRules, as: R
  alias Oneiroi.Sunna.QueueStore, as: S

  # A marker older than this is a pass that died (sunna#199): a pass is a
  # handful of GitHub reads per pull request.
  @stale_seconds 10 * 60

  @doc "The households with a task on the resolve-conflicts version open, for the tick (sunna#199)."
  @spec households() :: [String.t()]
  def households do
    Scope.platform(fn ->
      Repo.all(
        from(t in S.Task,
          where: t.status == "open" and t.resolve_conflicts == true and is_nil(t.archived_at),
          distinct: true,
          select: t.household_id
        )
      )
    end)
  end

  @doc """
  The eligible pull requests of a household, in the house queue's order,
  ties by the lowest task number (sunna#199): each `%{household, task,
  act, pr, pins, bases, resolve}`, `pins` the heads the approvals of the
  pull request in the merge's layer recorded and `bases` the bases they
  were approved on.
  """
  @spec eligible(String.t()) :: [map()]
  def eligible(household_id) do
    order = order(household_id)

    household_id
    |> merge_reviews()
    |> Enum.flat_map(fn {task, review} ->
      case candidate(household_id, task, review) do
        nil -> []
        c -> [c]
      end
    end)
    |> Enum.sort_by(&{Map.get(order, &1.act, 1_000_000), &1.task})
  end

  defp merge_reviews(household_id) do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where:
            a.household_id == ^household_id and a.type == "review" and a.action == "merge" and
              a.destination == "staging" and t.status == "open" and t.resolve_conflicts == true,
          select: {t, a}
        )
      )
      |> Enum.filter(fn {t, a} -> live?(t, a) end)
      |> Enum.map(fn {t, a} -> {t.number, a} end)
    end)
  end

  # Not settled, naming a pull request, of a task neither archived nor
  # escalated (sunna#199 (a), (d)).
  defp live?(t, a),
    do:
      a.status not in ["done", "skipped"] and is_nil(t.archived_at) and not t.escalated and
        R.pr_citation?(a.artifact)

  defp candidate(household_id, number, review) do
    with %{layers: layers} <- QueueReads.task(household_id, number),
         i when is_integer(i) <-
           Enum.find_index(layers, &Enum.any?(&1, fn a -> a.act_id == review.act_id end)),
         earlier = layers |> Enum.take(i) |> List.flatten(),
         own = Enum.at(layers, i),
         rc when not is_nil(rc) <- Enum.find(earlier, &(&1.type == "resolve-conflicts")),
         true <- Enum.all?(earlier, &(&1.status in ["done", "skipped"])),
         true <- Enum.all?(own, &satisfied?(&1, review)),
         true <- independent?(earlier, own, review) do
      approvals = for a <- own, a.artifact == review.artifact, approved?(a), do: a

      %{
        household: household_id,
        task: number,
        act: review.act_id,
        pr: review.artifact,
        resolve: rc.act_id,
        pins: approvals |> Enum.map(& &1.approved_pin) |> Enum.uniq(),
        bases: approvals |> Enum.map(& &1.approved_base) |> Enum.reject(&is_nil/1) |> Enum.uniq()
      }
    else
      _not_eligible -> nil
    end
  end

  # The merge's review approved or waived, waiting on its merge; every
  # other activity of its layer finished.
  defp satisfied?(%{act_id: id} = a, %{act_id: id}), do: a.awaiting_merge == true

  defp satisfied?(a, _review), do: a.status in ["done", "skipped"]

  defp approved?(a), do: is_binary(a.approved_pin) and is_nil(a.waived_by)

  # sunna#182 (b), the authors counting whoever resolved (sunna#202).
  defp independent?(earlier, own, review) do
    authors =
      for a <- earlier,
          a.type in ["implement", "resolve-conflicts"],
          id = Assignee.resident_id(a.assignee),
          is_binary(id),
          uniq: true,
          do: id

    by_another =
      Enum.any?(earlier ++ own, fn a ->
        a.type == "review" and a.artifact == review.artifact and approved?(a) and
          another?(a.assignee, authors)
      end)

    by_another or is_binary(review.waived_by) or is_binary(review.approved_pin)
  end

  defp another?(assignee, authors) do
    case Assignee.parse(assignee) do
      {:ok, %Assignee{kind: :resident, id: id}} -> id not in authors
      _other -> false
    end
  end

  # The one order (sunna#143) of the household's merge's reviews.
  defp order(household_id) do
    %{scheduled: s, not_scheduled: n, waiting: w} =
      QueueReads.queue_order(household_id, %{type: "review"})

    (s ++ n ++ w)
    |> Enum.with_index()
    |> Map.new(fn {c, i} -> {c.act, i} end)
  end

  @doc "Whether `head` of the task has had its one re-run (sunna#201), a queue fact."
  @spec rerun_spent?(String.t(), pos_integer(), String.t()) :: boolean()
  def rerun_spent?(household_id, task, head) do
    Scope.platform(fn ->
      Repo.all(
        from(f in S.Fact,
          where: f.household_id == ^household_id and f.task == ^task and f.kind == "rerun",
          select: f.data
        )
      )
      |> Enum.any?(&(&1["head"] == head))
    end)
  end

  # ---- the dirty flag and the running marker (sunna#199) ----

  @doc "Sets the household's dirty flag: a trigger arrived (sunna#199)."
  @spec mark_dirty(String.t()) :: :ok
  def mark_dirty(household_id) do
    now = Clock.now()

    Scope.platform(fn ->
      Repo.insert_all(
        S.MergePass,
        [%{household_id: household_id, dirty: true, updated_at: now}],
        on_conflict: [set: [dirty: true, updated_at: now]],
        conflict_target: :household_id
      )
    end)

    :ok
  end

  @doc """
  Claims the household's pass (sunna#199): `:ok`, the marker written and
  the flag cleared as the pass starts; `:busy` when another runs, its
  marker fresh.
  """
  @spec claim(String.t()) :: :ok | :busy
  def claim(household_id) do
    now = Clock.now()
    cutoff = stale_before(now)

    Scope.platform(fn ->
      _ =
        Repo.insert_all(
          S.MergePass,
          [%{household_id: household_id, dirty: false, updated_at: now}],
          on_conflict: :nothing,
          conflict_target: :household_id
        )

      {n, _} =
        Repo.update_all(
          from(p in S.MergePass,
            where:
              p.household_id == ^household_id and
                (is_nil(p.running_at) or p.running_at < ^cutoff)
          ),
          set: [running_at: now, dirty: false, updated_at: now]
        )

      if n == 1, do: :ok, else: :busy
    end)
  end

  @doc "Ends the household's pass: the marker cleared; `:again` when the flag was set during it (sunna#199)."
  @spec finish(String.t()) :: :again | :done
  def finish(household_id) do
    Scope.platform(fn ->
      {_n, rows} =
        Repo.update_all(
          from(p in S.MergePass, where: p.household_id == ^household_id, select: p.dirty),
          set: [running_at: nil, updated_at: Clock.now()]
        )

      if rows == [true], do: :again, else: :done
    end)
  end

  @doc """
  The households whose pass must run again on their own (sunna#199): the
  flag set with no pass running, or a marker left by a pass that died.
  """
  @spec recover() :: [String.t()]
  def recover do
    cutoff = stale_before(Clock.now())

    Scope.platform(fn ->
      Repo.all(
        from(p in S.MergePass,
          where:
            (p.dirty == true and is_nil(p.running_at)) or
              (not is_nil(p.running_at) and p.running_at < ^cutoff),
          select: p.household_id
        )
      )
    end)
  end

  @doc "Records what the tick last saw of the household (sunna#199); `true` when it changed."
  @spec seen(String.t(), String.t()) :: boolean()
  def seen(household_id, fingerprint) do
    now = Clock.now()

    Scope.platform(fn ->
      case Repo.get(S.MergePass, household_id) do
        %{seen: ^fingerprint} ->
          false

        nil ->
          _ =
            Repo.insert_all(
              S.MergePass,
              [%{household_id: household_id, dirty: false, seen: fingerprint, updated_at: now}],
              on_conflict: [set: [seen: fingerprint, updated_at: now]],
              conflict_target: :household_id
            )

          true

        _changed ->
          _ =
            Repo.update_all(from(p in S.MergePass, where: p.household_id == ^household_id),
              set: [seen: fingerprint, updated_at: now]
            )

          true
      end
    end)
  end

  # Stale: older than the limit. A marker cannot be told from a live pass
  # on another node by its age alone, so a dead pass's is recovered once
  # it is this old, on start or after.
  defp stale_before(now), do: DateTime.add(now, -@stale_seconds, :second)
end
