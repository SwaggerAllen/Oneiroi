defmodule Oneiroi.SimaQian.MemoryReportsFixtureTest do
  use ExUnit.Case, async: true

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Kumbukumbu.Events.RetrievalRecorded
  alias Oneiroi.Seshat.Events.MemoryConsentChanged
  alias Oneiroi.Seshat.Events.MemoryEffectMoved
  alias Oneiroi.Seshat.Events.MemoryFiled

  @fixture Path.expand("../../fixtures/sima_qian/memory_reports/events.jsonl", __DIR__)

  test "legacy filings and retrievals upcast alongside new effects and moves" do
    assert MemoryConsentChanged.__version__() == 2

    assert [
             {1, %MemoryFiled{effect: nil}},
             {5, %RetrievalRecorded{reports: nil}},
             {1, %MemoryEffectMoved{move: "activate", number: 1, at: %DateTime{}}},
             {2, %MemoryFiled{effect: effect}},
             {6, %RetrievalRecorded{learning: true, reports: nil}},
             {7, %RetrievalRecorded{learning: true, reports: reports}},
             {1,
              %MemoryConsentChanged{decision: "withdraw", showing: false, showing_before: nil} =
                old}
           ] = Enum.map(File.stream!(@fixture), &decode/1)

    assert Upcaster.impl_for!(old) ==
             Commanded.Event.Upcaster.Oneiroi.Seshat.Events.MemoryConsentChanged

    assert %{"family" => "face"} = Jason.decode!(Jason.encode!(effect))
    assert %{"index:bookmark/1" => [%{"filing" => 1}]} = Jason.decode!(Jason.encode!(reports))
  end

  defp decode(line) do
    json = Jason.decode!(String.replace(line, "$self", "4c6e3271-f05a-4d52-aee6-3c73f4b89f8f"))
    data = Map.merge(json["data"], Map.take(json, ~w(actor at)))
    event = JsonSerializer.deserialize(Jason.encode!(data), type: "Elixir." <> json["type"])
    {json["version"], Upcaster.upcast(event, %{})}
  end
end
