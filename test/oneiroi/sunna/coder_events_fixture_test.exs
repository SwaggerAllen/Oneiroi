defmodule Oneiroi.Sunna.CoderEventsFixtureTest do
  @moduledoc """
  Her coder's queue and roles events as the store holds them
  (`test/fixtures/sima_qian/queue/coder_events.jsonl`, sunna#217 to
  #219): an assignment written with the old spelling and a block at the
  version before a block carried its source, then every event the
  bindings, the primary's limit, the bell's records and the roles write
  today. Each line decodes through the store's serializer and its
  upcaster into today's struct: the old spelling read as `coder:<id>`,
  the older block with its source nil, the instants restored.
  """
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.AgathosDaimon.Events, as: A
  alias Oneiroi.Sunna.Events, as: W
  alias Oneiroi.Sunna.Events.Queue, as: Q

  @fixture Path.expand("../../fixtures/sima_qian/queue/coder_events.jsonl", __DIR__)
  @self "4c6e3271-f05a-4d52-aee6-3c73f4b89f8f"
  @household "6a1f3d2b-6f0e-4d8a-9c55-2f3e1b7c8d90"

  defp decoded do
    @fixture
    |> File.read!()
    |> String.replace("$self", @self)
    |> String.replace("$household", @household)
    |> String.split("\n", trim: true)
    |> Enum.map(fn line ->
      json = Jason.decode!(line)
      data = Map.merge(json["data"], %{"actor" => json["actor"], "at" => json["at"]})
      event = JsonSerializer.deserialize(Jason.encode!(data), type: "Elixir." <> json["type"])
      {json["version"], Upcaster.upcast(event, %{})}
    end)
  end

  defp declared do
    for system <- [Oneiroi.Sunna, Oneiroi.AgathosDaimon],
        pair <- system.events(),
        into: %{},
        do: pair
  end

  test "every line is a declared event at a version the store still reads" do
    declared = declared()

    for {version, %module{}} <- decoded() do
      assert Map.has_key?(declared, module), "#{inspect(module)} is in no events/0"
      assert version <= module.__version__()
    end
  end

  test "the old spelling reads as coder:<id>, and the older block has no source" do
    [{1, assigned}, {1, blocked} | _] = decoded()
    assert %Q.ActivityAssigned{assignee: assignee} = assigned
    assert assignee == "coder:" <> @self
    assert %Q.ActivityBlocked{source: nil, reason: "stuck"} = blocked
  end

  test "today's events carry their facts" do
    by = Map.new(decoded(), fn {v, %module{} = e} -> {{module, v}, e} end)

    assert %Q.StepBound{session_key: nil, runtime: "codex", letters: []} = by[{Q.StepBound, 1}]
    assert %Q.BindingSettled{session_key: "k1", letters: [41]} = by[{Q.BindingSettled, 1}]
    assert %Q.BindingEnded{reason: "exit"} = by[{Q.BindingEnded, 1}]
    assert %Q.BindingResumed{session_key: "k1"} = by[{Q.BindingResumed, 1}]

    # The store's serializer reads a map's keys as atoms; the task's fold
    # reads either.
    assert %Q.ActivityBlocked{source: %{kind: "limit", turn_ref: "t1"}} =
             by[{Q.ActivityBlocked, 2}]

    assert %Q.LimitBlockRefused{act: "123.9", turn_ref: "t1"} = by[{Q.LimitBlockRefused, 1}]
    assert %W.CoderNoticed{kind: "coder_limit", ref: "k1/t1"} = by[{W.CoderNoticed, 1}]

    assert %A.CodersAssigned{primary: "claude-code", secondaries: ["codex"], cap: 4} =
             by[{A.CodersAssigned, 1}]

    assert %A.SecondaryLimited{reset: %DateTime{}, runtime: "codex"} = by[{A.SecondaryLimited, 1}]
    assert %A.SecondaryLimitCleared{reason: "witness"} = by[{A.SecondaryLimitCleared, 1}]

    assert %A.AdapterRenamed{from: "coding-agent", to: "coder-claude-code"} =
             by[{A.AdapterRenamed, 1}]
  end
end
