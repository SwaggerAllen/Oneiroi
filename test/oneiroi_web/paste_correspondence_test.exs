defmodule OneiroiWeb.PasteCorrespondenceTest do
  @moduledoc "One-message acceptance examples through the witness route (seshat/library#34)."
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock.Fake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.MessageSections
  alias Oneiroi.SimaQian

  setup do
    Fake.put(~U[2026-12-15 20:00:00.000000Z])
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.name_witness(account.id, "Andrew", witness)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    conn =
      login(account)

    {:ok,
     conn: conn,
     id: resident.id,
     dir: dir,
     witness: witness,
     lily: Actor.new(:resident, resident.id, "fake/model"),
     base: "/v1/residents/#{resident.id}/library"}
  end

  defp run(ctx, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: "k",
        turn_ref: "t",
        resident: ctx.lily
      })

  defp her_kind(ctx) do
    assert {:ok, "human-correspondence"} =
             Seshat.define_kind(
               ctx.id,
               %{"kind" => "human-correspondence", "label" => "Human correspondence"},
               "his conversations with people, for me to read",
               ctx.lily
             )
  end

  @path "human-correspondence/conversation-with-sam.md"
  @prefix "# Conversation with Sam\n\nWith Sam.\n"
  @reply %{from: "Andrew", written_at: "2026-12-14T09:20-08:00", text: "Thanks — countersigned."}
  @draft %{written_at: "2026-12-13T18:00-08:00", text: "Draft attached."}

  defp attrs(fields) do
    Map.merge(
      %{
        from: "Sam",
        written_at: "2026-12-14T09:05-08:00",
        text: "Signed.",
        submission: Ecto.UUID.generate(),
        path: @path
      },
      fields
    )
  end

  defp post_message(ctx, body, status) do
    ctx.conn
    |> put_req_header("content-type", "application/json")
    |> post("#{ctx.base}/paste", Jason.encode!(body))
    |> json_response(status)
  end

  defp add(ctx, fields), do: post_message(ctx, attrs(fields), 200)

  defp start(ctx, fields \\ %{}) do
    her_kind(ctx)
    add(ctx, Map.merge(%{with: "Sam", path: nil}, fields))
  end

  defp words(ctx), do: File.read!(Path.join(ctx.dir, @path))

  defp versions(ctx) do
    {:ok, %{versions: vs}} = Seshat.versions(ctx.id, @path)
    vs
  end

  defp sections(text) do
    assert %{bad: nil, sections: entries} = MessageSections.parse(text)
    Enum.map(entries, fn e -> binary_part(text, e.start, e.stop - e.start) end)
  end

  defp edit(ctx, text), do: assert({:ok, _} = Seshat.write(ctx.id, @path, text, ctx.witness))

  defp snapshot(ctx) do
    stream = Commanded.EventStore.stream_forward(Oneiroi.Commanded, "library-" <> ctx.id)

    {versions(ctx), Enum.to_list(stream), SimaQian.repo_head({:resident, ctx.id}), words(ctx),
     Seshat.index_runs(ctx.id, 100)}
  end

  # Example 22: every refusal goes through this assertion.
  defp refused(ctx, body, site, status \\ 422) do
    before = snapshot(ctx)
    assert %{"error" => %{"site" => ^site} = e} = post_message(ctx, body, status)
    assert snapshot(ctx) == before
    e
  end

  test "1 new conversation, exact UTF-8 bytes, witness history, shelf, read and search", ctx do
    assert %{
             "path" => @path,
             "created" => true,
             "indexed" => true,
             "kind" => "human-correspondence",
             "section" => %{"id" => id}
           } = start(ctx)

    body =
      "## Sam · 2026-12-14 09:05 -08:00\n\nSigned.\n\n<sub>added 2026-12-15 20:00 UTC by Andrew</sub>\n"

    marker =
      ~s({"v":1,"id":"#{id}","from":"Sam","written":"2026-12-14T09:05:00-08:00","added":"2026-12-15T20:00:00+00:00","bytes":#{byte_size(body)}})

    assert words(ctx) == @prefix <> "\n---\n\n<!-- oneiroi:message #{marker} -->\n" <> body
    assert [%{actor: %{kind: "witness"}, note: "Added a message from Sam"}] = versions(ctx)
    assert run(ctx, "library_read", %{path: @path}) =~ "Signed."
    assert run(ctx, "library_search", %{q: "Signed."}) =~ @path
    %{"kinds" => kinds, "documents" => docs} = ctx.conn |> get(ctx.base) |> json_response(200)
    assert Enum.any?(kinds, &(&1["kind"] == "human-correspondence"))
    assert Enum.any?(docs, &(&1["path"] == @path and &1["written_by"] == "witness"))
  end

  test "2 Andrew's reply is a single insertion at the end", ctx do
    start(ctx)
    old = words(ctx)
    assert %{"placement" => %{"at" => "end"}, "created" => false} = add(ctx, @reply)
    [_, last] = sections(words(ctx))
    assert last =~ @reply.text
    assert words(ctx) == old <> last
    assert length(versions(ctx)) == 2
  end

  test "3 draft goes before both messages", ctx do
    start(ctx)
    add(ctx, @reply)
    [a, b] = sections(words(ctx))
    assert %{"placement" => %{"at" => "between", "later" => 2}} = add(ctx, @draft)
    [draft, ^a, ^b] = sections(words(ctx))
    assert words(ctx) == @prefix <> draft <> a <> b
  end

  test "4 ties retain add order", ctx do
    start(ctx, @reply)
    add(ctx, %{@reply | text: "Second."})
    [a, b] = sections(words(ctx))
    assert a =~ @reply.text
    assert b =~ "Second."
  end

  test "5 different offsets compare by instant", ctx do
    start(ctx)
    add(ctx, @reply)
    [a, b] = sections(words(ctx))
    add(ctx, %{text: "Between.", written_at: "2026-12-14T17:10+00:00"})
    [^a, middle, ^b] = sections(words(ctx))
    assert middle =~ "2026-12-14 17:10 +00:00"
  end

  test "6 legacy paste stays intact between additions", ctx do
    her_kind(ctx)
    legacy = "\n---\n\n## Pasted 2026-11-20 10:00 UTC\n\nSigned.  \n \n"
    edit(ctx, @prefix <> legacy)
    add(ctx, %{written_at: "2026-11-19T12:00-08:00"})
    add(ctx, %{written_at: "2026-11-21T12:00-08:00"})
    [a, ^legacy, b] = sections(words(ctx))
    assert a =~ "11-19"
    assert b =~ "11-21"
  end

  test "7 headings, separators and markers inside a body stay verbatim", ctx do
    text =
      "first\n---\n\n## Sam · 2026-12-14 10:00 -08:00\n<!-- oneiroi:message {\"v\":1} -->\nlast"

    start(ctx, %{text: " " <> String.replace(text, "\n", "\r\n") <> " "})
    add(ctx, @reply)
    [a, b] = sections(words(ctx))
    assert a =~ text
    assert b =~ @reply.text
  end

  test "8 From is one line, JSON cannot close its marker", ctx do
    start(ctx, %{from: "Sam\n  Ruiz"})
    assert words(ctx) =~ ~s("from":"Sam Ruiz")
    assert words(ctx) =~ "## Sam Ruiz ·"
    add(ctx, %{from: "Zoë --> <&"})
    assert words(ctx) =~ ~S(Zoë --\u003e \u003c\u0026)
  end

  for {n, fields, site} <- [
        {9, %{from: "   "}, "no_from"},
        {9, %{from: String.duplicate("a", 201)}, "from_long"},
        {10, %{written_at: "2026-12-14T09:05"}, "written_bad"},
        {11, %{written_at: "2026-12-16T09:00-08:00"}, "written_future"},
        {12, %{link: "ftp://x"}, "link_bad"},
        {12, %{link: "example.com"}, "link_bad"},
        {12, %{link: "https://a b"}, "link_bad"},
        {38, %{submission: "bogus"}, "submission_bad"}
      ] do
    test "#{n} and 22 refuse #{inspect(fields, printable_limit: 20)} without a record", ctx do
      start(ctx)
      refused(ctx, attrs(unquote(Macro.escape(fields))), unquote("seshat_pastes_" <> site))
    end
  end

  test "11 four minutes ahead stays unclamped", ctx do
    start(ctx, %{written_at: "2026-12-15T12:04-08:00"})
    assert words(ctx) =~ "12:04 -08:00"
  end

  test "12 link follows heading", ctx do
    start(ctx, %{link: " https://example.com/m/1 "})
    assert words(ctx) =~ "-08:00\nhttps://example.com/m/1\n\nSigned."
  end

  test "13 and 22 old batch shape has no From", ctx do
    start(ctx)
    refused(ctx, %{path: @path, text: "batch"}, "seshat_pastes_no_from")
    refute words(ctx) =~ "## Pasted"
  end

  test "38 and 22 missing submission", ctx do
    start(ctx)
    refused(ctx, Map.delete(attrs(%{}), :submission), "seshat_pastes_submission_bad")
  end

  test "14 and 22 duplicate returns the earlier message", ctx do
    start(ctx)

    assert %{
             "kind" => "seshat_paste_duplicate",
             "details" => %{
               "earlier" => %{
                 "path" => @path,
                 "from" => "Sam",
                 "written" => "2026-12-14T09:05:00-08:00"
               }
             }
           } =
             refused(
               ctx,
               attrs(%{written_at: "2026-12-14T11:00-08:00"}),
               "seshat_pastes_duplicate",
               409
             )
  end

  test "15 Add anyway writes a different id", ctx do
    original = start(ctx)
    body = attrs(%{written_at: "2026-12-14T11:00-08:00"})
    refused(ctx, body, "seshat_pastes_duplicate", 409)
    confirmed = add(ctx, Map.put(body, :confirm_duplicate, true))
    refute confirmed["section"]["id"] == original["section"]["id"]
    assert length(versions(ctx)) == 2
  end

  test "17 same words from Andrew", ctx do
    start(ctx)
    assert add(ctx, %{from: "Andrew"})["changed"]
  end

  test "27 id survives insertion and move", ctx do
    first = start(ctx)
    [sam] = sections(words(ctx))
    draft = add(ctx, @draft)
    refute first["section"]["id"] == draft["section"]["id"]
    [_, ^sam] = sections(words(ctx))
    old = words(ctx)
    new = "human-correspondence/moved.md"
    assert {:ok, _} = Seshat.move(ctx.id, @path, new, ctx.witness)
    assert File.read!(Path.join(ctx.dir, new)) == old
  end

  test "29 lost answers replay creation, extension and confirmed duplicate", ctx do
    her_kind(ctx)

    for body <- [
          attrs(%{path: nil, with: "Sam"}),
          attrs(@reply),
          attrs(Map.put(@reply, :confirm_duplicate, true))
        ] do
      answer = add(ctx, body)
      state = snapshot(ctx)
      section = answer["section"]

      assert %{"replayed" => true, "section" => ^section, "created" => false, "changed" => false} =
               add(ctx, %{body | submission: String.upcase(body.submission)})

      assert state == snapshot(ctx)
    end

    assert length(versions(ctx)) == 3
  end

  test "31 and 22 used submission cannot be confirmed over", ctx do
    body = attrs(%{})
    start(ctx, Map.delete(body, :path))

    assert %{"kind" => "seshat_paste_submission_used"} =
             refused(
               ctx,
               Map.merge(body, %{text: "changed", confirm_duplicate: true}),
               "seshat_pastes_used",
               409
             )
  end

  test "32 typing again and confirming makes two ids", ctx do
    first = start(ctx)
    body = attrs(%{})
    refused(ctx, body, "seshat_pastes_duplicate", 409)
    second = add(ctx, Map.put(body, :confirm_duplicate, true))
    refute first["section"]["id"] == second["section"]["id"]
    assert length(sections(words(ctx))) == 2
  end

  test "33 damaged line 40 still permits replay", ctx do
    her_kind(ctx)
    old = String.duplicate("\n", 36) <> "\n---\n\n<!-- oneiroi:message {} -->\nhand edited  "
    edit(ctx, old)
    body = attrs(%{})
    assert %{"placement" => %{"reason" => "unparseable", "line" => 40}} = add(ctx, body)
    assert String.starts_with?(words(ctx), old <> "\n\n---")
    before = snapshot(ctx)
    assert add(ctx, body)["replayed"]
    assert before == snapshot(ctx)
  end

  test "37 seconds and Z normalize without rounding", ctx do
    assert %{"section" => %{"written" => "2026-12-14T17:05:00+00:00"}} =
             start(ctx, %{written_at: "2026-12-14T17:05Z"})

    body = attrs(%{written_at: "2026-12-14T17:05:42.918Z", text: "Another"})
    assert %{"section" => %{"written" => "2026-12-14T17:05:42+00:00"}} = add(ctx, body)
    for s <- sections(words(ctx)), do: assert(s =~ "2026-12-14 17:05 +00:00")
    e = refused(ctx, %{body | submission: Ecto.UUID.generate()}, "seshat_pastes_duplicate", 409)
    assert e["details"]["earlier"]["written"] == "2026-12-14T17:05:42+00:00"
  end

  for {n, w} <- [{39, "\n\n\n"}, {40, "  \n \n\n  \n"}] do
    test "#{n} append twice at declared byte end", ctx do
      start(ctx)
      add(ctx, @reply)
      edit(ctx, words(ctx) <> unquote(w))

      for {from, time, text} <- [{"Sam", "10:00", "Received."}, {"Andrew", "10:05", "👍 café"}] do
        old = sections(words(ctx))
        count = length(versions(ctx))

        assert %{"placement" => placement} =
                 add(ctx, %{text: text, from: from, written_at: "2026-12-14T#{time}-08:00"})

        assert placement == %{"at" => "end"}
        new = sections(words(ctx))
        assert Enum.drop(new, -1) == old
        assert words(ctx) == @prefix <> Enum.join(new) <> unquote(w)
        assert length(versions(ctx)) == count + 1

        for s <- new do
          [_, json, body] = Regex.run(~r/message (.*?) -->\n(.*)\z/s, s)
          assert Jason.decode!(json)["bytes"] == byte_size(body)
        end
      end
    end
  end

  test "two adds stay after a hand-written note beyond the last message", ctx do
    start(ctx)
    edited = words(ctx) <> "\n---\n\nMy note"
    edit(ctx, edited)

    for {text, count} <- [{"Second.", 2}, {"Third.", 3}] do
      before = words(ctx)
      assert %{"placement" => placement} = add(ctx, %{text: text})
      assert placement == %{"at" => "end"}
      entries = sections(words(ctx))
      assert length(entries) == count
      assert List.last(entries) =~ text
      newline = if count == 2, do: "\n", else: ""
      assert words(ctx) == before <> newline <> List.last(entries)
    end
  end

  test "the route matches the named OpenAPI request, answer and refusal", ctx do
    her_kind(ctx)
    spec = OneiroiWeb.ApiSpec.spec()
    first = Map.delete(attrs(%{with: "Sam"}), :path)
    assert_schema(Jason.decode!(Jason.encode!(first)), "PasteRequest", spec)
    assert_schema(post_message(ctx, first, 200), "PasteAnswer", spec)
    assert_schema(post_message(ctx, attrs(%{}), 409), "PasteError", spec)
  end

  test "ordered refusals and existing target checks", ctx do
    assert %{"error" => %{"kind" => "seshat_paste_no_kind"}} = post_message(ctx, %{}, 422)
    start(ctx)

    assert {:error, %{site: :seshat_pastes_witness_only}} =
             Seshat.paste_correspondence(ctx.id, %{}, ctx.lily)

    refused(ctx, %{}, "seshat_pastes_no_text")
    refused(ctx, attrs(%{path: "human/mine.md"}), "seshat_pastes_outside_folder")
    refused(ctx, attrs(%{path: nil, with: String.duplicate("a", 201)}), "seshat_pastes_with_long")
    refused(ctx, attrs(%{path: "human-correspondence/none.md"}), "seshat_pastes_missing", 404)
  end
end
