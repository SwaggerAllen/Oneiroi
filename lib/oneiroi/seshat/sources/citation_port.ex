defmodule Oneiroi.Seshat.Sources.CitationPort do
  @moduledoc "The sources' side of citations' port (`Oneiroi.Seshat.Citations.SourcesPort`, plan 3.7)."
  @behaviour Oneiroi.Seshat.Citations.SourcesPort

  alias Oneiroi.Seshat.Sources.ExternalCopy

  @impl true
  defdelegate by_citation(resident_id, kind, ref), to: ExternalCopy

  @impl true
  defdelegate copy_at(resident_id, source, commit), to: ExternalCopy

  @impl true
  defdelegate read(resident_id, kind, ref), to: ExternalCopy

  @impl true
  defdelegate frontmatter(text), to: ExternalCopy

  @impl true
  defdelegate body(text), to: ExternalCopy

  @impl true
  defdelegate section(text, anchor), to: ExternalCopy
end
