defmodule Oneiroi.Kumbukumbu.ConversationStore.ContextRecord do
  @moduledoc """
  The turn-context wire format (kumbukumbu#174, #177). A v1 record
  retains its inline texts only in memory, so its projection and export
  can keep them under their actual hashes.

  A turn's retrieval run is kept the same way (kumbukumbu#250): its body,
  each paragraph's words named by their digest, is one stored text under
  its own digest, and the index's entry carries only the reference, the
  body's digest and the paragraph digests it names. A record from before
  carries its run inline, words and all, and still reads as it was.
  """

  @fields ~w(label tokens chars digest reason_digest cites refs seeds retrieval_run)a

  def hash(text) when is_binary(text),
    do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)

  def hash(nil), do: nil

  def field(fields, key),
    do: Map.get_lazy(fields, key, fn -> Map.get(fields, Atom.to_string(key)) end)

  def injection(fields) do
    text = section_text(field(fields, :label), field(fields, :text))
    reason = field(fields, :reason)
    digest = field(fields, :digest) || hash(text || "")
    cites = field(fields, :cites) || []

    fields
    |> Map.take(@fields)
    |> Map.merge(%{
      tokens: field(fields, :tokens) || 0,
      chars: field(fields, :chars) || String.length(text || ""),
      digest: digest,
      reason_digest: hash(reason),
      cites: if(cites == [], do: [cite(digest)], else: cites),
      text: text,
      reason: reason
    })
    |> put_run(field(fields, :retrieval_run))
  end

  # The run's body and its paragraphs' words ride to the append beside
  # the section's own (`run_texts`, stripped with them); the entry keeps
  # the reference alone (kumbukumbu#250).
  defp put_run(injection, nil), do: Map.delete(injection, :retrieval_run)

  defp put_run(injection, run) do
    {reference, texts} = stored_run(run)
    injection |> Map.put(:retrieval_run, reference) |> Map.put(:run_texts, texts)
  end

  @doc """
  A retrieval run as the record keeps it (kumbukumbu#250): the reference,
  `%{digest, texts}`, and the texts to store, the body under its digest
  and each paragraph's words under theirs. A reference is kept as it is.
  """
  def stored_run(run) when is_map(run) do
    if reference?(run) do
      {run, %{}}
    else
      {paragraphs, texts} =
        run |> field(:paragraphs) |> List.wrap() |> Enum.map_reduce(%{}, &paragraph/2)

      body = run |> Map.drop([:paragraphs, "paragraphs"]) |> Map.put(:paragraphs, paragraphs)
      words = Jason.encode!(body)
      digest = hash(words)

      {%{digest: digest, texts: texts |> Map.keys() |> Enum.sort()},
       Map.put(texts, digest, words)}
    end
  end

  defp paragraph(p, texts) do
    named = Map.drop(p, [:text, "text"])

    case field(p, :text) do
      words when is_binary(words) ->
        digest = hash(words)
        {Map.put(named, :digest, digest), Map.put(texts, digest, words)}

      _none ->
        {named, texts}
    end
  end

  @doc "Whether a recorded run is a reference rather than an inline run from before kumbukumbu#250."
  def reference?(run) when is_map(run),
    do: is_binary(field(run, :digest)) and is_nil(field(run, :query_count))

  def reference?(_run), do: false

  @doc "The stored texts a recorded run names: its body first, then its paragraphs' words."
  def run_digests(run) do
    if reference?(run), do: [field(run, :digest) | field(run, :texts) || []], else: []
  end

  # A reason-only entry has no section words. The two diagnostic
  # fingerprints and the coder lease retain their original textless shape.
  defp section_text(label, _text) when label in ["withheld", "context", "delegation_lease"],
    do: nil

  defp section_text(_label, text), do: text || ""

  def cite(digest), do: "sha256:" <> digest

  def upcast(fields) do
    if is_nil(field(fields, :cites)) and field(fields, :legacy) != true do
      text = field(fields, :text)
      digest = field(fields, :digest) || hash(text)

      fields
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.merge(%{
        "digest" => digest,
        "reason_digest" => hash(field(fields, :reason)),
        "cites" => if(digest, do: [cite(digest)], else: []),
        "legacy" => true,
        "verified_only" => is_nil(text),
        "legacy_text_digest" => if(is_binary(text) and digest != hash(text), do: hash(text))
      })
    else
      fields
    end
  end

  def strip(fields),
    do: Map.drop(fields, [:text, :reason, :run_texts, "text", "reason", "run_texts"])

  def texts(injections) do
    words =
      injections
      |> Enum.flat_map(fn injection -> [field(injection, :text), field(injection, :reason)] end)
      |> Enum.filter(&is_binary/1)
      |> Map.new(&{hash(&1), &1})

    Enum.reduce(injections, words, &Map.merge(&2, field(&1, :run_texts) || %{}))
  end
end
