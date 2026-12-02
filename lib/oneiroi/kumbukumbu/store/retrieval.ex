# What retrieval folds and derives from the memory and conversation
# streams: the uses and their counts, the learned and cited edges, the
# madeleine's vectors and the passages.

defmodule Oneiroi.Kumbukumbu.Store.RetrievalUse do
  @moduledoc "One thing retrieval did with one target in a turn: considered, returned or used, and through what (the resident's work order, 2026-11-02)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_retrieval_use" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:ref, :string, primary_key: true)
    field(:position, :integer, primary_key: true)
    field(:account_id, :binary_id)
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:target, :string)
    field(:stage, :string)
    field(:via, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.RetrievalCount do
  @moduledoc "Retrieval's counts for one target of a resident and the party to the sessions it was used in, kept as each use is recorded (kumbukumbu#123): the sum of those `RetrievalUse` rows."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_retrieval_count" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:party, :binary_id, primary_key: true)
    field(:target, :string, primary_key: true)
    field(:account_id, :binary_id)
    field(:considered, :integer)
    field(:returned, :integer)
    field(:carried, :integer)
    field(:used, :integer)
    field(:last_returned_at, :utc_datetime_usec)
    field(:last_used_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.Edge do
  @moduledoc "A learned retrieval edge (kumbukumbu#46): when `from` is in play, how worth bringing `to` is, as a deviation from neutral last touched at `touched_at`."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_edge" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:from_number, :integer, primary_key: true)
    field(:to_number, :integer, primary_key: true)
    field(:w, :float)
    field(:touched_at, :utc_datetime_usec)
    # The source's seed count at the last touch (kumbukumbu#53).
    field(:touched_count, :integer, default: 0)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.EdgeSource do
  @moduledoc "How many turns a bookmark has been the seed of (kumbukumbu#53): the clock its outgoing edges decay by."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_edge_source" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:seeded, :integer, default: 0)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.CitationEdge do
  @moduledoc "One citation's contribution to an edge (kumbukumbu#53), by the source that made it, so removing the citation removes exactly it."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_citation_edge" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:source, :string, primary_key: true)
    field(:from_number, :integer, primary_key: true)
    field(:to_number, :integer, primary_key: true)
    field(:w, :float)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.EdgeTurn do
  @moduledoc "What a turn returned and what was seen used, until its feedback teaches the use rules once (kumbukumbu#46)."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_edge_turn" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:returned, {:array, :integer}, default: [])
    field(:used, {:array, :integer}, default: [])
    field(:indexed, :boolean, default: false)
    field(:feedback, :boolean, default: false)
    field(:learned_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.Vector do
  @moduledoc "One row of the madeleine's index (spec §6.3, P10): a bookmark's words, or the limits, embedded; derived, rebuilt from the rows."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_vector" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:text, :string)
    field(:hash, :string)
    field(:model, :string)
    field(:embedding, Pgvector.Ecto.Vector)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.Passage do
  @moduledoc "One passage of a captured message, embedded (kumbukumbu#49): the transcripts by meaning; derived, rebuilt from the messages."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_passage" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:sent_at, :utc_datetime_usec, primary_key: true)
    field(:hash, :string, primary_key: true)
    field(:part, :integer, primary_key: true)
    field(:turn_ref, :string)
    field(:role, :string)
    field(:text, :string)
    field(:model, :string)
    field(:embedding, Pgvector.Ecto.Vector)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
