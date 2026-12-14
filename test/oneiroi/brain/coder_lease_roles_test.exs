defmodule Oneiroi.Brain.CoderLeaseRolesTest do
  @moduledoc """
  The lease is her primary's alone (brain#191, kumbukumbu#170): a turn
  in a runtime her roles do not name primary carries none. Cross-system:
  it holds once memory mints by `AgathosDaimon.coders/1` rather than by
  wave 0's every-coder-runtime rule, so it runs after memory's build is
  merged.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  test "a turn of a runtime that is not her primary carries no lease" do
    witness = Fixtures.account!()
    id = Fixtures.resident!(witness).id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id)
    # Codex registered first, so it is her primary (registration order,
    # never set); the clock moves so the two registrations are ordered.
    {:ok, _token} = AgathosDaimon.register_adapter(id, "coder-codex", "brain", actor)
    Clock.Fake.advance(60)
    {:ok, _token} = AgathosDaimon.register_adapter(id, "coder-claude-code", "brain", actor)
    assert AgathosDaimon.coders(id).primary == "codex"

    {:ok, key} =
      Kumbukumbu.open_adapter(id, "coder-claude-code", [witness.id], brain,
        runtime: "claude-code",
        label: "lily-code"
      )

    {:ok, turn} =
      Oneiroi.Brain.adapter_turn(id, key, "hello", brain,
        runtime: "claude-code",
        adapter: "coder-claude-code"
      )

    refute turn.text =~ ~r/Delegation lease for this turn: [0-9a-f]{32}/

    refute "delegation_lease" in Enum.map(
             Kumbukumbu.injections({:account, witness.id}, turn.turn_ref),
             & &1.label
           )
  end
end
