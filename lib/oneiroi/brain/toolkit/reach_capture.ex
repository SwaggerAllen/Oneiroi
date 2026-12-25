defmodule Oneiroi.Brain.Toolkit.ReachCapture do
  @moduledoc "Captures what a memory tool delivered from its structured answer in the running turn."

  alias Oneiroi.Ref
  alias Oneiroi.Seshat

  @key {__MODULE__, :answer}
  @tools ~w(bookmark_open bookmark_list transcript_search transcript_read library_search library_read library_cited_by writing_get memory_traverse)

  @doc "The named reach tools with an answer manifest contract."
  def tools, do: @tools

  @doc "The per-tool manifest proof carried by the build's real-tool boundary fixture."
  def coverage, do: Map.new(@tools, &{&1, true})

  @doc "Records a tool's structured delivery, leaving its ordinary answer unchanged."
  def answer(text, records) do
    if Process.get(@key) == :capturing do
      Process.put(@key, {:answer, Enum.reject(records, &is_nil/1)})
    end

    text
  end

  @doc "Renders answer fragments with record identities tied to their source positions."
  def fragments(parts) do
    {text, {_end, spans}} =
      Enum.map_reduce(parts, {0, []}, fn {text, identity, records}, {start, spans} ->
        spans =
          if records == [],
            do: spans,
            else: [{start, start + String.length(identity), records} | spans]

        {text, {start + String.length(text), spans}}
      end)

    if Process.get(@key) == :capturing do
      Process.put(@key, {:fragments, Enum.reverse(spans)})
    end

    IO.iodata_to_binary(text)
  end

  @doc "Limits captured identities to those delivered by the generic answer pager."
  def page(%{start: start, length: length, text: text}) do
    case Process.get(@key) do
      {:fragments, spans} ->
        records =
          for {first, last, records} <- spans,
              first >= start and last <= start + length,
              record <- records,
              do: record

        Process.put(@key, {:answer, records})

      {:answer, _records} when length == 0 ->
        Process.put(@key, {:answer, []})

      _not_captured ->
        :ok
    end

    text
  end

  @doc "Associates captured delivery with the canonical reach action."
  def capture(name, run) when name in @tools do
    previous = Process.put(@key, :capturing)

    try do
      result = run.()

      reach =
        case Process.get(@key) do
          {:answer, records} -> delivered(name, records)
          {:fragments, spans} -> delivered(name, Enum.flat_map(spans, &elem(&1, 2)))
          :capturing -> %{tool: name, manifest: nil, records: []}
        end

      {result, reach}
    after
      if is_nil(previous), do: Process.delete(@key), else: Process.put(@key, previous)
    end
  end

  def capture("memory_report", run) do
    previous = Process.put(@key, :filing)

    try do
      result = run.()

      case Process.get(@key) do
        {:filing, number} -> {result, %{filing_number: number}}
        _unset -> {result, nil}
      end
    after
      if is_nil(previous), do: Process.delete(@key), else: Process.put(@key, previous)
    end
  end

  def capture(_name, run), do: {run.(), nil}

  def report(record, _, []), do: record
  def report(record, target, reports), do: Map.put(record, :delivery, {target, reports})

  def split(nil), do: {%{}, nil}
  def split(action), do: Map.pop(action, :deliveries, %{})

  def attribute(uses, deliveries) do
    Enum.map(uses, fn use ->
      if use.stage == "returned" and Map.has_key?(deliveries, use.target),
        do: Map.put(use, :reports, deliveries[use.target]),
        else: use
    end)
  end

  defp delivered(name, records) do
    records = Enum.reject(records, &is_nil/1)

    deliveries =
      for %{delivery: {target, reports}} <- records, reduce: %{} do
        acc -> Map.update(acc, target, reports, &Enum.uniq(&1 ++ reports))
      end

    records = Enum.map(records, &Map.delete(&1, :delivery))

    records =
      if name in ~w(library_search library_cited_by),
        do: unique_targets(records),
        else: records

    %{
      tool: name,
      manifest: Enum.map(records, &Map.take(&1, [:target, :kind])),
      records: records
    }
    |> then(fn action ->
      if deliveries == %{}, do: action, else: Map.put(action, :deliveries, deliveries)
    end)
  end

  @doc "Associates a successful not-found filing with the running turn."
  def filing(number) do
    if Process.get(@key) == :filing, do: Process.put(@key, {:filing, number})
    :ok
  end

  defp unique_targets(records) do
    resolving = Map.new(Enum.filter(records, & &1.resolves), &{&1.target, &1})

    records
    |> Enum.uniq_by(& &1.target)
    |> Enum.map(&Map.get(resolving, &1.target, &1))
  end

  def record(kind, id, options \\ []) do
    %{
      target: Ref.target(kind, id),
      kind: kind,
      version: if(options[:pinned], do: "pinned", else: "current"),
      grain: options[:grain],
      resolves: Keyword.get(options, :resolves, true)
    }
  end

  def transcript(key, ref) when is_binary(ref) and ref != "",
    do: record("transcript", "#{key}/#{ref}")

  def transcript(key, _ref), do: record("transcript", key, grain: "session")

  def document(path, options \\ []) do
    case Seshat.kind_of(path) do
      %{kind: kind, folder: folder} ->
        ref = if folder, do: String.replace_prefix(path, folder <> "/", ""), else: path
        record(kind, if(Seshat.kind_text?(ref), do: Path.rootname(ref), else: ref), options)

      _other ->
        nil
    end
  end

  def citation(citation, slug, options \\ []) do
    case Ref.split(citation) do
      {:ok, ^slug, target} -> local(target, options)
      _other -> nil
    end
  end

  def local(target, options \\ []) when is_binary(target) do
    case String.split(target, "/", parts: 2) do
      [kind, id] ->
        ref = id |> String.split("@", parts: 2) |> hd()
        ref = if kind == "transcript", do: String.replace(ref, "#", "/"), else: ref
        record(kind, ref, options)

      _other ->
        nil
    end
  end
end
