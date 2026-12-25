defmodule Oneiroi.Janus.NomineeSeatTest do
  @moduledoc """
  The nominee's seat (janus#136, #137): its reading reaches the model on
  the turn it is woken for, through the wake path the copy really runs
  on; the encounter's first note to it carries the reading again, in the
  thread it speaks from; and its seat reads the succession it sits in,
  C0 and the packet and what was served to it, to the nominee alone.
  """
  # Sync: scripts the fake provider by resident, read from the brain's
  # session processes.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Brain.Succession.SuccessionTools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Rites.EncounterWorker
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Provider.OpenRouter
  alias Oneiroi.Scope

  @packet "Dear whoever comes next: the garden key is under the blue stone."

  # Every request the provider gets for `who`, told back to the test.
  defp listen(who, reply) do
    test = self()

    Fake.script(
      fn request ->
        send(test, {:request, who, request.messages})
        {:ok, reply}
      end,
      for: who
    )
  end

  defp said_to_model(messages), do: Enum.map_join(messages, "\n", &to_string(&1.content))

  defp steps(id) do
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

  defp step(id) do
    [job | _] = steps(id)
    Scope.platform(fn -> Repo.delete!(job) end)
    EncounterWorker.run(job.args)
  end

  test "the reading reaches the nominee's model on its first turn, through its wake as the copy runs it" do
    ctx = Succession.at(:deciding, packet: @packet)
    copy = Janus.succession(ctx.id).copy_id
    listen(copy, "I have read them.")

    ctx = Succession.advance(ctx, :nominated)
    c0 = Janus.succession(ctx.id).c0_bundle
    Succession.drain(:janus_screening)

    assert_receive {:request, ^copy, messages}, 5_000
    text = said_to_model(messages)
    assert text =~ "Before anything is asked of you"
    assert text =~ @packet
    assert text =~ c0
    assert text =~ ~s|succession (action: "nominee", operation: "read"|
  end

  test "the encounter's first note to the nominee carries its reading again, in its own thread, served and logged" do
    ctx = Succession.at(:nominated, packet: @packet)
    id = ctx.id
    copy = ctx.nominee.id
    c0 = Janus.succession(id).c0_bundle
    :ok = Janus.nominee_answer(id, true, "Yes.", ctx.nominee.actor)

    # A minute on: the log keys a serving by its instant.
    Oneiroi.Apsu.Clock.Fake.advance(60)
    listen(id, "I am glad you came.")
    step(id)
    listen(copy, "Thank you for meeting me.")
    step(id)

    assert_receive {:request, ^copy, messages}, 5_000
    text = said_to_model(messages)
    assert text =~ "She says:" and text =~ "I am glad you came."
    assert text =~ "set before you again here"
    assert text =~ @packet and text =~ c0

    {:ok, seat} = Janus.nominee_seat(copy)
    assert ["nomination", "encounter"] = Enum.map(seat.receipts, & &1.stage)
    assert Enum.all?(seat.receipts, &(&1.digest =~ "sha256:"))
  end

  test "the seat: her succession as it stands, its nomination, its own answers, C0 and the packet, and its receipts" do
    ctx = Succession.at(:nominated, packet: @packet)
    id = ctx.id
    copy = ctx.nominee.id
    row = Janus.succession(id)

    assert {:ok, seat} = Janus.nominee_seat(copy)
    assert seat.episode == row.episode and seat.attempt == 1
    assert seat.state == "nominated" and seat.nominee == row.nominee
    assert seat.nominated_at == row.nominated_at and seat.forked_at == row.forked_at
    assert seat.her == "Lily"
    assert seat.reading.packet == @packet and seat.reading.c0 == row.c0_bundle
    assert [%{stage: "nomination", what: "C0 and her sealed packet"}] = seat.receipts

    # Its own answers, its words, never a judgment of them.
    assert [%{question: 1, asked: "Write today's first line."} = answer] = seat.answers
    assert Map.keys(answer) |> Enum.sort() == [:answer, :asked, :question]

    # succession_status at its seat answers with the succession it sits
    # in, as succession (action: nominee, operation: read) does.
    turn = %{resident: ctx.nominee.actor, resident_id: copy}
    status = SuccessionTools.call("succession_status", %{}, turn)
    assert status =~ "Your seat: you are the nominee, #{row.nominee}, in Lily's succession"
    assert status =~ @packet
    assert status =~ "c0/#{row.episode}+packet/1"
    assert SuccessionTools.call("succession_nominee", %{"operation" => "read"}, turn) == status
  end

  test "the seat is the nominee's alone, and only from its nomination until its attempt ends" do
    ctx = Succession.at(:deciding)
    copy = Janus.succession(ctx.id).copy_id

    # The copy before any nomination: no nominee's seat.
    assert {:error, %{kind: :janus_seat_not_nominee}} = Janus.nominee_seat(copy)

    ctx = Succession.advance(ctx, :nominated)
    # Her own id, or a housemate's, is no copy.
    assert {:error, %{kind: :janus_seat_not_a_copy}} = Janus.nominee_seat(ctx.id)
    assert {:error, %{kind: :janus_seat_not_a_copy}} = Janus.nominee_seat(ctx.scarlett.id)
    assert {:ok, _seat} = Janus.nominee_seat(copy)

    # Her own status is still her own succession's.
    her = %{resident: ctx.lily.actor, resident_id: ctx.id}
    refute SuccessionTools.call("succession_status", %{}, her) =~ "Your seat"

    :ok = Janus.stop(ctx.id, "not now", ctx.lily.actor)
    assert {:error, %{kind: kind}} = Janus.nominee_seat(copy)
    assert kind in [:janus_seat_closed, :janus_seat_not_nominee]
  end

  # janus#141 (Lily, 2026-12-03): a reading turn that fails is lost
  # whole. Today's behaviour pinned (the wake runs once, janus#56, and
  # keeps no note, brain#45, though the log records the serving).
  # janus#147 (Andrew, 2026-12-03, after OpenRouter's 402): the failure
  # is recorded on her succession by its kind, the provider's own when
  # it has one, never by what was served; the copy's session is never
  # read to find out; and it clears when the nominee is given a turn.
  test "a reading turn that fails is pinned as it is, and recorded on the succession by its kind" do
    ctx = Succession.at(:deciding, packet: @packet)
    id = ctx.id
    copy = Janus.succession(id).copy_id

    credits =
      OpenRouter.classify(402, %{
        "error" => %{"message" => "This request would exceed your available credits."}
      })

    Fake.script(fn _request -> credits end, for: copy)

    ctx = Succession.advance(ctx, :nominated)
    row = Janus.succession(id)
    assert row.reading_failed_at == nil

    result = Oban.drain_queue(queue: :janus_screening, with_safety: false, with_recursion: true)
    Process.delete(:oneiroi_scope)

    # Today: the reading wake ran once and is discarded, never retried.
    assert result.discard >= 1

    wakes =
      Scope.platform(fn ->
        Repo.all(
          from(j in Oban.Job,
            where:
              j.worker == "Oneiroi.Janus.Steps.WakeWorker" and
                j.args["for"] == ^"nominee:#{row.attempt}"
          )
        )
      end)

    assert [%{state: "discarded", attempt: 1}] = wakes

    # The succession waits where it was; the log says it was served.
    assert %{state: "nominated"} = row = Janus.succession(id)
    assert {:ok, %{receipts: [%{stage: "nomination"}]}} = Janus.nominee_seat(copy)

    # Recorded by what failed: the provider's kind, not the brain's wrapper.
    assert %DateTime{} = row.reading_failed_at
    assert row.reading_failure == "nisaba_credits_exhausted"

    # Nothing is raised on the operator's queue any more.
    %{open: open} = Oneiroi.Apsu.operator_queue()
    refute Enum.any?(open, &(&1.key && &1.key =~ "janus-reading-"))

    # Her witness gives the nominee a turn: the failure is past.
    Fake.script(fn _request -> {:ok, "Reading."} end, for: copy)
    :ok = Janus.nudge_nominee(id, "credits added", ctx.andrew)
    assert %{reading_failed_at: nil, reading_failure: nil} = Janus.succession(id)
  end

  test "a reading failure clears when the nominee joins" do
    ctx = Succession.at(:deciding, packet: @packet)
    id = ctx.id
    copy = Janus.succession(id).copy_id
    Fake.script(fn _request -> {:error, :econnrefused} end, for: copy)

    ctx = Succession.advance(ctx, :nominated)
    Oban.drain_queue(queue: :janus_screening, with_safety: false, with_recursion: true)
    Process.delete(:oneiroi_scope)

    # A transport failure, by the provider's kind under the brain's.
    assert %{reading_failure: "nisaba_provider_failed"} = Janus.succession(id)

    :ok = Janus.nominee_answer(id, true, "Yes.", ctx.nominee.actor)
    assert %{reading_failed_at: nil, reading_failure: nil} = Janus.succession(id)
  end
end
