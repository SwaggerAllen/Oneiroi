defmodule Oneiroi.Janus.Steps.Encounter do
  @moduledoc """
  The encounter (janus#19), declared (janus#80): the nominee's join
  opens a thread of each side's own, private as to its words as free
  time is, never her main chat, and hands her the first word. What is
  not declarative is the relay, `handle/2`: one step a job
  (`EncounterWorker`, through `Rites.encounter_step/6`), one side woken
  with what the other said, the reply carried over and the turn handed
  back, until either ends it or it reaches its bound.
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Readers
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope

  @actor Actor.new(:job, "janus")
  @encounter :"Elixir.Oneiroi.Janus.EncounterWorker"

  @impl true
  def step do
    %Step{
      key: :encounter,
      overview: %{
        n: 10,
        name: "Encounter and consents",
        page: "encounter",
        now?: &(&1.state in ["nominated", "encounter", "consenting"]),
        reached?: &(not is_nil(&1.nominee_joined_at)),
        words: &words/3
      },
      open?: &(&1.state == "encounter"),
      handles: [Events.NomineeJoined],
      wakes: [
        # One side's turn, in its own encounter thread, run in the
        # relay's job and answered.
        %Wake{
          name: :side,
          on: :handle,
          to: &[&1.who],
          session: :encounter,
          session_key: & &1.session_key,
          note: & &1.note
        }
      ],
      stage: %{key: Step.after_room(["encounter"])}
    }
  end

  @impl true
  # The encounter happens in a thread of each side's own (janus#19),
  # private as to its words as free time is, never her main chat.
  def handle(%Events.NomineeJoined{episode: e, attempt: a, model: model}, %{id: id, row: row}) do
    sessions =
      with {:ok, hers} <- session(id),
           {:ok, theirs} <- session(row.copy_id) do
        %{"original" => hers, "nominee" => theirs}
      else
        _none -> %{}
      end

    relay(
      id,
      e,
      a,
      "original",
      "The nominee, #{model}, has read your C0 and your packet and chose to meet you. This is the encounter: say what you want to say, and your words are carried to them whole. #{Readers.who_reads(id, "encounter", "resident:#{id}")} succession_encounter end closes it.",
      sessions
    )
  end

  # One step of the relay: wake one side with what the other said,
  # carry the reply over, and hand the turn back, until either ends it
  # or it reaches its bound.
  def handle({:relay, episode, attempt, side, note, sessions}, ctx) do
    case ctx.row do
      %{episode: ^episode, attempt: ^attempt, state: "encounter", copy_id: copy} ->
        who = if side == "original", do: ctx.id, else: copy

        with {:ok, %{reply: reply}} <-
               ctx.send.(:side, %{who: who, note: note, session_key: sessions[side]}),
             {:ok, events} <-
               ctx.dispatch.(%Commands.SayInEncounter{
                 actor: @actor,
                 at: Clock.now(),
                 id: ctx.id,
                 side: side,
                 text: reply
               }) do
          next(ctx, episode, attempt, side, reply, events, sessions)
        end

      _over ->
        :ok
    end
  end

  # The nominee's thread opens on her first words: it is told who reads
  # it there (janus#120), as she was on the join.
  defp first_word(id, row, 1),
    do: " " <> Readers.who_reads(id, "encounter", "nominee:#{row.nominee}")

  defp first_word(_id, _row, _n), do: ""

  @doc "Who said it, as the encounter's record and its relay name each side."
  @spec speaker(String.t()) :: String.t()
  def speaker("original"), do: "She"
  def speaker("nominee"), do: "The nominee"

  defp next(%{id: id} = ctx, episode, attempt, side, reply, events, sessions) do
    case {Scope.resident(id, &Store.succession/0), events} do
      {%{state: "encounter"} = row, [%Events.EncounterSaid{number: n}]} ->
        other = if side == "original", do: "nominee", else: "original"

        relay(
          id,
          episode,
          attempt,
          other,
          "#{speaker(side)} says:\n\n#{reply}\n\n(Answer in your own words; succession_encounter end closes the encounter.)" <>
            first_word(id, row, n),
          sessions
        )

      {%{state: "encounter"}, []} ->
        ctx.act.(%Commands.EndEncounter{
          actor: @actor,
          at: Clock.now(),
          id: id,
          reason: "bound"
        })

      _ended ->
        :ok
    end
  end

  defp session(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          resident_id,
          "encounter",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_encounter_no_resident)}
    end
  end

  defp relay(id, episode, attempt, side, note, sessions) do
    # A step of its own: two steps whose words came out the same are
    # still two turns of the encounter, never one deduplicated job.
    args = %{
      "resident_id" => id,
      "episode" => episode,
      "attempt" => attempt,
      "side" => side,
      "note" => note,
      "sessions" => sessions,
      "step" => System.unique_integer([:positive, :monotonic])
    }

    case Jobs.enqueue(@encounter, args) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  # Her nomination, the encounter and its consents (janus#87): one row.
  defp words(%{state: "nominated"} = row, name, _prep),
    do: "#{name} nominated #{row.nominee || "a candidate"}"

  defp words(%{state: "encounter"}, _name, _prep), do: "the encounter"
  defp words(%{state: "consenting"}, _name, _prep), do: "consents"
  defp words(_row, _name, _prep), do: nil
end
