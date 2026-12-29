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
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Gaia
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
      {:error, _} = e -> {:refused, Toolkit.text(e)}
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
    with {:ok, members, words} <- audience(name, args, turn) do
      case Seshat.copy_readable_by(copy, members) do
        :ok -> :ok
        :refused -> unreadable(copy, words, tool(name))
      end
    end
  end

  defp unreadable(copy, words, tool),
    do:
      refused(
        "withheld: #{copy.citation} is not readable by everyone in #{words}; #{tool} would carry it to them. Nothing was written."
      )

  # ---- a widening of a copy (kumbukumbu#215) ----

  @doc "After the file check, check each source on its lineage (kumbukumbu#215)."
  #
  # The check is the promotion's own (seshat/household#8), run in Seshat
  # so the household reach read runs the same one; this says its refusal
  # to her in words.
  def widening(name, path, commit, turn, audience) when name in @widening do
    case Seshat.promotion_widening(turn.resident_id, path, commit, audience) do
      :ok -> :ok
      {:refused, reason} -> widening_refusal(name, path, commit, audience, reason)
    end
  end

  def widening(_name, _path, _commit, _turn, _audience), do: :ok

  defp widening_refusal(name, path, commit, _audience, :unplaced),
    do: refused("#{tool(name)} could not establish the lineage of #{path} at #{commit}.")

  defp widening_refusal(name, _path, _commit, audience, :no_audience),
    do: missing(name, audience_words(audience))

  defp widening_refusal(name, path, _commit, audience, {:labels, source, labels}),
    do:
      withheld(
        name,
        "#{path} is a copy of #{source.citation}, whose labels now are #{Seshat.copy_label_words(labels)}; they do not reach #{audience_words(audience)}."
      )

  defp widening_refusal(name, _path, _commit, _audience, {:changed, source}),
    do:
      withheld(
        name,
        "#{source.citation} no longer renders as it did when copied (#{short(source[:digest])})."
      )

  defp widening_refusal(name, _path, _commit, audience, {:unreadable, source}),
    do:
      withheld(
        name,
        "#{source.citation} is not readable by everyone in #{audience_words(audience)} now."
      )

  defp withheld(name, reason), do: refused("#{tool(name)} withheld: #{reason}")

  defp audience_words(%{kind: "workspace"}), do: "the workspace"
  defp audience_words(_house), do: "the house"

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: to_string(other)

  # ---- the audience a write names ----

  # The space it writes to (kumbukumbu#214): a succession's roster, else
  # her house's members.
  defp audience(name, %{"space" => "succession"} = args, turn) do
    case Seshat.succession_space(turn.resident, args["resident"]) do
      {:ok, {:succession, id}} -> recipients(name, %{kind: "workspace", id: id})
      _none -> missing_audience(name, args)
    end
  end

  defp audience(name, args, turn) do
    case Gaia.resident_household(turn.resident_id) do
      %{members: roster} -> members(name, roster, "the house")
      _none -> missing_audience(name, args)
    end
  end

  def missing_audience(name, %{"space" => "succession"}), do: missing(name, "the workspace")
  def missing_audience(name, _args), do: missing(name, "the house")

  defp missing(name, words),
    do: refused("#{tool(name)} could not resolve the audience of #{words}.")

  defp recipients(name, %{kind: "workspace", id: id}),
    do: members(name, Gaia.workspace_members(id), "the workspace")

  defp recipients(name, %{kind: "household", id: id}),
    do: members(name, Gaia.household_members(id), "the house")

  defp members(name, roster, words) do
    case actors(roster) do
      [] -> missing(name, words)
      actors -> {:ok, actors, words}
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
  defp tool("household_promote"), do: "household promote"
  defp tool("document_publish"), do: "document publish"
  defp tool(other), do: other

  defp refused(words), do: {:refused, Toolkit.not_done() <> words}
end
