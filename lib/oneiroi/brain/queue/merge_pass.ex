defmodule Oneiroi.Brain.Queue.MergePass do
  @moduledoc """
  The merge pass (sunna#199, brain#175): for a household, its eligible
  pull requests walked in the house queue's order, each one's merge-now
  check read off GitHub with the household's witness's stored token
  (gaia#24), and the pull request merged into staging, returned, re-run
  or left to wait. One pull request's result never stops the pass.

  Merge now, in order (sunna#200, #201, sunna/merge_pass#5):

  1. Its head against the approvals' pins: a pin the head reaches by
     clean merges of staging alone carries (`Pulls.clean_merges_only?/4`);
     any other moves the approvals out, a head mismatch recorded and the
     reviews opened again on the new head.
  2. Mergeability not yet computed: a delayed retry of that pull request
     alone, with backoff, then `mergeability_unresolved`.
  3. Not mergeable with a dirty merge state: a conflict return. A head
     that does not contain staging's tip is no return of its own
     (sunna/merge_pass#5): GitHub reporting no conflict, it goes on to
     its checks and merges as it is. Staging's tip is read only as the
     base the facts name.
  4. Checks running, or none yet: held, `checks_not_green`; the checks
     finishing is a trigger.
  5. Checks failed: the head's one re-run of its Actions runs' failed
     jobs, recorded on the task; none to re-run counts the allowance
     spent (Lily, PR #236); failed again with it spent, a failing-checks
     return.
  6. GitHub blocking it for another reason: held, `blocked`.
  7. Otherwise merged with a merge commit at its approved head: a 409 is
     the head moving under it, a head mismatch; a 405 reads the
     mergeability again and classifies by that, once; any other refusal
     is held, `blocked`, by name.

  No refusal sets the dirty flag; a merge the pass made does, so the
  pass after reads staging's new tip.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Queue.AutoMerge
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Sunna

  @actor Actor.new(:job, "brain_merge_pass")
  @green ~w(success neutral skipped)

  @doc "The actor the pass's moves are made as."
  @spec actor() :: Actor.t()
  def actor, do: @actor

  @doc """
  One pass over a household's eligible pull requests (sunna#199): each
  one's result, `{task, result}`, in order. `opts[:retry]` is the
  callback a pull request whose mergeability is not yet known is handed
  to, `fn candidate -> _ end`.
  """
  @spec run(String.t(), keyword()) :: [{pos_integer(), term()}]
  def run(household_id, opts \\ []) do
    household_id
    |> Sunna.queue_merge_pass_eligible()
    |> Enum.map_reduce(nil, fn c, ahead ->
      result = check(c, Keyword.put(opts, :ahead, ahead))
      {{c.task, result}, if(match?({:merged, _}, result), do: c.pr, else: ahead)}
    end)
    |> elem(0)
  end

  @doc """
  The merge-now check of one eligible pull request (sunna#201): `{:merged,
  sha}`, `{:returned, reason}`, `{:held, reason}`, `:rerun`, `:lapsed`,
  `:retry` or `:none`.
  """
  @spec check(map(), keyword()) :: term()
  def check(c, opts \\ []) do
    with {:ok, number} <- own_number(c.pr),
         {:ok, token} <- token(c) do
      read_and_classify(c, number, token, opts, true)
    else
      :other_repo -> :none
      {:held, _} = held -> held
    end
  end

  defp read_and_classify(c, number, token, opts, again?) do
    case Pulls.gate_read(number, token) do
      {:ok, pr} -> classify(c, pr, token, opts, again?)
      {:error, e} -> hold(c, "blocked", nil, nil, refused("reading it", e))
    end
  end

  defp classify(c, pr, token, opts, again?) do
    with :ok <- open_into_staging(c, pr),
         :ok <- head_approved(c, pr, token),
         :ok <- computed(c, pr, opts),
         {:ok, tip} <- tip(c, pr, token),
         :ok <- not_conflicting(c, pr, tip, opts),
         :ok <- checks(c, pr, tip, token, opts),
         :ok <- not_blocked(c, pr) do
      merge(c, pr, tip, token, opts, again?)
    end
  end

  @doc """
  The watch (sunna#199, brain#175): what the minute's tick reads of a
  household, its staging tip and each eligible pull request's head,
  mergeability and checks, as one fingerprint; when it changed since the
  last read a trigger is made. So checks finishing, a push to a head, a
  pull request becoming eligible and any merge into staging, by hand or
  by the pass, are each learned of within the minute. A poll, with its
  reason: GitHub calls no webhook here. `:triggered` or `:same`.
  """
  @spec watch(String.t()) :: :triggered | :same | :none
  def watch(household_id) do
    eligible = Sunna.queue_merge_pass_eligible(household_id)

    with [c | _] <- eligible,
         {:ok, token} <- token_quiet(c) do
      tip = staging_tip(token)
      heads = for c <- eligible, do: {c.task, c.act, seen_of(c, token)}

      fingerprint =
        :sha256
        |> :crypto.hash(:erlang.term_to_binary({tip, heads}))
        |> Base.encode16(case: :lower)

      if Sunna.queue_merge_pass_seen(household_id, fingerprint),
        do: :triggered,
        else: :same
    else
      [] -> :none
      :none -> :none
    end
  end

  defp staging_tip(token) do
    case Pulls.tip("staging", token) do
      {:ok, sha} -> sha
      {:error, _} -> "?"
    end
  end

  defp seen_of(c, token) do
    case own_number(c.pr) do
      {:ok, n} -> pr_seen(n, token)
      :other_repo -> "other"
    end
  end

  defp pr_seen(n, token) do
    case Pulls.gate_read(n, token) do
      {:ok, pr} ->
        checks = Enum.map(pr.checks, &{&1["name"], &1["status"], &1["conclusion"]}) |> Enum.sort()
        {pr.head, pr.state, pr.mergeable, pr.mergeable_state, checks}

      {:error, _} ->
        "unread"
    end
  end

  defp token_quiet(c) do
    case AutoMerge.witness_token(c.household) do
      nil -> :none
      token -> {:ok, token}
    end
  end

  # ---- the reads ----

  defp open_into_staging(_c, %{merged: true}), do: :none

  defp open_into_staging(c, %{state: state} = pr) when state != "open",
    do:
      hold(
        c,
        "blocked",
        pr.head,
        nil,
        "The pull request is closed without merging; the pass leaves it."
      )

  defp open_into_staging(c, %{draft: true} = pr),
    do:
      hold(
        c,
        "blocked",
        pr.head,
        nil,
        "The pull request is a draft, which GitHub will not merge; it is read again at the next trigger once it is ready for review."
      )

  defp open_into_staging(_c, %{base: "staging"}), do: :ok

  defp open_into_staging(c, pr),
    do:
      hold(
        c,
        "blocked",
        pr.head,
        nil,
        "The pull request goes into #{pr.base}, not staging; the pass merges only into staging."
      )

  # sunna#200: every pin the head, or reached by clean merges of staging.
  defp head_approved(c, %{head: head}, token) do
    case Enum.reject(c.pins, &(same?(&1, head) or clean?(&1, head, token))) do
      [] ->
        :ok

      [pin | _] ->
        _ =
          hold(
            c,
            "head_mismatch",
            head,
            nil,
            "Its head is #{short(head)}, not #{short(pin)}, the head its approvals name, and it moved by more than a clean merge of staging: nothing merges until its reviews approve #{short(head)} (sunna#200)."
          )

        _ = Sunna.queue_lapse_approvals(c.household, c.task, c.act, head, @actor)
        :lapsed
    end
  end

  defp clean?(pin, head, token),
    do: match?({:ok, true}, Pulls.clean_merges_only?("staging", pin, head, token))

  defp computed(c, %{mergeable: nil} = pr, opts) do
    _ =
      hold(
        c,
        "mergeability_pending",
        pr.head,
        nil,
        "GitHub has not computed yet whether it can merge; the pass reads it again shortly (sunna#201)."
      )

    retry = Keyword.get(opts, :retry, fn _c -> :ok end)
    _ = retry.(c)
    :retry
  end

  defp computed(_c, _pr, _opts), do: :ok

  # Staging's tip, the base a return or the merge's words name; whether
  # the head contains it decides nothing (sunna/merge_pass#5).
  defp tip(c, pr, token) do
    case Pulls.tip("staging", token) do
      {:ok, sha} -> {:ok, %{tip: sha}}
      {:error, e} -> hold(c, "blocked", pr.head, nil, refused("comparing it with staging", e))
    end
  end

  # sunna#201: a conflict only on GitHub's positive word, not mergeable
  # with a dirty merge state.
  defp not_conflicting(c, %{mergeable: false, mergeable_state: "dirty"} = pr, tip, opts),
    do: return(c, "conflict", pr.head, tip.tip, opts)

  defp not_conflicting(_c, _pr, _tip, _opts), do: :ok

  defp checks(c, %{checks: []} = pr, tip, _token, _opts),
    do:
      hold(
        c,
        "checks_not_green",
        pr.head,
        tip.tip,
        "No checks reported on #{short(pr.head)} yet; the pass reads it again when they finish."
      )

  defp checks(c, %{checks: runs} = pr, tip, token, opts) do
    pending = Enum.count(runs, &(&1["status"] != "completed"))
    failed = Enum.count(runs, &(&1["status"] == "completed" and &1["conclusion"] not in @green))

    cond do
      failed > 0 and pending == 0 ->
        failed_checks(c, pr, tip, token, opts)

      pending > 0 ->
        hold(
          c,
          "checks_not_green",
          pr.head,
          tip.tip,
          "Checks on #{short(pr.head)}: #{pending} running, #{failed} failed; the pass reads it again when they finish."
        )

      true ->
        :ok
    end
  end

  # sunna#201: the head's one re-run, then a failing-checks return.
  defp failed_checks(c, pr, tip, token, opts) do
    if Sunna.queue_rerun_spent?(c.household, c.task, pr.head) do
      return(c, "failing_checks", pr.head, tip.tip, opts)
    else
      case Pulls.failed_runs(pr.head, token) do
        {:ok, []} ->
          # No Actions run to re-run: its one re-run counts as spent
          # (Lily's ruling on PR #236), so the return follows at once.
          _ = Sunna.queue_record_rerun(c.household, c.task, c.act, pr.head, [], @actor)
          return(c, "failing_checks", pr.head, tip.tip, opts)

        {:ok, runs} ->
          rerun(c, pr, tip, runs, token)

        {:error, e} ->
          hold(c, "blocked", pr.head, tip.tip, refused("listing its Actions runs", e))
      end
    end
  end

  defp rerun(c, pr, tip, runs, token) do
    case Enum.find_value(runs, &rerun_refused(&1, token)) do
      nil ->
        _ = Sunna.queue_record_rerun(c.household, c.task, c.act, pr.head, runs, @actor)
        :rerun

      %Error{} = e ->
        # The refusal site, brain_merge_pass_rerun_refused: a 403 is the
        # witness's token lacking write on the repository's Actions
        # (gaia#24, brain#175).
        hold(
          c,
          "blocked",
          pr.head,
          tip.tip,
          "Its checks failed and the platform could not re-run them (brain_merge_pass_rerun_refused): #{refused_words(e)}. Its token needs write on the repository's Actions (gaia#24)."
        )
    end
  end

  defp rerun_refused(run, token) do
    case Pulls.rerun_failed(run, token) do
      {:ok, _} -> nil
      {:error, e} -> e
    end
  end

  defp not_blocked(c, %{mergeable_state: "blocked"} = pr),
    do:
      hold(
        c,
        "blocked",
        pr.head,
        nil,
        "GitHub says a branch rule blocks it (merge state blocked); the pass reads it again at the next trigger."
      )

  defp not_blocked(_c, %{mergeable: true}), do: :ok

  defp not_blocked(c, pr),
    do:
      hold(
        c,
        "blocked",
        pr.head,
        nil,
        "GitHub says it cannot merge (merge state #{pr.mergeable_state || "unknown"}), and not for a conflict; the pass reads it again at the next trigger."
      )

  # ---- the merge (sunna#200) ----

  # The waits read again immediately before the call (sunna/merge_pass#4):
  # a wait landed since eligibility means no merge call this pass; the
  # last wait's clearing is the next trigger.
  defp merge(c, pr, tip, token, opts, again?) do
    if Sunna.queue_waits_on(c.household, c.task) == [],
      do: merge_now(c, pr, tip, token, opts, again?),
      else: {:held, "task_waits"}
  end

  defp merge_now(c, pr, tip, token, opts, again?) do
    case Pulls.merge(pr.number, pr.head, token) do
      {:ok, _merged} ->
        merged(c, pr, tip, token)

      {:error, %Error{details: details} = e} ->
        case Keyword.get(details, :status) do
          409 ->
            hold(
              c,
              "head_mismatch",
              pr.head,
              tip.tip,
              "GitHub refused the merge at #{short(pr.head)}: the head moved under it; nothing merges until its reviews approve the new head (sunna#200)."
            )

          405 when again? ->
            # Not allowed, saying no why: never read as a conflict; the
            # mergeability is read again and classified by that.
            read_and_classify(c, pr.number, token, opts, false)

          _other ->
            hold(c, "blocked", pr.head, tip.tip, refused("the merge", e))
        end
    end
  end

  defp merged(c, pr, tip, token) do
    words =
      "Merged into staging by the merge pass at #{short(pr.head)}, its approved head, with a merge commit (sunna#199, #200); staging was at #{short(tip.tip)}."

    case Sunna.queue_settle_auto_merge(c.household, c.task, c.act, pr.head, words, @actor) do
      :ok ->
        _ = AutoMerge.release_pr(c.household, token)
        :ok = Sunna.queue_merge_pass_dirty(c.household)
        {:merged, pr.head}

      {:error, e} ->
        Logger.warning(
          "brain: the merge pass merged pull request ##{pr.number} but its review #{c.act} was not settled",
          Oneiroi.Error.metadata(e)
        )

        :ok = Sunna.queue_merge_pass_dirty(c.household)
        {:merged, pr.head}
    end
  end

  # ---- the moves ----

  defp return(c, reason, head, base, opts) do
    attrs = %{reason: reason, head: head, failed_base: base, ahead: opts[:ahead]}

    case Sunna.queue_return_pr(c.household, c.task, c.act, attrs, @actor) do
      :ok -> {:returned, reason}
      {:error, _} = refused -> refused
    end
  end

  defp hold(c, reason, head, base, words) do
    attrs = %{reason: reason, head: head, failed_base: base, words: words}

    case Sunna.queue_hold_merge_pass(c.household, c.task, c.act, attrs, @actor) do
      :ok -> {:held, reason}
      {:error, _} = refused -> refused
    end
  end

  # ---- small reads ----

  defp own_number(citation), do: Pulls.own_number(citation)

  defp token(c) do
    case AutoMerge.witness_token(c.household) do
      nil ->
        e = Error.new(:brain_github_no_token, :brain_merge_pass_no_token)

        hold(
          c,
          "blocked",
          nil,
          nil,
          "No GitHub token is stored for the household's witness, so the pass cannot read or merge it: #{e.meaning}; #{e.remedy}."
        )

      token ->
        {:ok, token}
    end
  end

  defp refused(what, %Error{} = e), do: "GitHub refused #{what}: #{refused_words(e)}."
  defp refused(what, other), do: "Reading GitHub failed at #{what}: #{inspect(other)}."

  defp refused_words(%Error{} = e) do
    status = Keyword.get(e.details, :status)
    "#{e.kind}#{if status, do: " (status #{status})"}, #{e.meaning}"
  end

  defp same?(a, b), do: String.starts_with?(a, b) or String.starts_with?(b, a)

  defp short(sha) when is_binary(sha), do: String.slice(sha, 0, 7)
  defp short(_none), do: "an unknown head"
end
