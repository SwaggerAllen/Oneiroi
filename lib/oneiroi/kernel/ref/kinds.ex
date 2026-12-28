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
  - `raw`: C0 reads a citation of it as raw, a record written at the
    time, and any other as curated (janus#43, janus#123).
  - `c0`: how C0's promotion takes a citation of it (janus#103,
    janus#123): `:record`, rendered from its rows into a file of its
    own; `:file`, the file it lives in (a journal day, a scene day);
    `:line`, one line of a file C0 takes whole (a soul line); `:row`, a
    row of hers that is no file, refused; nil, not a kind C0 reads by
    its own clause.

  Three rows are kinds C0 reads that no system keeps as a row of its
  own (kumbukumbu#128): a scene day and a house thread, both raw, and
  the source's memory originals, which C0 refuses as a row. None is
  taggable, classifiable or citable, so no other list carries them.

  Whether a taggable row exists is asked of its owner: memory's own
  rows by memory, the rest through the records port
  (`Oneiroi.Kumbukumbu.Memory.Records`), since the owners read memory and not
  the other way round. A leaf, like `Oneiroi.Ref`.
  """

  @typedoc "How a kind's id is written."
  @type id :: :number | :key | :ref | :path | :day_row | :day

  @typedoc """
  Where a row's domain labels come from (kumbukumbu#101, #110): its
  anchor turn, its messages, its file, its own row, what it cites; nil
  for a kind that carries none.
  """
  @type label :: :anchor_turn | :messages | :file | :row | :cites | nil

  @typedoc "How C0's promotion takes a citation of the kind (janus#103, janus#123)."
  @type c0 :: :record | :file | :line | :row | nil

  @type row :: %{
          kind: String.t(),
          id: id(),
          owner: atom(),
          label: label(),
          c0: c0(),
          taggable: boolean(),
          classifiable: boolean(),
          citable: boolean(),
          raw: boolean()
        }

  # Noun citations name separately labelled parts (kumbukumbu/memory#3).
  # Their repository copies cannot be promoted whole into C0 (janus#103).
  @noun_c0 :row

  # Order is the lists' order: taggable, citable and classifiable each
  # read in it, so each list is the one its site held by hand.
  @table [
    {"bookmark", :number, :kumbukumbu, :anchor_turn, :record, [:taggable, :citable, :raw]},
    {"conversation", :key, :kumbukumbu, :messages, nil, [:taggable]},
    {"turn", :ref, :kumbukumbu, :messages, nil, [:taggable]},
    {"position", :number, :eunomia, nil, :row, [:taggable, :citable]},
    {"prediction", :number, :eunomia, nil, :row, [:taggable, :citable]},
    {"date", :number, :sunna, nil, :row, [:taggable, :citable]},
    {"figure", :key, :huginn_muninn, nil, :row, [:taggable, :citable]},
    {"document", :path, :seshat, :file, nil, [:taggable]},
    {"journal", :day_row, :seshat, :row, :file, [:taggable, :classifiable, :raw]},
    {"transcript", :key, :kumbukumbu, :messages, :record, [:citable, :raw]},
    {"habit", :number, :ethos, nil, :row, [:taggable, :citable]},
    {"seed", :number, :ethos, :cites, :row, [:taggable, :citable]},
    {"noun", :key, :seshat, :row, @noun_c0, [:citable]},
    {"alias", :key, :seshat, :row, @noun_c0, [:citable]},
    {"observation", :key, :seshat, :row, @noun_c0, [:citable]},
    # His statement parts and quoted candidates (kumbukumbu/memory#5).
    {"statement", :key, :seshat, :row, @noun_c0, [:citable]},
    {"candidate", :key, :seshat, :row, @noun_c0, [:citable]},
    {"soul", :number, :agathos_daimon, nil, :line, [:citable]},
    {"commitment", :number, :ethos, nil, :row, [:citable]},
    {"web", :key, :seshat, nil, :row, [:citable]},
    {"doc", :key, :seshat, nil, :row, [:citable]},
    # Citable by apsu#70: a copy's number in her letters (kumbukumbu#173).
    {"letter", :number, :kumbukumbu, :row, :record, [:classifiable, :citable, :raw]},
    {"self_letter", :number, :kumbukumbu, :row, :record, [:classifiable, :citable]},
    # Citable by apsu#71: an outside message and a drafted reply, each by
    # its number in her correspondence and her replies (xenia#25).
    {"message", :number, :xenia, nil, nil, [:citable]},
    {"reply_draft", :number, :xenia, nil, nil, [:citable]},
    # C0's alone (kumbukumbu#128).
    {"scene", :day, :seshat, nil, :file, [:raw]},
    {"thread", :key, :seshat, nil, nil, [:raw]},
    {"memory", :path, :sima_qian, nil, :row, []}
  ]

  @rows for {kind, id, owner, label, c0, marks} <- @table,
            do: %{
              kind: kind,
              id: id,
              owner: owner,
              label: label,
              c0: c0,
              taggable: :taggable in marks,
              classifiable: :classifiable in marks,
              citable: :citable in marks,
              raw: :raw in marks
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

  @doc "The kinds C0 reads as raw, written at the time (janus#43, janus#123); every other is curated."
  @spec raw() :: [String.t()]
  def raw, do: for(%{raw: true, kind: k} <- @rows, do: k)

  @doc "The kinds C0's promotion takes as `how` (`c0/0`'s values; janus#123)."
  @spec c0(c0()) :: [String.t()]
  def c0(how), do: for(%{c0: ^how, kind: k} <- @rows, do: k)

  @doc "The kinds `owner` holds."
  @spec owned_by(atom()) :: [String.t()]
  def owned_by(owner), do: for(%{owner: ^owner, kind: k} <- @rows, do: k)
end
