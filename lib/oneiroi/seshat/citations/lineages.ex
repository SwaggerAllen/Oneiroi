defmodule Oneiroi.Seshat.Citations.Lineages do
  @moduledoc """
  A resident's lineages (seshat#144), as one pure fold over her library
  stream: which lineage holds each path, which paths an archive left a
  tombstone file at, and the path history's rows each act makes. The
  aggregate (`Oneiroi.Seshat.Library`) keeps this fold as its state's
  `lineages` and asks it which lineage a write, an adoption, a move, a
  removal or an archive is of; `derive/2` runs the same fold over a
  stream already written, which is how the identity rebuild (seshat#149)
  reconstructs the lineages and the history of every document from
  before this build, from the moves, removes and archives the stream
  already holds.

  A lineage's id is minted from the scope's id and the registration's
  ordinal in its stream (`mint/2`): stable, never reused within the
  scope, and never derived from a path. An event from before this build
  carries no lineage, and the fold mints the same id for it that it
  would have been given, so the aggregate, the projector and the rebuild
  agree on every id without the rebuild writing a single event. A
  lineage is identified within its scope: a fork's copied stream keeps
  the ids, and the copy's lineages are still its own (seshat#144, copy).

  The acts and their rows, each `%{path, lineage, event, other_path,
  hash, why}`:

  - a write that registers (`written`), an adoption (`adopted`, or
    `imported` with an original's provenance, seshat#28): one opening
    row;
  - a move: `moved_out` at the old path and `moved_in` at the new, one
    lineage;
  - a removal: `removed`, the lineage ended;
  - an archive: `archived` at the old path, the lineage ended, and
    `archived_in` at `archive/<path>`, where its words now lie. The
    tombstone file left at the old path is no lineage: the path is free
    for a new document, which replaces the file and starts a new one.

  A write to a path its lineage holds already is a version, not an act
  of the path history, and makes no row.
  """

  @opening ~w(written adopted imported moved_in archived_in)
  @closing ~w(moved_out removed archived)

  defstruct scope: nil, registered: 0, live: %{}, tombstones: MapSet.new()

  @type t :: %__MODULE__{
          scope: String.t() | nil,
          registered: non_neg_integer(),
          live: %{String.t() => String.t()},
          tombstones: MapSet.t()
        }

  @type row :: %{
          path: String.t(),
          lineage: String.t(),
          event: String.t(),
          other_path: String.t() | nil,
          hash: String.t() | nil,
          why: String.t() | nil
        }

  @doc "The events that open an interval at a path."
  def opening, do: @opening

  @doc "The events that close one."
  def closing, do: @closing

  @doc """
  A lineage id: the scope's id and the registration's ordinal in its
  stream, hashed into a UUID (version 8, RFC 9562's custom form). The
  same two give the same id, so the fold and the rebuild agree.
  """
  @spec mint(String.t(), pos_integer()) :: String.t()
  def mint(scope, ordinal) when is_binary(scope) and is_integer(ordinal) do
    <<a::48, _v::4, b::12, _var::2, c::62, _rest::binary>> =
      :crypto.hash(:sha256, "seshat-lineage:#{scope}:#{ordinal}")

    {:ok, id} = Ecto.UUID.load(<<a::48, 8::4, b::12, 2::2, c::62>>)
    id
  end

  @doc "The lineage holding `path` now, or nil."
  @spec at(t(), String.t()) :: String.t() | nil
  def at(%__MODULE__{live: live}, path), do: Map.get(live, path)

  @doc "Whether an archive left its tombstone file at `path` and no document has been written there since."
  @spec tombstone?(t(), String.t()) :: boolean()
  def tombstone?(%__MODULE__{tombstones: t}, path), do: MapSet.member?(t, path)

  @doc """
  The lineage a write or an adoption at `path` would be of, and whether
  it registers a new one: `{lineage, true}` for a path no lineage holds.
  """
  @spec for_registration(t(), String.t(), String.t()) :: {String.t(), boolean()}
  def for_registration(%__MODULE__{} = f, scope, path) do
    case at(f, path) do
      nil -> {mint(scope || f.scope, f.registered + 1), true}
      lineage -> {lineage, false}
    end
  end

  @doc """
  One event folded: `{fold, rows}`. Every library event may be given;
  those that are no act of the path history fold to themselves and no
  row. An event's own `lineage` is taken when it has one; an event from
  before this build is given the id the fold mints.
  """
  @spec step(t(), struct()) :: {t(), [row()]}
  def step(%__MODULE__{} = f, %{__struct__: mod} = e) do
    case mod |> Module.split() |> List.last() do
      "DocumentWritten" -> register(f, e, "written")
      "DocumentAdopted" -> register(f, e, adopted(e))
      "DocumentMoved" -> moved(f, e)
      "DocumentRemoved" -> ended(f, e, e.path, "removed", nil, nil)
      "DocumentArchived" -> archived(f, e)
      _other -> {scoped(f, e), []}
    end
  end

  @doc """
  The derivation the identity rebuild runs (seshat#144, #149): the path
  history's rows and each path's lineage now, from a resident's library
  stream as recorded, each `%{stream_version, data}` (Commanded's
  recorded event), in order. Each row carries its event's version on the
  stream as `position`, the key the projector keeps, and its event's
  instant and actor.
  Pure: it reads and writes nothing.
  """
  @spec derive(String.t(), [map()]) :: %{rows: [map()], live: map(), fold: t()}
  def derive(resident_id, recorded) when is_list(recorded) do
    {fold, rows} =
      Enum.reduce(recorded, {%__MODULE__{scope: resident_id}, []}, fn r, {f, acc} ->
        {f, rows} = step(f, r.data)

        placed =
          Enum.map(
            rows,
            &Map.merge(&1, %{
              position: r.stream_version,
              at: r.data.at,
              actor_kind: actor_kind(Map.get(r.data, :actor))
            })
          )

        {f, acc ++ placed}
      end)

    %{rows: rows, live: fold.live, fold: fold}
  end

  # ---- the acts ----

  defp register(f, e, event) do
    f = scoped(f, e)

    case at(f, e.path) do
      nil ->
        lineage = Map.get(e, :lineage) || mint(f.scope, f.registered + 1)

        {%{
           f
           | registered: f.registered + 1,
             live: Map.put(f.live, e.path, lineage),
             tombstones: MapSet.delete(f.tombstones, e.path)
         }, [row(e.path, lineage, event, nil, e.hash, nil)]}

      _held ->
        {f, []}
    end
  end

  defp adopted(e), do: if(Map.get(e, :provenance), do: "imported", else: "adopted")

  defp moved(f, e) do
    f = scoped(f, e)

    case Map.get(e, :lineage) || at(f, e.from) do
      nil ->
        {f, []}

      lineage ->
        {%{
           f
           | live: f.live |> Map.delete(e.from) |> Map.put(e.to, lineage),
             tombstones: MapSet.delete(f.tombstones, e.to)
         },
         [
           row(e.from, lineage, "moved_out", e.to, nil, nil),
           row(e.to, lineage, "moved_in", e.from, e.hash, nil)
         ]}
    end
  end

  defp archived(f, e) do
    {f, closing} = ended(f, e, e.path, "archived", e.to, e.why)

    case closing do
      [%{lineage: lineage}] ->
        {%{
           f
           | live: Map.put(f.live, e.to, lineage),
             tombstones: MapSet.put(f.tombstones, e.path)
         },
         [
           %{hd(closing) | hash: e.tombstone_hash},
           row(e.to, lineage, "archived_in", e.path, e.archived_hash, e.why)
         ]}

      [] ->
        {f, []}
    end
  end

  defp ended(f, e, path, event, other, why) do
    f = scoped(f, e)

    case Map.get(e, :lineage) || at(f, path) do
      nil ->
        {f, []}

      lineage ->
        {%{f | live: Map.delete(f.live, path)}, [row(path, lineage, event, other, nil, why)]}
    end
  end

  defp row(path, lineage, event, other, hash, why),
    do: %{path: path, lineage: lineage, event: event, other_path: other, hash: hash, why: why}

  defp scoped(%__MODULE__{scope: nil} = f, %{id: id}) when is_binary(id), do: %{f | scope: id}
  defp scoped(f, _e), do: f

  defp actor_kind(%{kind: kind}) when is_atom(kind), do: Atom.to_string(kind)
  defp actor_kind(%{"kind" => kind}), do: to_string(kind)
  defp actor_kind(_none), do: nil
end
