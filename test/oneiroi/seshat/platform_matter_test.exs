defmodule Oneiroi.Seshat.PlatformMatterTest do
  @moduledoc """
  The platform's own front-matter keys (seshat/library#20): one line a
  key, the author's front matter and body untouched byte for byte, and a
  strip that gives back exactly what the author wrote.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Oneiroi.Seshat.Library.PlatformMatter

  @pub %{"commit" => "0123456789abcdef", "at" => "2026-12-31T10:00:00Z", "by" => "resident:x"}

  test "a file with no front matter gets a block of its own, and strips back to itself" do
    text = "# Title\n\nSome words.\n"
    put = PlatformMatter.put(text, "published", @pub)

    assert put =~ ~r/\A---\npublished: \{.*\}\n---\n# Title/
    assert PlatformMatter.get(put, "published") == @pub
    assert PlatformMatter.strip(put) == text
    assert PlatformMatter.delete(put, "published") == text
  end

  test "the author's front matter and body stay byte for byte" do
    text = "---\ntitle: Mine\nsource: a:b@1234567\n\n---\n\nBody: here.\n---\nmore\n"
    put = PlatformMatter.put(text, "published", @pub)

    assert put =~ "title: Mine\nsource: a:b@1234567\n\npublished: "
    assert PlatformMatter.strip(put) == text
    assert PlatformMatter.delete(put, "published") == text
    assert PlatformMatter.get(text, "published") == nil
  end

  test "put replaces the key, never adds a second" do
    text = "---\ntitle: T\n---\nx\n"
    once = PlatformMatter.put(text, "published", @pub)
    twice = PlatformMatter.put(once, "published", %{"commit" => "fedcba9876543210"})

    assert length(String.split(twice, "published: ")) == 2
    assert PlatformMatter.get(twice, "published") == %{"commit" => "fedcba9876543210"}
    assert PlatformMatter.strip(twice) == text
  end

  test "two platform keys are independent, and strip takes both" do
    text = "words\n"

    both =
      text
      |> PlatformMatter.put("published", @pub)
      |> PlatformMatter.put("classification", %{"domain" => "d"})

    assert PlatformMatter.get(both, "classification") == %{"domain" => "d"}
    assert PlatformMatter.get(PlatformMatter.delete(both, "classification"), "published") == @pub
    assert PlatformMatter.strip(both) == text
  end

  test "CRLF files keep their line endings" do
    text = "---\r\ntitle: T\r\n---\r\nbody\r\n"
    put = PlatformMatter.put(text, "published", @pub)

    assert put =~ "title: T\r\npublished: "
    assert PlatformMatter.get(put, "published") == @pub
    assert PlatformMatter.strip(put) == text

    plain = "body\r\nline\r\n"
    assert PlatformMatter.strip(PlatformMatter.put(plain, "published", @pub)) == plain

    assert PlatformMatter.put(plain, "published", @pub) =~
             ~r/\A---\r\npublished: .*\r\n---\r\nbody/
  end

  test "a body that starts with a --- rule is a body" do
    text = "---\n\nA paragraph after a rule, with a colon: here and there.\n\n---\n\nmore\n"
    put = PlatformMatter.put(text, "published", @pub)

    assert String.starts_with?(put, "---\npublished: ")
    assert PlatformMatter.get(put, "published") == @pub
    assert PlatformMatter.strip(put) == text
    assert PlatformMatter.strip(text) == text
    assert PlatformMatter.delete(text, "published") == text
  end

  test "an unclosed block is no front matter" do
    text = "---\ntitle: never closed\n"
    assert PlatformMatter.strip(text) == text
    assert PlatformMatter.strip(PlatformMatter.put(text, "published", @pub)) == text
  end

  test "an author's own key of the same name is hers" do
    text = "---\npublished: false\ntitle: T\n---\nbody\n"

    assert PlatformMatter.get(text, "published") == nil
    assert PlatformMatter.strip(text) == text
    assert PlatformMatter.delete(text, "published") == text
    put = PlatformMatter.put(text, "published", @pub)
    assert put =~ "published: false\n"
    assert PlatformMatter.get(put, "published") == @pub
    assert PlatformMatter.strip(put) == text
  end

  test "an unreadable value reads as nil" do
    assert PlatformMatter.get("---\npublished: not json\n---\nx", "published") == nil
  end

  property "put then strip is the identity, whatever the words" do
    check all(
            body <- string(:printable, max_length: 80),
            author <- one_of([constant(""), constant("---\ntitle: T\n---\n")]),
            commit <- string(?a..?f, length: 12)
          ) do
      text = author <> body
      put = PlatformMatter.put(text, "published", %{"commit" => commit})

      assert PlatformMatter.get(put, "published") == %{"commit" => commit}
      assert PlatformMatter.strip(put) == PlatformMatter.strip(text)
      assert PlatformMatter.delete(put, "published") == PlatformMatter.strip(text)
    end
  end
end
