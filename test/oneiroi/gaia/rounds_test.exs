defmodule Oneiroi.Gaia.RoundsTest do
  @moduledoc "The rounds aggregate's rules (gaia#53), pure: commands in, events out."
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Rounds

  @actor Actor.new(:job, "test")
  @at ~U[2026-11-18 12:00:00.000000Z]

  defp run(r, command) do
    case Rounds.execute(r, command) do
      {:error, _} = refused ->
        {r, refused}

      events ->
        events = List.wrap(events)
        {Enum.reduce(events, r, &Rounds.apply(&2, &1)), events}
    end
  end

  defp start(r, starter, at \\ @at),
    do:
      run(r, %Commands.StartRounds{
        actor: @actor,
        at: at,
        id: "h",
        thread: "threads/t",
        residents: ["a", "b", "c"],
        starter: starter,
        timeout: 600
      })

  defp spend(r, who, how, at \\ @at),
    do:
      run(r, %Commands.SpendTurn{
        actor: @actor,
        at: at,
        id: "h",
        thread: "threads/t",
        resident_id: who,
        how: how
      })

  defp issued(events), do: for(%Events.RoundTurnIssued{} = e <- events, do: e.resident_id)

  test "the starter's post is her turn; the others follow in order; a running start is nothing" do
    {r, events} = start(%Rounds{}, "b")
    assert issued(events) == ["a"]
    assert {_, []} = start(r, "c")
  end

  test "a token not hers, or past its window, authorizes nothing" do
    {r, _} = start(%Rounds{}, "a")

    assert {_, {:error, %{kind: :gaia_rounds_not_your_turn}}} = spend(r, "c", "posted")

    assert {_, {:error, %{kind: :gaia_rounds_not_your_turn}}} =
             spend(r, "b", "posted", DateTime.add(@at, 600))
  end

  test "each refusal names its check: whose turn until when, no round running, her round turn closed" do
    {_, {:error, %{details: none}}} = spend(%Rounds{}, "a", "skipped")
    assert none[:named] == "no round is running in threads/t"

    {r, _} = start(%Rounds{}, "a")

    assert {_, {:error, %{site: :gaia_rounds_spend_not_yours, details: held}}} =
             spend(r, "c", "posted")

    assert held[:holder] == "b"
    assert held[:until] == DateTime.add(@at, 600)
    assert held[:named] =~ "holds the live turn in threads/t until 2026-11-18T12:10:00Z"

    assert {_, {:error, %{site: :gaia_rounds_spend_expired, details: closed}}} =
             spend(r, "b", "posted", DateTime.add(@at, 600))

    assert closed[:named] == "your round turn 1 closed at 2026-11-18T12:10:00Z"
  end

  test "a thread opted out of before its rounds began is not running: a reply spends nothing, a start begins it" do
    {r, _} =
      run(%Rounds{}, %Commands.OptOutOfRounds{
        actor: @actor,
        at: @at,
        id: "h",
        thread: "threads/t",
        resident_id: "c"
      })

    assert %{stopped: false, live: nil, round: 0} = r.threads["threads/t"]
    assert {_, []} = spend(r, "a", "posted")

    {r, events} = start(r, "a")
    assert [%Events.RoundStarted{round: 1}] = for(%Events.RoundStarted{} = e <- events, do: e)
    assert issued(events) == ["b"]
    assert r.threads["threads/t"].live
  end

  test "a round with output starts the next; a silent round stops; a start resumes" do
    {r, _} = start(%Rounds{}, "a")
    {r, _} = spend(r, "b", "skipped")
    {r, events} = spend(r, "c", "skipped")
    # Round 1 had a's post: round 2, the least recent poster last.
    assert [%Events.RoundStarted{round: 2, order: order}] =
             for(%Events.RoundStarted{} = e <- events, do: e)

    assert List.last(order) == "a"

    {r, _} = Enum.reduce(order, {r, []}, fn who, {r, _} -> spend(r, who, "skipped") end)
    assert r.threads["threads/t"].stopped

    {_, events} = start(r, nil)
    assert [%Events.RoundStarted{round: 3}] = for(%Events.RoundStarted{} = e <- events, do: e)
  end

  # gaia#59 (the witness, 2026-11-19): a post's @mentions take the first
  # turns of the round it starts, in the order named; nobody is dropped.
  test "the mentioned go first, in the order named; the rest follow; none narrowed" do
    {r, events} =
      run(%Rounds{}, %Commands.StartRounds{
        actor: @actor,
        at: @at,
        id: "h",
        thread: "threads/t",
        residents: ["a", "b", "c"],
        starter: nil,
        timeout: 600,
        first: ["c", "b"]
      })

    assert [%Events.RoundStarted{order: ["c", "b", "a"]}] =
             for(%Events.RoundStarted{} = e <- events, do: e)

    assert issued(events) == ["c"]

    # The writer is never first (her post is her turn), and one not in
    # the round (opted out, or no resident) is no turn.
    {_, events} =
      run(r, %Commands.StartRounds{
        actor: @actor,
        at: @at,
        id: "h",
        thread: "threads/u",
        residents: ["a", "b", "c"],
        starter: "b",
        timeout: 600,
        first: ["b", "z"]
      })

    assert issued(events) == ["a"]
  end

  # gaia#60 (the witness, 2026-11-19: "they should get the chance to
  # respond first in that particular round with the choice to opt back
  # in"): named while opted out, a turn in that round alone, never an opt-in.
  test "named while opted out: a granted first turn in that round alone, and still out after it" do
    # Rounds run; c opts out; the rounds run out.
    {r, _} = start(%Rounds{}, "a")

    {r, _} =
      run(r, %Commands.OptOutOfRounds{
        actor: @actor,
        at: @at,
        id: "h",
        thread: "threads/t",
        resident_id: "c"
      })

    {r, _} = spend(r, "b", "skipped")
    {r, _} = Enum.reduce(["b", "a"], {r, []}, fn who, {r, _} -> spend(r, who, "skipped") end)
    assert r.threads["threads/t"].stopped

    # A post naming c starts them again: c first, granted, still out.
    {r, events} =
      run(r, %Commands.StartRounds{
        actor: @actor,
        at: @at,
        id: "h",
        thread: "threads/t",
        residents: ["a", "b", "c"],
        starter: nil,
        timeout: 600,
        first: ["c"]
      })

    assert [%Events.RoundTurnsGranted{residents: ["c"]}] =
             for(%Events.RoundTurnsGranted{} = e <- events, do: e)

    assert issued(events) == ["c"]

    # Her post spends the granted turn; the others follow; she stays out.
    {r, events} = spend(r, "c", "posted")
    assert issued(events) in [["a"], ["b"]]
    assert MapSet.member?(r.threads["threads/t"].optout, "c")

    # The next round is the opted-in residents alone.
    [first_next] = issued(events)
    {r, events} = spend(r, first_next, "skipped")
    [second] = issued(events)
    {_, events} = spend(r, second, "skipped")

    assert [%Events.RoundStarted{order: order}] =
             for(%Events.RoundStarted{} = e <- events, do: e)

    refute "c" in order
  end

  test "a late end is nothing" do
    {r, events} = start(%Rounds{}, "a")
    [%{turn_id: id}] = for %Events.RoundTurnIssued{} = e <- events, do: e
    {r, _} = spend(r, "b", "posted")

    assert [] =
             Rounds.execute(r, %Commands.EndRoundTurn{
               actor: @actor,
               at: @at,
               id: "h",
               turn_id: id,
               outcome: "expired"
             })
  end

  # brain#149: an expiry is a loss, never a decision; a wake that ends
  # after it says how, and an answer it composed is kept for her alone.
  test "a wake's end is recorded only for a turn its window closed, once; a kept answer is hers to post once" do
    {r, events} = start(%Rounds{}, "a")
    [%{turn_id: id}] = for %Events.RoundTurnIssued{} = e <- events, do: e

    late = fn r, kept ->
      run(r, %Commands.EndRoundWakeLate{
        actor: @actor,
        at: @at,
        id: "h",
        turn_id: id,
        kept: kept,
        ref: "t1"
      })
    end

    # Not closed by its window yet: nothing.
    assert {_, []} = late.(r, "Two herons.")

    {r, [%Events.RoundTurnSpent{outcome: "expired"} | _]} =
      run(r, %Commands.EndRoundTurn{
        actor: @actor,
        at: @at,
        id: "h",
        turn_id: id,
        outcome: "expired"
      })

    {r, [%Events.RoundWakeEndedLate{resident_id: "b", kept: "Two herons.", ref: "t1"}]} =
      late.(r, "Two herons.")

    # Once per turn.
    assert {_, []} = late.(r, "Again.")

    posted = fn r, who ->
      run(r, %Commands.MarkKeptAnswerPosted{
        actor: @actor,
        at: @at,
        id: "h",
        turn_id: id,
        resident_id: who,
        number: 3
      })
    end

    assert {_, {:error, %{kind: :gaia_rounds_kept_not_hers}}} = posted.(r, "c")
    {r, [%Events.RoundKeptAnswerPosted{number: 3}]} = posted.(r, "b")
    assert {_, {:error, %{kind: :gaia_rounds_kept_posted}}} = posted.(r, "b")
  end

  test "a wake that ends with nothing after the window keeps nothing: a none, said as one" do
    {r, events} = start(%Rounds{}, "a")
    [%{turn_id: id}] = for %Events.RoundTurnIssued{} = e <- events, do: e

    {r, _} =
      run(r, %Commands.EndRoundTurn{
        actor: @actor,
        at: @at,
        id: "h",
        turn_id: id,
        outcome: "expired"
      })

    {r, [%Events.RoundWakeEndedLate{kept: nil}]} =
      run(r, %Commands.EndRoundWakeLate{
        actor: @actor,
        at: @at,
        id: "h",
        turn_id: id,
        kept: "  ",
        ref: nil
      })

    assert {_, {:error, %{kind: :gaia_rounds_no_kept_answer}}} =
             run(r, %Commands.MarkKeptAnswerPosted{
               actor: @actor,
               at: @at,
               id: "h",
               turn_id: id,
               resident_id: "b",
               number: 1
             })
  end

  test "a skip is a skip: no wake's end is recorded for a turn she passed" do
    {r, events} = start(%Rounds{}, "a")
    [%{turn_id: id}] = for %Events.RoundTurnIssued{} = e <- events, do: e
    {r, [%Events.RoundTurnSpent{outcome: "skipped"} | _]} = spend(r, "b", "skipped")

    assert {_, []} =
             run(r, %Commands.EndRoundWakeLate{
               actor: @actor,
               at: @at,
               id: "h",
               turn_id: id,
               kept: "x",
               ref: nil
             })
  end

  defp direct(r, who),
    do:
      run(r, %Commands.IssueDirectTurn{
        actor: @actor,
        at: @at,
        id: "h",
        thread: "threads/t",
        resident_id: who,
        timeout: 600
      })

  test "a given order is kept as the start names it (gaia#64)" do
    {_r, events} =
      run(%Rounds{}, %Commands.StartRounds{
        actor: @actor,
        at: @at,
        id: "w",
        thread: "threads/step-pool",
        residents: ["c", "a", "b"],
        starter: nil,
        timeout: 600,
        order: "given"
      })

    assert [%Events.RoundStarted{order: ["c", "a", "b"], ordering: "given"} | _] = events
    assert issued(events) == ["c"]
  end

  test "a single turn is hers outside the rounds: spent by her post, it moves no round (gaia#65)" do
    # No rounds at all: her single turn, spent, and nothing else follows.
    {r, [%Events.DirectTurnIssued{resident_id: "b", turn_id: id}]} = direct(%Rounds{}, "b")
    {r, events} = spend(r, "b", "posted")
    assert [%Events.RoundTurnSpent{turn_id: ^id, round: 0, outcome: "posted"}] = events
    assert r.threads == %{}

    # With a round running on a's turn: b's single turn is spent by her
    # post, and the round stays a's.
    {r, _} = start(r, "c")
    {r, _} = direct(r, "b")
    {r, events} = spend(r, "b", "posted")
    assert [%Events.RoundTurnSpent{resident_id: "b", round: 0}] = events
    assert r.threads["threads/t"].live == "2"
    assert issued(elem(spend(r, "a", "posted"), 1)) == ["b"]

    # Ended empty by the platform, a single turn moves nothing on either.
    {r, [%Events.DirectTurnIssued{turn_id: id}]} = direct(r, "c")

    assert [%Events.RoundTurnSpent{round: 0, outcome: "empty"}] =
             Rounds.execute(r, %Commands.EndRoundTurn{
               actor: @actor,
               at: @at,
               id: "h",
               turn_id: id,
               outcome: "empty"
             })
  end
end
