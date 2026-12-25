defmodule Oneiroi.Janus.EncounterRestTest do
  @moduledoc """
  A pass in the encounter (janus#135): a side's own call, or a turn that
  closes blank, carried to the other side as one line; two passes in a
  row, one each, end the encounter at rest and the consents follow as
  after an end; a word said between starts the round over; end still
  ends it at any time; her witness's turn still wakes the pending side.
  """
  # Sync: it swaps the brain port for the test's length (configure/1).
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Rites.EncounterWorker
  alias Oneiroi.Janus.Rites.Steps.Encounter
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  defmodule Scripted do
    @moduledoc """
    A brain whose turns are scripted in the calling process, by whose
    turn it is: a reply's words, or a function run in the turn (a tool
    call made there) that answers the words. Each wake is told back.
    """
    def succession_wake(who, note), do: succession_wake(who, note, nil)

    def succession_wake(who, note, _session) do
      send(self(), {:woke, who, note})

      case Process.get({:script, who}, []) do
        [next | rest] ->
          Process.put({:script, who}, rest)
          reply = if is_function(next, 0), do: next.(), else: next
          {:ok, %{turn_ref: "t", reply: reply}}

        [] ->
          {:ok, %{turn_ref: "t", reply: "(nothing scripted)"}}
      end
    end
  end

  setup do
    ctx = Succession.at(:nominated)
    configure(%{{:janus, :brain} => Scripted})
    :ok = Janus.nominee_answer(ctx.id, true, "Yes.", ctx.nominee.actor)
    {:ok, ctx}
  end

  defp script(who, turns), do: Process.put({:script, who}, turns)

  defp jobs(worker, id_key, id) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == ^worker and j.args[^id_key] == ^id and
              j.state in ["available", "scheduled"],
          order_by: j.id
        )
      )
    end)
  end

  defp steps(id), do: jobs("Oneiroi.Janus.Rites.EncounterWorker", "resident_id", id)

  # The relay's next step run, and taken off the queue.
  defp step(id) do
    [job | _] = steps(id)
    Scope.platform(fn -> Repo.delete!(job) end)
    EncounterWorker.run(job.args)
    job.args
  end

  defp said(id) do
    row = Janus.succession(id)
    Scope.resident(id, fn -> Store.encounter(row.episode, row.attempt) end)
  end

  defp tags(who),
    do: for(j <- jobs("Oneiroi.Janus.Steps.WakeWorker", "resident_id", who), do: j.args["for"])

  test "both pass in a row: the encounter ends at rest, and the consents follow as after an end",
       ctx do
    id = ctx.id
    copy = ctx.nominee.id
    # Her turn closes blank: a pass. The nominee calls pass in its turn
    # and closes with words, which are not carried: its call answered.
    script(id, [""])

    script(copy, [
      fn ->
        :ok = Janus.pass_encounter(id, ctx.nominee.actor)
        "Same here. Resting, door open."
      end
    ])

    step(id)
    assert [%{number: 1, side: "original", pass: true, text: ""}] = said(id)
    assert %{state: "encounter"} = Janus.succession(id)

    # The pass is carried as one line, nothing to answer.
    assert [%{args: %{"side" => "nominee", "note" => note}}] = steps(id)
    assert note =~ "She has nothing to add right now. There is nothing to answer"
    refute note =~ "She says:"

    step(id)
    assert [%{side: "original", pass: true}, %{number: 2, side: "nominee", pass: true}] = said(id)

    assert %{state: "consenting", encounter_ended_how: "rest", encounter_ended_at: %DateTime{}} =
             Janus.succession(id)

    assert [] = steps(id)
    assert "consent:original:1" in tags(id)
    assert "consent:nominee:1" in tags(copy)

    # Each consent ask is queued in its side's encounter thread, where
    # the encounter was had, never her main chat (janus#148).
    threads = Encounter.sessions(id, Janus.succession(id))
    assert is_binary(threads["original"]) and is_binary(threads["nominee"])
    assert consent_session(id, "consent:original:1") == threads["original"]
    assert consent_session(copy, "consent:nominee:1") == threads["nominee"]
  end

  defp consent_session(who, for) do
    [job] =
      for j <- jobs("Oneiroi.Janus.Steps.WakeWorker", "resident_id", who),
          j.args["for"] == for,
          do: j

    job.args["session"]
  end

  test "a pass, then words, then a pass: the round starts over and the encounter goes on; words that say rest are words",
       ctx do
    id = ctx.id
    copy = ctx.nominee.id
    script(id, ["", ""])
    script(copy, ["Same here. Resting, door open."])

    step(id)
    step(id)

    assert [
             %{pass: true},
             %{side: "nominee", pass: false, text: "Same here. Resting, door open."}
           ] =
             said(id)

    # Her note carries his words, and says only the call passes.
    assert [%{args: %{"side" => "original", "note" => note}}] = steps(id)
    assert note =~ "The nominee says:" and note =~ "only the call passes or ends it"

    step(id)
    assert [_, _, %{number: 3, side: "original", pass: true}] = said(id)
    assert %{state: "encounter"} = Janus.succession(id)
    assert [%{args: %{"side" => "nominee"}}] = steps(id)
  end

  test "a pass is the pending side's own; end still ends it at any time", ctx do
    id = ctx.id

    assert {:error, %{kind: :janus_encounter_not_your_turn}} =
             Janus.pass_encounter(id, ctx.nominee.actor)

    assert {:error, %{kind: :janus_encounter_not_a_side}} = Janus.pass_encounter(id, ctx.andrew)

    :ok = Janus.pass_encounter(id, ctx.lily.actor)
    assert [%{side: "original", pass: true}] = said(id)

    :ok = Janus.end_encounter(id, "enough for now", ctx.lily.actor)
    assert %{state: "consenting", encounter_ended_how: "ended"} = Janus.succession(id)

    assert {:error, %{kind: :janus_encounter_not_underway}} =
             Janus.pass_encounter(id, ctx.nominee.actor)
  end

  test "after a pass her witness's turn wakes the pending side with the pass's line", ctx do
    id = ctx.id
    :ok = Janus.pass_encounter(id, ctx.lily.actor)

    Scope.platform(fn ->
      Repo.delete_all(
        from(j in Oban.Job, where: j.worker == "Oneiroi.Janus.Rites.EncounterWorker")
      )
    end)

    assert %{side: "nominee", said: 1} = Janus.encounter_status(id)
    :ok = Janus.nudge_encounter(id, "your turn", ctx.andrew)
    assert [%{args: %{"side" => "nominee", "note" => note}}] = steps(id)
    assert note =~ "She has nothing to add right now"
  end

  test "her pass called in a turn that outlasted the wait is carried once the turn ends", ctx do
    id = ctx.id
    [%{args: args}] = steps(id)

    check = %{
      "resident_id" => id,
      "episode" => args["episode"],
      "attempt" => args["attempt"],
      "side" => "original",
      "said" => 0,
      "sessions" => args["sessions"],
      "check" => 1
    }

    Scope.platform(fn ->
      Repo.delete_all(
        from(j in Oban.Job, where: j.worker == "Oneiroi.Janus.Rites.EncounterWorker")
      )
    end)

    # Her call in the running turn; the turn then ends (nothing runs).
    :ok = Janus.pass_encounter(id, ctx.lily.actor)
    EncounterWorker.run(check)

    assert [%{args: %{"side" => "nominee", "note" => note}}] = steps(id)
    assert note =~ "She has nothing to add right now"
    assert %{encounter_step_failed_at: nil} = Janus.succession(id)
  end
end
