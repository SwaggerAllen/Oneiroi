defmodule Oneiroi.Seshat.AtWrite do
  @moduledoc """
  A citation must resolve for its writer when it is written (seshat
  #148). Every write the platform accepts from a resident or her witness
  (a document, a journal row, a scene, a bookmark, a letter, a queue
  note or result, a thread post) passes `check/3` with its words and,
  for a document, the version before: each citation new in the write is
  followed for its writer (`Oneiroi.Seshat.Resolution`, `write: true`),
  and if any does not resolve the write is refused, naming each failing
  citation with its reason (seshat#152), and nothing is written. What
  the writer may not know is said as the reader is told it (#147). A
  short form she typed is stored canonical, and the answer lists each
  rewrite (`rewrites`).

  Carried strings are untouched (#149): an occurrence already in the
  version before keeps its string, binding and state, and is never the
  write's refusal. A conversation turn's words are already said (`spoken/2`):
  never refused, nothing respelled, each citation that does not resolve
  answered back to the speaker.

  The order is fixed (#149): the refusal and the canonical store are
  switched on only once the identity rebuild has bound every scope and
  the migration has run (`enforced?/0`, the rebuild's mark and the
  migration's, `Oneiroi.Seshat.MigrationMark`). Before that, a write
  passes as it was written. The platform's own writes (its letters, the
  migration) are not a writer's, and pass.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Canonical
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.MigrationMark
  alias Oneiroi.Seshat.RebuildMark
  alias Oneiroi.Seshat.Resolution

  @type failure :: %{citation: String.t(), reason: atom() | nil, words: String.t()}
  @type passed :: %{text: String.t(), rewrites: [%{from: String.t(), to: String.t()}]}

  @doc "Whether the refusal and the canonical store are on: the rebuild has bound every scope and the migration has run (seshat#149's order)."
  @spec enforced?() :: boolean()
  def enforced?, do: RebuildMark.done?(:platform) and MigrationMark.done?(:platform)

  @doc """
  A write's words checked for `writer` (a resident's or a witness's
  actor, or a resident map): `{:ok, %{text, rewrites}}`, the text as it
  is to be stored; `{:error, %Error{kind: :seshat_citation_refused}}`
  naming each failing citation (`details[:failures]`, each `%{citation,
  reason, words}`). `previous:` the words of the version before (a
  document's), whose strings are carried.
  """
  @spec check(Actor.t() | map(), String.t(), keyword()) :: {:ok, passed()} | {:error, Error.t()}
  def check(writer, text, opts \\ [])

  def check(writer, text, opts) when is_binary(text) do
    if enforced?() and writer?(writer),
      do: checked(writer, text, opts),
      else: {:ok, %{text: text, rewrites: []}}
  end

  def check(_writer, text, _opts), do: {:ok, %{text: text, rewrites: []}}

  @doc """
  A write of several fields (a scene's title and summary, a journal
  row's text and summary): each named field that is a string is checked
  as `check/3` checks words, and the write is refused if any field's
  citations are. Answers the fields as they are to be stored, and every
  rewrite across them.
  """
  @spec check_fields(Actor.t() | map(), map(), [term()]) ::
          {:ok, map(), [%{from: String.t(), to: String.t()}]} | {:error, Error.t()}
  def check_fields(writer, fields, keys) when is_map(fields) do
    {checked, rewrites, failures} =
      Enum.reduce(keys, {fields, [], []}, &check_field(writer, &1, &2))

    case failures do
      [] -> {:ok, checked, Enum.uniq(rewrites)}
      failures -> {:error, refused(failures)}
    end
  end

  defp check_field(writer, key, {fields, rewrites, failures}) do
    with text when is_binary(text) <- Map.get(fields, key),
         {:ok, passed} <- check(writer, text) do
      {Map.put(fields, key, passed.text), rewrites ++ passed.rewrites, failures}
    else
      {:error, %Error{details: details}} ->
        {fields, rewrites, failures ++ Keyword.get(details, :failures, [])}

      _not_words ->
        {fields, rewrites, failures}
    end
  end

  @doc """
  A conversation turn's words (seshat#148, "What's spoken"): never
  refused and never respelled; each citation in them that does not
  resolve for the speaker, `%{citation, reason, words}`, to be shown
  back to her. Answered whether or not the refusal is on.
  """
  @spec spoken(Actor.t() | map(), String.t()) :: [failure()]
  def spoken(speaker, text) when is_binary(text) do
    if writer?(speaker) do
      for occ <- Canonical.occurrences(text),
          {:unresolved, why} <- [Resolution.follow(speaker, occ, write: true)],
          do: failure(occ, why)
    else
      []
    end
  end

  def spoken(_speaker, _text), do: []

  # A resident or her witness writes; the platform's own hand does not.
  defp writer?(%Actor{kind: kind}), do: kind in [:resident, :witness]
  defp writer?(%{id: id, slug: slug}) when is_binary(id) and is_binary(slug), do: true
  defp writer?(_other), do: false

  defp checked(writer, text, opts) do
    carried = carried(opts[:previous])
    fresh = Enum.reject(Canonical.occurrences(text), &MapSet.member?(carried, &1.string))

    {forms, failures} =
      Enum.reduce(fresh, {%{}, []}, fn occ, {forms, failures} ->
        case resolve(writer, occ) do
          {:ok, form} -> {Map.put(forms, occ.string, form), failures}
          {:refused, failure} -> {forms, [failure | failures]}
        end
      end)

    case Enum.reverse(failures) do
      [] -> {:ok, respelled(text, forms)}
      failures -> {:error, refused(failures)}
    end
  end

  defp carried(nil), do: MapSet.new()

  defp carried(previous) when is_binary(previous),
    do: previous |> Canonical.occurrences() |> MapSet.new(& &1.string)

  # Followed for the writer; resolved, its canonical string.
  defp resolve(writer, occ) do
    case Resolution.follow(writer, occ, write: true) do
      {:ok, followed} -> canonical(occ, followed)
      {:unresolved, why} -> {:refused, failure(occ, why)}
    end
  end

  defp canonical(occ, followed) do
    case Canonical.form(occ) do
      {:ok, form} ->
        {:ok, form}

      {:refused, :sequence} ->
        turn(occ, followed)

      {:refused, :server_name_absent} ->
        {:refused,
         %{
           citation: occ.string,
           reason: nil,
           words: "this server has no name (APSU_SERVER_NAME), so no canonical form"
         }}

      {:refused, _other} ->
        {:ok, occ.string}
    end
  end

  # The ledger's sequence, mapped by resolution to the turn holding it
  # (kumbukumbu#163), stored as that turn.
  defp turn(occ, %{opens: %{session: session, turn: turn}}) when is_binary(turn),
    do: occ |> Map.merge(%{identity: "#{session}/#{turn}", spelling: :full}) |> canonical(nil)

  defp turn(occ, _followed), do: {:ok, occ.string}

  defp failure(occ, %{reason: reason, words: words}),
    do: %{citation: occ.string, reason: reason, words: words}

  defp respelled(text, forms) do
    {stored, entries} =
      Canonical.rewrite(text, fn span ->
        case Map.fetch(forms, span.string) do
          {:ok, form} -> {:rewrite, form}
          :error -> :keep
        end
      end)

    rewrites = entries |> Enum.map(&%{from: &1.old, to: &1.new}) |> Enum.uniq()
    %{text: stored, rewrites: rewrites}
  end

  defp refused(failures) do
    words = Enum.map_join(failures, "; ", &"#{&1.citation}: #{&1.words}")

    Error.new(:seshat_citation_refused, :seshat_at_write_refused,
      failures: failures,
      words: words
    )
  end
end
