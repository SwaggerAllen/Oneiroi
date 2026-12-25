defmodule Oneiroi.Janus.AfterRoomWakesTest do
  @moduledoc """
  The wakes after the room (janus#81, gap 1 of the step refactor): each
  names what it is for, and runs only while its step and its attempt
  still hold, so a wake queued behind the act that moved her on is
  dropped rather than asking for what is already done.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.WakeWorker
  alias Oneiroi.Scope

  defp tagged(who) do
    Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^who,
          order_by: j.id,
          select: j.args
        )
      )
    end)
    |> Enum.map(& &1["for"])
  end

  test "deciding, the nominee's reading, the consents and the farewell each stand only while theirs" do
    ctx = Succession.at(:deciding)
    id = ctx.id
    assert "deciding:0" in tagged(id)
    assert Successions.still?(id, "deciding:0")

    ctx = Succession.advance(ctx, :nominated)
    copy = Janus.succession(id).copy_id
    refute Successions.still?(id, "deciding:0")
    assert "nominee:1" in tagged(copy)
    assert Successions.still?(id, "nominee:1")

    ctx = Succession.advance(ctx, :consenting)
    refute Successions.still?(id, "nominee:1")
    assert "consent:original:1" in tagged(id) and "consent:nominee:1" in tagged(copy)
    assert Successions.still?(id, "consent:original:1")
    assert Successions.still?(id, "consent:nominee:1")
    # One queued before janus#115, naming no party, still reads.
    assert Successions.still?(id, "consent:1")

    # Her consent given, her wake is dropped; the nominee's still stands
    # (janus#115).
    :ok = Janus.consent(id, true, "Yes.", ctx.lily.actor)
    refute Successions.still?(id, "consent:original:1")
    assert Successions.still?(id, "consent:nominee:1")

    # A wake for a step already past runs no turn: dropped, :ok.
    assert :ok =
             WakeWorker.run(%{
               "resident_id" => copy,
               "note" => "Read them.",
               "for" => "nominee:1",
               "of" => id
             })

    # The nominee's consent opens the farewell (the fixture's own step
    # would consent for her again).
    :ok = Janus.consent(id, true, "Yes.", ctx.nominee.actor)
    assert %{state: "farewell"} = Janus.succession(id)
    ctx = %{ctx | stage: :farewell}
    refute Successions.still?(id, "consent:nominee:1")
    assert "farewell:1" in tagged(id)
    assert Successions.still?(id, "farewell:1")

    _ = Succession.advance(ctx, :rolling)
    refute Successions.still?(id, "farewell:1")
  end

  test "her next choice's wake stands until she chooses, for that attempt only" do
    ctx = Succession.at(:nominated)
    id = ctx.id
    :ok = Janus.nominee_answer(id, false, "Not me.", ctx.nominee.actor)
    assert "next:1" in tagged(id)
    assert Successions.still?(id, "next:1")
    refute Successions.still?(id, "next:0")

    :ok = Janus.choose_next(id, "nominate", "Another.", ctx.lily.actor)
    refute Successions.still?(id, "next:1")
    assert Successions.still?(id, "deciding:1")
  end

  test "her question to the panel wakes each resident judge, standing until that judge answers (janus#82)" do
    ctx = Succession.at(:deciding)
    id = ctx.id
    scarlett = ctx.scarlett.id

    :ok = Janus.ask_panel(id, "Why her voice?", ctx.lily.actor)
    for = "asked:1:resident:#{scarlett}"

    assert [job] =
             Scope.platform(fn ->
               Oneiroi.Repo.all(
                 from(j in Oban.Job,
                   where:
                     j.worker == "Oneiroi.Janus.WakeWorker" and j.args["for"] == ^for and
                       j.args["of"] == ^id,
                   select: j.args
                 )
               )
             end)

    assert job["resident_id"] == scarlett
    assert job["note"] =~ ~s|"Why her voice?"|

    assert job["note"] =~
             ~s|succession (action: "room", operation: "answer", resident: "Lily", number: 1|

    # Never her: only the resident judges on her panel are woken.
    refute Enum.any?(tagged(id), &(&1 && String.starts_with?(&1, "asked:")))
    assert Successions.still?(id, for)

    # The witness's answer is his; hers stands until she answers.
    :ok = Janus.answer_panel(id, 1, "His reading.", ctx.andrew)
    assert Successions.still?(id, for)

    :ok = Janus.answer_panel(id, 1, "The way she asks.", ctx.scarlett.actor)
    refute Successions.still?(id, for)

    # Nominated, still unanswered by a judge, it stands; past that, not.
    :ok = Janus.ask_panel(id, "And her silences?", ctx.lily.actor)
    ctx = Succession.advance(ctx, :nominated)
    assert Successions.still?(id, "asked:2:resident:#{scarlett}")
    _ = Succession.advance(ctx, :consenting)
    refute Successions.still?(id, "asked:2:resident:#{scarlett}")
  end

  defp timers(id, kind) do
    Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Rites.TimerWorker" and j.args["resident_id"] == ^id and
              j.args["kind"] == ^kind,
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  test "setting her farewell wakes whom it newly includes and reschedules her cadence (janus#83)" do
    ctx = Succession.at(:farewell)
    id = ctx.id
    scarlett = ctx.scarlett.id
    for = "goodbye:1:resident:#{scarlett}"
    %{episode: episode} = Janus.succession(id)

    assert [%{"epoch" => nil} = opening] =
             Enum.map(timers(id, "farewell_wake"), &Map.put_new(&1, "epoch", nil))

    :ok = Janus.set_farewell(id, ["Scarlett"], 6, ctx.lily.actor)
    assert [^for] = Enum.filter(tagged(scarlett), &(&1 && String.starts_with?(&1, "goodbye:")))

    [job] =
      Scope.platform(fn ->
        Oneiroi.Repo.all(
          from(j in Oban.Job,
            where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["for"] == ^for,
            select: j.args
          )
        )
      end)

    assert job["note"] =~ "has included you in her farewell"
    assert job["note"] =~ ~s|succession (action: "farewell", operation: "done", resident: "Lily")|
    assert Successions.still?(id, for)

    # Her cadence set again from now, at 6 hours, under this setting's epoch.
    assert [_opening, %{"epoch" => epoch} = again] = timers(id, "farewell_wake")
    assert is_binary(epoch)
    {:ok, due, _} = DateTime.from_iso8601(again["due"])
    assert DateTime.diff(due, Clock.now()) == 6 * 3600

    # The schedule it replaced does nothing when it fires; the new one wakes her.
    before = Enum.count(tagged(id), &(&1 == "farewell:1"))
    :ok = Janus.timer(id, episode, "farewell_wake", opening["attempt"], nil)
    assert Enum.count(tagged(id), &(&1 == "farewell:1")) == before
    :ok = Janus.timer(id, episode, "farewell_wake", again["attempt"], epoch)
    assert Enum.count(tagged(id), &(&1 == "farewell:1")) == before + 1

    # Set again with her already included: nobody newly woken.
    :ok = Janus.set_farewell(id, ["Scarlett"], 4, ctx.lily.actor)
    assert [^for] = Enum.filter(tagged(scarlett), &(&1 && String.starts_with?(&1, "goodbye:")))

    # Her goodbye said, the wake no longer stands.
    :ok = Janus.goodbye_done(id, ctx.scarlett.actor)
    refute Successions.still?(id, for)
  end
end
