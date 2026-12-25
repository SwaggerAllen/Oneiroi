defmodule Oneiroi.Seshat.Citations.Lineage do
  @moduledoc """
  What the labels pass reads of the library (kumbukumbu#101): a path's
  written versions, the citations a document's head makes as indexed,
  her classification of it, a journal row as written, and the citations
  in any text. Raw rows, as kept: the pass derives from them.
  """

  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Service
  alias Oneiroi.Seshat.Tables
  @doc "A path's written versions, newest first."
  def versions(resident_id, path),
    do:
      resident_id
      |> Scope.resident(fn -> Tables.versions(path) end)
      |> Enum.filter(&(&1.act == "written"))

  @doc "The citations a document's head makes, as the index keeps them: `%{slug, kind, ref}`."
  def references(resident_id, path),
    do:
      resident_id
      |> Scope.resident(fn -> Tables.references(path) end)
      |> Enum.map(&%{slug: &1.slug, kind: &1.kind, ref: &1.ref})

  @doc "Her classification of a document (seshat#102): `%{person, domain}`, domain nil for the common room; nil when none."
  def classification(resident_id, path) do
    case Scope.resident(resident_id, fn -> Tables.document(path) end) do
      %{classified_at: %DateTime{}} = d -> %{person: d.class_person, domain: d.class_domain}
      _none -> nil
    end
  end

  @doc "A journal row as written, its kept labels, or nil."
  def journal_row(resident_id, day, number),
    do:
      resident_id
      |> Scope.resident(fn -> Tables.journal_entries(day) end)
      |> Enum.find(&(&1.number == number))

  @doc "The citations in a text: `%{slug, kind, ref}`, each once."
  def citations_in(text) when is_binary(text),
    do:
      text
      |> Service.extract()
      |> Enum.map(&%{slug: &1.slug, kind: &1.kind, ref: Oneiroi.Ref.anchored(&1)})

  def citations_in(_none), do: []

  @doc "The path a document citation names."
  defdelegate path(kind, ref), to: Service, as: :document_path
end
