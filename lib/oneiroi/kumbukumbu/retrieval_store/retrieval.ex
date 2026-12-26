# What retrieval folds and derives from the memory and conversation
# streams: the uses and their counts, the learned and cited edges, the
# madeleine's vectors and the passages.

defmodule Oneiroi.Kumbukumbu.RetrievalStore.TurnFeedback do
  @moduledoc "The feedback and output record for a captured resident turn."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_turn_feedback" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:present, {:array, :map})
    field(:outputs, {:array, :map})
    field(:reading, :string)
    field(:list_used, {:array, :string})
    field(:text_used, {:array, :string})
    field(:returned, {:array, :map})
    field(:refused, {:array, :map})
  end
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.RetrievalUse do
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
    field(:reports, {:array, :map})
    field(:via, :string)
    field(:evidence, :map)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.RetrievalCount do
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
    field(:read, :integer)
    field(:last_read_at, :utc_datetime_usec)
    field(:last_returned_at, :utc_datetime_usec)
    field(:last_used_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.Edge do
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

defmodule Oneiroi.Kumbukumbu.RetrievalStore.EdgeSource do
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

defmodule Oneiroi.Kumbukumbu.RetrievalStore.CitationEdge do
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

defmodule Oneiroi.Kumbukumbu.RetrievalStore.EdgeTurn do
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

defmodule Oneiroi.Kumbukumbu.RetrievalStore.Vector do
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

defmodule Oneiroi.Kumbukumbu.RetrievalStore.RecordChunk do
  @moduledoc "One paragraph chunk of a journal row, scene, position, open letter or noun part, embedded (kumbukumbu/retrieval#4); derived, rebuilt from the records."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_record_chunk" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:ref, :string, primary_key: true)
    field(:ordinal, :integer, primary_key: true)
    field(:kind, :string)
    field(:digest, :string)
    field(:text, :string)
    field(:model, :string)
    field(:embedding, Pgvector.Ecto.Vector)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.RecallBatch do
  @moduledoc "A recall batch's reads, held by key (kumbukumbu#252); derived, read afresh when absent."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_recall_batch" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:key, :string, primary_key: true)
    field(:body, :binary)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.Passage do
  @moduledoc "One passage of a captured message, embedded (kumbukumbu#49): the transcripts by meaning; derived, rebuilt from the messages."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_passage" do
    field(:paragraph, :boolean)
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

defmodule Oneiroi.Kumbukumbu.RetrievalStore.LearnedEdge do
  @moduledoc "A learned connection of the cutover refold's generation (kumbukumbu#160, #162): its weight as stored, which is its weight, last written at `touched_at`."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_edge_4" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:from_number, :integer, primary_key: true)
    field(:to_number, :integer, primary_key: true)
    field(:w, :float)
    field(:touched_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.TurnLearning do
  @moduledoc """
  One turn's learning (kumbukumbu#156, #160, #161): its citable identity
  (kumbukumbu#163), what it returned by origin and each reached
  return's recorded paths (kumbukumbu#159), its feedback's reading and
  provenance, what it used by the list and by its outputs' text, the
  names refused, every connection it changed by step with its weight
  before and after, the missing instrumentation it met, and the
  duplicate feedback it skipped. `base` holds each connection's weight
  before the turn first changed it, `wrote` the weight the turn last
  wrote, `done` its steps and `trails` its steps' weights, so a
  recording that arrives later folds the turn again from where it began.
  """
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_edge_turn_4" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:session_key, :string)
    field(:identity, :string)
    field(:returned, :map, default: %{})
    field(:paths, :map, default: %{})
    field(:indexed, :boolean, default: false)
    field(:reading, :string)
    field(:provenance, :string)
    field(:list_used, {:array, :string}, default: [])
    field(:text_used, {:array, :string}, default: [])
    field(:base, :map, default: %{})
    field(:wrote, :map, default: %{})
    field(:done, :map, default: %{})
    field(:trails, :map, default: %{})
    field(:refused, {:array, :map}, default: [])
    field(:changes, {:array, :map}, default: [])
    field(:missing, {:array, :map}, default: [])
    field(:duplicates, :integer, default: 0)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.TurnEdge do
  @moduledoc "One of a used bookmark's two turn connections (kumbukumbu#158): `toward` `turn`, stored from the bookmark to the turn, or `record`, from the turn to the bookmark; learned like any connection."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_turn_edge_4" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:toward, :string, primary_key: true)
    field(:w, :float)
    field(:touched_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.UseCitation do
  @moduledoc "A turn's citation of a record it used (kumbukumbu#157), with its source (`list`, `text` or `both`): history, which nothing learned changes."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_use_citation_4" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:target, :string, primary_key: true)
    field(:source, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.RecordEdge do
  @moduledoc "A learned edge with typed ends outside the original bookmark tables."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_record_edge" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:source, :string, primary_key: true)
    field(:destination, :string, primary_key: true)
    field(:w, :float)
    field(:touched_at, :utc_datetime_usec)
  end
end

defmodule Oneiroi.Kumbukumbu.RetrievalStore.ReportAct do
  @moduledoc "The first delivery of a filing in a turn, independent of canonical fact deduplication."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_report_act" do
    field(:resident_id, :binary_id)
    field(:turn_ref, :string)
    field(:filing, :integer)
    field(:record, :map, redact: true)
    field(:at, :utc_datetime_usec)
  end
end
