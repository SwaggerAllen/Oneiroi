defmodule Oneiroi.Seshat.Kinds.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:seshat_path_invalid,
       "a path is relative, under a registered kind's folder, with plain segments and no `..`, or a text file's name alone at the root (a root document, or a keepsake once registered)",
       remedy:
         "name the file as `<kind>/<name>.md`, or `<name>.md` at the root; the kinds are the registry's"},
      {:seshat_kind_invalid,
       "a kind of hers (seshat#51) is a lowercase name of its own folder, colliding with no kind; the resident writes it; files come in one by one; it claims no platform, import, keepsake or witness writing, no flow that leaves the house, no container yet",
       remedy:
         "name it freshly and keep to the safe subset: label, layout, cites, status, removable, approvable with a review flow"}
    ]
  end
end
