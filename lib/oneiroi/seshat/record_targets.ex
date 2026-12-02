defmodule Oneiroi.Seshat.RecordTargets do
  @moduledoc """
  Memory's records port, answered here (kumbukumbu#127): whether a row
  a tag or a revision targets exists, for the taggable kinds memory does
  not own. The library already resolves each of them for a citation, so
  it answers the same way: a document by its path, a journal day or row
  by `<day>` or `<day>/<n>`, and the other systems' rows as a citation
  of them resolves (`Oneiroi.Seshat.Citations`).
  """

  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Store

  @doc "`:ok` when the row exists for the resident, `:absent` when it does not."
  @spec exists(String.t(), String.t(), String.t()) :: :ok | :absent
  def exists(resident_id, "document", path) do
    case Scope.resident(resident_id, fn -> Store.document(path) end) do
      %{missing_at: nil} -> :ok
      _absent -> :absent
    end
  end

  def exists(resident_id, "journal", ref) do
    entries = fn day -> Scope.resident(resident_id, fn -> Store.journal_entries(day) end) end

    case String.split(ref, "/") do
      [day] ->
        if entries.(day) != [], do: :ok, else: :absent

      [day, n] ->
        with {number, ""} <- Integer.parse(n),
             %{} <- Enum.find(entries.(day), &(&1.number == number)) do
          :ok
        else
          _absent -> :absent
        end

      _other ->
        :absent
    end
  end

  def exists(resident_id, kind, id) do
    if Citations.resolves?(resident_id, kind, id), do: :ok, else: :absent
  end
end
