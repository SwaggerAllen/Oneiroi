defmodule Oneiroi.Seshat.Citations.AtWrite do
  @moduledoc """
  A citation must resolve for its writer when it is written (seshat
  #148). Every write the platform accepts from a resident or her witness
  (a document, a journal row, a scene, a bookmark, a letter, a queue
  note or result, a thread post) passes `check/3` with its words and,
  for a document, the version before: each citation new in the write is
  followed for its writer (`Oneiroi.Seshat.Citations.Resolution`, `write: true`),
  and if any does not resolve the write is refused, naming each failing
  citation with its reason (seshat#152), and nothing is written. What
  the writer may not know is said as the reader is told it (#147). A
  short form she typed is stored canonical, and the answer lists each
  rewrite (`rewrites`); an old question alias cited as a step is stored
  as its question's citation (sunna#223). A decision's short form
  (`sunna#151`) is never refused and is kept as written (seshat#169).

  Carried strings are untouched (#149): an occurrence already in the
  version before keeps its string, binding and state, and is never the
  write's refusal. A conversation turn's words are already said (`spoken/2`):
  never refused, nothing respelled, each citation that does not resolve
  answered back to the speaker.

  The order is fixed (#149): the refusal and the canonical store are
  switched on only once the identity rebuild has bound every scope and
  the migration has run (`enforced?/0`, the rebuild's mark and the
  migration's, `Oneiroi.Seshat.Citations.MigrationMark`). Before that, a write
  passes as it was written. The platform's own writes (its letters, the
  migration) are not a writer's, and pass unchecked; a citation in one
  that would not resolve for the resident it names is a finding in the
  migration's report (`MigrationMark.finding/1`), never silent.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.MigrationMark
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.Resolution
  alias Oneiroi.Seshat.Error

  @type failure :: %{citation: String.t(), reason: atom() | nil, words: String.t()}
  @typedoc """
  What a write's answer says of its citations: each short form stored
  canonical, `%{from, to}`, and each citation that resolved with a
  notice, `%{from, to, notice}` (a section number several headings
  carry, seshat#171), `to` the string as stored. The write tools show
  both (`Oneiroi.Brain.Toolkit.Common.stored/1`).
  """
  @type rewrite :: %{
          required(:from) => String.t(),
          required(:to) => String.t(),
          optional(:notice) => String.t()
        }
  @type passed :: %{required(:text) => String.t(), required(:rewrites) => [rewrite()]}

  @doc "Whether the refusal and the canonical store are on: the rebuild has bound every scope and the migration has run (seshat#149's order)."
  @spec enforced?() :: boolean()
  def enforced?, do: RebuildMark.done?(:platform) and MigrationMark.done?(:platform)

  @doc """
  A write's words checked for `writer` (a resident's or a witness's
  actor, or a resident map): `{:ok, %{text, rewrites}}`, the text as it
  is to be stored; `{:error, %Error{kind: :seshat_citation_refused}}`
  naming each failing citation (`details[:failures]`, each `%{citation,
  reason, words}`). `previous:` the words of the version before (a
  document's), whose strings are carried. `kept:` the intake's new section
  or a restore's message sections, as half-open byte ranges (seshat/citations#25).
  """
  @spec check(Actor.t() | map(), String.t(), keyword()) :: {:ok, passed()} | {:error, Error.t()}
  def check(writer, text, opts \\ [])

  def check(writer, text, opts) when is_binary(text) do
    cond do
      not enforced?() ->
        {:ok, %{text: text, rewrites: []}}

      writer?(writer) ->
        checked(writer, text, opts)

      true ->
        :ok = unchecked(writer, text)
        {:ok, %{text: text, rewrites: []}}
    end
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
          {:ok, map(), [rewrite()]} | {:error, Error.t()}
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
  A conversation turn's words (seshat#148, "What's spoken", the speech
  surface): never refused and never respelled. Each citation in them
  that does not resolve for the speaker, `%{citation, reason, words,
  form: nil}`, and each short form a write would have stored in its
  full form, `%{citation, reason: nil, words, form}`, and each section
  number several headings carry, `%{citation, reason:
  :section_ambiguous, words, form: nil, notice: true}` (seshat#171), to
  be shown back to her in one line after her turn (brain#180). Answered whether or not
  the refusal is on; it authorizes nothing.
  """
  @spec spoken(Actor.t() | map(), String.t()) :: [map()]
  def spoken(speaker, text) when is_binary(text) do
    if writer?(speaker) do
      text
      |> Canonical.occurrences()
      |> Enum.uniq_by(& &1.string)
      |> Enum.flat_map(&said(speaker, &1))
    else
      []
    end
  end

  def spoken(_speaker, _text), do: []

  # The platform's own write passes unchecked (seshat#148's exemption,
  # 2.25 q8): each citation of a resident's scope in it that would not
  # resolve for her is a finding in the migration's report
  # (`MigrationMark.finding/1`), so nothing goes silent.
  defp unchecked(writer, text) do
    owners = Map.new(AgathosDaimon.residents(), &{&1.slug, &1.id})

    for occ <- Canonical.occurrences(text),
        id <- [owners[occ[:slug]]],
        occ[:form] == :resident and is_binary(id),
        {:unresolved, why} <- [Resolution.follow(%{id: id, slug: occ.slug}, occ, write: true)] do
      MigrationMark.finding(%{
        "scope" => "resident:#{id}",
        "citation" => occ.string,
        "reason" => why.reason && Atom.to_string(why.reason),
        "words" => why.words,
        "by" => by(writer),
        "at" => DateTime.to_iso8601(Clock.now())
      })
    end

    :ok
  end

  defp by(%Actor{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp by(_other), do: "platform"

  defp said(speaker, occ) do
    case Resolution.follow(speaker, occ, write: true) do
      {:unresolved, why} ->
        [Map.put(failure(occ, why), :form, nil)]

      {:ok, followed} ->
        short_for(occ, followed) ++ said_notices(occ, followed)
    end
  end

  defp short_for(occ, followed) do
    case canonical(occ, followed) do
      {:ok, form} when form != occ.string ->
        [%{citation: occ.string, reason: nil, words: "a write stores it as #{form}", form: form}]

      _as_said ->
        []
    end
  end

  # A section number several headings carry is shown back with its
  # notice, as a write's answer lists it (seshat#171).
  defp said_notices(%{kind: "section"} = occ, %{notices: notices}) do
    for %{reason: :section_ambiguous, words: words} <- notices,
        do: %{
          citation: occ.string,
          reason: :section_ambiguous,
          words: words,
          form: nil,
          notice: true
        }
  end

  defp said_notices(_occ, _followed), do: []

  # A resident or her witness writes; the platform's own hand does not.
  defp writer?(%Actor{kind: kind}), do: kind in [:resident, :witness]
  defp writer?(%{id: id, slug: slug}) when is_binary(id) and is_binary(slug), do: true
  defp writer?(_other), do: false

  defp checked(writer, text, opts) do
    carried = carried(opts[:previous])
    visible = Canonical.visible(text, opts[:kept] || [])
    fresh = Enum.reject(Canonical.occurrences(visible), &MapSet.member?(carried, &1.string))

    {forms, failures} =
      Enum.reduce(fresh, {%{}, []}, fn occ, {forms, failures} ->
        case resolve(writer, occ) do
          {:ok, form} -> {Map.put(forms, occ.string, form), failures}
          {:refused, failure} -> {forms, [failure | failures]}
        end
      end)

    case Enum.reverse(failures) do
      [] -> {:ok, noticed(respelled(text, visible, forms), ambiguous(writer, fresh, forms))}
      failures -> {:error, refused(failures)}
    end
  end

  # A section number several headings carry resolves, and the answer
  # names each heading (seshat#171): listed beside the rewrites as
  # `%{from, to, notice}`, `to` the string as stored.
  defp ambiguous(writer, fresh, forms) do
    for %{kind: "section"} = occ <- Enum.uniq_by(fresh, & &1.string),
        words <- section_notices(writer, occ),
        do: %{from: occ.string, to: Map.get(forms, occ.string, occ.string), notice: words}
  end

  defp section_notices(writer, occ) do
    case Resolution.follow(writer, occ, write: true) do
      {:ok, %{notices: notices}} ->
        for %{reason: :section_ambiguous, words: words} <- notices, do: words

      _unresolved ->
        []
    end
  end

  defp noticed(passed, notices), do: %{passed | rewrites: passed.rewrites ++ notices}

  defp carried(nil), do: MapSet.new()

  defp carried(previous) when is_binary(previous),
    do: previous |> Canonical.occurrences() |> MapSet.new(& &1.string)

  # Followed for the writer; resolved, its canonical string. A
  # decision's short form is never the write's refusal and is stored as
  # written (seshat#169, apsu#70): the house's prose wrote it long before
  # it was a citation, and whether it resolves is the reader's to see.
  defp resolve(_writer, %{spelling: :short_decision} = occ), do: {:ok, occ.string}
  # A spec section's short form too (seshat#171): stored as written and
  # never the write's refusal, pinned never.
  defp resolve(_writer, %{spelling: :short_section} = occ), do: {:ok, occ.string}
  # A house task's short form too (apsu#92): `T<n>` in prose long
  # predates it as a citation, so it is never the write's refusal.
  defp resolve(_writer, %{spelling: :short_task} = occ), do: {:ok, occ.string}

  defp resolve(writer, occ) do
    case Resolution.follow(writer, occ, write: true) do
      {:ok, %{opens: %{respell: question}}} when is_binary(question) ->
        respell(occ, question)

      # A pinless canonical section or house reply is stored pinned at
      # the head it resolved at (seshat#171), the respelling listed.
      {:ok, %{opens: %{pin_at: pin}} = followed} when is_binary(pin) ->
        canonical(Map.put(occ, :pin, pin), followed)

      {:ok, followed} ->
        canonical(occ, followed)

      {:unresolved, why} ->
        {:refused, failure(occ, why)}
    end
  end

  # An old question alias written as a step is stored as its question's
  # own citation, and the rewrite is listed (sunna#223).
  defp respell(occ, question),
    do:
      occ
      |> Map.merge(%{kind: "question", ref: question, identity: question})
      |> canonical(nil)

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

  defp respelled(text, visible, forms) do
    {stored, entries} =
      Canonical.rewrite(text, visible, fn span ->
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

    # `named` leads the refusal's words (brain#180): each failing
    # citation with its reason, before the rule.
    Error.new(:seshat_citation_refused, :seshat_at_write_refused,
      failures: failures,
      words: words,
      named: "these citations do not resolve, " <> words
    )
  end
end
