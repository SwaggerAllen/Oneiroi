defmodule Oneiroi.SimaQian.Offline do
  @moduledoc """
  Her citations resolved offline, from her export alone (sima-qian#88):
  `records/citations.json` (her name, her kinds, her path history with
  its lineage ids, her bindings and her rewrite maps) and the sessions
  her lines carry (`records/events/`). Nothing is fetched and no store
  is read.

  Her own citations resolve as on the platform: a document through its
  lineage, followed through moves to where it is now, a pinned one by
  the lineage its occurrence was bound to, a removed one as removed, an
  archived one to the archive; a string a rewrite map changed is read
  through the map; a transcript when the export carries its session; a
  record of hers as hers (its lines travel; offline its number is not
  checked). Every other scope (a house, a housemate, a succession's
  workspace) is "unreachable scope", and never resolved against the
  `household/` copy her records carry (#53); another server is
  "unreachable server"; code is "unreachable repository".
  """

  alias Oneiroi.Ref

  @opening ~w(written adopted imported moved_in archived_in)

  @doc "Her export read once: `{:ok, loaded}`, or `:none` for an export without `records/citations.json`."
  @spec load(Path.t()) :: {:ok, map()} | :none
  # The directory is an export the caller names on its own disk.
  # sobelow_skip ["Traversal.FileModule"]
  def load(dir) do
    path = Path.join([dir, "records", "citations.json"])

    with true <- File.regular?(path),
         {:ok, %{} = identity} <- Jason.decode(File.read!(path)) do
      {:ok, %{identity: identity, sessions: sessions(dir)}}
    else
      _none -> :none
    end
  end

  @doc """
  One citation resolved offline: `{:ok, %{kind, path, lineage}}` for a
  document (`archived: true` when it lies in the archive), `{:ok, %{kind,
  session}}` for a transcript, `{:ok, %{kind, ref}}` for a record; or
  `{:unresolved, reason}`, the reason one of seshat#152's.
  """
  @spec resolve(map(), String.t()) :: {:ok, map()} | {:unresolved, atom()}
  def resolve(%{identity: identity} = loaded, citation) when is_binary(citation) do
    trimmed = String.trim(citation)
    table = Ref.pattern(identity["kinds"] || [])

    case Enum.find(Ref.extract(trimmed, table), &(&1.target == trimmed)) do
      nil -> {:unresolved, :malformed_pin}
      occ -> through_maps(loaded, occ, 0)
    end
  end

  # A string a rewrite map changed is read through the map, once.
  defp through_maps(loaded, occ, depth) do
    case Enum.find(loaded.identity["rewrite_maps"] || [], &(&1["old"] == occ.string)) do
      %{"new" => new} when depth == 0 -> resolve_new(loaded, new)
      _none -> scoped(loaded, occ)
    end
  end

  defp resolve_new(loaded, new) do
    table = Ref.pattern(loaded.identity["kinds"] || [])

    case Enum.find(Ref.extract(new, table), &(&1.target == new)) do
      nil -> {:unresolved, :malformed_pin}
      occ -> through_maps(loaded, occ, 1)
    end
  end

  defp scoped(loaded, occ) do
    me = loaded.identity

    cond do
      occ.form == :code -> {:unresolved, :unreachable_repository}
      occ.form != :resident -> {:unresolved, :unreachable_scope}
      is_binary(occ.server) and occ.server != me["server"] -> {:unresolved, :unreachable_server}
      occ.slug != me["slug"] -> {:unresolved, :unreachable_scope}
      true -> own(loaded, occ)
    end
  end

  defp own(loaded, %{kind: "transcript"} = occ) do
    session = occ.ref |> String.split("/") |> Enum.drop(-1) |> Enum.join("/")

    if MapSet.member?(loaded.sessions, session),
      do: {:ok, %{kind: "transcript", session: session}},
      else: {:unresolved, :turn_not_found}
  end

  defp own(loaded, %{kind: kind} = occ) do
    if kind in Ref.record_kinds(),
      do: {:ok, %{kind: kind, ref: occ.ref}},
      else: document(loaded, occ)
  end

  # A document through its lineage (seshat#144, #146): a pinned one by
  # the lineage its occurrence was bound to, else the lineage holding its
  # path now; followed to where that lineage is now.
  defp document(%{identity: me}, occ) do
    history = me["path_history"] || []
    path = Ref.document_path(occ.kind, occ.ref |> String.split("#") |> hd())

    lineage =
      if occ.pin,
        do: bound(me, occ.string) || holding(history, path),
        else: holding(history, path)

    case lineage && now(history, lineage) do
      nil ->
        {:unresolved, :no_document_holds}

      %{"event" => "removed"} ->
        {:unresolved, :removed}

      %{"event" => "archived_in", "path" => at} ->
        {:ok, %{kind: occ.kind, path: at, lineage: lineage, archived: true}}

      %{"path" => at} ->
        {:ok, %{kind: occ.kind, path: at, lineage: lineage}}
    end
  end

  # The lineage an occurrence of this string was bound to (#145).
  defp bound(me, string) do
    Enum.find_value((me["bindings"] || []) ++ (me["record_bindings"] || []), fn b ->
      if b["target"] == string and b["binding"] not in [nil, "unbound", "ambiguous"],
        do: b["binding"]
    end)
  end

  # The lineage holding a path now: its last act there, if it opened one,
  # or the lineage a removal there ended (followed as removed, #145).
  defp holding(history, path) do
    case history |> Enum.filter(&(&1["path"] == path)) |> List.last() do
      %{"event" => event, "lineage" => lineage}
      when (event in @opening and event != "archived_in") or event == "removed" ->
        lineage

      _free ->
        nil
    end
  end

  # Where a lineage is now: its last act.
  defp now(history, lineage) do
    case history |> Enum.filter(&(&1["lineage"] == lineage)) |> List.last() do
      %{"event" => event} = row when event in @opening or event == "removed" -> row
      _gone -> nil
    end
  end

  # The sessions her lines carry: every `conversation-<key>` stream.
  # sobelow_skip ["Traversal.FileModule"]
  defp sessions(dir) do
    [dir, "records", "events", "*.jsonl"]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.flat_map(fn file -> file |> File.read!() |> String.split("\n", trim: true) end)
    |> Enum.flat_map(fn line ->
      case Jason.decode(line) do
        {:ok, %{"stream" => "conversation-" <> key}} -> [key]
        _other -> []
      end
    end)
    |> MapSet.new()
  end
end
