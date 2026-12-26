defmodule Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables do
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

  Generation 4 is the cutover refold's, `kumbukumbu_edges_4`
  (kumbukumbu#162): the learned connections alone, folded again from the
  recorded feedback under learning from use (kumbukumbu#160), and each
  turn's learning record. It keeps no citations: those are kept whole in
  the generation the rebuild's setting reads, and never folded again.
  `KUMBUKUMBU_EDGES_REFOLD=swapped` moves the readers' learned weights to
  it; the citations stay where they were.
  """

  alias Oneiroi.Config

  @type t :: %{
          optional(:source) => String.t(),
          optional(:citation) => String.t(),
          optional(:turn_edge) => String.t(),
          optional(:use_citation) => String.t(),
          edge: String.t(),
          turn: String.t()
        }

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
    },
    4 => %{
      edge: "kumbukumbu_edge_4",
      turn: "kumbukumbu_edge_turn_4",
      turn_edge: "kumbukumbu_turn_edge_4",
      use_citation: "kumbukumbu_use_citation_4"
    }
  }

  @doc "The tables of a generation."
  @spec of(2 | 3 | 4) :: t()
  def of(generation), do: Map.fetch!(@generations, generation)

  @doc "The generation whose citations the readers read, by `KUMBUKUMBU_EDGES_REBUILD`."
  @spec read_generation() :: 2 | 3
  def read_generation,
    do: if(Config.fetch!(:kumbukumbu, :edges_rebuild) == :swapped, do: 3, else: 2)

  @doc """
  The tables the readers read: the citations of the rebuild's
  generation, and the learned weights of the refold's once it is swapped
  in (kumbukumbu#162), the rebuild's until then.
  """
  @spec read() :: %{edge: String.t(), citation: String.t()}
  def read do
    cited = of(read_generation())
    learned = if refold_swapped?(), do: of(4), else: cited
    %{edge: learned.edge, citation: cited.citation}
  end

  @doc "Whether the refold's subscription runs: `on` or `swapped`, never `off` (kumbukumbu#162)."
  @spec refolding?() :: boolean()
  def refolding?, do: Config.fetch!(:kumbukumbu, :edges_refold) != :off

  @doc "Whether the readers read the refold's learned weights (kumbukumbu#162)."
  @spec refold_swapped?() :: boolean()
  def refold_swapped?, do: Config.fetch!(:kumbukumbu, :edges_refold) == :swapped

  @doc "Whether the rebuild's subscription runs: `on` or `swapped`, never `off`."
  @spec rebuilding?() :: boolean()
  def rebuilding?, do: Config.fetch!(:kumbukumbu, :edges_rebuild) != :off

  @doc "The rebuild's and the refold's pause after each event they fold, in milliseconds (`KUMBUKUMBU_EDGES_REBUILD_PACE_MS`)."
  @spec pace_ms() :: non_neg_integer()
  def pace_ms, do: Config.fetch!(:kumbukumbu, :edges_rebuild_pace_ms)
end
