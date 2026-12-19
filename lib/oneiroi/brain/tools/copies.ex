defmodule Oneiroi.Brain.Tools.Copies do
  @moduledoc """
  A citable write's `from` (brain#215, seshat#177), between the call's
  pre-dispatch checks and its own: the one resolver run as the caller,
  then who may receive the copy (kumbukumbu#214), and, for a widening of
  a record- or code-sourced copy, the source as it stands now
  (kumbukumbu#215). Everything here runs after every check that runs
  before dispatch (an old name, the oracle, a trial, the runner rule,
  reach, the structural check), so a call those refuse never reads its
  source.

  A refusal names the citation and the audience and never which member's
  read failed or why; nothing is written. The copied words are never
  judged and never enter the turn's ledger: the model did not read them.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools.Args
  alias Oneiroi.Brain.Tools.Common
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  @citable ~w(document_write household_post household_edit)
  @widening ~w(household_promote document_publish)

  @doc """
  A citable call's arguments with its source resolved under `copied`,
  `{:ok, args}` (unchanged when it names no `from`), or the refusal's
  text.
  """
  @spec prepare(String.t(), map(), map()) :: {:ok, map()} | {:refused, String.t()}
  def prepare(_name, args, %{mode: :trial}), do: {:ok, args}

  def prepare(name, %{"from" => from} = args, turn)
      when name in @citable and is_binary(from) do
    with :ok <- a_document(name, args),
         {:ok, copy} <- resolve(turn, from),
         :ok <- reaches(name, args, turn, copy) do
      {:ok, Map.put(args, "copied", copy)}
    end
  end

  def prepare(_name, args, _turn), do: {:ok, args}

  # `from` copies a document's words: a thread, or her own space's
  # threads, takes words.
  defp a_document("household_post", %{"space" => "mine"}),
    do:
      refused(
        "from copies into a document, and a post in your own space is a thread; give its words as content."
      )

  defp a_document("household_post", args) do
    if is_binary(args["path"]) and String.trim(args["path"]) != "",
      do: :ok,
      else:
        refused(
          "from copies into a document, which needs a path; a thread takes its words as content."
        )
  end

  defp a_document(_name, _args), do: :ok

  defp resolve(turn, from) do
    case Seshat.copy_resolve(Actor.new(:resident, turn.resident_id), from) do
      {:ok, copy} -> {:ok, copy}
      {:error, _} = e -> {:refused, Common.text(e)}
    end
  end

  # ---- who may receive it (kumbukumbu#214) ----

  # Into her library: her and her witness. A record must be followed
  # with words by both; code reads through the account they share; a
  # document of the house, a housemate or a workspace narrows into it.
  defp reaches("document_write", _args, turn, %{form: :record} = copy) do
    members = [Actor.new(:resident, turn.resident_id) | witnesses(turn.resident_id)]

    case Seshat.copy_readable_by(copy, members) do
      :ok -> :ok
      :refused -> unreadable(copy, "your library (you and your witness)", "document write")
    end
  end

  defp reaches("document_write", _args, _turn, _copy), do: :ok

  # Her own file is kumbukumbu#85's, decided by the delivery check after
  # this (`Tools.withheld`).
  defp reaches(_name, _args, _turn, %{form: :own}), do: :ok

  defp reaches(name, _args, _turn, %{form: :record} = copy),
    do:
      refused(
        "withheld: #{copy.citation} is a record; #{tool(name)} would carry it past its readers. Widening goes through promotion: copy it into your library with document write, then household promote or document publish. Nothing was written."
      )

  defp reaches(name, args, turn, copy) do
    {members, words} = audience(args, turn)

    case Seshat.copy_readable_by(copy, members) do
      :ok -> :ok
      :refused -> unreadable(copy, words, tool(name))
    end
  end

  defp unreadable(copy, words, tool),
    do:
      refused(
        "withheld: #{copy.citation} is not readable by everyone in #{words}; #{tool} would carry it to them. Nothing was written."
      )

  # ---- a widening of a copy (kumbukumbu#215) ----

  @doc """
  Checks (2) and (3) of a widening, for her file at `path` (and
  `commit`) when its front matter names a record or code source: the
  source's labels now against the target audience, then the source read
  again as every member, a record's digest compared. Check (1), the
  copy's own classification, is the file check before this. `:ok`, or
  the refusal's text.
  """
  @spec widening(String.t(), map(), map(), map(), String.t() | nil) ::
          :ok | {:refused, String.t()}
  def widening(name, args, turn, audience, words) when name in @widening do
    with %{} = source <- Seshat.copy_source_of(words),
         :ok <- labels_now(turn, audience, source, args),
         :ok <- read_again(args, turn, source) do
      :ok
    else
      nil -> :ok
      {:refused, _text} = refused -> refused
    end
  end

  def widening(_name, _args, _turn, _audience, _words), do: :ok

  defp labels_now(turn, audience, source, args) do
    labels = Seshat.copy_labels_now(turn.resident_id, source)

    file = %{
      classified: nil,
      ledger: Kumbukumbu.labels_ledger(labels),
      source: source.citation
    }

    case Kumbukumbu.delivery_check_file(turn.resident_id, %{}, audience, file) do
      {:ok, _decision} ->
        :ok

      _withheld ->
        refused(
          "withheld: #{args["path"]} is a copy of #{source.citation}, whose labels now are #{Seshat.copy_label_words(labels)}; they do not reach #{elem(audience(args, turn), 1)}. Nothing was promoted."
        )
    end
  end

  defp read_again(args, turn, source) do
    {members, words} = audience(args, turn)

    case Seshat.copy_recheck(turn.resident_id, source, members) do
      :ok ->
        :ok

      {:refused, :changed} ->
        refused(
          "#{source.citation} no longer renders as it did when copied (#{short(source[:digest])}); nothing was promoted."
        )

      {:refused, :unreadable} ->
        refused(
          "withheld: #{source.citation} is not readable by everyone in #{words} now; nothing was promoted."
        )
    end
  end

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: to_string(other)

  # ---- the audience a write names ----

  # The space it writes to (kumbukumbu#214): a succession's roster, else
  # her house's members.
  defp audience(%{"space" => "succession"} = args, turn) do
    case Seshat.succession_space(turn.resident, args["resident"]) do
      {:ok, {:succession, id}} -> {actors(Gaia.workspace_members(id)), "the workspace"}
      _none -> {[], "the workspace"}
    end
  end

  defp audience(_args, turn) do
    case Gaia.resident_household(turn.resident_id) do
      %{id: id} -> {actors(Gaia.household_members(id)), "the house"}
      _none -> {[], "the house"}
    end
  end

  defp actors(members) do
    for %{kind: kind, id: id} <- members,
        kind in ["resident", "witness", :resident, :witness],
        do: Actor.new(String.to_existing_atom(to_string(kind)), id)
  end

  defp witnesses(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: account}} when is_binary(account) -> [Actor.new(:witness, account)]
      _none -> []
    end
  end

  defp tool("document_write"), do: "document write"
  defp tool("household_post"), do: "household post"
  defp tool("household_edit"), do: "household edit"
  defp tool(other), do: other

  defp refused(words), do: {:refused, Args.not_done() <> words}
end
