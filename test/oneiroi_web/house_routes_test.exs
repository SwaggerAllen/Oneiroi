defmodule OneiroiWeb.HouseRoutesTest do
  @moduledoc "The witness's reads of the house: the letters between conversations (kumbukumbu#44) and how retrieval has been used (kumbukumbu#43), the same numbers and words the resident reads; another account reads neither."
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Oneiroi.Actor.new(:witness, account.id)
    lily = Oneiroi.Actor.new(:resident, resident.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, actor)

    conn =
      login(account)

    {:ok, conn: conn, id: resident.id, key: key, lily: lily}
  end

  test "the letters and the retrieval counts read as the resident's witness, and not by a stranger",
       ctx do
    {:ok, _} =
      Kumbukumbu.send_letter(ctx.id, ctx.key, %{to: "house", text: "The log is open."}, ctx.lily)

    :ok =
      Kumbukumbu.record_retrieval(
        ctx.id,
        ctx.key,
        "t1",
        [%{target: "bookmark/1", stage: "used", via: "bookmark_open"}],
        ctx.lily
      )

    assert [
             %{
               "number" => 1,
               "from" => "Oneiroi chat",
               "to" => "house",
               "text" => "The log is open.",
               "read_by" => []
             }
           ] =
             ctx.conn |> get("/v1/residents/#{ctx.id}/letters") |> json_response(200)

    assert [
             %{
               "target" => "bookmark/1",
               "last_turn_ref" => "t1",
               "read" => 1,
               "used" => 0,
               "returned" => 0,
               "considered" => 0
             } = count
           ] =
             ctx.conn |> get("/v1/residents/#{ctx.id}/retrieval") |> json_response(200)

    OpenApiSpex.TestAssertions.assert_schema(count, "RetrievalCount", OneiroiWeb.ApiSpec.spec())

    route = "/v1/residents/#{ctx.id}/retrieval/turns/t1"
    evidence = ctx.conn |> get(route) |> json_response(200)

    assert %{
             "facts" => [%{"target" => "bookmark/1", "stage" => "read", "via" => "bookmark_open"}]
           } = evidence

    OpenApiSpex.TestAssertions.assert_schema(evidence, "TurnLearning", OneiroiWeb.ApiSpec.spec())

    stranger = Fixtures.account!()

    other =
      login(stranger)

    assert other |> get("/v1/residents/#{ctx.id}/letters") |> json_response(404)
    assert other |> get(route) |> json_response(404)
    assert other |> get("/v1/residents/#{ctx.id}/retrieval") |> json_response(404)

    assert other
           |> post("/v1/residents/#{ctx.id}/letters", %{to: "house", text: "x"})
           |> json_response(404)
  end

  # The witness writes letters too: a brief to Free time is the queue's
  # front door from the client; a name nobody answers to is refused.
  test "the witness writes a house letter to a name the house answers to, and reads the names",
       ctx do
    names = ctx.conn |> get("/v1/residents/#{ctx.id}/letters/addresses") |> json_response(200)
    assert ["house", "Free time", "Oneiroi chat" | _] = names

    assert %{"number" => 1} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/letters", %{
               to: "Free time",
               text: "Read the scrape pass."
             })
             |> json_response(201)

    assert [%{"from" => "witness", "to" => "Free time"}] =
             ctx.conn |> get("/v1/residents/#{ctx.id}/letters") |> json_response(200)

    assert %{"error" => %{"kind" => "kumbukumbu_letter_unaddressed"}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/letters", %{to: "nobody", text: "x"})
             |> json_response(422)
  end

  # A letter to coder goes by its step's binding (kumbukumbu#169); one
  # citing no step would reach no conversation, so it is refused by its
  # own kind, naming what it lacks, and nothing is sent.
  test "a letter to coder that cites no step is refused, naming the step it lacks", ctx do
    assert %{"error" => %{"kind" => "kumbukumbu_letter_step_missing", "meaning" => meaning}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/letters", %{to: "coder", text: "Pick it up."})
             |> json_response(422)

    assert meaning =~ "cites no step"
    assert [] = ctx.conn |> get("/v1/residents/#{ctx.id}/letters") |> json_response(200)
  end

  # With its step, the witness's letter to coder is read and routed as
  # her own letter_send reads it (the queue's one reading): the step
  # unbound, it is sent with no session key for the hand-off to route; a
  # step not `<task>.<act>` is refused by its check's own kind, and a step
  # on any other address is refused here, naming it.
  test "a letter to coder with its step is sent by the step's binding; a bad or stray step is refused",
       ctx do
    assert %{"number" => n} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/letters", %{
               to: "coder",
               step: "123.8",
               text: "Pick it up."
             })
             |> json_response(201)

    assert %{to_session: nil} = Kumbukumbu.letter_status(ctx.id, n)

    assert %{"error" => %{"kind" => "sunna_letter_step_invalid"}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/letters", %{to: "coder", step: "123", text: "x"})
             |> json_response(422)

    assert %{"error" => %{"kind" => "step_elsewhere", "meaning" => meaning}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/letters", %{to: "house", step: "123.8", text: "x"})
             |> json_response(422)

    assert meaning =~ "step goes only with to: coder"

    assert [%{"number" => ^n, "to" => "coder", "from" => "witness"}] =
             ctx.conn |> get("/v1/residents/#{ctx.id}/letters") |> json_response(200)
  end
end
