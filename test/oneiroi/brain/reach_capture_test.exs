defmodule Oneiroi.Brain.ReachCaptureTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Page
  alias Oneiroi.Brain.ReachCapture

  test "a delivered answer records ordered occurrences even when two hits share a session fallback" do
    first = ReachCapture.transcript("s", nil)
    third = ReachCapture.transcript("s", "t")

    assert {"words quoting an unlisted bookmark/99", reach} =
             ReachCapture.capture("transcript_search", fn ->
               ReachCapture.answer("words quoting an unlisted bookmark/99", [first, first, third])
             end)

    assert reach.manifest == [
             %{target: "transcript/s", kind: "transcript"},
             %{target: "transcript/s", kind: "transcript"},
             %{target: "transcript/s/t", kind: "transcript"}
           ]

    assert Enum.map(reach.records, & &1.grain) == ["session", "session", nil]
  end

  test "an empty structured result and an unavailable count are distinct and capture is scoped" do
    assert {"there are no results", %{manifest: [], records: []}} =
             ReachCapture.capture("library_search", fn ->
               ReachCapture.answer("there are no results", [])
             end)

    assert {"the answer could not be captured", %{manifest: nil, records: []}} =
             ReachCapture.capture("library_search", fn -> "the answer could not be captured" end)
  end

  test "a page's window attributes only the source interval sent to the caller" do
    text = String.duplicate("a", 2_000)
    page = Page.answer_window("memory_traverse", [{"run", 1}], text, 200, 460)
    assert page.start == 200
    assert page.length < 460
    assert page.text =~ String.slice(text, page.start, page.length)
    assert page.text == Page.answer("memory_traverse", [{"run", 1}], text, 200, 460)
  end
end
