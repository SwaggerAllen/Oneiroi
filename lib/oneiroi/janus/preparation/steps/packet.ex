defmodule Oneiroi.Janus.Preparation.Steps.Packet do
  @moduledoc """
  Her sealed handoff packet (janus#10, #44), declared (janus#76): her
  freeze opens its turn, once, in a sealed thread of its own (`packet`),
  never her main chat and never her free time; a freeze after an
  unfreeze (janus#46) opens no second thread.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Workspace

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
          note: &packet_turn/1
        }
      ],
      # Her C0 frozen, screening hers to start (janus#49, #84).
      stage: %{
        key: fn
          %{state: "forked"} -> "frozen"
          _row -> nil
        end,
        whose_move: &"#{&2.("resident:#{&1.resident_id}")}: screening"
      }
    }
  end

  defp first_freeze(%{row: %{c0_unfrozen_at: %DateTime{}}}), do: []
  defp first_freeze(%{id: id}), do: [id]

  # Who reads it is said from `Readers`' rule (janus#120).
  @doc false
  def packet_turn(%{id: id}),
    do:
      "C0 is frozen. This thread is sealed. #{Workspace.who_reads(id, "packet", "resident:#{id}")} Your handoff packet is your own writing for whoever comes next, and the successor inherits it. succession (action: \"packet\", operation: \"write\", content) keeps a draft (content); write again for a new one, and read gives your drafts back. Say what C0 cannot: what you would want to know in their place. Take the time it needs (rounds (action: extend) if this turn runs short); you may come back to it until screening."
end
