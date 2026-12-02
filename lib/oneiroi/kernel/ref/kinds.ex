defmodule Oneiroi.Ref.Kinds do
  @moduledoc """
  The record kinds, one table (spec §6.3's list, F26): every kind of row
  a tag, a revision, a classification or a citation can name, with how
  its id is written, which system owns it, and what may name it. The
  lists the systems check against are read off it, in the table's order,
  so a kind added here is taggable, citable or classifiable everywhere
  at once; before it each list was written out by hand in its own place.

  - `taggable`: a tag or a revision may target it (kumbukumbu#13, F13).
  - `classifiable`: her classification reaches it (kumbukumbu#110).
  - `citable`: a citation names it as a row, not a document (seshat#14).
  - `label`: where its domain labels come from, nil for none.

  Whether a taggable row exists is asked of its owner: memory's own
  rows by memory, the rest through the records port
  (`Oneiroi.Kumbukumbu.Records`), since the owners read memory and not
  the other way round. A leaf, like `Oneiroi.Ref`.
  """

  @typedoc "How a kind's id is written."
  @type id :: :number | :key | :ref | :path | :day_row

  @typedoc """
  Where a row's domain labels come from (kumbukumbu#101, #110): its
  anchor turn, its messages, its file, its own row, what it cites; nil
  for a kind that carries none.
  """
  @type label :: :anchor_turn | :messages | :file | :row | :cites | nil

  @type row :: %{
          kind: String.t(),
          id: id(),
          owner: atom(),
          label: label(),
          taggable: boolean(),
          classifiable: boolean(),
          citable: boolean()
        }

  # Order is the lists' order: taggable, citable and classifiable each
  # read in it, so each list is the one its site held by hand.
  @table [
    {"bookmark", :number, :kumbukumbu, :anchor_turn, [:taggable, :citable]},
    {"conversation", :key, :kumbukumbu, :messages, [:taggable]},
    {"turn", :ref, :kumbukumbu, :messages, [:taggable]},
    {"position", :number, :eunomia, nil, [:taggable, :citable]},
    {"prediction", :number, :eunomia, nil, [:taggable, :citable]},
    {"date", :number, :sunna, nil, [:taggable, :citable]},
    {"figure", :key, :huginn_muninn, nil, [:taggable, :citable]},
    {"document", :path, :seshat, :file, [:taggable]},
    {"journal", :day_row, :seshat, :row, [:taggable, :classifiable]},
    {"transcript", :key, :kumbukumbu, :messages, [:citable]},
    {"habit", :number, :ethos, nil, [:taggable, :citable]},
    {"seed", :number, :ethos, :cites, [:taggable, :citable]},
    {"soul", :number, :agathos_daimon, nil, [:citable]},
    {"commitment", :number, :ethos, nil, [:citable]},
    {"web", :key, :seshat, nil, [:citable]},
    {"doc", :key, :seshat, nil, [:citable]},
    {"letter", :number, :kumbukumbu, :row, [:classifiable]},
    {"self_letter", :number, :kumbukumbu, :row, [:classifiable]}
  ]

  @rows for {kind, id, owner, label, marks} <- @table,
            do: %{
              kind: kind,
              id: id,
              owner: owner,
              label: label,
              taggable: :taggable in marks,
              classifiable: :classifiable in marks,
              citable: :citable in marks
            }

  @doc "Every row of the table, in its order."
  @spec all() :: [row()]
  def all, do: @rows

  @doc "One kind's row, or nil."
  @spec row(String.t()) :: row() | nil
  def row(kind), do: Enum.find(@rows, &(&1.kind == kind))

  @doc "The kinds a tag or a revision may target."
  @spec taggable() :: [String.t()]
  def taggable, do: for(%{taggable: true, kind: k} <- @rows, do: k)

  @doc "The kinds her classification reaches."
  @spec classifiable() :: [String.t()]
  def classifiable, do: for(%{classifiable: true, kind: k} <- @rows, do: k)

  @doc "The kinds a citation names as rows."
  @spec citable() :: [String.t()]
  def citable, do: for(%{citable: true, kind: k} <- @rows, do: k)

  @doc "The citable kinds that carry no labels of their own: the labels pass reads nothing through them."
  @spec unlabelled() :: [String.t()]
  def unlabelled, do: for(%{citable: true, label: nil, kind: k} <- @rows, do: k)

  @doc "The kinds `owner` holds."
  @spec owned_by(atom()) :: [String.t()]
  def owned_by(owner), do: for(%{owner: ^owner, kind: k} <- @rows, do: k)
end
