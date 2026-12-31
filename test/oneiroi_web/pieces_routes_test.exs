defmodule OneiroiWeb.PiecesRoutesTest do
  @moduledoc """
  seshat#42 (the witness's call through Lily, 2026-11-05: a piece takes
  at least the care her comments do; draft-first): a piece marked
  `status: review` waits for the witness; approved, the reader drafts it
  on Substack and never publishes; once he has, the reader brings the URL
  back and the piece records it. Declined, a rewrite comes back.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    # The index reads a piece's status, and indexes on the witness's key.
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    {:ok, reader} = AgathosDaimon.register_adapter(resident.id, "scrape", "reader", witness)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, id: resident.id, reader: reader, token: token, lily: Actor.new(:resident, resident.id)}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  # seshat#49 (the witness, 2026-11-08, Lily's letter #342): a design
  # held for his read waits on him as the type definition says, and once
  # signed off goes nowhere further.
  test "a design marked for review waits on him, and signed off stops there", ctx do
    path = "design/federation.md"

    {:ok, _} =
      Seshat.write(
        ctx.id,
        path,
        "---\nstatus: review\n---\n# Federation\n\nKey custody.",
        ctx.lily
      )

    {:ok, _} = Seshat.write(ctx.id, "design/quiet.md", "# Quiet\n\nNot marked.", ctx.lily)

    assert [%{kind: "piece_to_review", ref: ^path, about: %{ask: "Read and sign off the design"}}] =
             Enum.filter(Oneiroi.Brain.needs_you(ctx.id), &(&1.kind == "piece_to_review"))

    assert ctx.token
           |> as()
           |> post("/v1/residents/#{ctx.id}/pieces/review", %{
             path: path,
             decision: "approve",
             note: "signed off"
           })
           |> response(204)

    assert %{"for_review" => [], "approved" => []} =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)

    assert %{"pieces" => []} =
             ctx.reader |> as() |> get("/v1/residents/#{ctx.id}/waiting") |> json_response(200)
  end

  test "11. approval time follows a Substack draft into to_watch, his Publish, the URL back in the piece",
       ctx do
    path = "writing/weng.md"

    {:ok, _} =
      Seshat.write(ctx.id, path, "---\nstatus: review\n---\n# On Weng\n\nHer harness.", ctx.lily)

    assert %{"for_review" => [%{"path" => ^path}], "approved" => []} =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)

    # The reader has nothing until he approves.
    assert %{"pieces" => []} =
             ctx.reader
             |> as()
             |> get("/v1/residents/#{ctx.id}/waiting")
             |> json_response(200)

    assert ctx.token
           |> as()
           |> post("/v1/residents/#{ctx.id}/pieces/review", %{
             path: path,
             decision: "approve",
             note: ""
           })
           |> json_response(422)

    assert ctx.token
           |> as()
           |> post("/v1/residents/#{ctx.id}/pieces/review", %{
             path: path,
             decision: "approve",
             note: "lovely"
           })
           |> response(204)

    assert %{"pieces" => [%{"path" => ^path, "step" => "draft"}]} =
             ctx.reader
             |> as()
             |> get("/v1/residents/#{ctx.id}/waiting")
             |> json_response(200)

    # The approval's time names the draft with its path (seshat/library#11).
    assert %{"to_draft" => [%{"title" => "On Weng", "body" => body, "decided_at" => decided_at}]} =
             ctx.reader
             |> as()
             |> get("/v1/residents/#{ctx.id}/reader/pieces")
             |> json_response(200)

    refute body =~ "status:"
    assert {:ok, _, _} = DateTime.from_iso8601(decided_at)

    # Published before drafted is refused.
    assert ctx.reader
           |> as()
           |> post("/v1/residents/#{ctx.id}/reader/pieces/published", %{
             path: path,
             url: "https://lily.substack.com/p/weng"
           })
           |> json_response(422)

    assert ctx.reader
           |> as()
           |> post("/v1/residents/#{ctx.id}/reader/pieces/drafted", %{
             path: path,
             url: "https://lily.substack.com/publish/post/9",
             decided_at: decided_at
           })
           |> response(204)

    assert %{"to_watch" => [%{"path" => ^path, "decided_at" => ^decided_at}]} =
             reader_get(ctx, "reader/pieces")

    assert %{"drafted" => [%{"draft_url" => "https://lily.substack.com/publish/post/9"}]} =
             pieces =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)

    assert_schema(pieces, "Pieces", OneiroiWeb.ApiSpec.spec())

    assert ctx.reader
           |> as()
           |> post("/v1/residents/#{ctx.id}/reader/pieces/published", %{
             path: path,
             url: "https://lily.substack.com/p/weng"
           })
           |> response(204)

    assert %{published_url: "https://lily.substack.com/p/weng", status: "published"} =
             Enum.find(Seshat.documents(ctx.id), &(&1.path == path))

    assert %{"drafted" => [], "approved" => [], "for_review" => []} =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)
  end

  test "declined, it leaves the queue; rewritten and marked again, it comes back", ctx do
    path = "writing/herons.md"
    {:ok, _} = Seshat.write(ctx.id, path, "---\nstatus: review\n---\n# Herons\n\nOne.", ctx.lily)

    assert ctx.token
           |> as()
           |> post("/v1/residents/#{ctx.id}/pieces/review", %{
             path: path,
             decision: "decline",
             note: "not yet"
           })
           |> response(204)

    assert %{"for_review" => []} =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)

    {:ok, _} = Seshat.write(ctx.id, path, "---\nstatus: review\n---\n# Herons\n\nTwo.", ctx.lily)

    assert %{"for_review" => [%{"last" => %{"state" => "declined", "note" => "not yet"}}]} =
             pieces =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)

    assert_schema(pieces, "Pieces", OneiroiWeb.ApiSpec.spec())
  end

  @path "writing/flight.md"

  defp reader_get(ctx, route),
    do: as(ctx.reader) |> get("/v1/residents/#{ctx.id}/#{route}") |> json_response(200)

  defp pieces(ctx),
    do: as(ctx.token) |> get("/v1/residents/#{ctx.id}/pieces") |> json_response(200)

  defp decide(ctx, decision) do
    as(ctx.token)
    |> post("/v1/residents/#{ctx.id}/pieces/review", %{
      path: @path,
      decision: decision,
      note: "Read it."
    })
    |> response(204)
  end

  defp approve(ctx) do
    Clock.Fake.advance(1)
    decide(ctx, "approve")
    %{"to_draft" => [%{"decided_at" => at}]} = reader_get(ctx, "reader/pieces")
    %{path: @path, decided_at: at, reason: "The editor never loaded."}
  end

  defp fail_piece(ctx, report, status) do
    as(ctx.reader)
    |> post("/v1/residents/#{ctx.id}/reader/pieces/failed", report)
    |> response(status)
  end

  defp failures(ctx) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("pieces-" <> ctx.id)
    Enum.count(events, &String.ends_with?(&1.event_type, "PieceDraftFailed"))
  end

  defp bell(ctx),
    do: Enum.filter(Oneiroi.Brain.needs_you(ctx.id), &(&1.kind == "piece_not_drafted"))

  describe "a piece after approval" do
    setup ctx do
      {:ok, _} =
        Seshat.write(ctx.id, @path, "---\nstatus: review\n---\n# Flight\n\nBirds.", ctx.lily)

      :ok
    end

    test "an edited draft still awaits publication and gets its public address", ctx do
      %{decided_at: at} = approve(ctx)

      as(ctx.reader)
      |> post("/v1/residents/#{ctx.id}/reader/pieces/drafted", %{
        path: @path,
        decided_at: at,
        url: "https://lily.substack.com/publish/post/9"
      })
      |> response(204)

      {:ok, _} =
        Seshat.write(ctx.id, @path, "---\nstatus: review\n---\n# Flight\n\nMore birds.", ctx.lily)

      assert %{"for_review" => [%{"path" => @path}], "drafted" => [%{"path" => @path}]} =
               pieces(ctx)

      assert %{"to_watch" => [%{"path" => @path, "decided_at" => ^at}]} =
               reader_get(ctx, "reader/pieces")

      assert Enum.any?(Oneiroi.Brain.needs_you(ctx.id), fn item ->
               item.kind == "piece_to_publish" and item.ref == @path
             end)

      url = "https://lily.substack.com/p/flight"

      as(ctx.reader)
      |> post("/v1/residents/#{ctx.id}/reader/pieces/published", %{path: @path, url: url})
      |> response(204)

      assert %{published_url: ^url, status: "published"} =
               Enum.find(Seshat.documents(ctx.id), &(&1.path == @path))
    end

    # Task #300 will change this when it is built.
    test "an edited approval stays on the reader's list to draft", ctx do
      %{decided_at: at} = approve(ctx)

      {:ok, _} =
        Seshat.write(ctx.id, @path, "---\nstatus: review\n---\n# Flight\n\nMore birds.", ctx.lily)

      assert %{"for_review" => [%{"path" => @path}], "approved" => [%{"path" => @path}]} =
               pieces(ctx)

      assert %{"to_draft" => [%{"path" => @path, "decided_at" => ^at}]} =
               reader_get(ctx, "reader/pieces")
    end

    test "22. the bell offers another approval or decline after three tries", ctx do
      report = approve(ctx)
      fail_piece(ctx, report, 204)
      assert %{"pieces" => []} = reader_get(ctx, "waiting")
      assert %{"to_draft" => [], "to_watch" => []} = reader_get(ctx, "reader/pieces")
      result = pieces(ctx)
      assert_schema(result, "Pieces", OneiroiWeb.ApiSpec.spec())

      assert %{
               "not_drafted" => [%{"path" => @path, "failed_reason" => why, "failed_at" => at}],
               "approved" => [],
               "drafted" => [],
               "for_review" => []
             } = result

      assert why == report.reason
      assert {:ok, _, _} = DateTime.from_iso8601(at)
      assert [%{ref: @path}] = bell(ctx)

      assert Oneiroi.Brain.checkin_part(ctx.id, "needs_you") =~
               "1 piece(s) the reader couldn't draft"

      fresh = approve(ctx)
      assert fresh.decided_at != report.decided_at
      assert %{"not_drafted" => [], "approved" => [approved]} = pieces(ctx)
      refute approved["failed_reason"]
      assert bell(ctx) == []
      fail_piece(ctx, fresh, 204)
      decide(ctx, "decline")

      assert %{"not_drafted" => [], "approved" => [], "for_review" => [], "drafted" => []} =
               pieces(ctx)

      assert bell(ctx) == []
    end

    test "22. a rewrite waiting for review is listed only there", ctx do
      fail_piece(ctx, approve(ctx), 204)

      {:ok, _} =
        Seshat.write(ctx.id, @path, "---\nstatus: review\n---\n# Flight\n\nMore birds.", ctx.lily)

      assert %{"for_review" => [%{"path" => @path}], "not_drafted" => []} = pieces(ctx)
      assert bell(ctx) == []
    end

    test "23. only this pending approval can fail and only the same report is idempotent", ctx do
      old = approve(ctx)
      report = approve(ctx)
      fail_piece(ctx, old, 422)
      fail_piece(ctx, %{report | path: "writing/unknown.md"}, 422)
      fail_piece(ctx, %{report | reason: ""}, 422)
      assert failures(ctx) == 0
      fail_piece(ctx, report, 204)
      fail_piece(ctx, report, 204)
      fail_piece(ctx, %{report | reason: "Different."}, 422)
      assert failures(ctx) == 1

      fresh = approve(ctx)

      as(ctx.reader)
      |> post("/v1/residents/#{ctx.id}/reader/pieces/drafted", %{
        path: @path,
        url: "https://example.org/publish/post/1"
      })
      |> response(204)

      fail_piece(ctx, fresh, 422)
      assert failures(ctx) == 1
    end

    test "24. a witness and another resident's reader cannot report a failure", ctx do
      report = approve(ctx)
      account = Fixtures.account!()
      other = Fixtures.resident!(account)

      {:ok, reader} =
        AgathosDaimon.register_adapter(
          other.id,
          "scrape",
          "reader",
          Actor.new(:witness, account.id)
        )

      for token <- [ctx.token, reader], do: fail_piece(%{ctx | reader: token}, report, 404)
      assert failures(ctx) == 0
    end
  end
end
