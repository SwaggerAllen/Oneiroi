defmodule Oneiroi.Brain.AutoMerge do
  @moduledoc """
  The platform merges a task's pull request into staging once its gate
  holds (sunna#182, brain#169), and keeps a release pull request open
  while staging is ahead of main (brain#170).

  The queue reads parts (a) and (b) of the gate off the task's rows
  (`Sunna.queue_auto_merge_gate/3`); here the rest is read off GitHub,
  with the household's witness's stored token (gaia#24) and no other:
  (c) CI green on the pull request's head, (d) the pull request open,
  into staging, mergeable, its head the revision every approval of it
  pinned. Then it merges with a merge commit at that head and settles
  the review, naming the gate; or records, when it changed, the line
  saying what is missing, each refusal by name. Nothing here retries:
  the next decision on the task, or the tick, asks again.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Pulls
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna

  @actor Actor.new(:job, "brain_auto_merge")
  @green ~w(success neutral skipped)
  @own_pull ~r{\Agithub:pr/(\d+)\z}
  @pull ~r{\Ahttps://github\.com/([^/\s]+/[^/\s]+)/pull/(\d+)/?\z}

  @release_title "Release: staging into main [render preview]"
  @release_body """
  Opened by the platform (brain#170): staging is ahead of main and no release pull request was open.

  Merge it with a merge commit, never a squash: each task's release step reads main for the commit that merged its pull request into staging (sunna#161), which a squash loses.
  """

  @doc """
  Evaluates every live merge's review into staging of the task: each
  one's result, `:merged`, `{:held, kind}`, or `:none` when it is not
  one (or the switch is off).
  """
  @spec evaluate(String.t(), pos_integer()) :: [term()]
  def evaluate(household_id, task) do
    if Sunna.queue_auto_merge?() do
      for %{household: ^household_id, task: ^task, act: act} <-
            Sunna.queue_auto_merge_candidates(),
          do: evaluate(household_id, task, act)
    else
      []
    end
  end

  @doc "Evaluates one merge's review into staging (sunna#182)."
  @spec evaluate(String.t(), pos_integer(), String.t()) :: term()
  def evaluate(household_id, task, act) do
    case Sunna.queue_auto_merge_gate(household_id, task, act) do
      :none ->
        :none

      {:held, kind, line} ->
        hold(household_id, task, act, kind, line)

      {:ok, gate} ->
        github(household_id, task, act, gate)
    end
  end

  # (c) and (d), read off GitHub with the witness's token, then the merge.
  defp github(household_id, task, act, gate) do
    with {:ok, number} <- own_number(gate.pr),
         {:ok, token} <- token(household_id),
         {:ok, pr} <- Pulls.gate_read(number, token),
         :ok <- open_into_staging(pr),
         :ok <- head_approved(pr, gate, token),
         :ok <- ci_green(pr),
         :ok <- mergeable(pr),
         {:ok, _merged} <- Pulls.merge(number, pr.head, token) do
      merged(household_id, task, act, gate, pr, token)
    else
      {:held, kind, line} -> hold(household_id, task, act, kind, line)
      {:error, %Error{} = e} -> hold(household_id, task, act, to_string(e.kind), refused(e))
      :other_repo -> :none
    end
  end

  defp merged(household_id, task, act, gate, pr, token) do
    words =
      "Merged into staging by the platform at #{short(pr.head)} with a merge commit (sunna#182): approved by #{names(gate.approvers)}, not its author; CI green on that head; every review before it approved or waived."

    case Sunna.queue_settle_auto_merge(household_id, task, act, pr.head, words, @actor) do
      :ok ->
        _ = release_pr(household_id, token)
        :merged

      {:error, e} ->
        Logger.warning(
          "brain: merged pull request ##{pr.number} into staging but its review #{act} was not settled",
          Oneiroi.Error.metadata(e)
        )

        {:error, e}
    end
  end

  defp hold(household_id, task, act, kind, line) do
    case Sunna.queue_hold_auto_merge(household_id, task, act, kind, line, @actor) do
      :ok -> {:held, kind}
      {:error, _} = refused -> refused
    end
  end

  # ---- the gate's GitHub parts ----

  defp own_number(citation) do
    own = Pulls.own_repo()

    case {Regex.run(@own_pull, citation), Regex.run(@pull, citation)} do
      {[_, n], _} ->
        {:ok, String.to_integer(n)}

      {nil, [_, repo, n]} ->
        if String.downcase(repo) == String.downcase(own),
          do: {:ok, String.to_integer(n)},
          else: :other_repo

      _none ->
        :other_repo
    end
  end

  # The household's witness's stored token (gaia#24), never the
  # platform's read token nor an anonymous call (brain#169).
  defp token(household_id) do
    case witness_token(household_id) do
      nil ->
        e = Error.new(:brain_github_no_token, :brain_auto_merge_no_token)

        {:held, to_string(e.kind),
         "No GitHub token is stored for the household's witness, so the platform cannot merge it: #{e.meaning}; #{e.remedy}."}

      token ->
        {:ok, token}
    end
  end

  @doc "The household's first witness's stored GitHub token (gaia#24), or nil."
  @spec witness_token(String.t()) :: term()
  def witness_token(household_id) do
    Enum.find_value(Gaia.household_members(household_id), fn
      %{kind: "witness", id: id} -> Gaia.github_token_for(id)
      _resident -> nil
    end)
  end

  defp open_into_staging(%{merged: true}),
    do:
      {:held, "merged_elsewhere",
       "The pull request has merged already, by hand; the merge watch settles the review."}

  defp open_into_staging(%{state: state}) when state != "open",
    do: {:held, "closed", "The pull request is closed without merging; nothing merges."}

  defp open_into_staging(%{draft: true}),
    do:
      {:held, "draft",
       "The pull request is a draft, which GitHub will not merge; once it is marked ready for review it merges at the next check."}

  defp open_into_staging(%{base: "staging"}), do: :ok

  defp open_into_staging(%{base: base}),
    do:
      {:held, "base",
       "The pull request goes into #{base}, not staging; the platform merges only into staging."}

  # (d) Its head is what each approval in the merge's layer pinned, or
  # moved from it by merges alone, staging merged in (sunna#196): a merge
  # keeps the approvals, and one that changes what was approved is the
  # builder's to raise or send back.
  defp head_approved(%{head: head}, %{pins: pins}, token) do
    case Enum.reject(pins, &(same?(&1, head) or merged_only?(&1, head, token))) do
      [] ->
        :ok

      [pin | _] ->
        {:held, "head_moved",
         "Its head moved to #{short(head)} since it was approved at #{short(pin)}, by commits of its own besides merges; nothing merges until the reviews approve the new head."}
    end
  end

  defp merged_only?(pin, head, token) do
    match?({:ok, true}, Pulls.merges_only?("staging", pin, head, token))
  end

  defp ci_green(%{checks: []}),
    do: {:held, "ci_pending", "Waiting on CI: no checks reported on its head yet."}

  defp ci_green(%{checks: runs}) do
    pending = Enum.count(runs, &(&1["status"] != "completed"))

    failed =
      Enum.count(runs, &(&1["status"] == "completed" and &1["conclusion"] not in @green))

    cond do
      failed > 0 -> {:held, "ci_failed", "Waiting on CI: #{pending} pending, #{failed} failed."}
      pending > 0 -> {:held, "ci_pending", "Waiting on CI: #{pending} pending, 0 failed."}
      true -> :ok
    end
  end

  defp mergeable(%{mergeable: true}), do: :ok

  defp mergeable(%{mergeable: false}),
    do:
      {:held, "not_mergeable",
       "GitHub says it cannot merge: a conflict with staging, or a branch rule."}

  defp mergeable(_unknown),
    do:
      {:held, "mergeable_unknown",
       "GitHub has not said yet whether it can merge; it is checked again at the next tick."}

  # A refusal in words (brain#169): its meaning, then its status.
  defp refused(%Error{} = e) do
    status = Keyword.get(e.details, :status)
    said = if status, do: " (status #{status})", else: ""
    "GitHub refused#{said}: #{e.meaning}"
  end

  # ---- the release pull request (brain#170) ----

  @doc """
  Opens the release pull request, staging into main, when staging is
  ahead of main and none is open (brain#170); with the household's
  witness's token. `:opened`, `:open`, `:not_ahead`, or `:refused`
  (raised on the operator's queue).
  """
  @spec release_pr(String.t(), term()) :: :opened | :open | :not_ahead | :refused | :off
  def release_pr(household_id, token \\ nil) do
    cond do
      not Sunna.queue_auto_merge?() ->
        :off

      is_nil(token || witness_token(household_id)) ->
        raise_release(household_id, "no GitHub token is stored for the household's witness")

      true ->
        open_release(household_id, token || witness_token(household_id))
    end
  end

  defp open_release(household_id, token) do
    with {:ok, ahead} when ahead > 0 <- Pulls.ahead_by("main", "staging", token),
         {:ok, []} <- Pulls.open_pulls("staging", "main", token),
         {:ok, _pr} <- Pulls.open_pull("staging", "main", @release_title, @release_body, token) do
      :opened
    else
      {:ok, 0} -> :not_ahead
      {:ok, [_ | _]} -> :open
      {:error, e} -> raise_release(household_id, refused_words(e))
    end
  end

  defp refused_words(%Error{} = e) do
    status = Keyword.get(e.details, :status)
    "GitHub refused it (#{e.kind}#{if status, do: ", status #{status}"}): #{e.meaning}"
  end

  defp refused_words(other), do: "it failed: #{inspect(other)}"

  defp raise_release(household_id, why) do
    _ =
      Oneiroi.Apsu.raise_operator_item(
        %{
          what: "The release pull request, staging into main, could not be opened",
          why:
            "Staging may be ahead of main with no release pull request open, and the platform could not open one for household #{household_id}: #{why} (brain#170). It is tried again at the next tick; open it by hand meanwhile.",
          key: "brain-release-pr-#{household_id}"
        },
        "platform"
      )

    :refused
  end

  # ---- words ----

  defp names(assignees), do: Enum.map_join(assignees, " and ", &name/1)

  defp name("resident:" <> id) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _other -> "resident #{id}"
    end
  end

  defp name(other), do: other

  defp same?(a, b), do: String.starts_with?(a, b) or String.starts_with?(b, a)

  defp short(sha) when is_binary(sha), do: String.slice(sha, 0, 7)
  defp short(_none), do: "an unknown head"
end
