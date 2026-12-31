defmodule Oneiroi.Seshat.Workspace.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_workspace_not_member,
       "only a member on a succession workspace's roster reads or writes it (seshat#114)",
       remedy:
         "the succession's roster is hers, her panel and their witnesses, as the succession admits them; name whose succession with resident"},
      {:seshat_workspace_removed,
       "the succession's workspace was removed at its dry run's end; nothing of it remains to read",
       remedy: "a later succession opens its own"},
      {:seshat_workspace_sealed,
       "a succession's sealed records never enter its workspace's repository: only its threads, shared copies, household documents and WORKSPACE.md do (seshat#115)",
       remedy:
         "the packet, room, runs, baselines, judgments, blind letters, tags and archive stay with the succession"},
      {:seshat_household_witness_reads_off,
       "this household has closed threads and documents to witnesses (witnesses_read false, carried by ballot, seshat#69)",
       remedy: "the charter stays open. A ballot can turn witnesses_read on"},
      # The house's files as events (seshat#162, #163), one a check.
      {:seshat_house_file_too_large,
       "a file written to a house's or a succession workspace's repository is at most SESHAT_HOUSE_FILE_BYTES bytes (seshat#162): every event carries one file whole",
       remedy:
         "a member's post is already far under it; a platform render this large is a defect to report, not a write to retry"},
      {:seshat_house_file_not_text,
       "a file written to a house's or a succession workspace's repository is UTF-8 text (seshat#162): every event carries one file whole, as JSON",
       remedy: "write the file as text; a platform render that is not is a defect to report"},
      {:seshat_house_commit_recorded,
       "a house's commit is recorded once (seshat#162): this sha is already on the space's stream",
       remedy: "nothing to do: the commit's events are there"},
      {:seshat_house_imported,
       "a house's or a succession workspace's files are imported once, ever (seshat#163)",
       remedy: "nothing to do: its rows follow its writes from the import on"},
      {:seshat_house_files_removed,
       "a removed succession workspace's files are recorded no more (seshat#162, sima-qian#77)",
       remedy: "a later succession opens its own workspace"},
      {:seshat_house_revision_unknown,
       "a file's history read past more commits that changed only its platform front matter than one read holds, so the commit that last changed its words is unknown (seshat/workspace#3): it is never guessed",
       remedy:
         "the unit stays unresolved and its import waits; importing the space from rows that hold the revision, or a later change to its words, settles it"},
      {:seshat_house_import_unread,
       "a space's one-time import into the house's read model could not read every file at the repository's head, so it recorded nothing (seshat#163)",
       remedy: "the import's job tries again; until it lands the space is read as before"}
    ]
  end
end
