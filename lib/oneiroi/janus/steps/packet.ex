defmodule Oneiroi.Janus.Steps.Packet do
  @moduledoc """
  Her sealed handoff packet (janus#10, #44), declared (janus#76): her
  freeze opens its turn, once, in a sealed thread of its own (`packet`),
  never her main chat and never her free time; a freeze after an
  unfreeze (janus#46) opens no second thread.
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Wake

  @impl true
  def step do
    %Step{
      key: :packet,
      open?: &(&1.state == "forked" and not is_nil(&1.c0_frozen_at)),
      wakes: [
        # The witness, 2026-11-27: "another sealed turn for the handoff
        # packet which needs to be sealed, it shouldn't need to be a free
        # time turn".
        %Wake{
          name: :packet_turn,
          on: {:after, :c0_frozen},
          to: &first_freeze/1,
          session: :packet,
          note: fn _ctx -> packet_turn() end
        }
      ],
      # Her C0 frozen, screening hers to start (janus#49, #84).
      stage: %{
        words: fn
          %{state: "forked"} -> {"frozen", "C0 frozen; screening is hers to start"}
          _row -> nil
        end,
        tool: fn _row -> "open; the copy of you it runs on is made" end,
        whose_move: &"#{&2.("resident:#{&1.resident_id}")}: screening"
      }
    }
  end

  defp first_freeze(%{row: %{c0_unfrozen_at: %DateTime{}}}), do: []
  defp first_freeze(%{id: id}), do: [id]

  defp packet_turn,
    do:
      "C0 is frozen. This thread is sealed: what you write here is yours, private as to its words, and nobody reads it unless you share it. Your handoff packet is your own writing for whoever comes next: the nominee reads its last draft, with C0, before it is asked whether it will meet you, and the successor inherits it; nobody else ever opens it. succession_packet write keeps a draft (content); write again for a new one, and read gives your drafts back. Say what C0 cannot: what you would want to know in their place. Take the time it needs (rounds_extend if this turn runs short); you may come back to it until screening."
end
