defmodule Oneiroi.Janus.JudgingAfterRoomTest do
  @moduledoc """
  A judge's own judging view and results stay readable once judging
  closes, through the room and every later step of the episode
  (janus#111, platform report 45): the room is argued from them. They
  read nothing again once she is screened anew.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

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
end
