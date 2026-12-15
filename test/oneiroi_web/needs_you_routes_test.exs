defmodule OneiroiWeb.NeedsYouRoutesTest do
  @moduledoc """
  brain#65 (spec §5's `needs_you`): everything waiting on the witness's
  decision, from every system, one list oldest first, each naming where
  it is decided; an entry past two days is marked long, and nothing
  else happens to it. A replaced draft, a sent reply, an answered ask
  and an open work item wait on nobody.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.WorkRouter
  alias Oneiroi.Xenia

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(account.id, "t", witness)
    # The notifications question answered, so the list is the systems'
    # (its own test is the bell's, brain#76).
    :ok = Oneiroi.Gaia.decline_push(account.id, witness)
    {:ok, id: resident.id, token: token, me: witness, lily: Actor.new(:resident, resident.id)}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp read(ctx),
    do: ctx.token |> as() |> get("/v1/residents/#{ctx.id}/needs_you") |> json_response(200)

  # Her coder's six kinds (sunna#217 to #219) and the truss's three
  # (truss#5, #6) as their sources build them, JSON-encoded as the route
  # sends them: the schema the client's types come from carries each.
  test "her coder's and the truss's entries fit the entry's schema" do
    spec = OneiroiWeb.ApiSpec.spec()
    at = "2026-12-13T10:00:00Z"

    entries = [
      {"coder_limit", "queue",
       %{
         runtime: "codex",
         turn_ref: "t1",
         reset: nil,
         blocked: ["123.8"],
         refused: [%{"step" => "123.9", "reason" => "not_bound"}]
       }},
      {"secondary_limited", "settings", %{runtime: "codex", step: "123.8", reset: at}},
      {"secondary_reset", "settings", %{runtime: "codex"}},
      {"limit_reset_due", "queue", %{step: "123.8", task: 123, runtime: "codex", reset: at}},
      {"binding_ended", "queue", %{step: "123.8", task: 123, title: "The build"}},
      {"delegation_orphaned", "queue", %{step: "123.8", delegation_id: "d1", outcome: "ok"}},
      {"coder_permission", "bell",
       %{
         request_id: "p1",
         step: "123.8",
         role: "secondary",
         runtime: "claude-code",
         tool: "Edit",
         summary: "Edit a file",
         delegation_id: "d1",
         expires_at: at
       }},
      {"truss_offline", "settings", %{machine: "studio", since: at, held_letters: 2}},
      {"truss_wrong_target", "settings",
       %{machine: nil, slug: "mira", runtime: "codex", session_key: "codex:abc"}},
      {"truss_start_needed", "settings",
       %{
         machine: "studio",
         slug: "mira",
         runtime: "codex",
         command: "oneiroi-codex mira",
         reason: "parked",
         held_letters: 2
       }}
    ]

    for {kind, screen, about} <- entries do
      entry =
        %{
          kind: kind,
          ref: "r",
          since: at,
          screen: screen,
          long: false,
          counted: true,
          about: about
        }
        |> JSON.encode!()
        |> JSON.decode!()

      assert_schema(entry, "NeedsYouEntry", spec)
    end
  end

  test "one list from every system, oldest first, the long ones marked and nothing done", ctx do
    assert [] = read(ctx)
    new = %{platform: "email", account: "lily@example.com", to: "jack@example.com"}

    {:ok, 1} = Xenia.draft_reply(ctx.id, Map.put(new, :text, "First go."), ctx.lily)
    Clock.Fake.advance(3600)
    {:ok, 1} = AgathosDaimon.ask(ctx.id, "act", "Post the essay", "It is done.", ctx.lily)
    Clock.Fake.advance(3600)

    {:ok, 2} =
      Xenia.draft_reply(ctx.id, Map.merge(new, %{text: "Second.", supersedes: 1}), ctx.lily)

    assert [
             %{"kind" => "ask", "ref" => 1, "screen" => "inbox", "long" => false},
             %{
               "kind" => "reply_to_approve",
               "ref" => 2,
               "about" => %{"to" => "jack@example.com", "account" => "lily@example.com"}
             }
           ] = read(ctx)

    :ok = Xenia.decide_reply(ctx.id, 2, true, "Good.", ctx.me)
    Clock.Fake.advance(48 * 3600)

    assert [
             %{"kind" => "ask", "long" => true},
             %{"kind" => "reply_to_send", "ref" => 2, "long" => true}
           ] = entries = read(ctx)

    spec = OneiroiWeb.ApiSpec.spec()
    Enum.each(entries, &assert_schema(&1, "NeedsYouEntry", spec))

    # The ask as its own route reads it (agathos-daimon#35), unanswered.
    assert [%{"number" => 1, "decision" => nil} = ask] =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/asks") |> json_response(200)

    assert_schema(ask, "Ask", spec)

    # The mark is all: the reply is still approved and unsent, the ask open.
    assert [%{state: "approved"} | _] = Xenia.replies(ctx.id, nil)
    assert [%{decision: nil}] = AgathosDaimon.asks(ctx.id)
  end

  test "what waits on her and her work line read in their shapes (apsu#49)", ctx do
    {:ok, _} =
      Oneiroi.Kumbukumbu.send_letter(ctx.id, nil, %{to: "Free time", text: "A word."}, ctx.me)

    spec = OneiroiWeb.ApiSpec.spec()

    assert [%{"kind" => "letter", "screen" => "chat"} = entry] =
             ctx.token
             |> as()
             |> get("/v1/residents/#{ctx.id}/waiting_on_her")
             |> json_response(200)

    assert_schema(entry, "WaitingOnHerEntry", spec)

    assert %{"running_act" => nil, "progress" => nil, "cut" => nil} =
             line = ctx.token |> as() |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)

    assert_schema(line, "WorkQueue", spec)
  end

  # sunna#179: a witness of the household sets its M on its Work screen,
  # which her N then reads as its ceiling and the queue's overview shows;
  # out of range refused by name; another account's household is not found.
  test "the witness sets the household's M, and another household is not found", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    h = ctx.me.id
    put_house = &(ctx.token |> as() |> put("/v1/households/#{&1}/work/parallel", &2))
    put_n = &(ctx.token |> as() |> put("/v1/residents/#{ctx.id}/work/parallel", &1))
    overview = fn -> ctx.token |> as() |> get("/v1/household/queue") |> json_response(200) end

    assert %{"parallel" => %{"m" => nil, "platform_ceiling" => 1, "residents" => 1}} =
             unset = overview.()

    assert_schema(unset, "QueueOverview", spec)

    assert %{"error" => %{"kind" => "sunna_work_household_runs_above_max"}} =
             put_house.(h, %{runs: 9, note: "too many"}) |> json_response(422)

    assert put_house.(h, %{runs: 2, note: "our house at two"}) |> response(204)

    assert %{"parallel" => %{"m" => 2, "house_max" => 4}} = set = overview.()
    assert_schema(set, "QueueOverview", spec)

    assert %{"n" => 2, "ceiling" => 2, "m" => 2, "platform_ceiling" => 1} =
             parallel = put_n.(%{n: 2, note: "two at once"}) |> json_response(200)

    assert_schema(parallel, "WorkParallel", spec)

    assert put_house.(h, %{runs: nil, note: "back to the default"}) |> response(204)

    assert %{"parallel" => %{"n" => 2, "ceiling" => 1, "m" => nil}} =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)

    other = Fixtures.account!()

    assert %{"error" => %{"kind" => "sunna_queue_not_a_member"}} =
             put_house.(other.id, %{runs: 2, note: "theirs"}) |> json_response(404)

    assert %{"error" => %{"kind" => "sunna_queue_not_a_member"}} =
             put_house.("nothing", %{runs: 2, note: "none"}) |> json_response(404)
  end

  # sunna#215: the witness sets her Claude Code's caps beneath her N;
  # her line reads them with what it holds; a cap below 1 refused by name.
  test "the witness sets her Claude Code's code and docs caps, and her line reads them", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    put_caps = &(ctx.token |> as() |> put("/v1/residents/#{ctx.id}/work/caps", &1))

    assert %{"caps" => %{"code" => %{"cap" => 4, "count" => 0}, "docs" => %{"cap" => 4}}} =
             ctx.token |> as() |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)

    assert %{"error" => %{"kind" => "sunna_work_caps_invalid"}} =
             put_caps.(%{code: 0, docs: 2, note: "none"}) |> json_response(422)

    assert %{"code" => %{"cap" => 2}, "docs" => %{"cap" => 1}, "words" => words} =
             caps = put_caps.(%{code: 2, docs: 1}) |> json_response(200)

    assert words == "code: 0 of 2; docs: 0 of 1"
    assert_schema(caps, "ClaudeCodeCaps", spec)

    line = ctx.token |> as() |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)
    assert %{"caps" => %{"code" => %{"cap" => 2}, "words" => ^words}} = line
    assert_schema(line, "WorkQueue", spec)
  end

  # sunna#162: the witness sets her N; above the platform's ceiling (1
  # by default, sunna#179) it is refused by name.
  test "the witness sets her N on the work line, refused above the ceiling", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    put_n = &(ctx.token |> as() |> put("/v1/residents/#{ctx.id}/work/parallel", &1))

    assert %{"error" => %{"kind" => "sunna_work_parallel_above_ceiling"}} =
             put_n.(%{n: 2, note: "two at once"}) |> json_response(422)

    assert %{"n" => 1, "ceiling" => 1, "m" => nil, "household_live" => 0} =
             parallel = put_n.(%{n: 1, note: "one"}) |> json_response(200)

    assert_schema(parallel, "WorkParallel", spec)

    assert %{"runs" => [], "parallel" => %{"n" => 1}, "money" => %{"overrun_nanos" => 0}} =
             line = ctx.token |> as() |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)

    assert_schema(line, "WorkQueue", spec)

    # sunna#169: a live run is listed by its run id, its own progress
    # beside it (none until a turn reports one).
    {:ok, _} =
      WorkRouter.dispatch_sited(%Commands.StartActivityRun{
        actor: Actor.new(:job, "sunna_work"),
        at: Clock.now(),
        id: ctx.id,
        run_id: "work-run-1",
        household: Ecto.UUID.generate(),
        task: 7,
        act: "7.1",
        session_key: "work-run-1",
        day: "2026-10-26",
        ceiling: 1
      })

    assert %{"runs" => [%{"run_id" => "work-run-1", "act" => "7.1", "progress" => nil}]} =
             line = ctx.token |> as() |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)

    assert_schema(line, "WorkQueue", spec)
  end
end
