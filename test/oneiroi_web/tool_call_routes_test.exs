defmodule OneiroiWeb.ToolCallRoutesTest do
  @moduledoc """
  The witness's routes to a turn's tool calls (kumbukumbu#258): open
  where he reads the turn, the private and sealed answers with nothing
  in them, and one answer for a turn he may not open and one never
  recorded.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    account = Fixtures.account!()
    r = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    Fixtures.agreed!(r.id, account.id)
    {:ok, key} = Kumbukumbu.main_session(r.id, account.id, witness)

    {:ok,
     id: r.id,
     key: key,
     account: account,
     witness: witness,
     lily: Actor.new(:resident, r.id, "fake/model")}
  end

  defp line!(ctx, key, ref, opts \\ []) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "go", sent_at: at, actor: ctx.witness},
          %{
            role: :tool,
            content: ~s|bookmark({"action":"list"}) -> Listed.|,
            sent_at: at,
            actor: ctx.lily
          }
        ],
        ctx.lily,
        opts
      )
  end

  defp calls(ctx, ref), do: "/v1/residents/#{ctx.id}/turns/#{ref}/calls"

  test "the witness opens a turn's calls and one call whole; a call past the last is refused naming the count",
       ctx do
    line!(ctx, ctx.key, "t-1")
    conn = login(ctx.account)

    assert %{"state" => "open", "calls" => [%{"number" => 1}]} =
             conn |> get(calls(ctx, "t-1")) |> json_response(200)

    assert %{"state" => "open", "received" => %{"text" => ~s({"action":"list"})}} =
             login(ctx.account) |> get(calls(ctx, "t-1") <> "/1") |> json_response(200)

    assert %{"error" => %{"meaning" => "This turn has 1 call; there is no call 2."}} =
             login(ctx.account) |> get(calls(ctx, "t-1") <> "/2") |> json_response(404)
  end

  test "a sealed turn and a private session answer which they are, with no calls or count", ctx do
    line!(ctx, ctx.key, "t-s", sealed: ["resident:#{ctx.id}"])

    assert login(ctx.account) |> get(calls(ctx, "t-s")) |> json_response(200) ==
             %{"state" => "sealed", "message" => "This turn is sealed."}

    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.lily,
        private: true
      )

    line!(ctx, free, "t-p")

    assert login(ctx.account) |> get(calls(ctx, "t-p") <> "/1") |> json_response(200) ==
             %{
               "state" => "private",
               "message" => "This conversation is private: she hasn't shared it."
             }
  end

  test "another account is refused by the witness check; a turn never recorded is not available, with nothing in either",
       ctx do
    line!(ctx, ctx.key, "t-1")
    other = Fixtures.account!()
    theirs = login(other) |> get(calls(ctx, "t-1")) |> json_response(404)
    unknown = login(ctx.account) |> get(calls(ctx, "t-none")) |> json_response(404)
    assert Map.keys(theirs) == ["error"]
    refute inspect(theirs) =~ "bookmark"
    assert unknown["error"]["meaning"] == "Not available to you."
  end
end
