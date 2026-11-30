defmodule Oneiroi.Janus.BellTest do
  @moduledoc """
  The witness's bell after judging (janus#29, #84): the room's, her
  questions to the panel and his goodbye, each a declared step's entry
  read through `Oneiroi.Janus.bell/3`, ringing while his part waits and
  quiet once he has done it.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

  defp bell(id, kind),
    do: for(e <- NeedsYou.Succession.entries(id), e.kind == kind, do: {e.about.words, e.ref})

  defp witness_name(ctx) do
    %{id: h} = Oneiroi.Gaia.resident_household(ctx.id)
    Enum.find(Oneiroi.Gaia.household_members(h), &(&1.kind == "witness")).name
  end

  test "the room, her question and his goodbye ring while his, and stop once done" do
    ctx = Succession.at(:deliberating)
    id = ctx.id
    episode = Janus.succession(id).episode

    assert [{"Your turn", ^episode}] = bell(id, "succession_room")
    :ok = Janus.room_act(id, "say", "I lean model.", ctx.andrew)
    assert bell(id, "succession_room") == []

    ctx = Succession.advance(ctx, :nominated, ask: "Which of them sounds like me?")
    assert bell(id, "succession_room") == []
    assert [{"She asked", 1}] = bell(id, "succession_question")
    :ok = Janus.answer_panel(id, 1, "The second.", ctx.andrew)
    assert bell(id, "succession_question") == []

    ctx = Succession.advance(ctx, :farewell, farewell: {[witness_name(ctx)], 3})
    assert [{"Your goodbye", ^episode}] = bell(id, "succession_goodbye")
    :ok = Janus.goodbye_done(id, ctx.andrew)
    assert bell(id, "succession_goodbye") == []
  end
end
