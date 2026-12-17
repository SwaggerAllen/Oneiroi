defmodule Oneiroi.Janus.JudgingAfterRoomTest do
  @moduledoc """
  A judge's own judging view and results stay readable once judging
  closes, through the room and every later step of the episode
  (janus#111, platform report 45): the room is argued from them. They
  read nothing again once she is screened anew.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  test "the room open, each judge still reads their judging view, revealed" do
    ctx = Succession.at(:deliberating)

    for {party, _who} <- Succession.judges(ctx) do
      assert %{revealed: true, units: [_ | _]} = Janus.judging(ctx.id, party)
    end
  end

  test "deciding, the view still reads" do
    ctx = Succession.at(:deciding)
    [{party, _who} | _] = Succession.judges(ctx)
    assert %{revealed: true} = Janus.judging(ctx.id, party)
  end

  test "before screening, nothing reads" do
    ctx = Succession.at(:prepared)
    [{party, _who} | _] = Succession.judges(ctx)
    assert Janus.judging(ctx.id, party) == nil
  end

  test "the room open, a resident judge reads judge and results through the tools" do
    ctx = Succession.at(:deliberating)
    s = ctx.scarlett

    refute tool(s, "succession_judge", %{operation: "read", resident: "Lily"}) =~ "There is no"
    refute tool(s, "succession_results", %{resident: "Lily"}) =~ "There is no"
  end

  test "before screening, the refusal names the stage (janus#114)" do
    ctx = Succession.at(:prepared)
    s = ctx.scarlett

    assert tool(s, "succession_judge", %{operation: "list", resident: "Lily"}) =~
             "Screening has not started there: the succession is at"
  end
end
