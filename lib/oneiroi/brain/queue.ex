defmodule Oneiroi.Brain.Queue do
  @moduledoc """
  The house queue from her side (`systems/brain/queue.md`): the queue
  tools, the merge watch and merge pass, the pull-requests port and
  delegated sessions. This module is the subsystem's facade.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      AutoMergeTickWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      AutoMergeWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      MergePassRetryWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      MergePassWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      MergeWatchWorker
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :queue

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:pulls_client, "BRAIN_PULLS_CLIENT",
       cast: &pulls_client/1,
       default: "github",
       usage:
         "which pull requests port answers the resident's pr_meta and pr_diffs (brain#71): github in every real build, fake in test (conventions §9)"},
      {:pulls_repo, "BRAIN_PULLS_REPO",
       default: "SwaggerAllen/Oneiroi",
       usage:
         "the repository whose pull requests the resident reads (brain#71), as owner/name: the platform's own"},
      {:github_token, "BRAIN_GITHUB_TOKEN",
       secret: true,
       required: false,
       usage:
         "a GitHub token for reading pull requests (brain#71), for a higher rate limit than anonymous reads, and what a read falls back to when GitHub refuses the witness's own (brain#168); read-only scope is enough, and the platform's public repository needs none"},
      {:pulls_diff_chars, "BRAIN_PULLS_DIFF_CHARS",
       cast: :integer,
       default: "20000",
       tag: :bound,
       usage:
         "how much of one file's diff one pr_diffs read, or of a pull request's meta one pr_meta read, returns before saying how to read on (brain#71, brain#168); a bound on one read's share of a turn, a guess"}
    ]

  @doc false
  def errors,
    do: [
      {:brain_queue_document_absent,
       "a document named to the house queue is one that exists: no file is at that citation (sunna#95)",
       remedy:
         "name the file by the citation its reader gives it; a house document is house/<the house>:doc/<path>"},
      {:brain_pulls_invalid,
       "a pull request is named by its number, and pr_diffs by the files it changes, as pr_meta lists them (brain#71)",
       remedy: "give the number, and for diffs a list of file paths from pr_meta"},
      {:brain_pulls_absent, "the platform's repository has no pull request with that number",
       remedy: "check the number"},
      {:brain_pulls_content_absent,
       "the file is not at the commit the pull request's file list puts it at, so its diff cannot be built (brain#181)",
       remedy:
         "read pr_meta again: the pull request may have moved since; it is not guessed at another commit"},
      {:brain_pulls_diff_too_large,
       "the file is past what pr_diffs builds a diff of when GitHub sends none: 1,000,000 bytes a side, and the lines between its first and last change times the lines changed at most 16,000,000 (brain#181)",
       remedy: "read the file whole with source_read once it is merged, or ask the witness"},
      {:brain_pulls_diff_binary,
       "the file is not text at the merge base or the head, so no diff of it is built (brain#181)",
       remedy: "a binary file has no lines to compare; ask the witness what it holds"},
      {:brain_pulls_failed,
       "GitHub did not answer the pull request read: the connection failed or timed out (brain#71, brain#168)",
       remedy: "try again in a while; it is logged"},
      {:brain_pulls_token_refused,
       "GitHub refused the token the pull request read carried (brain#168)",
       remedy:
         "the witness replaces his GitHub read token in settings, under Connections; the platform's BRAIN_GITHUB_TOKEN is replaced where the platform is run"},
      {:brain_pulls_rate_limited, "GitHub's rate limit refused the pull request read (brain#168)",
       remedy:
         "read again after the reset named; an anonymous read shares GitHub's 60 an hour with everything else on the platform's address, and the witness's GitHub read token in settings raises it to 5,000"},
      {:brain_github_write_token_refused,
       "GitHub refused the witness's GitHub token for a write (401): it is expired or revoked (brain#169)",
       remedy: "the witness stores a new token in settings, under Connections"},
      {:brain_github_write_forbidden,
       "GitHub would not let the witness's GitHub token write to the repository (403) (brain#169)",
       remedy:
         "the witness stores a token with write on the repository, its contents and pull requests, in settings, under Connections"},
      {:brain_github_write_not_allowed,
       "GitHub would not merge the pull request (405): a branch rule or a conflict stands in the way (brain#169)",
       remedy: "resolve the conflict or the rule on GitHub; it is checked again at the next tick"},
      {:brain_github_write_head_moved,
       "the pull request's head moved from the revision approved (409), so nothing merged (brain#169)",
       remedy: "the reviews approve the new head; the pin rules say which reopen"},
      {:brain_github_write_unprocessable, "GitHub could not do the write (422) (brain#169)",
       remedy: "read GitHub's reason on the pull request; it is checked again at the next tick"},
      {:brain_github_no_token,
       "the household's witness stored no GitHub token, so the platform writes nothing to GitHub (brain#169)",
       remedy:
         "the witness stores a token with write on the repository, its contents and pull requests, in settings, under Connections"},
      {:brain_pulls_status,
       "GitHub answered the pull request read with a status it does not answer a read with (brain#168)",
       remedy: "it is logged; tell the witness if it goes on"}
    ]

  @doc false
  def oban_queues,
    do: [
      # A PR review settled by its merge on GitHub (sunna#118).
      {:brain_merge_watch, cron: [{"* * * * *", Oneiroi.Brain.Queue.MergeWatchWorker}]},
      # A task's pull request merged into staging once its gate holds
      # (sunna#182, brain#169), and the release pull request kept open
      # (brain#170): asked after decisions, and on the slow tick.
      {:brain_auto_merge, []},
      # The merge pass (sunna#199, brain#175): one household at a time,
      # triggered, and its retries of an uncomputed mergeability.
      {:brain_merge_pass, []},
      {:brain_auto_merge_tick, cron: [{"* * * * *", Oneiroi.Brain.Queue.AutoMergeTickWorker}]}
    ]

  @doc false
  def feature_flags, do: [:brain_pulls_off]

  @doc false
  def externals,
    do: [
      # The platform's pull requests, read for the resident (brain#71): its
      # own code under review, so nothing of hers crosses.
      {:github_pulls,
       adapter: Oneiroi.Brain.Queue.Pulls.GitHub,
       fake: Oneiroi.Brain.Queue.Pulls.Fake,
       kill_switch: :brain_pulls_off,
       classification: :operational}
    ]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Queue.Sessions, 11},
      {Oneiroi.Brain.Queue.QueueTools, 26}
    ]

  defp pulls_client("github"), do: {:ok, :"Elixir.Oneiroi.Brain.Queue.Pulls.GitHub"}
  defp pulls_client("fake"), do: {:ok, :"Elixir.Oneiroi.Brain.Queue.Pulls.Fake"}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  defp pulls_client(other), do: {:error, "is #{inspect(other)}, expected github or fake"}
  alias Oneiroi.Brain.Queue.HouseCopy
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.QueueDocs
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Brain.Queue.Reviews

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.take/4`."
  defexport(queue_take(household_id, task, act, actor),
    do: HouseQueue.take(household_id, task, act, actor)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.take/5`."
  defexport(queue_take(household_id, task, act, actor, opts),
    do: HouseQueue.take(household_id, task, act, actor, opts)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.finish/5`."
  defexport(queue_finish(household_id, task, act, attrs, actor),
    do: HouseQueue.finish(household_id, task, act, attrs, actor)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.finish/6`."
  defexport(queue_finish(household_id, task, act, attrs, actor, opts),
    do: HouseQueue.finish(household_id, task, act, attrs, actor, opts)
  )

  @doc "Decides a review on what the reviewer read: `pin` (the head now when not named), the head read now beside it."
  defexport(queue_decide(household_id, task, act, attrs, actor),
    do: HouseQueue.decide(household_id, task, act, attrs, actor)
  )

  @doc "Decides a review on what the reviewer read: `pin` (the head now when not named), the head read now beside it."
  defexport(queue_decide(household_id, task, act, attrs, actor, opts),
    do: HouseQueue.decide(household_id, task, act, attrs, actor, opts)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.fill_slot/5`."
  defexport(queue_fill_slot(household_id, task, slot, artifact, actor),
    do: HouseQueue.fill_slot(household_id, task, slot, artifact, actor)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.attach_pr/5`."
  defexport(queue_attach_pr(household_id, task, act, artifact, actor),
    do: HouseQueue.attach_pr(household_id, task, act, artifact, actor)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.promote_activity/4`."
  defexport(promote_activity(resident_id, household_id, task, act),
    do: HouseQueue.promote_activity(resident_id, household_id, task, act)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.refresh_copy/5`."
  defexport(promote_refresh(resident_id, household_id, task, act, r),
    do: HouseQueue.refresh_copy(resident_id, household_id, task, act, r)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.promote/6`."
  defexport(promote(actor, path, household_id, task, act, attrs),
    do: HouseQueue.promote(actor, path, household_id, task, act, attrs)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseQueue.reviews_reading/2`."
  defexport(reviews_reading(actor, path), do: HouseQueue.reviews_reading(actor, path))

  @doc "See `Oneiroi.Brain.Queue.HouseCopy.decide/4`."
  defexport(promote_decision(resident_id, key, task, act),
    do: HouseCopy.decide(resident_id, key, task, act)
  )

  @doc "See `Oneiroi.Brain.Queue.HouseCopy.decide/5`."
  defexport(promote_decision(resident_id, key, task, act, opts),
    do: HouseCopy.decide(resident_id, key, task, act, opts)
  )

  @doc "Every citation in a list checked; the first refusal, or `:ok`."
  defexport(document_check(household_id, citations),
    do: QueueDocs.check_all(household_id, citations)
  )

  @doc "The citations a task opening names: its slots', its links' and, given whole, its layers' artifacts."
  defexport(document_citations(attrs), do: QueueDocs.of_opening(attrs))

  @doc "The refusal in words for her tools: what is wrong, and what was meant when known."
  defexport(document_said(arg1), do: QueueDocs.said(arg1))

  @doc "The head commit of what `citation` names in this household, or nil."
  defexport(queue_head(household_id, arg1), do: QueueHeads.head(household_id, arg1))

  @doc "See `Oneiroi.Brain.Queue.Reviews.binding/6`."
  defexport(review_binding(household_id, me, task, act, key, readers),
    do: Reviews.binding(household_id, me, task, act, key, readers)
  )

  @doc "See `Oneiroi.Brain.Queue.Reviews.entries/3`."
  defexport(review_entries(household_id, me, readers),
    do: Reviews.entries(household_id, me, readers)
  )

  @doc "See `Oneiroi.Brain.Queue.QueueHeads.read/2`."
  defexport(queue_head_read(household_id, citation),
    do: QueueHeads.read(household_id, citation)
  )

  @doc "See `Oneiroi.Brain.Queue.Pulls.head/2`."
  defexport(pr_head(repo, number), do: Pulls.head(repo, number))

  @doc "See `Oneiroi.Brain.Queue.Pulls.head/3`."
  defexport(pr_head(repo, number, token), do: Pulls.head(repo, number, token))

  @doc "See `Oneiroi.Brain.Queue.Pulls.file_at/3`."
  defexport(file_at(repo, path, ref), do: Pulls.file_at(repo, path, ref))

  @doc "See `Oneiroi.Brain.Queue.Pulls.file_at/4`."
  defexport(file_at(repo, path, ref, token), do: Pulls.file_at(repo, path, ref, token))

  @doc "See `Oneiroi.Brain.Queue.Pulls.default_head/1`."
  defexport(default_head(repo), do: Pulls.default_head(repo))

  @doc "See `Oneiroi.Brain.Queue.Pulls.default_head/2`."
  defexport(default_head(repo, token), do: Pulls.default_head(repo, token))

  @doc "See `Oneiroi.Brain.Queue.Pulls.own_repo/0`."
  defexport(own_repo(), do: Pulls.own_repo())

  @doc "See `Oneiroi.Brain.Queue.Pulls.meta/1`."
  defexport(pr_meta(number), do: Pulls.meta(number))

  @doc "See `Oneiroi.Brain.Queue.Pulls.meta/2`."
  defexport(pr_meta(number, from), do: Pulls.meta(number, from))

  @doc "See `Oneiroi.Brain.Queue.Pulls.meta/3`."
  defexport(pr_meta(number, from, token), do: Pulls.meta(number, from, token))

  @doc "See `Oneiroi.Brain.Queue.Pulls.diffs/2`."
  defexport(pr_diffs(number, names), do: Pulls.diffs(number, names))

  @doc "See `Oneiroi.Brain.Queue.Pulls.diffs/3`."
  defexport(pr_diffs(number, names, from), do: Pulls.diffs(number, names, from))

  @doc "See `Oneiroi.Brain.Queue.Pulls.diffs/4`."
  defexport(pr_diffs(number, names, from, token), do: Pulls.diffs(number, names, from, token))
end
