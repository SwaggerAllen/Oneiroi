defmodule Oneiroi.Brain.ReachCapture do
  @moduledoc "Captures what a memory tool delivered from its structured answer in the running turn."

  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Kinds

  @key {__MODULE__, :answer}
  @tools ~w(bookmark_open bookmark_list transcript_search transcript_read library_search library_read library_cited_by writing_get memory_traverse)

  @doc "The named reach tools with an answer manifest contract."
  def tools, do: @tools

  @doc "Records a tool's structured delivery, leaving its ordinary answer unchanged."
  def answer(text, records) do
    if Process.get(@key) == :capturing or is_list(Process.get(@key)) do
      Process.put(@key, (records || []) |> Enum.reject(&is_nil/1) |> Enum.uniq_by(& &1.target))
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
          records when is_list(records) ->
            %{
              tool: name,
              manifest: Enum.map(records, &Map.take(&1, [:target, :kind])),
              records: records
            }

          :capturing ->
            %{tool: name, manifest: nil, records: []}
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

  @doc "Associates a successful not-found filing with the running turn."
  def filing(number) do
    if Process.get(@key) == :filing, do: Process.put(@key, {:filing, number})
    :ok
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
    case Kinds.kind_of(path) do
      %{kind: kind, folder: folder} ->
        ref = if folder, do: String.replace_prefix(path, folder <> "/", ""), else: path
        record(kind, if(Kinds.text?(ref), do: Path.rootname(ref), else: ref), options)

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
