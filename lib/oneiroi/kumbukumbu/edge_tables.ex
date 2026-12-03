defmodule Oneiroi.Kumbukumbu.EdgeTables do
  @moduledoc """
  Which tables hold the learned and cited edges (kumbukumbu#129): one set
  a projection writes, by its generation. Generation 2 is
  `kumbukumbu_edges_2`'s, the tables the schemas name, folded live since
  kumbukumbu#53 and carrying the edges the bookmark bleed wrote before
  kumbukumbu#126 fixed it. Generation 3 is the deliberate rebuild's,
  `kumbukumbu_edges_3`, folded again from the log's first event under the
  fixed fold into tables of its own, so nothing reads it until the
  operator swaps.

  `KUMBUKUMBU_EDGES_REBUILD` says which one the readers read: `off` and
  `on` read generation 2; `swapped` reads generation 3.
  """

  alias Oneiroi.Config

  @type t :: %{edge: String.t(), source: String.t(), citation: String.t(), turn: String.t()}

  @generations %{
    2 => %{
      edge: "kumbukumbu_edge",
      source: "kumbukumbu_edge_source",
      citation: "kumbukumbu_citation_edge",
      turn: "kumbukumbu_edge_turn"
    },
    3 => %{
      edge: "kumbukumbu_edge_3",
      source: "kumbukumbu_edge_source_3",
      citation: "kumbukumbu_citation_edge_3",
      turn: "kumbukumbu_edge_turn_3"
    }
  }

  @doc "The tables of a generation."
  @spec of(2 | 3) :: t()
  def of(generation), do: Map.fetch!(@generations, generation)

  @doc "The generation the readers read, by `KUMBUKUMBU_EDGES_REBUILD`."
  @spec read_generation() :: 2 | 3
  def read_generation,
    do: if(Config.fetch!(:kumbukumbu, :edges_rebuild) == :swapped, do: 3, else: 2)

  @doc "The tables the readers read."
  @spec read() :: t()
  def read, do: of(read_generation())

  @doc "Whether the rebuild's subscription runs: `on` or `swapped`, never `off`."
  @spec rebuilding?() :: boolean()
  def rebuilding?, do: Config.fetch!(:kumbukumbu, :edges_rebuild) != :off

  @doc "The rebuild's pause after each event it folds, in milliseconds (`KUMBUKUMBU_EDGES_REBUILD_PACE_MS`)."
  @spec pace_ms() :: non_neg_integer()
  def pace_ms, do: Config.fetch!(:kumbukumbu, :edges_rebuild_pace_ms)
end
