defmodule OneiroiWeb.MemoryReportsRoutesTest do
  @moduledoc """
  The memory door's witness routes (seshat#134 to #141, gaia#67): his
  correction previewed then landed or proposed, the list, a filing read
  back (opening his notice), his notice on the bell, and the corrections
  beside a record; each answer held to its schema.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.name_witness(account.id, "Andrew", witness)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok,
     id: resident.id,
     token: token,
     witness: witness,
     lily: Actor.new(:resident, resident.id, "fake/model"),
     spec: OneiroiWeb.ApiSpec.spec()}
  end

  defp as(ctx), do: put_req_header(build_conn(), "authorization", "Bearer " <> ctx.token)
  defp base(ctx), do: "/v1/residents/#{ctx.id}/memory-reports"

  defp correct(ctx, body),
    do: ctx |> as() |> post(base(ctx) <> "/corrections", body)

  test "the witness can withdraw and restore his own transcript correction", ctx do
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.witness)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        "monday",
        at,
        [%{role: :user, content: "On Monday.", sent_at: at, actor: ctx.witness}],
        ctx.lily
      )

    subject = "transcript/#{key}#monday"
    {:ok, version} = Seshat.memory_subject_version(ctx.id, subject)

    body = %{
      subject: subject,
      version: version,
      old: "Monday",
      new: "Tuesday",
      reason: "date",
      account: "I mixed up two days."
    }

    preview = correct(ctx, body) |> json_response(200)

    filed =
      correct(ctx, Map.put(body, :confirm, preview["preview"]["confirm"])) |> json_response(200)

    assert filed["filing"]["effect"]["state"] == "active"

    for {move, state} <- [{"withdraw", "withdrawn"}, {"restore", "active"}] do
      answer = ctx |> as() |> post(base(ctx) <> "/1/effect", %{move: move}) |> json_response(200)
      assert answer["text"] =~ state
      read = ctx |> as() |> get(base(ctx) <> "/1") |> json_response(200)
      assert read["effect"]["state"] == state
    end
  end

  test "his correction of his own document is previewed, then lands; her correction of hers notices him on the bell until he reads it",
       ctx do
    path = "human/andrew/note.md"
    {:ok, _} = Seshat.write(ctx.id, path, "We met on 2026-10-01.\n", ctx.witness)

    %{"version" => v, "annotations" => []} =
      ctx |> as() |> get(base(ctx) <> "/annotations", subject: path) |> json_response(200)

    body = %{
      subject: path,
      version: v,
      old: "2026-10-01",
      new: "2026-10-02",
      reason: "date",
      account: "My own date was off."
    }

    preview = correct(ctx, body) |> json_response(200)
    assert_schema(preview, "MemoryFilingAnswer", ctx.spec)
    assert %{"state" => "preview", "how" => "in_place", "filing" => nil} = preview
    assert preview["preview"]["text"] =~ "Account: My own date was off."

    filed =
      correct(ctx, Map.put(body, :confirm, preview["preview"]["confirm"])) |> json_response(200)

    assert_schema(filed, "MemoryFilingAnswer", ctx.spec)

    assert %{
             "state" => "filed",
             "filing" => %{"filing" => %{"number" => 1, "notice_to" => "resident"}}
           } = filed

    list = ctx |> as() |> get(base(ctx)) |> json_response(200)
    assert_schema(list, "MemoryReports", ctx.spec)
    assert [%{"id" => "filing:1", "to" => "resident", "read_at" => nil}] = list["notices"]

    annotations =
      ctx |> as() |> get(base(ctx) <> "/annotations", subject: path) |> json_response(200)

    assert_schema(annotations, "MemoryAnnotations", ctx.spec)
    assert [%{"number" => 1}] = annotations["annotations"]
  end

  test "his correction of hers is a proposal; a filing he reads opens his notice and leaves the bell",
       ctx do
    path = "design/plan.md"
    {:ok, _} = Seshat.write(ctx.id, path, "On 2026-11-03.\n", ctx.lily)
    {:ok, v} = Seshat.memory_subject_version(ctx.id, path)

    body = %{
      subject: path,
      version: v,
      old: "2026-11-03",
      new: "2026-11-04",
      reason: "date",
      account: "Off by a day."
    }

    %{"preview" => %{"confirm" => code}} = correct(ctx, body) |> json_response(200)

    assert %{"state" => "proposed", "proposal" => 1} =
             correct(ctx, Map.put(body, :confirm, code)) |> json_response(200)

    waiting = ctx |> as() |> get("/v1/residents/#{ctx.id}/waiting_on_her") |> json_response(200)
    assert Enum.any?(waiting, &(&1["kind"] == "memory_proposal" and &1["screen"] == "records"))

    {:ok, %{filed: true}} = Seshat.memory_answer(ctx.id, 1, true, nil, ctx.lily)

    bell = ctx |> as() |> get("/v1/residents/#{ctx.id}/needs_you") |> json_response(200)
    assert Enum.any?(bell, &(&1["kind"] == "memory_notice" and &1["ref"] == "filing:1"))

    readback = ctx |> as() |> get(base(ctx) <> "/1") |> json_response(200)
    assert_schema(readback, "MemoryReadback", ctx.spec)
    assert %{"notice" => %{"read_at" => read_at}, "report_status" => "new"} = readback
    assert read_at

    bell = ctx |> as() |> get("/v1/residents/#{ctx.id}/needs_you") |> json_response(200)
    refute Enum.any?(bell, &(&1["kind"] == "memory_notice"))
  end

  test "refusals are named: no version, a moved record, no filing, a malformed number", ctx do
    path = "human/andrew/note.md"
    {:ok, _} = Seshat.write(ctx.id, path, "We met on 2026-10-01.\n", ctx.witness)
    body = %{subject: path, old: "2026-10-01", new: "2026-10-02", reason: "date", account: "Off."}

    assert %{"error" => %{"kind" => "seshat_memory_args"}} =
             correct(ctx, body) |> json_response(422)

    assert %{"error" => %{"kind" => "seshat_memory_moved"}} =
             correct(ctx, Map.put(body, :version, String.duplicate("0", 64)))
             |> json_response(409)

    assert %{"error" => %{"kind" => "seshat_memory_no_filing"}} =
             ctx |> as() |> get(base(ctx) <> "/7") |> json_response(404)

    assert %{"error" => %{"kind" => "malformed_id"}} =
             ctx |> as() |> get(base(ctx) <> "/seven") |> json_response(422)
  end
end
