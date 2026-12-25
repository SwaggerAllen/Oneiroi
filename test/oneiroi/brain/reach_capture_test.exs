defmodule Oneiroi.Brain.ReachCaptureTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Toolkit.Page
  alias Oneiroi.Brain.Toolkit.ReachCapture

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

  test "cited-by keeps first appearance order and prefers a resolving target occurrence" do
    gone = ReachCapture.record("writing", "former", resolves: false)
    working = ReachCapture.record("writing", "former")
    source = ReachCapture.record("bookmark", 1)

    assert {_, %{records: [^working, ^source]}} =
             ReachCapture.capture("library_cited_by", fn ->
               ReachCapture.answer("structured lines", [gone, source, working])
             end)

    assert {_, %{records: [^gone]}} =
             ReachCapture.capture("library_cited_by", fn ->
               ReachCapture.answer("unresolvable citation", [gone])
             end)
  end

  test "a page's window attributes only the source interval sent to the caller" do
    text = String.duplicate("a", 2_000)
    page = Page.answer_window("memory_traverse", [{"run", 1}], text, 200, 460)
    assert page.start == 200
    assert page.length < 460
    assert page.text =~ String.slice(text, page.start, page.length)
    assert page.text == Page.answer("memory_traverse", [{"run", 1}], text, 200, 460)
  end

  test "generic library pages keep only complete delivered identities at the true offset" do
    first = ReachCapture.document("design/first.md")
    later = ReachCapture.document("design/later.md")
    first_line = "[design/first.md] " <> String.duplicate("é", 1_000) <> "\n"
    start = String.length(first_line)

    read = fn from ->
      ReachCapture.capture("library_search", fn ->
        whole =
          ReachCapture.fragments([
            {first_line, "[design/first.md]", [first]},
            {"[design/later.md] its words", "[design/later.md]", [later]},
            {"\n[design/later.md] another hit", "\n[design/later.md]", [later]}
          ])

        "library_search"
        |> Page.answer_window([], whole, from, 460)
        |> ReachCapture.page()
      end)
    end

    assert {first_page, %{records: [^first]}} = read.(nil)
    assert first_page =~ "[design/first.md]"
    refute first_page =~ "[design/later.md]"

    assert {last_page, %{records: [^later], manifest: [%{target: "design/later"}]}} = read.(start)
    assert last_page =~ "[design/later.md]"
    refute last_page =~ "[design/first.md]"

    assert {_page, %{records: [], manifest: []}} = read.(start + 40)
    assert {_refused, %{records: [], manifest: []}} = read.(10_000)
  end
end
