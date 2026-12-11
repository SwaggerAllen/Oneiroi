defmodule OneiroiWeb.CharacterTest do
  @moduledoc "The character layer over HTTP: the witness reads the seeds and her change intentions and never writes them; another account sees nothing."
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Ethos
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    other = Fixtures.account!()
    brain = Actor.new(:resident, resident.id, "fake/model")
    {:ok, 1} = Ethos.plant_seed(resident.id, "I might be becoming someone who rests.", brain)
    {:ok, conn: login(account), other_conn: login(other), id: resident.id, account_id: account.id}
  end

  test "the seeds' route", %{conn: conn, other_conn: other_conn, id: id} do
    assert [
             %{
               "number" => 1,
               "state" => "open",
               "text" => "I might be becoming someone who rests.",
               "citations" => 0,
               "days" => 0,
               "graduated_to" => nil,
               "origin" => nil
             }
           ] = conn |> get("/v1/residents/#{id}/seeds") |> json_response(200)

    assert other_conn |> get("/v1/residents/#{id}/seeds") |> json_response(404)
    assert [] = conn |> get("/v1/residents/#{id}/habits") |> json_response(200)
  end

  # Acceptance example 10 of task #59 (ethos#25): the origin widens no
  # audience. A seed planted in her private session shows him its words
  # and the turn's reference, never the turn, which memory still refuses.
  test "10. a seed's origin is a reference, opened only where he could already read the turn",
       %{conn: conn, id: id, account_id: a} do
    brain = Actor.new(:resident, id, "fake/model")
    witness = Actor.new(:witness, a)
    {:ok, main} = Kumbukumbu.main_session(id, a, witness)

    {:ok, private} =
      Kumbukumbu.open_session(id, "free_time", "brain", [a], witness, private: true)

    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        private,
        "t-alone",
        at,
        [%{role: :assistant, content: "Alone, I notice I hurry.", sent_at: at, actor: brain}],
        brain
      )

    {:ok, 2} =
      Ethos.plant_seed(id, "I might be someone who hurries.", brain, %{
        session: private,
        turn: "t-alone"
      })

    {:ok, 3} =
      Ethos.plant_seed(id, "I might like mornings.", brain, %{session: main, turn: "t-main"})

    body = conn |> get("/v1/residents/#{id}/seeds") |> json_response(200)
    hidden = Enum.find(body, &(&1["number"] == 2))
    shown = Enum.find(body, &(&1["number"] == 3))

    assert %{
             "text" => "I might be someone who hurries.",
             "origin" => %{
               "session_key" => ^private,
               "turn_ref" => "t-alone",
               "readable" => false
             }
           } = hidden

    assert %{"origin" => %{"session_key" => ^main, "turn_ref" => "t-main", "readable" => true}} =
             shown

    refute Jason.encode!(body) =~ "Alone, I notice"

    assert %{"error" => %{"kind" => "kumbukumbu_session_private"}} =
             conn |> get("/v1/residents/#{id}/sessions/#{private}") |> json_response(404)
  end

  test "the change intentions' route: read only, every state, with targets and origins",
       %{conn: conn, other_conn: other_conn, id: id} do
    brain = Actor.new(:resident, id, "fake/model")
    assert [] = conn |> get("/v1/residents/#{id}/intentions") |> json_response(200)

    {:ok, 1} = Ethos.record_intention(id, "seed", 1, "rest less", brain, %{turn: "t-1"})
    {:ok, 2} = Ethos.record_intention(id, "seed", 1, "rest more", brain, nil)
    :ok = Ethos.drop_intention(id, 2, "changed my mind", brain)

    assert [
             %{
               "number" => 1,
               "text" => "rest less",
               "state" => "open",
               "target" => %{"kind" => "seed", "id" => "1"},
               "origin" => %{"session_key" => nil, "turn_ref" => "t-1", "readable" => false},
               "acted_with" => nil,
               "note" => nil,
               "recorded_at" => _,
               "closed_at" => nil
             },
             %{
               "number" => 2,
               "state" => "dropped",
               "note" => "changed my mind",
               "origin" => nil,
               "closed_at" => closed
             }
           ] = conn |> get("/v1/residents/#{id}/intentions") |> json_response(200)

    assert is_binary(closed)
    assert other_conn |> get("/v1/residents/#{id}/intentions") |> json_response(404)
    assert conn |> post("/v1/residents/#{id}/intentions", %{}) |> response(404)
  end

  test "the baselines' route", %{conn: conn, other_conn: other_conn, id: id, account_id: a} do
    assert [] = conn |> get("/v1/residents/#{id}/baselines") |> json_response(200)
    witness = Actor.new(:witness, a)

    {:ok, 1} =
      Ethos.define_habit(
        id,
        %{name: "rests", trigger: %{"times" => ["evening"]}, stance: "keep"},
        witness
      )

    %{tone: "silent"} = Ethos.measure(id, "trait_baseline", Actor.new(:job, "test"))

    assert [
             %{
               "spread" => 0.0,
               "breadth" => 0.0,
               "habits" => [%{"number" => 1, "name" => "rests"}]
             }
           ] =
             conn |> get("/v1/residents/#{id}/baselines") |> json_response(200)

    assert other_conn |> get("/v1/residents/#{id}/baselines") |> json_response(404)
  end

  test "the commitments' routes: the witness reads them and may release one, never make or keep one",
       %{
         conn: conn,
         other_conn: other_conn,
         id: id
       } do
    brain = Actor.new(:resident, id, "fake/model")
    {:ok, 1} = Ethos.make_commitment(id, "witness", "I will water the garden.", brain)

    assert [
             %{
               "number" => 1,
               "to" => "witness",
               "state" => "open",
               "text" => "I will water the garden."
             }
           ] =
             conn |> get("/v1/residents/#{id}/commitments") |> json_response(200)

    assert conn |> post("/v1/residents/#{id}/commitments/1/release", %{}) |> json_response(422)

    assert conn
           |> post("/v1/residents/#{id}/commitments/9/release", %{note: "x"})
           |> json_response(404)

    assert conn
           |> post("/v1/residents/#{id}/commitments/1/release", %{note: "no need"})
           |> response(204)

    assert [%{"state" => "released", "closed_by_kind" => "witness", "note" => "no need"}] =
             conn |> get("/v1/residents/#{id}/commitments") |> json_response(200)

    assert other_conn |> get("/v1/residents/#{id}/commitments") |> json_response(404)
  end
end
