defmodule Oneiroi.Gaia.SheetTest do
  @moduledoc """
  The sign-up sheet's rules (gaia#70 to #75), pure: commands in, events
  out. The acceptance examples of the frozen proposal
  (house/strut:doc/shared/lily/design/signup-sheet-behavior.md@33bf38c)
  each name their number.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Sheet

  @actor Actor.new(:job, "test")
  @at ~U[2026-11-18 12:00:00.000000Z]
  @window 600

  defp run(s, command) do
    case Sheet.execute(s, command) do
      {:error, _} = refused ->
        {s, refused}

      events ->
        events = List.wrap(events)
        {Enum.reduce(events, s, &Sheet.apply(&2, &1)), events}
    end
  end

  defp at(minutes), do: DateTime.add(@at, minutes * 60, :second)

  defp sign_up(s, who, minute \\ 0, posted \\ %{}),
    do:
      run(s, %Commands.SignUpOnSheet{
        actor: @actor,
        at: at(minute),
        id: "h",
        resident_id: who,
        via: "signup",
        window: @window,
        posted: posted
      })

  defp close(s, who, again \\ false, minute \\ 1, posted \\ %{}),
    do:
      run(s, %Commands.CloseSheetTurn{
        actor: @actor,
        at: at(minute),
        id: "h",
        turn_id: s.live,
        resident_id: who,
        again: again,
        window: @window,
        posted: posted
      })

  defp end_turn(s, turn_id, ending, minute),
    do:
      run(s, %Commands.EndSheetTurn{
        actor: @actor,
        at: at(minute),
        id: "h",
        turn_id: turn_id,
        ending: ending,
        window: @window,
        posted: %{}
      })

  defp delivery(s, turn_id, outcome, minute),
    do:
      run(s, %Commands.RecordSheetDelivery{
        actor: @actor,
        at: at(minute),
        id: "h",
        turn_id: turn_id,
        outcome: outcome,
        reason: "the job was discarded",
        window: @window,
        posted: %{}
      })

  defp claim(s, who, kind, target, minute \\ 1),
    do:
      run(s, %Commands.ClaimSheetWrite{
        actor: @actor,
        at: at(minute),
        id: "h",
        resident_id: who,
        kind: kind,
        target: target
      })

  defp keep(s, turn_id, who, kind, target, minute \\ 11),
    do:
      run(s, %Commands.KeepSheetWrite{
        actor: @actor,
        at: at(minute),
        id: "h",
        turn_id: turn_id,
        resident_id: who,
        kind: kind,
        target: target,
        content: "words"
      })

  defp hold(s, who, minute),
    do:
      run(s, %Commands.ApplySheetHold{
        actor: @actor,
        at: at(minute),
        id: "h",
        resident_id: who,
        window: @window,
        posted: %{}
      })

  defp fence(s, fenced),
    do:
      run(s, %Commands.FenceSheet{actor: @actor, at: @at, id: "h", fenced: fenced, note: "flip"})

  defp issued(events), do: for(%Events.SheetTurnIssued{} = e <- events, do: e.resident_id)
  defp live_owner(s), do: s.live && Map.fetch!(s.turns, s.live).resident_id

  test "1: a signup on an idle sheet issues her turn at once, its window from now" do
    {s, events} = sign_up(%Sheet{}, "mira")
    assert issued(events) == ["mira"]
    assert [%{expires_at: expires}] = for(%Events.SheetTurnIssued{} = e <- events, do: e)
    assert expires == at(10)
    assert live_owner(s) == "mira"
  end

  test "2: the head is who posted least recently, never-posted first" do
    {s, _} = sign_up(%Sheet{}, "x")
    posted = %{"mira" => 1000, "jun" => 900}
    {s, _} = sign_up(s, "mira", 1)
    {s, _} = sign_up(s, "jun", 2)
    {s, _} = sign_up(s, "pell", 3)

    order = s.demands |> Sheet.ordered(posted) |> Enum.map(&elem(&1, 0))
    assert order == ["pell", "jun", "mira"]

    {_s, events} = close(s, "x", false, 4, posted)
    assert issued(events) == ["pell"]
  end

  test "3: a second signup while queued is the same demand; 4: a signup in her own turn queues as her next" do
    {s, _} = sign_up(%Sheet{}, "x")
    {s, _} = sign_up(s, "mira", 1)
    assert {s, []} = sign_up(s, "mira", 2)
    assert map_size(s.demands) == 1

    {s, [%Events.SheetDemandQueued{resident_id: "x"}]} = sign_up(s, "x", 3)
    assert live_owner(s) == "x"
    assert Map.has_key?(s.demands, "x")
  end

  test "6-10: once a target; many threads; one new document and one new thread a turn" do
    {s, _} = sign_up(%Sheet{}, "mira")
    {s, _} = claim(s, "mira", "reply", "threads/t")
    {s, _} = claim(s, "mira", "reply", "threads/u")
    {s, _} = claim(s, "mira", "reply", "threads/v")

    assert {_, {:error, %{kind: :gaia_sheet_target_twice, details: details}}} =
             claim(s, "mira", "reply", "threads/t")

    assert details[:named] == "threads/t"

    {s, _} = claim(s, "mira", "edit", "rota.md")
    assert {_, {:error, %{kind: :gaia_sheet_target_twice}}} = claim(s, "mira", "edit", "rota.md")

    {s, _} = claim(s, "mira", "new_doc", "notes/a.md")

    assert {_, {:error, %{kind: :gaia_sheet_target_twice, details: details}}} =
             claim(s, "mira", "new_doc", "notes/b.md")

    assert details[:named] == "notes/a.md"

    {s, _} = claim(s, "mira", "new_thread", "Winter rota")

    assert {_, {:error, %{kind: :gaia_sheet_target_twice}}} =
             claim(s, "mira", "new_thread", "Spring")

    assert live_owner(s) == "mira"
  end

  test "13-15: her close ends it and issues the next; again queues her; nothing written is a skip" do
    {s, _} = sign_up(%Sheet{}, "mira")
    {s, _} = sign_up(s, "jun", 1)
    {s, _} = sign_up(s, "pell", 1)
    {s, _} = claim(s, "mira", "reply", "threads/t")

    {s, events} = close(s, "mira", true, 2)
    assert [%Events.SheetTurnEnded{ending: "closed"} | _] = events
    assert issued(events) == ["jun"]
    assert Map.has_key?(s.demands, "mira")

    {_s, events} = close(s, "jun", false, 3)
    assert [%Events.SheetTurnEnded{ending: "skipped"} | _] = events
    assert issued(events) == ["pell"]
  end

  test "16: her wake ending ends the turn then, and the next issues then" do
    {s, _} = sign_up(%Sheet{}, "mira")
    {s, _} = sign_up(s, "jun", 1)
    {_s, events} = end_turn(s, s.live, "ended", 3)
    assert [%Events.SheetTurnEnded{ending: "ended", at: ended_at} | _] = events
    assert ended_at == at(3)
    assert issued(events) == ["jun"]
  end

  test "17: a write after her close is refused (no turn); 18: past the window is refused, the next untouched" do
    {s, _} = sign_up(%Sheet{}, "mira")
    {s, _} = close(s, "mira")
    assert {_, {:error, %{kind: :gaia_sheet_no_turn}}} = claim(s, "mira", "reply", "threads/u")

    {s, _} = sign_up(s, "mira", 20)
    turn = s.live

    assert {_, {:error, %{kind: :gaia_sheet_window_closed}}} =
             claim(s, "mira", "reply", "threads/u", 31)

    # 18: the wake running after the window delivers nothing: expiry is the outcome.
    {s, events} = delivery(s, turn, "delivered", 31)
    assert [%Events.SheetTurnEnded{ending: "expired"}, %Events.SheetNothingDone{}] = events
    assert Map.fetch!(s.turns, turn).ending == "expired"
  end

  test "19: the ordering wait is free; the window runs from the issue" do
    {s, _} = sign_up(%Sheet{}, "x")
    {s, _} = sign_up(s, "jun", 0)
    {_s, events} = close(s, "x", false, 9)

    assert [%{resident_id: "jun", expires_at: expires}] =
             for(%Events.SheetTurnIssued{} = e <- events, do: e)

    assert expires == at(19)
  end

  test "20: a failure after delivery spends the turn; her demand is not restored" do
    {s, _} = sign_up(%Sheet{}, "mira")
    {s, _} = delivery(s, s.live, "delivered", 1)
    turn = s.live
    {s, _} = end_turn(s, turn, "ended", 2)
    refute Map.has_key?(s.demands, "mira")
    assert {_, events} = delivery(s, turn, "undelivered", 3)
    assert [%Events.SheetNothingDone{winner: "ended"}] = events
  end

  test "21: undelivered gives her demand back with count 1; the old turn's expiry is nothing done naming it" do
    {s, _} = sign_up(%Sheet{}, "x")
    {s, _} = sign_up(s, "jun", 0)
    {s, _} = close(s, "x", false, 0)
    turn = s.live
    {s, events} = delivery(s, turn, "undelivered", 4)

    assert Enum.any?(events, &match?(%Events.SheetDemandRedelivered{count: 1}, &1))
    assert issued(events) == ["jun"]
    assert s.live != turn

    {_s, events} = end_turn(s, turn, "expired", 10)
    assert [%Events.SheetNothingDone{winner: "undelivered"}] = events
  end

  test "22: expiry wins over a later failure: nothing done, no redelivery, no new turn" do
    {s, _} = sign_up(%Sheet{}, "jun")
    turn = s.live
    {s, _} = end_turn(s, turn, "expired", 10)
    {s, events} = delivery(s, turn, "undelivered", 12)
    assert [%Events.SheetNothingDone{winner: "expired"}] = events
    assert s.live == nil
    assert s.demands == %{}
  end

  test "23 and 25: of two outcomes for one turn exactly one records; a repeat is nothing done" do
    {s, _} = sign_up(%Sheet{}, "jun")
    turn = s.live
    {s, first} = delivery(s, turn, "undelivered", 4)
    {_s, again} = delivery(s, turn, "undelivered", 4)

    assert Enum.count(first, &match?(%Events.SheetDemandRedelivered{}, &1)) == 1
    assert [%Events.SheetNothingDone{}] = again
  end

  test "24: the redelivery count is on the stream: a replay reads it back" do
    {_s, events} = sign_up(%Sheet{}, "jun")
    s = Enum.reduce(events, %Sheet{}, &Sheet.apply(&2, &1))
    {_s, more} = delivery(s, s.live, "undelivered", 4)
    replayed = Enum.reduce(events ++ more, %Sheet{}, &Sheet.apply(&2, &1))
    assert Map.fetch!(replayed.turns, replayed.live).redelivered == 1
  end

  test "26: a redelivered demand failing again is dropped, with the reason" do
    {s, _} = sign_up(%Sheet{}, "jun")
    {s, _} = delivery(s, s.live, "undelivered", 1)
    {s, events} = delivery(s, s.live, "undelivered", 2)
    assert Enum.any?(events, &match?(%Events.SheetDemandDropped{}, &1))
    assert s.demands == %{}
    assert s.live == nil
  end

  test "36: a hold ends her live turn expired, reason held; the next issues; her demand is cancelled" do
    {s, _} = sign_up(%Sheet{}, "pell")
    {s, _} = sign_up(s, "jun", 1)
    {s, _} = sign_up(s, "pell", 2)
    {s, events} = hold(s, "pell", 3)

    assert Enum.any?(
             events,
             &match?(%Events.SheetTurnEnded{ending: "expired", reason: "held"}, &1)
           )

    assert Enum.any?(events, &match?(%Events.SheetDemandCancelled{reason: "held"}, &1))
    assert issued(events) == ["jun"]
    refute Map.has_key?(s.demands, "pell")
  end

  test "38, 60, 62, 63: past the window, the first late write a target is kept; a second refused naming it" do
    {s, _} = sign_up(%Sheet{}, "mira")
    turn = s.live
    {s, _} = end_turn(s, turn, "expired", 10)

    {s, [%Events.SheetWriteKept{}]} = keep(s, turn, "mira", "reply", "threads/t")

    assert {_, {:error, %{kind: :gaia_sheet_kept_twice}}} =
             keep(s, turn, "mira", "reply", "threads/t")

    {s, [%Events.SheetWriteKept{}]} = keep(s, turn, "mira", "new_doc", "notes/a.md")
    {s, [%Events.SheetWriteKept{}]} = keep(s, turn, "mira", "new_thread", "Spring rota")

    assert Map.keys(Map.fetch!(s.turns, turn).kept) |> Enum.sort() ==
             ["new_doc:notes/a.md", "new_thread", "reply:threads/t"]
  end

  test "17: a turn she closed keeps nothing; 36: nor one a hold ended" do
    {s, _} = sign_up(%Sheet{}, "mira")
    turn = s.live
    {s, _} = close(s, "mira")

    assert {_, {:error, %{kind: :gaia_sheet_turn_ended}}} =
             keep(s, turn, "mira", "reply", "threads/t")

    {s, _} = sign_up(s, "pell", 2)
    held = s.live
    {s, _} = hold(s, "pell", 3)
    assert {_, {:error, _}} = keep(s, held, "pell", "reply", "threads/t")
  end

  test "57: her wake's closing words on a turn it ended are one targetless draft" do
    {s, _} = sign_up(%Sheet{}, "mira")
    turn = s.live
    {s, _} = end_turn(s, turn, "ended", 3)
    {s, [%Events.SheetWriteKept{}]} = keep(s, turn, "mira", "draft", nil)
    assert Map.has_key?(Map.fetch!(s.turns, turn).kept, "draft")
  end

  test "39 and 42: a kept item posts once, by her alone" do
    {s, _} = sign_up(%Sheet{}, "mira")
    turn = s.live
    {s, _} = end_turn(s, turn, "expired", 10)
    {s, _} = keep(s, turn, "mira", "reply", "threads/t")

    posted = fn s, who ->
      run(s, %Commands.MarkSheetKeptPosted{
        actor: @actor,
        at: at(30),
        id: "h",
        turn_id: turn,
        resident_id: who,
        key: "reply:threads/t",
        posted_as: "threads/t reply #4"
      })
    end

    assert {_, {:error, %{kind: :gaia_sheet_kept_not_hers}}} = posted.(s, "jun")
    {s, [%Events.SheetKeptPosted{}]} = posted.(s, "mira")
    assert {_, {:error, %{kind: :gaia_sheet_kept_posted}}} = posted.(s, "mira")
  end

  test "43 and 44: a flip voids the live turn and cancels every demand; fenced, nothing queues or issues" do
    {s, _} = sign_up(%Sheet{}, "jun")
    {s, _} = sign_up(s, "mira", 1)
    {s, events} = fence(s, true)

    assert Enum.any?(events, &match?(%Events.SheetTurnEnded{ending: "void"}, &1))
    assert Enum.any?(events, &match?(%Events.SheetDemandCancelled{resident_id: "mira"}, &1))
    assert s.live == nil
    assert s.demands == %{}

    assert {_, {:error, %{kind: :gaia_sheet_fenced}}} = sign_up(s, "mira", 2)

    {s, _} = fence(s, false)
    {_s, events} = sign_up(s, "mira", 3)
    assert issued(events) == ["mira"]
  end

  test "49: a replay of the stream reads the same queue, live turn, writes and endings" do
    {s, e1} = sign_up(%Sheet{}, "mira")
    {s, e2} = sign_up(s, "jun", 1)
    {s, e3} = claim(s, "mira", "reply", "threads/t")
    {s, e4} = close(s, "mira", false, 2)
    replayed = Enum.reduce(e1 ++ e2 ++ e3 ++ e4, %Sheet{}, &Sheet.apply(&2, &1))

    assert Map.drop(replayed, [:pending]) == Map.drop(s, [:pending])
  end
end
