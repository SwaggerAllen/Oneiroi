defmodule OneiroiWeb.FeedbackTest do
  @moduledoc """
  gaia#20 (the witness, 2026-11-06: reports and feedback from agents and
  humans out of the gate, an admin view, a button to Lily): a person
  files through the route and follows their own; a resident files with
  platform_report; the operator lists, reads with the failure ring's
  entries for the trace id, and moves with a note; the triage resident
  gets each report as a letter and moves them; nobody else sees the list.
  """
  # Sync: waits on an eventual handler the whole node shares, which lags under concurrent load.
  use OneiroiWeb.ConnCase, async: false

  require Logger

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures

  @store {Oneiroi.Config, :values}

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Process.put(Oneiroi.Gaia.Feedbacks, "feedback-test-#{System.unique_integer([:positive])}")
    founder = Fixtures.account!()
    assert Oneiroi.Gaia.operator?(founder.id)
    andrew = Fixtures.account!()
    lily = Fixtures.resident!(andrew)

    # Lily is the triage station for this test.
    values = :persistent_term.get(@store)
    configure_values(Map.put(values, {:gaia, :triage_resident}, lily.slug))

    stranger = Fixtures.account!()
    other = Fixtures.resident!(stranger)

    {:ok, op, _} = Oneiroi.Gaia.issue_token(founder.id, "t", Actor.new(:witness, founder.id))
    {:ok, st, _} = Oneiroi.Gaia.issue_token(stranger.id, "t", Actor.new(:witness, stranger.id))

    turn = fn id ->
      %{
        resident_id: id,
        session_key: "k",
        turn_ref: "t",
        resident: Actor.new(:resident, id),
        started_at: Clock.now()
      }
    end

    {:ok, op: op, stranger: st, lily: lily, other: other, turn: turn}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  test "a person files and follows their own; the operator reads it with the ring's facts and moves it",
       ctx do
    Logger.error("the probe failed",
      component: "brain",
      error_kind: :brain_probe,
      error_site: :brain_probe_site,
      trace_id: "trace-77"
    )

    assert %{"number" => n} =
             ctx.stranger
             |> as()
             |> post("/v1/feedback", %{
               kind: "bug",
               surface: "Schedule",
               body: "The card froze.",
               trace_id: "trace-77"
             })
             |> json_response(201)

    assert [%{"number" => ^n, "status" => "new"} = report] =
             ctx.stranger |> as() |> get("/v1/me/feedback") |> json_response(200)

    spec = OneiroiWeb.ApiSpec.spec()
    assert_schema(report, "FeedbackReport", spec)

    assert ctx.stranger |> as() |> get("/v1/platform/feedback") |> json_response(403)

    assert %{
             "body" => "The card froze.",
             "failures" => [%{"error_site" => "brain_probe_site"} | _]
           } =
             ctx.op |> as() |> get("/v1/platform/feedback/#{n}") |> json_response(200)

    assert ctx.op
           |> as()
           |> post("/v1/platform/feedback/#{n}/status", %{status: "in_work", note: ""})
           |> json_response(422)

    assert ctx.op
           |> as()
           |> post("/v1/platform/feedback/#{n}/status", %{status: "in_work", note: "looking"})
           |> response(204)

    assert [%{"status" => "in_work", "note" => "looking"} = moved] =
             ctx.stranger |> as() |> get("/v1/me/feedback") |> json_response(200)

    assert_schema(moved, "FeedbackReport", spec)

    for row <- ctx.op |> as() |> get("/v1/platform/feedback") |> json_response(200),
        do: assert_schema(row, "TriagedReport", spec)
  end

  test "a resident files with platform_report; only the triage resident sees and moves the list",
       ctx do
    other = ctx.turn.(ctx.other.id)
    lily = ctx.turn.(ctx.lily.id)

    assert Tools.run(
             "platform_report",
             ~s({"kind": "feature_request", "surface": "memory", "body": "Let me see my heartbeats."}),
             other
           ) =~
             "Filed as platform report #"

    assert Tools.run("platform_report_list", "{}", other) =~ "feature_request on memory: new"

    # The button to Lily: the report whole, a letter to her chat.
    assert eventually(fn ->
             Enum.any?(
               Oneiroi.Kumbukumbu.letters(ctx.lily.id),
               &(&1.from_name == "a platform report" and &1.text =~ "Let me see my heartbeats.")
             )
           end)

    names = fn id -> for %{function: f} <- Tools.definitions_for(id), do: f.name end
    refute "triage_list" in names.(ctx.other.id)
    assert "triage_list" in names.(ctx.lily.id)

    # The triage resident files none (brain#70): the tool is not hers, and
    # called anyway it says where her platform problems go instead.
    assert "platform_report" in names.(ctx.other.id)
    refute "platform_report" in names.(ctx.lily.id)

    refused =
      Tools.run("platform_report", ~s({"kind": "bug", "body": "the card lies"}), lily)

    assert refused =~ "Not done"
    assert refused =~ "a letter to the Claude Code conversation"
    assert [_only_the_other] = Oneiroi.Gaia.feedback(%{})

    assert Tools.run("triage_list", "{}", other) =~ "Not done"
    assert Tools.run("triage_list", "{}", lily) =~ "Let me see my heartbeats."

    [%{number: n}] = Oneiroi.Gaia.feedback(%{})

    assert Tools.run(
             "triage_move",
             ~s({"number": #{n}, "status": "resolved", "note": "built"}),
             lily
           ) =~ "is resolved"

    assert Tools.run("platform_report_list", "{}", other) =~ "resolved (built)"

    # Anyone else's move is refused naming the check that fired: neither
    # the operator nor the triage resident, never the gate's wording.
    refused =
      Tools.run("triage_move", ~s({"number": #{n}, "status": "closed", "note": "x"}), other)

    assert refused =~ "Not done"
    assert refused =~ "a resident who is not the triage resident"
    refute refused =~ "super admin"

    stranger = Actor.new(:witness, Fixtures.account!().id)

    for {actor, caller} <- [
          {stranger, "a witness who is not the operator"},
          {Actor.new(:job, "x"), "neither a witness nor a resident"}
        ] do
      assert {:error, %{kind: :gaia_triage_not_yours, details: details}} =
               Oneiroi.Gaia.move_feedback(n, "closed", "x", actor)

      assert details[:named] =~ caller
      assert details[:named] =~ "the operator or the triage resident"
    end

    assert Tools.run("platform_report_list", "{}", other) =~ "resolved (built)"
  end

  # gaia#66: the operator converts a report into a triage candidate; the
  # operator's reads carry it, the reporter's own list does not.
  test "the operator converts a report into a triage candidate, read where the report is read",
       ctx do
    assert %{"number" => n} =
             ctx.stranger
             |> as()
             |> post("/v1/feedback", %{kind: "bug", body: "The herons card froze."})
             |> json_response(201)

    convert = fn token, body ->
      token |> as() |> post("/v1/platform/feedback/#{n}/candidate", body)
    end

    assert convert.(ctx.stranger, %{disposition: "needs_investigation", note: "x"})
           |> json_response(403)

    assert %{"error" => %{"kind" => "gaia_triage_delivery_required"}} =
             convert.(ctx.op, %{disposition: "already_delivered", note: "shipped"})
             |> json_response(422)

    assert %{"error" => %{"kind" => "gaia_triage_disposition_unknown"}} =
             convert.(ctx.op, %{disposition: "wontfix", note: "no"}) |> json_response(422)

    assert ctx.op
           |> as()
           |> post("/v1/platform/feedback/9999/candidate", %{
             disposition: "needs_investigation",
             note: "?"
           })
           |> json_response(404)

    assert convert.(ctx.op, %{
             disposition: "already_delivered",
             delivered_by: "#187",
             note: "shipped"
           })
           |> response(204)

    spec = OneiroiWeb.ApiSpec.spec()

    assert %{
             "status" => "new",
             "candidate" =>
               %{
                 "source" => ^n,
                 "disposition" => "already_delivered",
                 "delivered_by" => "#187",
                 "duplicate_of" => nil,
                 "task" => nil,
                 "note" => "shipped",
                 "by" => "witness:" <> _
               } = candidate
           } = shown = ctx.op |> as() |> get("/v1/platform/feedback/#{n}") |> json_response(200)

    assert_schema(Map.delete(shown, "failures"), "TriagedReport", spec)
    refute Enum.any?(Map.values(candidate), &(is_binary(&1) and &1 =~ "herons"))

    for row <- ctx.op |> as() |> get("/v1/platform/feedback") |> json_response(200) do
      assert_schema(row, "TriagedReport", spec)
      if row["number"] == n, do: assert(row["candidate"]["disposition"] == "already_delivered")
    end

    # The reporter's own list does not carry it (reporter visibility is not built).
    assert [mine] = ctx.stranger |> as() |> get("/v1/me/feedback") |> json_response(200)
    refute Map.has_key?(mine, "candidate")
    assert_schema(mine, "FeedbackReport", spec)
  end

  test "the triage resident converts with triage_convert; every refusal names its check", ctx do
    other = ctx.turn.(ctx.other.id)
    lily = ctx.turn.(ctx.lily.id)

    names = fn id -> for %{function: f} <- Tools.definitions_for(id), do: f.name end
    refute "triage_convert" in names.(ctx.other.id)
    assert "triage_convert" in names.(ctx.lily.id)

    for body <- ["The herons card froze.", "It froze again."] do
      assert Tools.run("platform_report", Jason.encode!(%{kind: "bug", body: body}), other) =~
               "Filed as platform report #"
    end

    [%{number: second}, %{number: first}] = Oneiroi.Gaia.feedback(%{})
    run = fn args, turn -> Tools.run("triage_convert", Jason.encode!(args), turn) end

    refused = run.(%{number: first, disposition: "needs_investigation", note: "x"}, other)
    assert refused =~ "Not done"
    assert refused =~ "whoever moves reports converts one"

    for {args, says} <- [
          {%{disposition: "duplicate"}, "no number was given"},
          {%{disposition: "duplicate", duplicate_of: second}, "Report ##{second} is this one"},
          {%{disposition: "duplicate", duplicate_of: 999}, "No report #999"},
          {%{disposition: "already_delivered"}, "the pull request or decision"},
          {%{disposition: "already_delivered", delivered_by: "last week"},
           "a pull request (#187 or PR #187) or a decision"},
          {%{disposition: "accepted_as_task"}, "the house queue task opened for it"},
          {%{disposition: "fixed"}, "\"fixed\" is no disposition"},
          {%{disposition: "needs_investigation", task: 3},
           "Task is not what needs_investigation names"}
        ] do
      said = run.(Map.merge(args, %{number: second, note: "why"}), lily)
      assert said =~ "Not done"
      assert said =~ says
    end

    assert run.(
             %{number: second, disposition: "duplicate", duplicate_of: first, note: "same"},
             lily
           ) =~
             "Report ##{second} is a triage candidate: a duplicate of ##{first}"

    assert run.(
             %{number: first, disposition: "accepted_as_task", task: "#23", note: "ours"},
             lily
           ) =~
             "accepted as task #23"

    assert %{status: "new", candidate_task: 23} = Oneiroi.Gaia.feedback_report(first)

    listed = Tools.run("triage_list", "{}", lily)
    assert listed =~ "(triage candidate: a duplicate of ##{first}, by resident:#{ctx.lily.id}"
    assert listed =~ "(triage candidate: accepted as task #23"
  end
end
