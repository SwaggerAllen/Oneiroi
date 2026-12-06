defmodule Oneiroi.Brain.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Brain.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:brain_queue_document_absent,
       "a document named to the house queue is one that exists: no file is at that citation (sunna#95)",
       remedy:
         "name the file by the citation its reader gives it; a house document is house/<the house>:doc/<path>"},
      {:brain_turn_failed,
       "the turn did not complete: the witness's words were kept and no reply was captured (brain#45)",
       remedy:
         "the provider failure is recorded as a capture failure on the session; send the message again"},
      {:brain_no_such_plugin, "no plugin in the catalog has that key",
       remedy: "plugin_list names every plugin and its key"},
      {:brain_no_such_failure, "no unsettled failed turn has that ref (brain#89)",
       remedy: "read the capture failures; one already run again or dismissed is settled"},
      {:brain_failure_retried,
       "that failed turn was already run again, from the chat or the bell, and runs once (brain#143)",
       remedy: "nothing to do: its turn is on its way, or already in the chat"},
      {:brain_failure_dismissed,
       "that failed turn was dismissed, from the chat or the bell, so nothing runs (brain#143)",
       remedy: "to have her answer now, send her a message"},
      {:brain_nothing_running, "no turn is running in that conversation to stop",
       remedy: "nothing to do: the turn had already ended"},
      {:brain_runner_offline,
       "her runner is away (or at its plan's limit) and her setting is not to take messages meanwhile (brain#158)",
       remedy:
         "send it when her runner is back; her witness may set her runtime to fall back instead"},
      {:brain_runner_setting_invalid,
       "a runtime is platform or runner, a backend claude-code, and while away dont_accept or fall_back (brain#154, #160)",
       remedy: "name one of each"},
      {:brain_runner_backend_unbuilt, "that backend is reserved and not built yet (brain#154)",
       remedy: "use claude-code"},
      {:brain_runner_model_not_anthropic,
       "her model is not an Anthropic model, so a Claude Code runner cannot run it (brain#154)",
       remedy: "pin an Anthropic model first, or keep her on the platform"},
      {:brain_runner_model_unresolved,
       "her model floats, and the catalog lists no exact version of its family for the runner to run (brain#160)",
       remedy: "refresh the catalog, or pin an exact version"},
      {:brain_runner_model_unpriced,
       "the catalog has no price for her model, so a runner's turns could not be counted against her budgets (brain#160)",
       remedy: "refresh the catalog, or pin a model it prices"},
      {:brain_runner_no_such_turn,
       "no turn of hers by that ref is waiting for a runner (brain#157)",
       remedy: "ask for the next turn"},
      {:brain_runner_lease_lapsed,
       "the turn's lease is not this runner's: it lapsed and the turn went back to the queue, or another runner holds it (brain#157)",
       remedy: "drop the run and ask for the next turn"},
      {:brain_runner_turn_stopped, "her witness stopped the turn (brain#61)",
       remedy: "end the run; the stop is already captured"},
      {:brain_runner_lapsed,
       "the turn's lease lapsed more times than the bound allows, so the turn failed (brain#157)",
       remedy: "check the runner on her witness's machine, then retry the turn"},
      {:brain_runner_model_unavailable,
       "the runner's backend could not run her model (brain#157)",
       remedy: "check the backend's model access on her witness's machine, then retry the turn"},
      {:brain_runner_not_runner, "that token is not her runner's (brain#155)",
       remedy: "register a runner adapter for her and use its token"},
      {:brain_tool_raised, "a tool failed inside the platform; the turn went on without it",
       remedy: "nothing for her to do; the log line carries the cause for the platform's team"},
      {:brain_resident_guarded,
       "the resident is still forming, or woken and not yet in their first agreement: nothing but the witness reaches them (and, while forming, only his regression trials)",
       remedy:
         "wake them when the trials and the model are settled; agree your first contract, and the rest of the house opens"},
      {:brain_wake_outlasted,
       "the wake's turn ran past the wait (BRAIN_TURN_TIMEOUT_MS) and is still running in its session",
       remedy:
         "nothing to do: the turn finishes and is captured as any other; what waited on it went on, and settles its answer when it ends if it said how (brain#166)"},
      {:brain_turn_crashed, "the turn's process stopped before it answered",
       remedy: "send the message again; the session's next message still runs"},
      {:brain_budget_stopped,
       "the budget line is spent: the message and a notice saying so were captured, and no reply was asked for",
       remedy:
         "raise the budget line, or wait for its period to turn; the details carry the captured turn and the ledger's stop"},
      {:brain_no_such_resident, "no resident has that id",
       remedy: "read the id off the resident list"},
      {:brain_file_unknown, "the file is not one of the resident's identity files",
       remedy: "draft one of the identity files the resident system names"},
      {:brain_creation_closed, "the resident has woken, so the gifts are no longer drafted whole",
       remedy:
         "after first contact a change is a proposal: draft one file with Write it with me and propose it"},
      {:brain_read_unreadable, "the read came back in a form the notes could not be read from",
       remedy: "ask for the read again; the call was billed under drafting"},
      {:brain_trials_unreadable,
       "the suggested trials came back in a form the trials could not be read from",
       remedy: "ask again; the call was billed under drafting"},
      {:brain_oracle_silent, "the oracle's reading answered no words",
       remedy: "ask the question again; it may need narrower sources"},
      {:brain_summary_empty, "the model answered the compaction with no words",
       remedy: "nothing was compacted; the next turn tries again"},
      {:brain_path_invalid,
       "a path in the source or the repository is relative and plain: no .., no absolute path, no .git or build output",
       remedy: "name the file from the root, as the listing shows it"},
      {:brain_path_absent, "nothing is at that path", remedy: "list the folder first"},
      {:brain_pulls_invalid,
       "a pull request is named by its number, and pr_diffs by the files it changes, as pr_meta lists them (brain#71)",
       remedy: "give the number, and for diffs a list of file paths from pr_meta"},
      {:brain_pulls_absent, "the platform's repository has no pull request with that number",
       remedy: "check the number"},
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
      {:brain_pulls_status,
       "GitHub answered the pull request read with a status it does not answer a read with (brain#168)",
       remedy: "it is logged; tell the witness if it goes on"},
      {:brain_path_sealed,
       "the file is sealed: the judge's prompts are witness-only, by an explicit list (brain#46)",
       remedy: "ask the witness; the list itself is in the spec and open to argument"},
      {:brain_path_binary, "the file is not text", remedy: "read a text file"},
      {:brain_session_unavailable, "the session's process could not be started",
       remedy: "retry the message; the log line carries the cause"}
    ]
  end
end
