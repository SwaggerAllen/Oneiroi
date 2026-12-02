defmodule OneiroiWeb.SuccessionRoutesTest do
  @moduledoc """
  The succession over the API, as the witness's screens read it
  (janus#45, #47): the preparation carries every judge her freeze may
  wait for, said or not, so a judge who has not marked ready is listed
  and can say so; the witness's own ready mark lands.
  """
  use OneiroiWeb.ConnCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake

  # Her solo house, or the stage a test's `at:` tag names with its
  # `opts:`, so a stage comes from the fixture's cache whole rather than
  # walked on here (`Oneiroi.Fixtures.Succession.Cache`).
  setup tags do
    Sandbox.start_owner!(Oneiroi.Repo, shared: true)
    |> then(&on_exit(fn -> Sandbox.stop_owner(&1) end))

    opts = [solo: true, catalog: false] ++ Map.get(tags, :opts, [])
    ctx = Succession.at(Map.get(tags, :at, :house), opts)
    {:ok, Map.put(ctx, :account, ctx.witness)}
  end

  defp conn_for(ctx),
    do: build_conn() |> put_req_header("authorization", "Bearer " <> ctx.token)

  @tag at: :forked
  test "the witness is listed for the freeze before he has said, and his ready lands", ctx do
    witness = "witness:" <> ctx.account.id

    assert %{"preparation" => %{"freeze_judges" => [%{"party" => ^witness, "ready" => false}]}} =
             ctx |> conn_for() |> get("/v1/residents/#{ctx.id}/succession") |> json_response(200)

    ctx
    |> conn_for()
    |> put("/v1/residents/#{ctx.id}/succession/ready", %{ready: true})
    |> response(204)

    assert %{"preparation" => %{"freeze_judges" => [%{"party" => ^witness, "ready" => true}]}} =
             ctx |> conn_for() |> get("/v1/residents/#{ctx.id}/succession") |> json_response(200)
  end

  test "pool rows carry their check and whether they are in; a failed one is out, and checks again only by an add (janus#69, #72)",
       ctx do
    {:ok, _} = Nisaba.refresh_catalog()
    # Only fake/dear's check has passed: fake/model's runs on its add.
    Fixtures.checked!(["fake/dear"])

    Succession.advance(ctx, :pooled,
      envelope: {5_000, 20_000},
      models: ["fake/model", {"fake/dear", :witness}],
      check: false
    )

    pool = fn ->
      ctx
      |> conn_for()
      |> get("/v1/residents/#{ctx.id}/succession")
      |> json_response(200)
      |> get_in(["preparation", "pool"])
      |> Map.new(&{&1["model"], &1})
    end

    assert %{
             "fake/model" => %{
               "in_pool" => false,
               "check" => %{
                 "state" => "checking",
                 "failure_class" => nil,
                 "suite_version" => "check-1"
               }
             },
             "fake/dear" => %{
               "in_pool" => true,
               "check" => %{"state" => "passed", "suite_version" => "check-1", "at" => at}
             }
           } = pool.()

    assert is_binary(at)

    # The fake answers in words: no call, the model refused the contract.
    Fake.reply("No.", for: ctx.id)
    on_exit(fn -> Fake.clear(for: ctx.id) end)
    assert %{success: 1} = drain(:janus_check)

    # A failed check takes it out (janus#72): the row kept, removed, its
    # note naming the class.
    assert %{
             "fake/model" => %{
               "in_pool" => false,
               "removed_at" => removed_at,
               "removed_note" => "check failed: refused-model",
               "check" => %{"state" => "failed", "failure_class" => "refused-model"}
             }
           } =
             pool.()

    assert is_binary(removed_at)

    # Nothing to check again: the refusal says to add it again.
    assert %{"error" => %{"kind" => "janus_check_out", "remedy" => remedy}} =
             ctx
             |> conn_for()
             |> post("/v1/residents/#{ctx.id}/succession/pool/check", %{model: "fake/model"})
             |> json_response(422)

    assert remedy =~ "add it again"

    # A passed key standing is left as it is.
    ctx
    |> conn_for()
    |> post("/v1/residents/#{ctx.id}/succession/pool/check", %{model: "fake/dear"})
    |> response(204)

    assert %{"fake/dear" => %{"check" => %{"state" => "passed"}}} = pool.()

    assert ctx
           |> conn_for()
           |> post("/v1/residents/#{ctx.id}/succession/pool/check", %{})
           |> json_response(422)
  end

  @tag at: :forked
  test "the witness names the audience it counts as beside the backup; the screen shows it (janus#108)",
       ctx do
    path = "/v1/residents/#{ctx.id}/succession"

    # Solo, she has no named house: the roster, by default.
    assert %{"succession" => %{"audience" => %{"name" => "workspace", "set" => false}}} =
             ctx |> conn_for() |> get(path) |> json_response(200)

    ctx
    |> conn_for()
    |> put(path <> "/audience", %{audience: "workspace", note: "the roster alone"})
    |> response(204)

    assert %{
             "succession" => %{
               "audience" => %{"name" => "workspace", "set" => true, "note" => "the roster alone"}
             }
           } = ctx |> conn_for() |> get(path) |> json_response(200)

    assert %{"error" => %{"kind" => "janus_audience_invalid"}} =
             ctx
             |> conn_for()
             |> put(path <> "/audience", %{audience: "the world", note: "why"})
             |> json_response(422)
  end

  @tag at: :forked, opts: [dry_run: true]
  test "the succession carries the overview's steps and words, the server's (janus#87)", ctx do
    assert %{"succession" => %{"progress" => %{"steps" => steps, "words" => words}}} =
             ctx |> conn_for() |> get("/v1/residents/#{ctx.id}/succession") |> json_response(200)

    assert words == "preparing · the pool, the questions, C0, the judges"
    assert length(steps) == 13

    assert %{
             "n" => 1,
             "key" => "panel",
             "name" => "The judges",
             "page" => "judges",
             "kind" => "now"
           } =
             Enum.at(steps, 1)

    assert Enum.map(steps, & &1["kind"]) ==
             ["done", "now", "now", "now", "now"] ++ List.duplicate("waits", 8)
  end

  @tag at: :forked, opts: [dry_run: true]
  test "run the cutover again is the witness's, and only for a failure standing while rolling (janus#73)",
       ctx do
    assert %{"succession" => %{"state" => "forked", "cutover_failure" => nil}} =
             ctx |> conn_for() |> get("/v1/residents/#{ctx.id}/succession") |> json_response(200)

    assert %{"error" => %{"kind" => "janus_stage"}} =
             ctx
             |> conn_for()
             |> post("/v1/residents/#{ctx.id}/succession/cutover/retry", %{})
             |> json_response(422)
  end
end
