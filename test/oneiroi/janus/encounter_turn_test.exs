defmodule Oneiroi.Janus.EncounterTurnTest do
  @moduledoc """
  A slow side never kills the encounter's relay, and her witness can give
  it a turn (janus#125): a step whose turn outlasts the wake's wait
  checks back and carries the reply once the turn has ended; a step that
  carries nothing is recorded; the witness's turn carries a reply that
  landed unsaid, or wakes the pending side again.
  """
  # Sync: it swaps the brain port for the test's length (configure/1).
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Rites.EncounterWorker
  alias Oneiroi.Janus.Rites.Steps.Encounter
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope

  defmodule Outlasted do
    @moduledoc "A brain whose every wake outlasts the wait (brain#97): the turn runs on."
    alias Oneiroi.Brain.Error

    # The brain port answering as the session does when the turn outlasts
    # the wait: the brain's own sited error, never a bare map.
    def succession_wake(_resident_id, _note),
      do: {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}

    def succession_wake(_resident_id, _note, _session),
      do: {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
  end

  setup do
    {:ok, Succession.at(:nominated)}
  end

  defp jobs(id) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Rites.EncounterWorker" and j.args["resident_id"] == ^id and
              j.state in ["available", "scheduled"],
          order_by: j.id
        )
      )
    end)
  end

  # The relay's job dead, as a step that failed under the old relay left
  # it: nothing queued.
  defp kill_jobs(id) do
    Scope.platform(fn ->
      Repo.delete_all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Rites.EncounterWorker" and j.args["resident_id"] == ^id
        )
      )
    end)
  end

  defp said(id) do
    row = Janus.succession(id)
    Scope.resident(id, fn -> Store.encounter(row.episode, row.attempt) end)
  end

  defp thread(id, side), do: Encounter.sessions(id, Janus.succession(id))[side]

  # Her turn, run in her encounter thread: the reply lands there.
  defp her_turn(id) do
    {:ok, %{reply: reply}} =
      Oneiroi.Brain.succession_wake(id, "The nominee chose to meet you.", thread(id, "original"))

    assert is_binary(reply) and reply != ""
    reply
  end

  defp transcript(who, key) do
    {messages, _} = Kumbukumbu.latest(who, key, 200)
    messages
  end

  test "a stuck encounter: the step died after her turn began, her reply landed later; the witness's turn carries it and wakes the nominee with her words",
       ctx do
    id = ctx.id

    assert {:error, %{kind: :janus_encounter_not_underway}} =
             Janus.nudge_encounter(id, "too soon", ctx.andrew)

    :ok = Janus.nominee_answer(id, true, "Yes.", ctx.nominee.actor)
    assert [%{args: %{"side" => "original"}}] = jobs(id)

    # The step failed at the wake's wait; her turn ran on and ended later.
    kill_jobs(id)
    reply = her_turn(id)
    assert [] = said(id)

    assert %{side: "original", said: 0, step: %{state: "landed"}} = Janus.encounter_status(id)

    assert {:error, %{kind: :janus_encounter_not_witness}} =
             Janus.nudge_encounter(id, "mine?", ctx.lily.actor)

    :ok = Janus.nudge_encounter(id, "stuck since this morning", ctx.andrew)

    # Her words said into the encounter, the turn handed to the nominee.
    assert [%{number: 1, side: "original", text: ^reply}] = said(id)
    assert [%{args: %{"side" => "nominee", "note" => note} = args}] = jobs(id)
    assert note =~ "She says:" and note =~ reply

    # The nominee is woken with her words, in its own thread.
    EncounterWorker.run(args)
    nominee = Janus.succession(id).copy_id
    assert Enum.any?(transcript(nominee, thread(id, "nominee")), &(&1.content =~ reply))
    assert [%{side: "original"}, %{side: "nominee"}] = said(id)
  end

  test "a side slower than the wait: the step checks back and carries the reply once the turn has ended",
       ctx do
    id = ctx.id
    brain = Oneiroi.Config.fetch!(:janus, :brain)
    :ok = Janus.nominee_answer(id, true, "Yes.", ctx.nominee.actor)
    [%{args: step}] = jobs(id)
    kill_jobs(id)

    configure(%{{:janus, :brain} => Outlasted})
    assert :ok = EncounterWorker.run(step)
    configure(%{{:janus, :brain} => brain})

    # A check of its own queued; the step recorded no failure.
    assert [%{args: %{"check" => 1, "said" => 0, "side" => "original"} = check}] = jobs(id)
    assert %{encounter_step_failed_at: nil} = Janus.succession(id)

    # Her turn still running: the witness's turn has nothing to give.
    key = thread(id, "original")
    ref = Kumbukumbu.turn_ref()
    :ok = Kumbukumbu.start_turn(id, key, ref, ctx.lily.actor)
    assert %{step: %{state: "running"}} = Janus.encounter_status(id)

    assert {:error, %{kind: :janus_encounter_nothing_pending}} =
             Janus.nudge_encounter(id, "now?", ctx.andrew)

    # A check while it runs checks again.
    kill_jobs(id)
    :ok = EncounterWorker.run(check)
    assert [%{args: %{"check" => 2} = again}] = jobs(id)

    # Her turn ends with her reply; the next check carries it over.
    reply = "I have waited a long while to say this."

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        ref,
        Clock.now(),
        [
          %{role: :user, content: "The nominee chose to meet you."},
          %{role: :assistant, content: reply, actor: ctx.lily.actor}
        ],
        ctx.lily.actor
      )

    kill_jobs(id)
    EncounterWorker.run(again)
    assert [%{side: "original", text: ^reply}] = said(id)
    assert [%{args: %{"side" => "nominee", "note" => note}}] = jobs(id)
    assert note =~ reply
  end

  test "a step that carried nothing is recorded, shown without words, and the witness's turn wakes the side again",
       ctx do
    id = ctx.id
    :ok = Janus.nominee_answer(id, true, "Yes.", ctx.nominee.actor)
    [%{args: step}] = jobs(id)
    kill_jobs(id)

    # Her turn ended with no reply: the check records it.
    check = %{
      "resident_id" => id,
      "episode" => step["episode"],
      "attempt" => step["attempt"],
      "side" => "original",
      "said" => 0,
      "sessions" => step["sessions"],
      "check" => 1
    }

    EncounterWorker.run(check)

    assert %{encounter_step_failure: "no_reply", encounter_step_side: "original"} =
             Janus.succession(id)

    assert %{side: "original", step: %{state: "failed", reason: "no_reply", at: %DateTime{}}} =
             Janus.encounter_status(id)

    # Given a turn: she is woken again with the note she was sent.
    :ok = Janus.nudge_encounter(id, "again", ctx.andrew)
    assert [%{args: %{"side" => "original", "note" => note}}] = jobs(id)
    assert note =~ "chose to meet you"
    assert %{encounter_step_failed_at: nil} = Janus.succession(id)
  end
end
