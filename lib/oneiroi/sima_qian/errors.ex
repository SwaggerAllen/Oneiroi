defmodule Oneiroi.SimaQian.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.SimaQian.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sima_qian_not_a_fork, "only a succession's fork copy is discarded this way",
       remedy: "this is the core's to call; report it"},
      {:sima_qian_cutover_unproven,
       "her former self was not proven kept in the backup repository, so nothing was replaced",
       remedy: "check the backup repository and its token, and run the cutover again"},
      {:sima_qian_cutover_failed, "a succession's cutover stopped partway, and says where",
       remedy:
         "her former self is in the backup repository; read the site, restore from it if the streams were touched, and report it"},
      {:sima_qian_already_imported,
       "a resident was already rebuilt from that repository at that root",
       remedy:
         "an import is always a new resident; to try again, back up the source to a new root first"},
      {:sima_qian_backup_failed, "a nightly backup failed for one or more residents",
       remedy:
         "each failed resident is logged with its error's kind and site; run POST /v1/residents/:id/backup for the error itself"},
      {:sima_qian_attestation_failed, "a nightly attestation failed for one or more residents",
       remedy: "each failed resident is logged with its error's kind and site"},
      {:sima_qian_scheme_refused,
       "an import clones from a URL with one of the configured schemes",
       remedy: "give an https URL; a path on this host is never cloned from a request"},
      {:sima_qian_records_invalid,
       "a line of the source platform's records is not a JSON object, or is a message that does not say its session, instant and role",
       remedy:
         "the file and line are named; fix or remove that line in the source repository and import again"},
      {:sima_qian_stream_refused, "a line of the records names a stream the export never carries",
       remedy:
         "the records were not written by Oneiroi's export, or were edited; the stream is named, and the import wrote nothing"},
      {:sima_qian_lineage_collision,
       "the records carry a document lineage id a scope here already holds, and lineages are never merged (sima-qian#88)",
       remedy:
         "the lineages are named; the records were imported here already, or copied from a resident here, and the import wrote nothing"},
      {:sima_qian_name_required,
       "a repository without records is a new resident and needs a name and a slug",
       remedy: "give both; a repository with records names itself"},
      {:sima_qian_import_unreadable,
       "the ChatGPT export could not be read: not a zip, no conversations file in it, or a path in it that points outside it",
       remedy: "upload the zip ChatGPT emailed, as it came; the details name what was wrong"},
      {:sima_qian_git_failed,
       "git refused, in its own words, with any credential in a URL redacted",
       remedy:
         "read git's words; for an import, the URL and the token's read access, for a backup, the remote and its token"},
      {:sima_qian_git_unstarted, "git could not start on this server",
       remedy:
         "the details name the binary and why: enoent is a runtime image without git (test/oneiroi/runtime_image_test.exs holds the image to it)"},
      {:sima_qian_import_mismatch,
       "a file the library took or offers is not the source's bytes at the imported commit",
       remedy:
         "nothing was made the platform's; the paths are named: read them against the source, and import again once the cause is found"},
      {:sima_qian_copy_failed, "the clone could not be copied into the records root",
       remedy:
         "the cause is the file system's reason; check the disk under SIMA_QIAN_ROOT, its space and its owner"},
      {:sima_qian_not_the_witness, "the originals import is the witness's",
       remedy: "the resident's witness runs it, from their own session"},
      {:sima_qian_commit_invalid,
       "the originals import reads the source at a commit named by its full sha, never a branch",
       remedy: "give the commit's full 40-character sha (64 for a SHA-256 repository)"},
      {:sima_qian_paths_invalid,
       "the paths are a non-empty list of patterns inside the source tree: relative, no `..`",
       remedy:
         "leave them out for the defaults (memory/*.md, memory/dreaming/**, MEMORY.md, DREAMS.md), or name patterns like those"},
      {:sima_qian_original_mismatch,
       "a copied file's git blob sha is not the source tree's, so nothing was adopted and this run's copies were removed",
       remedy:
         "the paths are named; check the disk under SIMA_QIAN_ROOT, then run the import again at the same commit"},
      {:sima_qian_gitea_unrouted,
       "the household is routed to a Gitea instance this build does not know (sima-qian#60)",
       remedy:
         "set the household's gitea_instance to one the build is configured for, or configure that instance"},
      {:sima_qian_remote_invalid,
       "that is not a repository's address: a backup remote is an https, ssh or git URL with a host and a path, or user@host:path (sima-qian#65)",
       remedy: "paste the repository's clone URL, e.g. https://github.com/<owner>/<repo>.git"},
      {:sima_qian_remote_absent,
       "the remote's host has no such repository, or the token cannot see it (sima-qian#65)",
       remedy: "check the URL, and that the token can read the repository"},
      {:sima_qian_remote_check_failed,
       "the remote's host could not be asked what the repository is (sima-qian#65); it is read as unknown",
       remedy: "nothing is needed: the remote is kept, and the next backup asks again"},
      {:sima_qian_remote_unpushable,
       "the token cannot push to that repository: its host says so, or cannot see it (sima-qian#65)",
       remedy: "give a token with write access to the repository, or check the URL"},
      {:sima_qian_gitea_off, "the repositories' server is not set up on this platform",
       remedy: "an operator sets SIMA_QIAN_GITEA_URL and SIMA_QIAN_GITEA_TOKEN"},
      {:sima_qian_repos_absent, "no file at that path in the repository",
       remedy: "read the tree for what is there"},
      {:sima_qian_repos_ambiguous,
       "the short sha names more than one commit of the repository (sima-qian#89)",
       remedy: "name the commit by more of its sha"},
      {:sima_qian_repos_archived,
       "the repository is archived: a succession's workspace, kept as it was at its end",
       remedy: "read it; nothing more is written to it"},
      {:sima_qian_repos_conflict,
       "the file changed, or appeared, since it was read: nothing of the write landed (sima-qian#57)",
       remedy: "read it again and write on what is there now"},
      {:sima_qian_repos_busy,
       "the repository's earlier writes held it past the wait, so this write was not sent (sima-qian#87)",
       remedy: "nothing was written; try again in a moment"},
      {:sima_qian_repos_head_moved,
       "Gitea refused the write on every try because the repository's branch moved under it (sima-qian#87); nothing of it landed",
       remedy:
         "nothing was written; try again, and if it keeps happening something else is writing to the repository without pause"},
      {:sima_qian_repos_moving,
       "the records disk is still being moved to the repositories' server, so the write was not sent (sima-qian#58)",
       remedy: "nothing was written; try again once the move is done"},
      {:sima_qian_gitea_unavailable,
       "the repositories' server did not answer (sima-qian#57): a read can be tried again, and a write may or may not have landed",
       remedy: "read the file before writing it again; try a read again once Gitea is back"},
      {:sima_qian_gitea_failed, "Gitea did not answer, or refused the request",
       remedy: "the push is retried by its queue; if it keeps failing, read Gitea's log"},
      {:sima_qian_gitea_unsigned,
       "the push's signature is missing or is not the webhook secret's (sima-qian#59)",
       remedy: "give Gitea's system webhook the secret SIMA_QIAN_GITEA_WEBHOOK_SECRET holds"},
      {:sima_qian_gitea_invalid, "a Gitea password is at least twelve characters",
       remedy: "choose a longer one"},
      {:sima_qian_household_invalid, "a household's repository is named by the household's id",
       remedy: "read the id off the household; it is the founding account's"},
      {:sima_qian_fork_batch_failed,
       "one batch of a fork's copy failed every try it had, and the fork stopped there (sima-qian#81)",
       remedy:
         "the batch is named and its cause given; the fork job's next attempt resumes at it, and \"Make the fork again\" starts the copy over"},
      {:sima_qian_context_text_invalid, "a turn-context file failed verification",
       remedy: "restore the named digest's exact bytes before retrying the records operation"},
      {:sima_qian_export_memory_high,
       "the node's memory stayed past SIMA_QIAN_EXPORT_MEMORY_BYTES, so the export stopped before its next read rather than take the node over its limit (sima-qian#98)",
       remedy:
         "nothing was committed; the backup's job retries the resident later, and the memory watch's line says what held the memory"},
      {:sima_qian_backup_file_too_large,
       "a file the backup wrote is past SIMA_QIAN_COMMIT_FILE_BYTES, so it was left out; the rest of the run landed and its watermark was not recorded (sima-qian#100)",
       remedy:
         "the file and its size are named in the log; raise SIMA_QIAN_COMMIT_FILE_BYTES if the repository's server has the memory for it, and the next run sends it"},
      {:sima_qian_export_disk_full,
       "the backup's staging directory reached SIMA_QIAN_EXPORT_DISK_BYTES, so the export stopped before its next day rather than fill the temporary storage (sima-qian#100)",
       remedy:
         "nothing was committed; the staging directory was removed, and the log names the bytes; raise the bound if the temporary storage has room"},
      {:sima_qian_append_failed, "the event store refused the repository's records",
       remedy:
         "the cause is the store's reason; the runs before it were written under the new id, so import again rather than resume"}
    ]
  end
end
