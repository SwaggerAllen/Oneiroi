defmodule Oneiroi.Seshat.Citations.Occurrences do
  @moduledoc """
  A citation's occurrence (seshat#143): one citing document's or
  record's use of a target under one as-written string, kept apart from
  the target it names. The grammar gives each distinct string once with
  its count (apsu#63); this names, for each, what is stored beside the
  string: the target's identity, the path a document's string names, its
  pin, anchor, server and count, and its binding (seshat#145), which the
  index or a house's commit fills when it extracts a new string, or the
  identity rebuild for one from before (seshat#149), and which is nil
  until then.

  The identity, by target: a record's id as its kind's id form names it;
  a transcript's session, or its session and turn; a house's or a
  succession's thread, its id; a pull request, its repository and number;
  code, its repository and path; an outside source, its key. A
  document's identity is its lineage (seshat#144), which only binding
  gives, so until then it is nil and its `path` says what the string
  names. The pin, the anchor and the spelling are never part of it.

  Also `cited_by_match/2`, what a target string is matched by in cited
  by: its identity, whatever spelling, pin or anchor each occurrence
  carries.
  """

  alias Oneiroi.Ref

  @doc """
  The stored fields of one occurrence, from the grammar's (`Ref.extract/3`):
  `target` the string as written, `slug` its scope as written without
  its server, `kind`, `ref`, `identity`, `path`, `pin`, `anchor`,
  `server`, `count` and `binding` (nil: `Binding` binds it).
  """
  @spec fields(map()) :: map()
  def fields(occ) do
    {identity, path} = identity(occ)

    %{
      target: occ.target,
      slug: occ.slug,
      kind: occ.kind,
      ref: occ.ref,
      identity: identity,
      path: path,
      pin: occ[:pin],
      anchor: occ[:anchor],
      server: occ[:server],
      count: occ[:count] || 1,
      binding: nil
    }
  end

  @doc "Whether an occurrence names a document (its identity a lineage, bound later), rather than a record, a thread or code."
  @spec document?(map()) :: boolean()
  def document?(%{form: form, kind: "doc"}) when form in [:house, :succession], do: true
  # Her own thread's reply is a record of her scope (seshat#171); her
  # thread whole stays a document.
  def document?(%{form: :resident, kind: "thread", ref: ref}), do: not String.contains?(ref, "/")
  def document?(%{form: :resident, kind: kind}), do: kind not in ["transcript" | records()]
  def document?(_occ), do: false

  defp identity(occ) do
    if document?(occ), do: {nil, occ[:identity]}, else: {record_identity(occ), nil}
  end

  # An outside source's key without its anchor (seshat#151's target).
  defp record_identity(%{form: :resident, kind: kind, ref: ref}) when kind in ["web", "doc"],
    do: ref |> String.split("#") |> hd()

  defp record_identity(occ), do: occ[:identity]

  defp records, do: Ref.record_kinds()

  @doc """
  What cited-by matches a target's occurrences by: `{:document, slug,
  path, lineage}` (bound to the lineage, or not yet bound and naming its
  path), `{:document_thread, slug, path, lineage, id}` (her own thread
  whole as that document, and each of its replies, seshat#171),
  `{:session, slug, session}` (the session whole and each of its
  turns), `{:task, slug, number}` (the task and each of its steps and
  questions, seshat#168), `{:thread, slug, id}` (the thread and each of
  its replies, seshat#171), `{:identity, slug, kind, identity}`; nil when the target has no
  identity to match (the caller falls back to its string). `lineage` is
  the lineage the caller found at the path, or nil.
  """
  @spec cited_by_match(map(), String.t() | nil) :: tuple() | nil
  def cited_by_match(occ, lineage \\ nil) do
    {identity, path} = identity(occ)

    cond do
      document?(occ) and is_binary(path) ->
        by_document(occ, path, lineage)

      occ.kind == "transcript" and is_binary(identity) and not String.contains?(identity, "/") ->
        {:session, occ.slug, identity}

      is_binary(identity) ->
        by_identity(occ, identity)

      true ->
        nil
    end
  end

  # Her own thread whole: the document's citers, and each cited reply
  # of it apart (seshat#171).
  defp by_document(%{kind: "thread"} = occ, path, lineage),
    do:
      {:document_thread, occ.slug, path, lineage,
       occ.ref |> String.split("#") |> hd() |> Path.rootname(".md")}

  defp by_document(occ, path, lineage), do: {:document, occ.slug, path, lineage}

  # A task: its own citers, and each cited step and question of it
  # apart, as a session's turns (seshat#168).
  defp by_identity(%{kind: "task"} = occ, identity), do: {:task, occ.slug, identity}

  # A thread: its own citers, and each cited reply of it apart
  # (seshat#171).
  defp by_identity(%{kind: "thread"} = occ, identity) do
    if String.contains?(identity, "/"),
      do: {:identity, occ.slug, "thread", identity},
      else: {:thread, occ.slug, identity}
  end

  defp by_identity(occ, identity), do: {:identity, occ.slug, occ.kind, identity}

  @doc "A session's turn an occurrence names (`<session>/<turn>`'s turn), or nil for the session whole or any other target."
  @spec turn(map()) :: String.t() | nil
  def turn(%{kind: "transcript", identity: identity}) when is_binary(identity) do
    case String.split(identity, "/", parts: 2) do
      [_session, turn] -> turn
      _whole -> nil
    end
  end

  def turn(_row), do: nil

  @doc "The step or question of a task an occurrence names, for a task's cited-by (seshat#168), or nil for the task itself or any other target."
  @spec part(map()) :: String.t() | nil
  def part(%{kind: kind, identity: identity})
      when kind in ["step", "question"] and is_binary(identity),
      do: "#{kind}/#{identity}"

  def part(%{kind: "thread", identity: identity}) when is_binary(identity) do
    case String.split(identity, "/") do
      [_thread, n] -> "reply #{n}"
      _whole -> nil
    end
  end

  def part(_row), do: nil
end
