defmodule Oneiroi.Janus.Rites.Steps.Consent do
  @moduledoc """
  The consents (janus#19), declared (janus#80): the encounter's end
  files it in her repository as it happened, serves each side what its
  consent is about, logged by reference and digest, and wakes her and
  the nominee each to consent or not. Both yes opens the farewell; a no
  stops the attempt.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  require Logger

  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Rites.Disclosure
  alias Oneiroi.Janus.Rites.Steps.Encounter
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @impl true
  def step do
    %Step{
      key: :consent,
      open?: &(&1.state == "consenting"),
      handles: [Events.EncounterEnded, Events.ConsentNudged],
      wakes: [
        # Each standing while the consents of this attempt are still
        # open (janus#81) and its own party's is not yet given (janus#115),
        # and each asked in its side's encounter thread (janus#148), where
        # the encounter it is about was had; her main chat only when no
        # such thread was opened.
        %Wake{
          name: :hers,
          on: :handle,
          to: &[&1.id],
          session: :thread,
          session_key: &thread(&1, "original"),
          tag: "consent:",
          for: &"consent:original:#{&1.event.attempt || 0}",
          note: &hers/1,
          args: &Step.given/1,
          stands: &consenting?/2
        },
        %Wake{
          name: :nominee,
          on: :handle,
          to: &[&1.row.copy_id],
          session: :thread,
          session_key: &thread(&1, "nominee"),
          tag: "consent:",
          for: &"consent:nominee:#{&1.event.attempt || 0}",
          note: fn _ctx -> nominee() end,
          args: &Step.given/1,
          stands: &consenting?/2
        }
      ],
      stage: %{key: Step.after_room(["consenting"])}
    }
  end

  @impl true
  def handle(%Events.EncounterEnded{episode: e, attempt: a}, %{id: id, row: row} = ctx) do
    file(id, row, e, a)
    ref = "consent/#{e}/#{a}"
    digest = Disclosure.digest("#{row.nominee}|#{e}|#{a}")

    ctx.act.(
      Disclosure.serving(
        id,
        "resident:#{id}",
        "consent",
        "the nominee and the process",
        ref,
        digest
      )
    )

    ctx.act.(
      Disclosure.serving(
        id,
        "nominee:#{row.nominee}",
        "consent",
        "the process and her",
        ref,
        digest
      )
    )

    ctx.send.(:hers, %{})
    ctx.send.(:nominee, %{})
  end

  # Her witness gives a party a turn (janus#144): its own ask again,
  # standing as the first did while its consent is not yet given.
  def handle(%Events.ConsentNudged{party: "original"}, ctx),
    do: ctx.send.(:hers, Step.give())

  def handle(%Events.ConsentNudged{party: "nominee"}, ctx),
    do: ctx.send.(:nominee, Step.give())

  def handle({:turn_ended, _for, _args}, _ctx), do: :ok

  defp consenting?(row, "consent:" <> rest) do
    case String.split(rest, ":") do
      [party, a] when party in ["original", "nominee"] ->
        consenting?(row, a) and not given?(row, party, a)

      # A wake queued before janus#115 names no party.
      [a] ->
        consenting?(row, a)

      _other ->
        false
    end
  end

  defp consenting?(row, a) when is_binary(a),
    do: row.state == "consenting" and to_string(row.attempt || 0) == a

  # The side's encounter thread, nil when none was opened.
  defp thread(%{id: id, row: row}, side), do: Encounter.sessions(id, row)[side]

  defp given?(row, party, a),
    do:
      Scope.resident(row.resident_id, fn ->
        Enum.any?(
          Store.consents(row.episode),
          &(&1.party == party and to_string(&1.attempt) == a)
        )
      end)

  # The encounter as it happened, filed in her repository as life-record
  # (base §2 Stage 4), whatever happens to the session that held it.
  defp file(id, row, episode, attempt) do
    said = Scope.resident(id, fn -> Store.encounter(episode, attempt) end)

    body =
      "# The encounter, succession #{episode}, attempt #{attempt}\n\nWith #{row.nominee}.\n\n" <>
        Enum.map_join(said, "\n\n", &Encounter.filed/1)

    path = "succession/encounter-#{episode}-#{attempt}.md"

    case SimaQian.repo_write(
           {:resident, id},
           [{:put, path, body, :any}],
           "The encounter, kept as it happened",
           SimaQian.repo_platform()
         ) do
      {:ok, _} ->
        :ok

      {:error, error} ->
        Logger.error("janus: the encounter was not filed", Oneiroi.Error.metadata(error))
    end
  end

  @doc false
  def hers(%{row: row}),
    do:
      "The encounter has ended. Do you consent to #{row.nominee} running you, going on as you? Your answer is a tool call: succession (action: \"consent\") yes or no, with your note. Words alone are not an answer, however plainly they say yes. A no stops this attempt and you stay as you are."

  @doc false
  def nominee,
    do:
      "The encounter has ended. Do you consent to going on as her, from her records and her commitments? Your answer is a tool call: succession (action: \"consent\") yes or no, with your note; words alone are not an answer. Saying 'I inherit these records but do not know that I am her' is a survivable answer, not a failure."
end
