defmodule Oneiroi.Kumbukumbu.ContextRecord do
  @moduledoc """
  The turn-context wire format (kumbukumbu#174, #177). A v1 record
  retains its inline texts only in memory, so its projection and export
  can keep them under their actual hashes.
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

  def strip(fields), do: Map.drop(fields, [:text, :reason, "text", "reason"])

  def texts(injections) do
    injections
    |> Enum.flat_map(fn injection -> [field(injection, :text), field(injection, :reason)] end)
    |> Enum.filter(&is_binary/1)
    |> Map.new(&{hash(&1), &1})
  end
end
