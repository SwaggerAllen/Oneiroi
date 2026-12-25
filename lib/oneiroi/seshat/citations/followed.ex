defmodule Oneiroi.Seshat.Citations.Followed do
  @moduledoc """
  The shape of a follow's answer (`Oneiroi.Seshat.Citations.Resolution`), for the
  resolvers of the targets apsu#70 added (a letter, a letter to her next
  self, a queue's task, step and question, a platform decision): a
  followed target's label, notices, where it opens and what it reads, or
  an unresolved one in the closed list's words (seshat#152).

  A record target has no pinned read, so its `content` is the record as
  following it reads it (seshat#168), where a document's is the pinned
  read's bytes.
  """

  alias Oneiroi.Seshat.Citations.Reasons

  @doc "A followed target."
  def ok(label, opens, notices \\ [], content \\ nil),
    do: {:ok, %{label: label, notices: notices, opens: opens, content: content}}

  @doc "An unresolved target, its reason's words with their facts."
  def reason(name, facts \\ []),
    do: {:unresolved, %{reason: name, words: Reasons.words(name, facts)}}

  @doc "A notice on a target that still resolves."
  def notice(name, facts \\ []), do: %{reason: name, words: Reasons.words(name, facts)}

  @doc "Where a target opens: its scope, kind and path, with whatever else applies."
  def opens(scope, kind, path, more \\ []) do
    more = Enum.reject(more, fn {_k, v} -> v in [nil, false] end)
    Map.merge(%{scope: scope, kind: kind, path: path}, Map.new(more))
  end

  @doc "A record's missing row, in the list's words kept by their words alone (seshat#152)."
  def missing(kind, ref),
    do:
      {:unresolved,
       %{reason: nil, words: Reasons.unnamed_words(:missing_row, kind: kind, ref: ref)}}

  @doc "An anchor on a target that defines none reads as an anchor not found (apsu#70)."
  def anchor_notices(%{anchor: anchor}) when is_binary(anchor), do: [notice(:anchor_not_found)]
  def anchor_notices(_c), do: []

  @doc "Whether the follow is a write's check, which reads and marks nothing (seshat#148)."
  def write?(opts), do: Keyword.get(opts, :write, false)

  @doc "A day as the list writes it."
  def day(%DateTime{} = at), do: at |> DateTime.to_date() |> Date.to_iso8601()
  def day(other), do: to_string(other)
end
