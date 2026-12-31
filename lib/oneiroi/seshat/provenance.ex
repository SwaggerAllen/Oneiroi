defmodule Oneiroi.Seshat.Provenance do
  @moduledoc """
  A file's words at a commit and the turn that wrote them (seshat#100;
  kumbukumbu#83): what a delivery of the file is decided against. The
  version is found by the words' SHA-256 among the path's written
  versions, so the words delivered are the words the provenance speaks
  for; a version her turn wrote before provenance was kept, or a moved
  one, has none, and its delivery is unproven. An adopted version, which
  no turn of hers wrote, is the common room, and a journal day is its
  rows' labels as they stand (kumbukumbu#134).

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Provenance.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Journal,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Tables,
      Oneiroi.SimaQian
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :provenance

  alias Oneiroi.Seshat.Provenance.Service

  @doc false
  # The system's `ports` registry (apsu#93): the ports this subsystem
  # implements for a sibling, found by `Citations.Ports` at run time.
  def ports,
    do: [{Oneiroi.Seshat.Citations.ProvenancePort, Oneiroi.Seshat.Provenance.Service}]

  @doc "The document's classification, else its current version's labels, without reading the words."
  defexport(current_labels(id, path), do: Service.current_labels(id, path))

  @doc "The kept ledger of the version holding `content` at `path`, or nil: what reading those words adds to a turn (kumbukumbu#84)."
  defexport(ledger_of(resident_id, path, content),
    do: Service.ledger_of(resident_id, path, content)
  )

  @doc "`{:ok, %{words, source, ledger, turn_ref}}` for `path` at `commit` (nil: the head), or the refusal."
  defexport(of(resident_id, path, commit), do: Service.of(resident_id, path, commit))

  @doc "The turn that wrote the exact words already read from a document."
  defexport(writing_turn(resident_id, path, words),
    do: Service.writing_turn(resident_id, path, words)
  )
end
