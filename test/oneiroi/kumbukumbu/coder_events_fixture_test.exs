defmodule Oneiroi.Kumbukumbu.CoderEventsFixtureTest do
  @moduledoc """
  A coder's conversation as its records export writes it
  (`test/fixtures/sima_qian/coder/events.jsonl`, kumbukumbu#169 to #171):
  a turn started and captured at the versions before a turn carried its
  runtime facts, a letter at the version before a letter carried its
  step, then every event the coder's turns, leases, delegations,
  attempts, limits, letter routing, wakes and permission prompts write
  today. Each line
  decodes through the store's serializer and its upcaster into today's
  struct: the older ones with their added fields nil, the instants
  restored.
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.Events.Memory

  @fixture Path.expand("../../fixtures/sima_qian/coder/events.jsonl", __DIR__)
  @self "4c6e3271-f05a-4d52-aee6-3c73f4b89f8f"

  defp decoded do
    @fixture
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.map(fn line ->
      json = Jason.decode!(String.replace(line, "$self", @self))
      data = Map.merge(json["data"], %{"actor" => json["actor"], "at" => json["at"]})
      event = JsonSerializer.deserialize(Jason.encode!(data), type: "Elixir." <> json["type"])
      {json["version"], Upcaster.upcast(event, %{})}
    end)
  end

  test "every line is a declared kumbukumbu event at a version the store still reads" do
    declared = Map.new(Oneiroi.Kumbukumbu.events())

    for {version, %module{}} <- decoded() do
      assert Map.has_key?(declared, module), "#{inspect(module)} is in no events/0"
      assert version <= module.__version__()

      assert version == module.__version__() or
               Upcaster.impl_for(struct(module)) != Upcaster.Any
    end
  end

  test "the older turn and letter read today's fields nil, the instants restored" do
    events = decoded()

    assert [
             {1, %Events.TurnStarted{runtime_turn_id: nil, model: nil, lease_id: nil}},
             {2, captured}
           ] =
             Enum.take(events, 2)

    assert %Events.TurnCaptured{runtime_turn_id: nil, ending: nil, stopped: nil, model: nil} =
             captured

    assert %DateTime{} = captured.started_at

    assert {8, %Memory.HouseLetterSent{step: nil, to: "coder", sealed: false}} =
             Enum.at(events, 2)
  end

  test "today's coder events carry their facts" do
    by = Map.new(decoded(), fn {_v, %module{} = e} -> {module, e} end)

    assert %Events.TurnStarted{model: "gpt-6.3-astra", runtime_turn_id: "rt-1"} =
             by[Events.TurnStarted]

    assert %Events.TurnCaptured{model: "gpt-6.3-astra", ending: "stop"} =
             by[Events.TurnCaptured]

    assert %Events.LimitReported{runtime: "codex", reset: %DateTime{}} = by[Events.LimitReported]

    assert %Events.Delegated{outcome: "limited", started: %DateTime{}, ended: %DateTime{}} =
             by[Events.Delegated]

    assert %Events.TurnClosed{how: "stop"} = by[Events.TurnClosed]

    assert %Memory.LetterRouted{to_session: "k1", step: %{task: 123}} =
             by[Memory.LetterRouted]

    assert %Memory.WakeAnswered{wake_id: "w1"} = by[Memory.WakeAnswered]

    assert %Events.CoderPermissionAsked{turn_ref: "t-new", task: 123, act: "123.8"} =
             by[Events.CoderPermissionAsked]

    assert %Events.CoderPermissionAnswered{decision: "allow", answered_by: "witness"} =
             by[Events.CoderPermissionAnswered]

    assert %Events.CoderPermissionSettled{outcome: "applied"} = by[Events.CoderPermissionSettled]

    for module <- [
          Events.AttemptRecorded,
          Events.AttemptsTerminated,
          Events.DelegationStarted,
          Events.SessionEnded,
          Events.SessionResumed,
          Memory.WakeIssued
        ],
        do: assert(Map.has_key?(by, module), "#{inspect(module)} missing from the fixture")
  end
end
