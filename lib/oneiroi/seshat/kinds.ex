defmodule Oneiroi.Seshat.Kinds do
  @moduledoc """
  The document kinds registry (spec §6.5, F27): path is kind, and the
  registry says what a kind may do. A document's kind comes from the
  first segment of its path and never from its content (conventions
  §11), so a file that calls itself writing in its frontmatter is still
  what its folder says it is.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Kinds.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.Seshat,
      Oneiroi.Seshat.Tables
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :kinds

  alias Oneiroi.Seshat.Kinds.Errors
  alias Oneiroi.Seshat.Kinds.Service

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "Every system kind, in the registry's order."
  defexport(all(), do: Service.all())

  @doc "Every kind a resident has: the system kinds, each with her gate where one moved (seshat#51), then her own kinds."
  defexport(all(resident_id), do: Service.all(resident_id))

  @doc "Whether a kind's documents can wait on the witness (seshat#49): the type definition's own column, never a list kept elsewhere."
  defexport(approvable?(kind), span: false, do: Service.approvable?(kind))

  @doc "How a kind's documents wait on the witness and what follows his decision (seshat#49), or nil."
  defexport(approval(kind), span: false, do: Service.approval(kind))

  @doc "Whether a kind is a container, holding other documents as the thread does (seshat#59)."
  defexport(container?(kind), span: false, do: Service.container?(kind))

  @doc "Whether a path the library accepts belongs to a kind whose files are decided into it one by one (seshat#29, #31): the keepsakes, the wiki and the system shelf. An import leaves such a file where it is and the library offers it; nothing adopts it but its own adoption or a write."
  defexport(decided?(path), span: false, do: Service.decided?(path))

  @doc "Whether a path is a folder's descriptor, which is never a document (seshat#51)."
  defexport(descriptor?(path), span: false, do: Service.descriptor?(path))

  @doc "The descriptor's reserved name (seshat#51)."
  defexport(descriptor_name(), span: false, do: Service.descriptor_name())

  @doc "A user kind as the registry holds one, from its descriptor."
  defexport(from_descriptor(d), span: false, do: Service.from_descriptor(d))

  @doc "The system kinds whose gate the consent flow moves (seshat#51): those whose own flow waits on the witness."
  defexport(gated_kinds(), span: false, do: Service.gated_kinds())

  @doc "Whether a root name is a resident's goals ledger, `<SLUG>-GOALS.md` (seshat#43)."
  defexport(goals_name?(name), span: false, do: Service.goals_name?(name))

  @doc "The kinds a household's repository hosts (seshat#59): the thread, and each kind the registry marks `household`."
  defexport(household(), span: false, do: Service.household())

  @doc "Whether a path is a keepsake's."
  defexport(keepsake?(path), span: false, do: Service.keepsake?(path))

  @doc "Whether a name at the repository root is a keepsake's: a text file (`text?/1`), a plain segment the registry accepts, and none of the root's reserved names. What the backup's keepsake class holds and what `unadopted/1` offers from the root."
  defexport(keepsake_name?(name), span: false, do: Service.keepsake_name?(name))

  @doc "The kind a path belongs to, by its first segment, or nil; a path of one segment is a keepsake when it is a keepsake's name (`keepsake_name?/1`), and nothing otherwise."
  defexport(kind_of(path), span: false, do: Service.kind_of(path))

  @doc "The kind a path belongs to for a resident: a system kind (gated as hers), else one of her own by its folder."
  defexport(kind_of(resident_id, path), do: Service.kind_of(resident_id, path))

  @doc "The kinds that mint citation edges."
  defexport(minting(), span: false, do: Service.minting())

  @doc "A kind's definition by its name, or nil."
  defexport(named(kind), span: false, do: Service.named(kind))

  @doc "A resident's kind by name, system or hers, or nil."
  defexport(named(resident_id, kind), do: Service.named(resident_id, kind))

  @doc "The kinds that never mint, whose edges the index deletes on every run."
  defexport(non_minting(), span: false, do: Service.non_minting())

  @doc "A path as the library accepts it: relative, plain segments (no `.`, `..` or empty), at most 255 characters each and 255 in all, under a registered folder or, alone, a keepsake's name at the root; nothing here reaches the filesystem unchecked."
  defexport(normalize(path), span: false, do: Service.normalize(path))

  @doc "A path as the library accepts it for a resident: as `normalize/1`, her own kinds' folders included."
  defexport(normalize(resident_id, path), do: Service.normalize(resident_id, path))

  @doc "Why the originals import cannot take `path` as a document, in words the witness is told, or nil when it can: the path refusals of `refusal/1` (a hidden name among them), a file the index cannot read as text, and a path outside the kinds that take originals."
  defexport(original_refusal(path), span: false, do: Service.original_refusal(path))

  @doc "Whether a path's kind takes files only through the originals import, with their provenance (seshat#28)."
  defexport(originals?(path), span: false, do: Service.originals?(path))

  @doc "Why the library cannot hold `path` from an import, in words a resident is told, or nil when it can: the reason an import gives for a file it leaves behind (sima-qian#22). A kind that takes only originals (memory) is held only through the originals import (seshat#28), so an import names each such file with that reason."
  defexport(refusal(path), span: false, do: Service.refusal(path))

  @doc "The kind an event recorded, as it reads now (seshat#44, the witness's call of 2026-11-07: nothing grandfathered): a document recorded as a keepsake by its place at the root, before registration existed, is a root file; only `KeepsakeRegistered` makes a keepsake. The events are unchanged."
  defexport(released(kind), span: false, do: Service.released(kind))

  @doc "Whether a kind's documents may be removed (seshat#33): scratch and human, and nothing else."
  defexport(removable?(kind), span: false, do: Service.removable?(kind))

  @doc "The root names that are never keepsakes (seshat#29)."
  defexport(reserved(), span: false, do: Service.reserved())

  @doc "Every kind in the order it is shown, each with its `label` and `position` (seshat#35); a kind the shelf does not name comes last, under its own name."
  defexport(shelf(), do: Service.shelf())

  @doc "The shelf for a resident: the system's order, then her own kinds under their labels."
  defexport(shelf(resident_id), do: Service.shelf(resident_id))

  @doc "Whether the index reads a file as text to chunk and embed."
  defexport(text?(path), span: false, do: Service.text?(path))

  @doc "A user kind's descriptor checked against the safe subset (seshat#51): its own folder, colliding with no system kind and none of hers; the resident writes it; a document comes in by a file; no claim of the platform's, an import's, a keepsake's or the witness's writing; no flow that leaves the house; no container yet. `{:ok, descriptor}` in the file's own shape, or a refusal naming what was claimed."
  defexport(user_descriptor(attrs, taken), do: Service.user_descriptor(attrs, taken))

  @doc "The kinds a document write may land in (a keepsake once)."
  defexport(writable(), do: Service.writable())

  @doc "The kinds a document write may land in for a resident: the system's, and her own."
  defexport(writable(resident_id), do: Service.writable(resident_id))
end
