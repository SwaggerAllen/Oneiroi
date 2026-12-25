defmodule Oneiroi.Seshat.WordsTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Seshat.Words

  test "front matter renders and parses back, each value on one line" do
    text = Words.render([{"title", "A\n  title "}, {"by", "Lily"}], "Body.\n\n")

    assert text == "---\ntitle: A title\nby: Lily\n---\n\nBody.\n"
    assert Words.front_matter(text) == {%{"title" => "A title", "by" => "Lily"}, "Body.\n"}
    assert Words.front_matter("no fences") == {%{}, "no fences"}
  end

  test "values" do
    assert Words.iso(~U[2026-12-25 10:00:00.123456Z]) == "2026-12-25T10:00:00Z"
    assert Words.iso(nil) == nil
    assert Words.positive_integer(3) == 3
    assert Words.positive_integer(0) == nil
    assert Words.optional_field("to", nil) == []
    assert Words.optional_field("to", "x") == [{"to", "x"}]
    assert Words.short_sha("0123456789abcdef") == "0123456789ab"
    assert Words.draft_suffix(nil) == ""
    assert Words.draft_suffix("0123456789abcdef") == ", draft 0123456789ab"
    assert Words.blank("  ") == nil
    assert Words.one_line(" a\n b ") == "a b"
  end

  test "a title and a text are checked, naming what is wrong" do
    assert Words.check_title("A title") == :ok
    assert {:error, %{site: :seshat_household_title_missing}} = Words.check_title(nil)

    assert {:error, %{site: :seshat_household_title_long}} =
             Words.check_title(String.duplicate("a", 201))

    assert Words.check_text("", true) == :ok
    assert {:error, %{site: :seshat_household_text_missing}} = Words.check_text(" ", false)
  end

  test "paths" do
    assert Words.thread_path("threads/a-b/trunk.md") == "threads/a-b"
    assert Words.thread_path("a-b") == "threads/a-b"
    assert Words.thread_path("contract") == nil
    assert Words.thread_path(nil) == nil
    assert Words.reply_path("threads/a", 7, "Lily Q") == "threads/a/replies/0007-lily-q.md"
    assert Words.slug("!!!") == "post"
    assert Words.post_path?("threads/a/trunk.md")
    refute Words.post_path?("threads/a/reacts.md")
    assert {:error, _} = Words.no_thread("threads/x")
  end

  test "a loaded thread" do
    t = %{
      trunk: %{
        meta: %{"title" => "T", "by" => "A", "by_id" => "a", "posted_at" => "now"},
        body: "Hi"
      },
      replies: [
        %{meta: %{"reply" => "2", "by" => "B", "by_id" => "b", "at" => "later"}, body: "Yo"}
      ]
    }

    assert Words.thread_kind(t) == "house"
    assert Words.house_thread?(t)
    assert Words.thread_task(%{"thread_kind" => "task", "task" => "12"}) == 12
    assert Words.poster_ids(t) == ["a", "b"]
    assert Words.last_reply(t) == 2
    assert Words.thread_text("threads/t", t, nil, nil) =~ "--- Reply #2 by B at later:\nYo"
    assert %{count: 1, latest: 2} = Words.replies_after(t, nil, 1)
    assert %{present: false, writing_turn: nil} = Words.posted_document("p.md", nil, nil)
  end
end
