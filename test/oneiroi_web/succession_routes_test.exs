defmodule OneiroiWeb.SuccessionRoutesTest do
  @moduledoc """
  The succession over the API, as the witness's screens read it
  (janus#45, #47): the preparation carries every judge her freeze may
  wait for, said or not, so a judge who has not marked ready is listed
  and can say so; the witness's own ready mark lands.
  """
  use OneiroiWeb.ConnCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake

  setup do
    Sandbox.start_owner!(Oneiroi.Repo, shared: true)
    |> then(&on_exit(fn -> Sandbox.stop_owner(&1) end))

    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", andrew)
    resident = Fixtures.resident!(account)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, token: token, id: resident.id, account: account, andrew: andrew}
  end

  defp conn_for(ctx),
    do: build_conn() |> put_req_header("authorization", "Bearer " <> ctx.token)

  test "the witness is listed for the freeze before he has said, and his ready lands", ctx do
    her = Actor.new(:resident, ctx.id, "fake/model")
    {:ok, _} = Janus.propose(ctx.id, false, "if you want it", ctx.andrew)
    Fixtures.backed!(ctx.id, ctx.andrew)
    :ok = Janus.open(ctx.id, "yes", her)
    assert %{failure: 0} = Oban.drain_queue(queue: :janus_fork, with_safety: false)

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
    her = Actor.new(:resident, ctx.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(ctx.account.id, "sk-or-test", ctx.andrew)
    {:ok, _} = Nisaba.refresh_catalog()
    {:ok, _} = Janus.propose(ctx.id, false, "if you want it", ctx.andrew)
    Fixtures.backed!(ctx.id, ctx.andrew)
    :ok = Janus.open(ctx.id, "yes", her)
    assert %{failure: 0} = Oban.drain_queue(queue: :janus_fork, with_safety: false)
    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, ctx.andrew)
    Fixtures.checked!(["fake/dear"])
    :ok = Janus.add_to_pool(ctx.id, "fake/model", her)
    :ok = Janus.add_to_pool(ctx.id, "fake/dear", ctx.andrew)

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
    assert %{success: 1} = Oban.drain_queue(queue: :janus_check, with_safety: false)
    Process.delete(:oneiroi_scope)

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

  test "run the cutover again is the witness's, and only for a failure standing while rolling (janus#73)",
       ctx do
    her = Actor.new(:resident, ctx.id, "fake/model")
    {:ok, _} = Janus.propose(ctx.id, true, "if you want it", ctx.andrew)
    Fixtures.backed!(ctx.id, ctx.andrew)
    :ok = Janus.open(ctx.id, "yes", her)
    assert %{failure: 0} = Oban.drain_queue(queue: :janus_fork, with_safety: false)

    assert %{"succession" => %{"state" => "forked", "cutover_failure" => nil}} =
             ctx |> conn_for() |> get("/v1/residents/#{ctx.id}/succession") |> json_response(200)

    assert %{"error" => %{"kind" => "janus_stage"}} =
             ctx
             |> conn_for()
             |> post("/v1/residents/#{ctx.id}/succession/cutover/retry", %{})
             |> json_response(422)
  end
end
