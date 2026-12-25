defmodule Oneiroi.SimaQian.ContextFiles do
  @moduledoc "The raw, verified context texts carried beside the event lines (sima-qian#92)."

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.ContextAssembled
  alias Oneiroi.Kumbukumbu.Events.ToolCallsRecorded
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Repos.Local

  @event "Oneiroi.Kumbukumbu.Events.ContextAssembled"
  @calls "Oneiroi.Kumbukumbu.Events.ToolCallsRecorded"
  @fingerprints ~w(context withheld delegation_lease)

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

  # All file names come from validated SHA-256 digests.
  # sobelow_skip ["Traversal.FileModule"]
  def write(resident_id, dir, digests, present) do
    digests
    |> Enum.uniq()
    |> Enum.sort()
    |> Stream.chunk_every(100)
    |> Enum.reduce_while({:ok, {[], []}}, fn digests, {:ok, paths} ->
      texts = Kumbukumbu.context_texts_export(resident_id, digests)

      case write_batch(dir, digests, texts, present, paths) do
        {:ok, _paths} = next -> {:cont, next}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp write_batch(dir, digests, texts, present, paths) do
    Enum.reduce_while(digests, {:ok, paths}, fn digest, {:ok, paths} ->
      with {:ok, path} <- path(digest),
           {:stored, words} <- Kumbukumbu.context_texts_verify(texts, digest),
           {:ok, paths} <- place(dir, path, words, present[path], paths) do
        {:cont, {:ok, paths}}
      else
        {reading, nil} -> {:halt, failed(digest, reading)}
        :error -> {:halt, failed(digest, :invalid_digest)}
        :differs -> {:halt, failed(digest, :differs)}
      end
    end)
  end

  # The relative path comes from a validated SHA-256 digest.
  # sobelow_skip ["Traversal.FileModule"]
  defp place(dir, path, words, nil, {written, kept}) do
    file = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, words)
    {:ok, {[path | written], kept}}
  end

  defp place(_dir, path, words, blob, {written, kept}) do
    if blob == Local.sha(words), do: {:ok, {written, [path | kept]}}, else: :differs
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
