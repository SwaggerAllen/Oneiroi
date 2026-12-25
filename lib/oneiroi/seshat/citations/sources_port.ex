defmodule Oneiroi.Seshat.Citations.SourcesPort do
  @moduledoc """
  What citations read of an outside source's copies. A port rather than a call:
  the sources calls citations at its writes and reads, so a call back from
  citations would be the cycle Boundary and `mix xref graph --format
  cycles` reject (plan 3.7). The implementation is
  `Oneiroi.Seshat.Sources.CitationPort`, which the Sources facade declares in the
  system's `ports` registry (`Citations.Ports`, apsu#93).
  """

  alias Oneiroi.Seshat.Citations.Ports

  @doc "The outside source a `web/` or `doc/` citation names, or nil (`Sources.ExternalCopy.by_citation/3`)."
  @callback by_citation(resident_id :: String.t(), kind :: String.t(), ref :: String.t()) ::
              map() | nil

  @doc "The copy that stood at a commit, or nil (`Sources.ExternalCopy.copy_at/3`)."
  @callback copy_at(resident_id :: String.t(), source :: map(), commit :: String.t()) ::
              map() | nil

  @doc "The latest copy's read (`Sources.ExternalCopy.read/3`)."
  @callback read(resident_id :: String.t(), kind :: String.t(), ref :: String.t()) :: term()

  @doc "A copy's front matter (`Sources.ExternalCopy.frontmatter/1`)."
  @callback frontmatter(text :: String.t()) :: map()

  @doc "A copy's body (`Sources.ExternalCopy.body/1`)."
  @callback body(text :: String.t()) :: String.t()

  @doc "A section of a copy's body (`Sources.ExternalCopy.section/2`)."
  @callback section(text :: String.t(), anchor :: String.t() | nil) :: {atom(), String.t()}

  @doc "The sources' implementation."
  @spec impl() :: module()
  def impl, do: Ports.impl(__MODULE__)
end
