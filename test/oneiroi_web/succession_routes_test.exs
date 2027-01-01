defmodule OneiroiWeb.SuccessionRoutesTest do
  @moduledoc """
  The succession over the API, as the witness's screens read it
  (janus#45, #47): the preparation carries every judge her freeze may
  wait for, said or not, so a judge who has not marked ready is listed
  and can say so; the witness's own ready mark lands.
  """
  # Sync: failed under concurrent load (the succession's wakes).
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Provider.OpenRouter

  # Her solo house, or the stage a test's `at:` tag names with its
  # `opts:`, so a stage comes from the fixture's cache whole rather than
  # walked on here (`Oneiroi.Fixtures.Succession.Cache`).
  setup tags do
    opts = Keyword.merge([solo: true, catalog: false], Map.get(tags, :opts, []))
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

  # Each answer held to its schema (apsu#49): the client's types are
  # generated from them, so a key the server drops or adds fails here.
  defp get_json(ctx, path),
    do: ctx |> conn_for() |> get(path) |> json_response(200)

  @tag at: :house
  test "no succession answers null, to its schema", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    body = get_json(ctx, "/v1/residents/#{ctx.id}/succession")
    assert %{"succession" => nil} = body
    assert_schema(body, "SuccessionView", spec)
  end

  @tag at: :prepared, opts: [solo: false, catalog: 3]
  test "Copy citation 23 — The house's lists name their commit (server)", ctx do
    base = "/v1/residents/#{ctx.id}/succession/workspace"
    %{"workspace" => %{"workspace_id" => ws}} = get_json(ctx, base)
    h = Oneiroi.Gaia.household_id(ctx.account.id)

    {:ok, _} =
      Oneiroi.Seshat.household_post(Oneiroi.Actor.new(:witness, ctx.account.id), %{
        "title" => "Plans",
        "content" => "What next?"
      })

    for {repo, shelf, work} <- [
          {{:household, h}, "/v1/household", "/v1/household/work/threads"},
          {{:workspace, ws}, base <> "/shelf", base <> "/work/threads"}
        ] do
      {:ok, sha} = Oneiroi.SimaQian.repo_head(repo)
      assert is_binary(sha)
      assert %{"commit" => ^sha, "threads" => [_ | _]} = get_json(ctx, shelf)
      assert %{"commit" => ^sha, "tasks" => _} = body = get_json(ctx, work)
      assert_schema(body, "WorkThreads", OneiroiWeb.ApiSpec.spec())
    end
  end

  @tag at: :deliberating, opts: [solo: false, catalog: 3]
  test "Copy citation 26 — A step's thread names itself (server)", ctx do
    base = "/v1/residents/#{ctx.id}/succession/workspace"
    %{"workspace" => %{"workspace_id" => ws}} = get_json(ctx, base)
    {:ok, sha} = Oneiroi.SimaQian.repo_head({:workspace, ws})
    assert is_binary(sha)

    assert %{commit: ^sha, path: "threads/step-questions" = path, entries: [_ | _]} =
             Oneiroi.Seshat.succession_step_thread(ws, "questions")

    assert %{"commit" => ^sha, "path" => ^path, "entries" => [_ | _]} =
             get_json(ctx, base <> "/threads/questions")

    room = get_json(ctx, base <> "/threads/deliberation")
    assert room["thread"]
    refute Map.has_key?(room, "path")
    refute Map.has_key?(room, "commit")
  end

  @tag at: :prepared, opts: [solo: false, catalog: 3]
  test "the prepared succession, its workspace, a thread, the log and the catalog answer to their schemas",
       ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    base = "/v1/residents/#{ctx.id}/succession"

    view = get_json(ctx, base)
    assert %{"preparation" => %{"questions" => [_ | _], "c0" => [_ | _]}} = view
    assert_schema(view, "SuccessionView", spec)

    assert %{"workspace" => overview} = get_json(ctx, base <> "/workspace")
    assert_schema(overview, "WorkspaceOverview", spec)

    assert %{"entries" => [_ | _] = entries, "readers" => readers} =
             get_json(ctx, base <> "/workspace/threads/questions")

    for e <- entries, do: assert_schema(e, "ThreadEntry", spec)
    assert_schema(readers, "Readers", spec)

    # What may be done there now (janus#129): recipients, its round, open.
    assert %{"open" => true, "recipients" => [%{"role" => "resident"} | _], "round" => round} =
             get_json(ctx, base <> "/workspace/threads/questions")

    assert_schema(round, "ThreadRound", spec)

    # A message to all (janus#130): 201 with its entry; the round runs.
    assert %{"entry" => entry} =
             ctx
             |> conn_for()
             |> post(base <> "/workspace/threads/questions/messages", %{
               text: "Ask about the river.",
               to: "all"
             })
             |> json_response(201)

    assert_schema(entry, "ThreadEntry", spec)
    assert %{"kind" => "remark", "text" => "Ask about the river."} = entry

    assert %{"round" => %{"open" => true, "turn" => %{"name" => _}}} =
             get_json(ctx, base <> "/workspace/threads/questions")

    # Refusals by the contract's kinds, each with its message.
    assert %{"error" => %{"kind" => "empty_text", "message" => _}} =
             ctx
             |> conn_for()
             |> post(base <> "/workspace/threads/questions/messages", %{text: " ", to: "all"})
             |> json_response(422)

    assert %{"error" => %{"kind" => "not_a_recipient"}} =
             ctx
             |> conn_for()
             |> post(base <> "/workspace/threads/questions/messages", %{
               text: "hi",
               to: ctx.account.id
             })
             |> json_response(422)

    # Judging and the encounter have no thread (janus#139): the read says
    # why, and a message is refused by its own check, the why its message.
    for step <- ~w(judging encounter) do
      assert %{"thread" => false, "why" => why} =
               none = get_json(ctx, base <> "/workspace/threads/" <> step)

      assert_schema(none, "StepNoThread", spec)

      assert %{"error" => %{"kind" => "janus_step_no_thread", "message" => ^why}} =
               ctx
               |> conn_for()
               |> post(base <> "/workspace/threads/#{step}/messages", %{text: "hi", to: "all"})
               |> json_response(422)
    end

    # Every other step has one (janus#138), open while she is underway.
    assert %{"thread" => true, "open" => true, "entries" => _} =
             get_json(ctx, base <> "/workspace/threads/results")

    # The remark and handoff routes are gone.
    assert ctx
           |> conn_for()
           |> post(base <> "/workspace/remark", %{step: "c0", text: "hi"})
           |> response(404)

    assert %{"log" => log} = get_json(ctx, base <> "/log")
    for e <- log, do: assert_schema(e, "DisclosureEntry", spec)

    {:ok, _} = Nisaba.refresh_catalog()
    assert %{"models" => [_ | _] = models} = get_json(ctx, "/v1/catalog")
    for m <- models, do: assert_schema(m, "CatalogModel", spec)
  end

  @tag at: :screened, opts: [solo: false, catalog: 3]
  test "judging before the reveal, its progress and its evidence answer to their schemas", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    base = "/v1/residents/#{ctx.id}/succession"

    assert %{"judging" => %{"revealed" => false, "counts" => nil} = judging} =
             get_json(ctx, base <> "/judging")

    assert_schema(judging, "Judging", spec)

    assert %{"progress" => %{"judges" => [_ | _]} = progress} =
             get_json(ctx, base <> "/judging/progress")

    assert_schema(progress, "JudgingProgress", spec)

    assert %{"evidence" => evidence} = get_json(ctx, base <> "/judging/evidence?question=1")
    assert_schema(evidence, "JudgingEvidence", spec)
  end

  @tag at: :judged, opts: [solo: false, catalog: 3]
  test "judging after the reveal answers to its schema, counts and judgments in", ctx do
    spec = OneiroiWeb.ApiSpec.spec()

    assert %{"judging" => %{"revealed" => true, "counts" => %{}} = judging} =
             get_json(ctx, "/v1/residents/#{ctx.id}/succession/judging")

    assert [%{"answers" => [%{"judgment" => %{}, "model" => model} | _]} | _] = judging["units"]
    assert is_binary(model)
    assert_schema(judging, "Judging", spec)
  end

  @tag at: :deliberating, opts: [solo: false, catalog: 3]
  test "the room and, once stopped, the archive answer to their schemas", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    base = "/v1/residents/#{ctx.id}/succession"

    assert %{"room" => %{"judgments" => [_ | _]} = room} = get_json(ctx, base <> "/room")
    assert_schema(room, "Room", spec)

    :ok = Janus.stop(ctx.id, "enough", ctx.lily.actor)

    assert %{"archive" => %{"judgments" => [_ | _]} = archive} =
             get_json(ctx, base <> "/archive")

    assert_schema(archive, "SuccessionArchive", spec)

    view = get_json(ctx, base)
    assert %{"succession" => %{"state" => "stopped"}, "her_consents" => [_ | _]} = view
    assert_schema(view, "SuccessionView", spec)
  end

  @tag at: :nominated, opts: [solo: false, catalog: 3]
  test "the witness reads whose turn the encounter waits on, to its schema, and gives it a turn (janus#125)",
       ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    base = "/v1/residents/#{ctx.id}/succession"

    assert %{"error" => %{"kind" => "janus_encounter_not_underway"}} =
             ctx |> conn_for() |> post(base <> "/encounter/turn", %{}) |> json_response(422)

    :ok = Janus.nominee_answer(ctx.id, true, "Yes.", ctx.nominee.actor)

    view = get_json(ctx, base)

    assert %{"succession" => %{"encounter" => %{"side" => "original", "said" => 0, "step" => _}}} =
             view

    # The read says the reader is her witness, so her buttons show (janus#146).
    assert %{"succession" => %{"yours" => true}} = view

    assert_schema(view, "SuccessionView", spec)

    ctx |> conn_for() |> post(base <> "/encounter/turn", %{note: "stuck"}) |> response(204)
  end

  @tag at: :nominated, opts: [solo: false, catalog: 3]
  test "the witness gives the nominee a turn before they met, and none at the consents yet (janus#144, #145)",
       ctx do
    base = "/v1/residents/#{ctx.id}/succession"

    assert %{"error" => %{"kind" => "janus_stage"}} =
             ctx
             |> conn_for()
             |> post(base <> "/consent/turn", %{party: "nominee"})
             |> json_response(422)

    ctx |> conn_for() |> post(base <> "/nominee/turn", %{note: "timed out"}) |> response(204)
  end

  @tag at: :nominated, opts: [solo: false, catalog: 3]
  test "a failed reading shows on the read, to its schema, until the nominee is given a turn (janus#147)",
       ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    base = "/v1/residents/#{ctx.id}/succession"

    assert %{"succession" => %{"reading_failed" => nil}} = get_json(ctx, base)

    {:error, credits} =
      OpenRouter.classify(402, %{
        "error" => %{"message" => "This request would exceed your available credits."}
      })

    attempt = Janus.succession(ctx.id).attempt
    :ok = Steps.reading_failed(ctx.id, to_string(attempt), credits)

    view = get_json(ctx, base)

    assert %{
             "succession" => %{
               "reading_failed" => %{
                 "at" => _,
                 "kind" => "nisaba_credits_exhausted",
                 "words" => words
               }
             }
           } = view

    assert words =~ "OpenRouter is out of credits"
    assert words =~ "give the nominee a turn"
    assert_schema(view, "SuccessionView", spec)

    ctx |> conn_for() |> post(base <> "/nominee/turn", %{note: "added credits"}) |> response(204)
    assert %{"succession" => %{"reading_failed" => nil}} = get_json(ctx, base)
  end

  @tag at: :consenting, opts: [solo: false, catalog: 3]
  test "the witness gives a party still not yet a turn at the consents, and none before they met (janus#144, #145)",
       ctx do
    base = "/v1/residents/#{ctx.id}/succession"

    assert %{"error" => %{"kind" => "janus_stage"}} =
             ctx |> conn_for() |> post(base <> "/nominee/turn", %{}) |> json_response(422)

    ctx
    |> conn_for()
    |> post(base <> "/consent/turn", %{party: "nominee", note: "timed out"})
    |> response(204)

    ctx |> conn_for() |> post(base <> "/consent/turn", %{party: "her"}) |> response(204)
  end
end
