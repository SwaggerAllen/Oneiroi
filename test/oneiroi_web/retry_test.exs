defmodule OneiroiWeb.RetryTest do
  @moduledoc """
  brain#89: a failed turn runs again from the bell, as what it was: free
  time as free time now, a failure in the main chat that was no check-in
  as a wake saying so, every credit refusal at once after a top-up.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model

  @credits "nisaba_request_refused: 402 This request requires more credits, or fewer max_tokens."

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    me = Actor.new(:witness, account.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", me)
    {:ok, main} = Kumbukumbu.main_session(resident.id, account.id, me)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    Model.clear()

    on_exit(fn ->
      Model.clear(for: resident.id)
      File.rm_rf!(dir)
    end)

    conn =
      login(account)

    {:ok, conn: conn, id: resident.id, account: account, main: main, me: me, brain: brain}
  end

  defp open_failures(ctx),
    do: Enum.filter(Kumbukumbu.failures({:resident, ctx.id}), &(&1.resident_id == ctx.id))

  test "failed free time runs again now, as free time, and the failure is settled", ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.brain,
        private: true
      )

    :ok =
      Kumbukumbu.fail_capture(
        ctx.id,
        free,
        "t-free",
        "nisaba_provider_failed: 502 lost",
        ctx.brain
      )

    assert [%{kind: "turn_failed", about: %{retry: "Run free time now"}}] =
             Enum.filter(NeedsYou.list(ctx.id), &(&1.kind == "turn_failed"))

    assert %{"started" => "Run free time now"} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/capture-failures/t-free/retry")
             |> json_response(202)

    assert open_failures(ctx) == []

    assert eventually(fn ->
             Enum.any?(
               Oneiroi.Sunna.free_time_history(ctx.id, 5),
               &String.starts_with?(&1.slot || "", "retry-")
             )
           end)

    # Run again, it is settled: refused in words, never run twice (brain#143).
    assert %{"error" => %{"kind" => "brain_failure_retried", "meaning" => meaning}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/capture-failures/t-free/retry")
             |> json_response(409)

    assert meaning =~ "already run again"
  end

  test "retry settles a failed feedback record without running the captured reply again", ctx do
    ref = "captured-reply"

    reply = %{
      role: :assistant,
      content: "Already delivered.",
      sent_at: Clock.now(),
      actor: ctx.brain
    }

    assert :ok = Kumbukumbu.capture(ctx.id, ctx.main, ref, reply.sent_at, [reply], ctx.brain)

    route = %{from: "bookmark/2", to: "bookmark/1", type: "citation", label: "cites"}

    uses = [
      %{stage: "returned", target: "bookmark/1", via: "citation", citation_paths: [[route]]},
      %{stage: "used", target: "bookmark/1", via: "feedback"}
    ]

    opts = [
      feedback: %{reading: "list", used: ["bookmark/1"], refused: []},
      feedback_record: %{present: [], outputs: [%{kind: "reply", ref: ref}]}
    ]

    # A bare failure from the injected dispatch leaves sited (daedalus#11).
    assert {:error,
            %{
              kind: :kumbukumbu_dispatch_failed,
              site: :kumbukumbu_conversations_retrieval_dispatch,
              cause: :forced_failure
            }} =
             Kumbukumbu.Conversations.record_retrieval(
               ctx.id,
               ctx.main,
               ref,
               uses,
               ctx.brain,
               opts,
               fn _command -> {:error, :forced_failure} end
             )

    assert [%{turn_ref: ^ref, feedback_settlement: true, reason: reason}] = open_failures(ctx)
    assert reason =~ "memory feedback could not be settled"

    assert {:ok, %{settlement_failure: %{reason: ^reason}}} =
             Kumbukumbu.turn_learning({:account, ctx.account.id}, ctx.id, ref)

    assert [%{about: %{retry: "Retry memory feedback"}}] = turn_failed(ctx)
    path = "/v1/residents/#{ctx.id}/capture-failures/#{ref}/retry"

    assert %{"started" => "Retry memory feedback"} =
             ctx.conn |> post(path) |> json_response(202)

    assert open_failures(ctx) == []

    assert {:ok, %{used: [%{target: "bookmark/1", source: "list"}], outputs: [%{"ref" => ^ref}]}} =
             Kumbukumbu.turn_learning({:account, ctx.account.id}, ctx.id, ref)

    assert %{"error" => %{"kind" => "brain_failure_retried"}} =
             ctx.conn |> post(path) |> json_response(409)

    assert [%{used: 1}] = Kumbukumbu.retrieval({:resident, ctx.id}, target: "bookmark/1")

    stream = "conversation-#{ctx.id}-#{ctx.main}"
    assert {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream, 0, 30)

    assert [%{data: %{citation_paths: persisted_paths}}] =
             Enum.filter(events, &match?(%Oneiroi.Kumbukumbu.Events.RetrievalRecorded{}, &1.data))

    assert Jason.encode!(persisted_paths) |> Jason.decode!() ==
             %{"bookmark/1" => [[Map.new(route, fn {key, value} -> {to_string(key), value} end)]]}

    assert {:ok, _, [%{turn_ref: ^ref, content: "Already delivered."}]} =
             Kumbukumbu.transcript({:account, ctx.account.id}, ctx.main)
  end

  test "after a top-up, every credit refusal runs again, each purpose once", ctx do
    :ok = Kumbukumbu.fail_capture(ctx.id, ctx.main, "t-1", @credits, ctx.brain)
    :ok = Kumbukumbu.fail_capture(ctx.id, ctx.main, "t-2", @credits, ctx.brain)

    assert [%{about: %{retry: "Run them all again"}}] =
             Enum.filter(NeedsYou.list(ctx.id), &(&1.kind == "provider_credits"))

    assert %{"started" => ["Wake her now"]} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/capture-failures/retry-credits")
             |> json_response(202)

    assert open_failures(ctx) == []

    assert eventually(fn ->
             Kumbukumbu.turns_since(ctx.id, "main", DateTime.add(Clock.now(), -3600)) > 0
           end)
  end

  defp turn_failed(ctx), do: Enum.filter(NeedsYou.list(ctx.id), &(&1.kind == "turn_failed"))

  # brain#143 (the witness, 2026-12-01): one failure shown in the chat and
  # the bell is one record; clearing it ran duplicate turns.
  test "a retry from either view runs one turn for every failure it answers, and a second is refused",
       ctx do
    :ok = Kumbukumbu.fail_capture(ctx.id, ctx.main, "t-one", "brain_turn_crashed", ctx.brain)
    :ok = Kumbukumbu.fail_capture(ctx.id, ctx.main, "t-two", "brain_turn_crashed", ctx.brain)
    assert [_, _] = turn_failed(ctx)

    # The chat's line for one.
    assert %{"started" => "Wake her now"} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/capture-failures/t-one/retry")
             |> json_response(202)

    # Both settled, so the bell shows neither: the one wake answers both.
    assert open_failures(ctx) == []
    assert turn_failed(ctx) == []

    # The bell's entry for the other, and the chat's again: refused, nothing runs.
    for ref <- ["t-two", "t-one"] do
      assert %{"error" => %{"kind" => "brain_failure_retried"}} =
               ctx.conn
               |> post("/v1/residents/#{ctx.id}/capture-failures/#{ref}/retry")
               |> json_response(409)
    end

    since = DateTime.add(Clock.now(), -3600)
    assert eventually(fn -> Kumbukumbu.turns_since(ctx.id, "main", since) > 0 end)
    assert Kumbukumbu.turns_since(ctx.id, "main", since) == 1
  end

  test "dismissing in one view clears the other, and a retry after it is refused", ctx do
    :ok = Kumbukumbu.fail_capture(ctx.id, ctx.main, "t-gone", "brain_turn_crashed", ctx.brain)
    body = %{key: ctx.main, how: "marked_lost", note: "dismissed from the chat"}

    assert ctx.conn
           |> post("/v1/residents/#{ctx.id}/capture-failures/t-gone", body)
           |> response(204)

    assert turn_failed(ctx) == []

    # The bell's Dismiss, after the chat's: nothing to do, and it says so.
    assert %{"already" => "marked_lost"} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/capture-failures/t-gone", body)
             |> json_response(200)

    assert %{"error" => %{"kind" => "brain_failure_dismissed"}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/capture-failures/t-gone/retry")
             |> json_response(409)

    assert Kumbukumbu.turns_since(ctx.id, "main", DateTime.add(Clock.now(), -3600)) == 0
  end
end
