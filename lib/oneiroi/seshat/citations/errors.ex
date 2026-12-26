defmodule Oneiroi.Seshat.Citations.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_copy_refused,
       "a copy by reference holds only what your own read of its citation opens, whole (seshat#177, #178)",
       remedy: "follow the citation to see what it opens for you, or give the words as content"},
      {:seshat_copy_past_source,
       "a record- or code-sourced copy is classified no wider than its source's labels as they stand (kumbukumbu#215)",
       remedy:
         "relabel the source first, by an act on the source; narrowing the copy is always allowed"},
      {:seshat_no_such_commit,
       "the repository names no commit by that sha or prefix (seshat#145)",
       remedy: "name a commit the repository's history holds"},
      {:seshat_ambiguous_commit,
       "that prefix names more than one commit in the repository (seshat#145)",
       remedy: "give more of the commit's sha"},
      {:seshat_identity_rebuild_failed,
       "the identity rebuild failed for one scope (seshat#149); the platform is left unmarked, so the migration waits",
       remedy:
         "read the logged cause, then run the rebuild again: it is idempotent, and a scope already bound keeps its bindings"},
      {:seshat_identity_unrecorded,
       "a house commit landed and what it changed of identity (lineages, the path history, copies, occurrences) was not recorded (seshat#143, #144)",
       remedy:
         "the words are in the house's repository; the identity rebuild (seshat#149) reads them from its history"},
      {:seshat_citation_refused,
       "a citation must resolve for its writer when it is written (seshat#148), and these do not; nothing was written",
       remedy:
         "each failing citation is named with its reason: cite the target where it is now, pin it to a commit that held it, or write without it and attach it once it exists"},
      {:seshat_attach_refused,
       "a citation is attached to a record of hers nobody edits, and must resolve when attached (seshat#148)",
       remedy:
         "the reason says which: a record that is not hers or not there, a kind nobody attaches to, or a citation that does not resolve"},
      {:seshat_migration_refused,
       "the citation migration runs only in its order (seshat#149, #150): after the identity rebuild has bound the scope, with this server named, and asks her once before her repository",
       remedy:
         "run the identity rebuild first, set APSU_SERVER_NAME, and ask her; an answer is hers and given once"}
    ]
  end
end
