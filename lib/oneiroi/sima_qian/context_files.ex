defmodule Oneiroi.SimaQian.ContextFiles do
  @moduledoc "The raw, verified context texts carried beside the event lines (sima-qian#92)."

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.ContextAssembled
  alias Oneiroi.Kumbukumbu.Events.ToolCallsRecorded
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Error

  @event "Oneiroi.Kumbukumbu.Events.ContextAssembled"
  @calls "Oneiroi.Kumbukumbu.Events.ToolCallsRecorded"
  @fingerprints ~w(context withheld delegation_lease)
  # How many texts one read of the store asks for.
  @batch 100

  def references(%ContextAssembled{injections: injections}), do: references(injections)

  # A turn's call records name their texts by digest (kumbukumbu#257):
  # they travel with the export as the context's texts do.
  def references(%ToolCallsRecorded{calls: calls}), do: call_digests(calls)

  def references(%{"type" => @calls, "data" => %{"calls" => calls}}), do: call_digests(calls)

  def references(%{
        "type" => @event,
        "version" => version,
        "data" => %{"injections" => injections}
      })
      when version in [2, 3, 4],
      do: references(injections)

  def references(injections) when is_list(injections) do
    injections
    |> Enum.flat_map(fn fields ->
      row = Kumbukumbu.context_record_upcast(fields)
      digest = Kumbukumbu.context_record_field(row, :digest)

      section =
        cond do
          Kumbukumbu.context_record_field(row, :verified_only) -> nil
          Kumbukumbu.context_record_field(row, :label) in @fingerprints -> nil
          true -> Kumbukumbu.context_record_field(row, :legacy_text_digest) || digest
        end

      # A retrieval run kept by reference names its body and its
      # paragraphs' words (kumbukumbu#250).
      run =
        Kumbukumbu.context_record_run_digests(
          Kumbukumbu.context_record_field(row, :retrieval_run)
        )

      [section, Kumbukumbu.context_record_field(row, :reason_digest) | run]
    end)
    |> Enum.reject(&is_nil/1)
  end

  def references(_event), do: []

  defp call_digests(calls) when is_list(calls) do
    calls
    |> Enum.flat_map(fn call ->
      get = &(Map.get(call, &1) || Map.get(call, Atom.to_string(&1)))
      emitted = get.(:emitted) || %{}
      e = &(Map.get(emitted, &1) || Map.get(emitted, Atom.to_string(&1)))

      [get.(:received), get.(:result), get.(:shown_back), get.(:schema), e.(:joined), e.(:raw)] ++
        List.wrap(e.(:pieces))
    end)
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
  end

  defp call_digests(_calls), do: []

  def legacy?(%ContextAssembled{injections: injections}) do
    Enum.any?(injections, &is_nil(Kumbukumbu.context_record_field(&1, :cites)))
  end

  def legacy?(_event), do: false

  def strip(%ContextAssembled{} = event),
    do: %{event | injections: Enum.map(event.injections, &Kumbukumbu.context_record_strip/1)}

  def strip(event), do: event

  @doc """
  Writes under `dir` the file of each digest in `digests` that
  `present` (the repository's paths, `path => blob`) lacks, and names
  the rest as kept (sima-qian#92, #99): `{:ok, {written, kept}}`. A
  file the repository holds is kept by its path alone, its text never
  read: a night reads the store for the texts first cited since, a
  batch of `@batch` at a time, never for every text of the history.
  """
  # All file names come from validated SHA-256 digests.
  # sobelow_skip ["Traversal.FileModule"]
  def write(resident_id, dir, digests, present) do
    with {:ok, {wanted, kept}} <- partition(digests, present) do
      wanted
      |> Stream.chunk_every(@batch)
      |> Enum.reduce_while({:ok, {[], kept}}, &export_batch(resident_id, dir, &1, &2))
    end
  end

  @doc """
  Which of `digests` a run writes and which files `present` holds
  (sima-qian#99, #102), without writing any: `{:ok, {wanted, kept}}`, the
  digests in order and the paths kept.
  """
  def wanted(digests, present), do: partition(digests, present)

  defp export_batch(resident_id, dir, digests, {:ok, paths}) do
    texts = Kumbukumbu.context_texts_export(resident_id, digests)

    case write_batch(dir, digests, texts, paths) do
      {:ok, _paths} = next -> {:cont, next}
      {:error, _reason} = error -> {:halt, error}
    end
  end

  # The digests to write, in order, and the paths the repository keeps.
  defp partition(digests, present) do
    digests
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.reduce_while({:ok, {[], []}}, fn digest, {:ok, {wanted, kept}} ->
      case path(digest) do
        {:ok, path} when is_map_key(present, path) -> {:cont, {:ok, {wanted, [path | kept]}}}
        {:ok, _path} -> {:cont, {:ok, {[digest | wanted], kept}}}
        :error -> {:halt, failed(digest, :invalid_digest)}
      end
    end)
    |> case do
      {:ok, {wanted, kept}} -> {:ok, {Enum.reverse(wanted), kept}}
      failed -> failed
    end
  end

  defp write_batch(dir, digests, texts, paths) do
    Enum.reduce_while(digests, {:ok, paths}, fn digest, {:ok, paths} ->
      {:ok, path} = path(digest)

      case Kumbukumbu.context_texts_verify(texts, digest) do
        {:stored, words} -> {:cont, {:ok, place(dir, path, words, paths)}}
        {reading, _none} -> {:halt, failed(digest, reading)}
      end
    end)
  end

  # The relative path comes from a validated SHA-256 digest.
  # sobelow_skip ["Traversal.FileModule"]
  defp place(dir, path, words, {written, kept}) do
    file = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, words)
    {[path | written], kept}
  end

  def restore(resident_id, dir, lines) do
    digests = lines |> Enum.flat_map(&references/1) |> Enum.uniq()
    restore_digests(resident_id, dir, digests)
  end

  defp restore_digests(_resident_id, _dir, []), do: :ok

  defp restore_digests(resident_id, dir, digests) do
    receipt =
      Repo.transact(fn ->
        Scope.resident(resident_id, fn -> restore_texts(resident_id, dir, digests) end)
      end)

    case receipt do
      {:ok, :stored} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp restore_texts(resident_id, dir, digests) do
    at = Clock.now()

    digests
    |> Stream.chunk_every(100)
    |> Enum.reduce_while({:ok, :stored}, fn digests, ok ->
      case read_batch(dir, digests) do
        {:ok, texts} ->
          :ok = Kumbukumbu.context_texts_insert(Repo, resident_id, texts, at)
          {:cont, ok}

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read_batch(dir, digests) do
    Enum.reduce_while(digests, {:ok, %{}}, fn digest, {:ok, texts} ->
      with {:ok, path} <- path(digest),
           {:ok, text} <- File.read(Path.join(dir, path)),
           ^digest <- Kumbukumbu.context_record_hash(text) do
        {:cont, {:ok, Map.put(texts, digest, text)}}
      else
        :error -> {:halt, failed(digest, :invalid_digest)}
        {:error, why} -> {:halt, failed(digest, why)}
        _other_hash -> {:halt, failed(digest, :differs)}
      end
    end)
  end

  defp path(digest) do
    if is_binary(digest) and Regex.match?(~r/\A[0-9a-f]{64}\z/, digest),
      do: {:ok, "records/context/#{digest}.txt"},
      else: :error
  end

  defp failed(digest, reason),
    do:
      {:error,
       Error.new(:sima_qian_context_text_invalid, :sima_qian_context_files_check,
         digest: digest,
         reason: reason
       )}
end
