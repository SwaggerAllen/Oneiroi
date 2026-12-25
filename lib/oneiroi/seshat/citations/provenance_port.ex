defmodule Oneiroi.Seshat.Citations.ProvenancePort do
  @moduledoc """
  What citations read of provenance: a file's words at a commit, for a
  copy's source (seshat#100). A port rather than a call: provenance reads
  the library and the journal, which call citations, so a call from
  citations would be the cycle Boundary and `mix xref graph --format
  cycles` reject. The implementation is `Oneiroi.Seshat.Provenance.Service`,
  which the Provenance facade declares in the system's `ports` registry
  (`Citations.Ports`, apsu#93).
  """

  alias Oneiroi.Seshat.Citations.Ports

  @doc "`{:ok, %{words, source, ledger, turn_ref}}` for `path` at `commit` (nil: the head), or the refusal."
  @callback of(resident_id :: String.t(), path :: String.t(), commit :: String.t() | nil) ::
              {:ok, map()} | {:error, term()}

  @doc "The implementation the registry names."
  @spec impl() :: module()
  def impl, do: Ports.impl(__MODULE__)
end
