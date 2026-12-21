defmodule OneiroiWeb.LibraryTest do
  @moduledoc "The library over HTTP: a write, the listing with unadopted files, the document with its references, review and publish copy, search, publish, discussions, the index by hand."
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Fixtures

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Oneiroi.Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", actor)
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(resident.id, account.id, actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    conn =
      login(account)

    {:ok, conn: conn, id: resident.id, slug: resident.slug, key: key, dir: dir, actor: actor}
  end

  test "the library's routes", %{conn: conn, id: id, slug: slug, key: key, dir: dir} do
    base = "/v1/residents/#{id}/library"
    spec = OneiroiWeb.ApiSpec.spec()

    assert %{"path" => "writing/a.md", "changed" => true, "indexed" => true} =
             conn
             |> put("#{base}/documents/writing/a.md", %{content: "# A\n\nSee #{slug}:bookmark/9."})
             |> json_response(200)

    assert conn |> put("#{base}/documents/mail/x/y.md", %{content: "x"}) |> json_response(422)
    assert conn |> put("#{base}/documents/writing/a.png", %{content: "x"}) |> json_response(422)

    File.mkdir_p!(Path.join(dir, "wiki"))
    File.write!(Path.join(dir, "wiki/w.md"), "# W\n\nA page.")

    assert %{
             "kinds" => kinds,
             "documents" => [%{"path" => "writing/a.md", "status" => "draft", "title" => "A"}],
             "unadopted" => ["wiki/w.md"],
             "runs" => [%{"outcome" => "ok"} | _]
           } =
             index =
             conn |> get(base) |> json_response(200)

    assert_schema(index, "LibraryIndex", spec)

    assert Enum.any?(kinds, &(&1["kind"] == "writing" and &1["cites"]))

    assert %{"path" => "wiki/w.md", "adopted" => true} =
             conn |> post("#{base}/adopt", %{path: "wiki/w.md"}) |> json_response(200)

    assert conn |> post("#{base}/adopt", %{path: "wiki/none.md"}) |> json_response(404)

    assert %{
             "document" => %{"kind" => "writing"},
             "content" => "# A" <> _,
             "references" => [
               %{"target" => target, "resolved" => false, "reason" => "no bookmark 9"}
             ]
           } =
             conn |> get("#{base}/documents/writing/a.md") |> json_response(200)

    assert target == "#{slug}:bookmark/9"
    assert conn |> get("#{base}/documents/writing/none.md") |> json_response(404)

    assert %{"rendered" => rendered, "status" => "draft"} =
             conn |> get("#{base}/review/writing/a.md") |> json_response(200)

    assert rendered =~ "unresolved, no bookmark 9"

    assert %{"content" => "# A\n\nSee."} =
             conn |> get("#{base}/publish-copy/writing/a.md") |> json_response(200)

    assert [
             %{
               "path" => "wiki/w.md",
               "indexed_path" => "wiki/w.md",
               "lineage" => lineage,
               "ordinal" => 2,
               "text" => "A page."
             }
             | _
           ] =
             hits =
             conn |> get("#{base}/search", %{q: "page"}) |> json_response(200)

    assert is_binary(lineage)
    Enum.each(hits, &assert_schema(&1, "LibraryHit", spec))

    assert [%{"from_path" => "writing/a.md"}] =
             conn
             |> get("#{base}/cited-by", %{target: "#{slug}:bookmark/9"})
             |> json_response(200)

    assert conn
           |> post("#{base}/publish", %{path: "writing/a.md", url: "https://p.test/a"})
           |> response(204)

    assert conn
           |> post("#{base}/publish", %{path: "wiki/w.md", url: "https://p.test/w"})
           |> json_response(422)

    assert conn
           |> post("#{base}/discussions", %{path: "writing/a.md", session_key: key})
           |> response(204)

    assert conn
           |> post("#{base}/discussions", %{path: "writing/none.md", session_key: key})
           |> json_response(404)

    assert %{
             "document" => %{"status" => "published", "published_url" => "https://p.test/a"},
             "discussions" => [%{"session_key" => ^key}]
           } =
             conn |> get("#{base}/documents/writing/a.md") |> json_response(200)

    assert %{"scanned" => 2, "embedded" => 0} =
             conn |> post("#{base}/index") |> json_response(200)
  end

  # seshat#50 (the witness, 2026-11-09, Lily's letter #401): a document's
  # file, raw, the bytes the repository holds.
  test "a document downloads as its file, byte for byte", %{conn: conn, id: id, dir: dir} do
    base = "/v1/residents/#{id}/library"
    words = "---\ntitle: Ünïcode & spaces\n---\n# A\n\nLine with trailing space \n\n\tTab.\n"

    assert conn
           |> put("#{base}/documents/design/my-spec.md", %{content: words})
           |> json_response(200)

    resp = get(conn, "#{base}/download/design/my-spec.md")
    assert resp.status == 200
    assert resp.resp_body == File.read!(Path.join(dir, "design/my-spec.md"))
    assert [disposition] = get_resp_header(resp, "content-disposition")
    assert disposition == ~s(attachment; filename="my-spec.md")
    assert [type] = get_resp_header(resp, "content-type")
    assert type =~ "application/octet-stream"

    assert conn |> get("#{base}/download/design/none.md") |> response(404)
  end

  test "a citation followed for the signed-in reader: its label, notices and where it opens, or its reason (seshat#146, #147, #152)",
       %{conn: conn, id: id, slug: slug, actor: actor} do
    base = "/v1/residents/#{id}/library"
    spec = OneiroiWeb.ApiSpec.spec()

    conn
    |> put("#{base}/documents/scratch/a.md", %{content: "# A\n\nWords."})
    |> json_response(200)

    assert %{
             "citation" => cite,
             "resolved" => true,
             "label" => "A",
             "notices" => [%{"reason" => "anchor_not_found", "words" => "anchor not found"}],
             "opens" => %{"scope" => ^slug, "kind" => "scratch", "path" => "scratch/a.md"},
             "content" => nil,
             "reason" => nil
           } =
             followed =
             conn
             |> get("#{base}/follow", %{citation: "#{slug}:scratch/a.md#cellar"})
             |> json_response(200)

    assert cite == "#{slug}:scratch/a.md#cellar"
    assert_schema(followed, "CitationFollow", spec)

    assert %{
             "resolved" => false,
             "reason" => "unknown_scope",
             "words" => "unknown scope",
             "opens" => nil
           } =
             unresolved =
             conn
             |> get("#{base}/follow", %{citation: "nobody-at-all:writing/x.md"})
             |> json_response(200)

    assert_schema(unresolved, "CitationFollow", spec)

    # A blocked sender's message, followed by the witness (xenia#25): his
    # blocked row, its number in `opens`, nothing marked.
    :ok = Oneiroi.Xenia.block(id, "email", "spam@example.com", nil, "no", actor)

    {:ok, [{:ok, n}]} =
      Oneiroi.Xenia.receive_messages(
        id,
        [
          %{
            platform: "email",
            account: "lily@example.com",
            external_id: "m-1",
            sender: "spam@example.com",
            sender_name: "Spam",
            verified: true,
            thread: "t-1",
            subject: "buy",
            text: "Buy now.",
            sent_at: ~U[2026-11-02 18:00:00Z]
          }
        ],
        Oneiroi.Actor.new(:hands, "reader")
      )

    assert %{
             "resolved" => true,
             "opens" => %{"kind" => "message", "number" => ^n},
             "content" => row
           } =
             message =
             conn
             |> get("#{base}/follow", %{citation: "#{slug}:message/#{n}"})
             |> json_response(200)

    assert row =~ "a blocked sender" and not (row =~ "Buy now.")
    assert_schema(message, "CitationFollow", spec)
  end
end
