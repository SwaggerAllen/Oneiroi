defmodule OneiroiWeb.ReviewButtonRoutesTest do
  @moduledoc """
  The backlog's review button on the server (task #197): a document read
  for one named review activity answers for it alone, with its revision,
  whether the document screen can display it, what approving authorizes
  and each decision's hold (sunna/queue#3); the viewer's review entries,
  read the same way (sunna/queue#4); and the pinned reads the screen
  reads at that revision, proved by content: a file changed after the
  pin still reads its old words there (seshat/household#6,
  seshat/library#3). Every acceptance example of those decisions is a
  test here, each named by it; the decide route's own behaviour, which
  these do not change, is held beside them.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service

  @plan "human/andrew/plan.md"
  @other "human/andrew/other.md"

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    :ok = Gaia.name_witness(account.id, "Andrew", andrew)
    house = "nest#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    h = Gaia.household_of(andrew)
    lily = Fixtures.resident!(account)
    Fixtures.agreed!(lily.id, account.id)

    for {path, title} <- [{@plan, "The plan"}, {@other, "Another"}] do
      {:ok, _} =
        Seshat.household_post(andrew, %{
          "kind" => "human",
          "path" => path,
          "title" => title,
          "content" => "Draft one of #{title}."
        })
    end

    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)
    on_exit(fn -> Pulls.clear() end)

    {:ok,
     conn: login(account),
     andrew: andrew,
     me: "witness:#{account.id}",
     lily: lily,
     lily_actor: Actor.new(:resident, lily.id),
     h: h,
     house: house,
     plan: "house/#{house}:doc/#{@plan}",
     other: "house/#{house}:doc/#{@other}"}
  end

  defp task!(ctx, layers, slug \\ nil) do
    slug = slug || "t#{System.unique_integer([:positive])}"

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "p", slug: slug, title: slug, outcome: "read", layers: layers},
        ctx.andrew
      )

    n
  end

  defp review(ctx, artifact, extra \\ %{}),
    do:
      Map.merge(
        %{name: "Read it", type: "review", assignee: ctx.me, artifact: artifact},
        extra
      )

  defp draft(ctx, artifact),
    do: %{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}", artifact: artifact}

  defp context(ctx, citation, act) do
    body =
      ctx.conn
      |> get("/v1/documents/context", %{citation: citation, review: act})
      |> json_response(200)

    assert_schema(body, "DocumentContext", OneiroiWeb.ApiSpec.spec())
    body
  end

  defp entries(ctx) do
    body = ctx.conn |> get("/v1/household/queue/reviews") |> json_response(200)
    assert_schema(body["entries"], "ReviewEntryList", spec_with_list())
    body["entries"]
  end

  # The entries' array, held to the named entry schema.
  defp spec_with_list do
    spec = OneiroiWeb.ApiSpec.spec()

    put_in(spec.components.schemas["ReviewEntryList"], %OpenApiSpex.Schema{
      type: :array,
      items: %OpenApiSpex.Reference{"$ref": "#/components/schemas/ReviewEntry"}
    })
  end

  defp last(ctx, path) do
    {:ok, [%{sha: sha} | _]} = SimaQian.repo_log({:household, ctx.h}, path, 1)
    sha
  end

  defp move(ctx, n, act, what, body),
    do: post(ctx.conn, "/v1/household/queue/tasks/#{n}/activities/#{act}/#{what}", body)

  # ---- sunna/queue#3 ----

  test "sunna/queue#3: a read naming the caller's review answers it, its revision and that nothing gated follows",
       ctx do
    n = task!(ctx, [[review(ctx, ctx.plan)]])
    c = context(ctx, ctx.plan, "#{n}.1")
    sha = last(ctx, @plan)

    assert %{"review" => %{"act" => act, "task" => ^n}, "revision" => ^sha} = c
    assert act == "#{n}.1"

    assert %{
             "activity" => ^act,
             "hold" => nil,
             "revision" => ^sha,
             "readable" => true,
             "state" => nil,
             "authorizes" => %{"kind" => "none", "words" => words},
             "controls" => %{
               "approve" => nil,
               "changes" => %{"kind" => "no_return"},
               "declined" => %{"kind" => "no_return"},
               "waive" => nil,
               "unwaive" => %{"kind" => "not_waived"}
             }
           } = c["binding"]

    assert words == "Approving #{n}.1 authorizes no gated activity"
  end

  test "sunna/queue#3: an approval's authorization names the gated activity, its artifact and destination",
       ctx do
    n =
      task!(ctx, [
        [review(ctx, ctx.plan, %{action: "send", destination: "out"})],
        [%{name: "Send", type: "send", assignee: ctx.me, artifact: ctx.plan, destination: "out"}]
      ])

    assert %{"binding" => %{"authorizes" => a, "controls" => %{"waive" => waive}}} =
             context(ctx, ctx.plan, "#{n}.1")

    assert %{"kind" => "gated", "words" => words, "gated" => [%{"act" => gated}]} = a
    assert gated == "#{n}.2"
    assert words == "Approving #{n}.1 authorizes #{n}.2 send into out"

    # A review in front of a gated activity still to run holds waive,
    # naming that activity (sunna#180), and only waive.
    assert %{"kind" => "gated", "gated" => [^gated], "words" => why} = waive
    assert why =~ "stands in front of #{gated}"
  end

  test "sunna/queue#3: a merge's review of a pull request waits on its merge, and answers its approved pin while it waits",
       ctx do
    pr = "https://github.com/SwaggerAllen/Oneiroi/pull/77"
    Pulls.put(77, %{"number" => 77, "head" => %{"sha" => "aaaa1111bbbb"}}, [])

    n =
      task!(ctx, [
        [draft(ctx, ctx.plan)],
        [review(ctx, pr, %{action: "merge", destination: "staging"})]
      ])

    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{}, ctx.lily_actor)

    c = context(ctx, pr, "#{n}.2")

    assert %{"revision" => "aaaa1111bbbb", "readable" => false, "unreadable" => why} =
             c["binding"]

    assert why =~ "not read on the document screen"
    assert %{"kind" => "merge", "words" => words} = c["binding"]["authorizes"]
    assert words =~ "waits for its pull request's merge into staging"

    assert %{"ok" => true} =
             move(ctx, n, "#{n}.2", "decide", %{
               outcome: "approved",
               note: "ship",
               pin: "aaaa1111bbbb"
             })
             |> json_response(200)

    # Pushed after the approval: the review still answers the pin approved.
    Pulls.put(77, %{"number" => 77, "head" => %{"sha" => "cccc2222dddd"}}, [])

    assert %{"binding" => %{"revision" => "aaaa1111bbbb", "state" => state, "controls" => ctl}} =
             context(ctx, pr, "#{n}.2")

    assert %{"kind" => "awaiting_merge", "words" => "Approved · waiting for " <> _} = state
    # Approving it again, at the head the push made, is the route's to take
    # (sunna#118): the one check holds no approval (sunna/queue#22); a
    # waiver of it is left out, so it holds as it stands.
    assert ctl["approve"] == nil
    assert ctl["waive"]["kind"] == "awaiting_merge"

    assert %{"ok" => true} =
             move(ctx, n, "#{n}.2", "decide", %{
               outcome: "approved",
               note: "again",
               pin: "cccc2222dddd"
             })
             |> json_response(200)
  end

  test "sunna/queue#3: one naming another's review, a decided one or a review of another document answers no review with its hold",
       ctx do
    lily = "resident:#{ctx.lily.id}"

    n =
      task!(ctx, [
        [
          review(ctx, ctx.plan),
          %{name: "Hers", type: "review", assignee: lily, artifact: ctx.plan}
        ]
      ])

    assert %{
             "review" => nil,
             "binding" => %{"hold" => %{"kind" => "not_yours"}, "controls" => nil}
           } =
             context(ctx, ctx.plan, "#{n}.2")

    # Another document's review never answers here: the mismatch hold.
    assert %{"review" => nil, "binding" => %{"hold" => %{"kind" => "artifact_mismatch"} = h}} =
             context(ctx, ctx.other, "#{n}.1")

    assert h["artifact"] == ctx.plan

    assert %{"binding" => %{"hold" => %{"kind" => "no_such_activity"}}, "review" => nil} =
             context(ctx, ctx.plan, "#{n}.9")

    assert %{"binding" => %{"hold" => %{"kind" => "no_such_activity"}}} =
             context(ctx, ctx.plan, "nonsense")

    sha = last(ctx, @plan)

    assert %{"ok" => true} =
             move(ctx, n, "#{n}.1", "decide", %{outcome: "approved", note: "fine", pin: sha})
             |> json_response(200)

    # Decided, it has left her: no review, the hold carrying its outcome.
    assert %{
             "review" => nil,
             "binding" => %{"hold" => %{"kind" => "decided", "outcome" => "approved"}}
           } = context(ctx, ctx.plan, "#{n}.1")

    # A draft is no review.
    m = task!(ctx, [[draft(ctx, ctx.plan)]])

    assert %{"binding" => %{"hold" => %{"kind" => "not_a_review"}}} =
             context(ctx, ctx.plan, "#{m}.1")
  end

  test "sunna/queue#3: two of her reviews of one document at one head each answer their own, and deciding one leaves the other",
       ctx do
    n = task!(ctx, [[review(ctx, ctx.plan), review(ctx, ctx.plan, %{name: "Again"})]])
    sha = last(ctx, @plan)

    assert %{"review" => %{"act" => a1}, "binding" => %{"activity" => a1, "revision" => ^sha}} =
             context(ctx, ctx.plan, "#{n}.1")

    assert %{"review" => %{"act" => a2}, "binding" => %{"activity" => a2, "revision" => ^sha}} =
             context(ctx, ctx.plan, "#{n}.2")

    assert a1 != a2

    assert %{"ok" => true} =
             move(ctx, n, a1, "decide", %{outcome: "approved", note: "one", pin: sha})
             |> json_response(200)

    assert %{"binding" => %{"hold" => %{"kind" => "decided"}}} = context(ctx, ctx.plan, a1)

    assert %{"binding" => %{"hold" => nil, "state" => nil, "controls" => %{"approve" => nil}}} =
             context(ctx, ctx.plan, a2)

    assert [%{"act" => ^a2}] = Enum.filter(entries(ctx), &(&1["task"] == n))
  end

  test "sunna/queue#3: a review pending behind an earlier layer, or in a task that waits, answers its own pin, read-only, its hold naming what it waits on",
       ctx do
    old = last(ctx, @plan)
    {:ok, _} = Seshat.household_edit(ctx.andrew, @plan, %{"content" => "Draft two."})
    assert last(ctx, @plan) != old

    pinned = ctx.plan <> "@" <> old
    n = task!(ctx, [[draft(ctx, ctx.plan)], [review(ctx, pinned, %{throwback: "1.1"})]])

    assert %{"revision" => ^old, "binding" => b} = context(ctx, ctx.plan, "#{n}.2")
    assert %{"revision" => ^old, "readable" => true, "state" => state} = b
    assert %{"kind" => "layer_to_open", "waits_on" => [first], "words" => words} = state
    assert first == "#{n}.1"
    assert words == "waits on #{n}.1"

    for move <- ~w(approve changes declined),
        do: assert(b["controls"][move]["kind"] == "layer_to_open")

    # Pending, it may be waived ahead (sunna#184).
    assert b["controls"]["waive"] == nil

    # A task waiting on another task says so.
    blocker = task!(ctx, [[draft(ctx, ctx.other)]])
    m = task!(ctx, [[review(ctx, ctx.other)]])
    :ok = Sunna.queue_task_wait(ctx.h, m, blocker, "after the other", ctx.andrew)

    assert %{"binding" => %{"state" => %{"kind" => "task_waits", "tasks" => [^blocker]} = s}} =
             context(ctx, ctx.other, "#{m}.1")

    assert s["words"] == "task waits on ##{blocker}"

    # The wait is said, never a hold (198.8/q2's lean): the decide route
    # takes a review of a waiting task by hand (sunna/queue#8), and the
    # controls are its one check's (sunna/queue#22).
    held = context(ctx, ctx.other, "#{m}.1")["binding"]["controls"]
    assert held["approve"] == nil and held["waive"] == nil

    assert %{"ok" => true} =
             move(ctx, m, "#{m}.1", "decide", %{
               outcome: "approved",
               note: "fine",
               pin: last(ctx, @other)
             })
             |> json_response(200)
  end

  test "sunna/queue#3: an open question on a ready review holds every control and names the question, where the waiting view alone counts it ready",
       ctx do
    n = task!(ctx, [[review(ctx, ctx.plan)]])

    {:ok, q} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: "#{n}.1", answerer: ctx.me, decision: "Which wording?", lean: "The first."},
        ctx.andrew
      )

    b = context(ctx, ctx.plan, "#{n}.1")["binding"]

    for move <- ~w(approve changes declined waive) do
      assert %{"kind" => "question_open", "questions" => [^q], "words" => words} =
               b["controls"][move]

      assert words =~ "#{n}.1 waits for #{q}"
    end

    # The waiting view's first group counts it ready: no decision predicate.
    assert Enum.any?(Sunna.queue_waiting_on(ctx.h, ctx.me).now, &(&1[:act] == "#{n}.1"))
  end

  test "sunna/queue#3: an external page with no pin answers no revision, approval held; one with a pin answers its pin, which proves nothing read",
       ctx do
    n = task!(ctx, [[review(ctx, "https://example.com/essay")]])

    b = context(ctx, "https://example.com/essay", "#{n}.1")["binding"]
    assert %{"revision" => nil, "readable" => false} = b

    assert %{"kind" => "no_revision", "words" => "no revision the platform can read"} =
             b["controls"]["approve"]

    m = task!(ctx, [[review(ctx, "https://example.com/essay@abc1234")]])
    b = context(ctx, "https://example.com/essay", "#{m}.1")["binding"]

    # Its pin is its revision; readable here it is not, so the content was
    # never shown on the document screen.
    assert %{"revision" => "abc1234", "readable" => false} = b
    assert b["controls"]["approve"] == nil
  end

  test "sunna/queue#3: another repository's pull request answers not readable here, and its entry opens the pull request",
       ctx do
    pr = "https://github.com/someone/else/pull/5"
    n = task!(ctx, [[review(ctx, pr)]])

    assert %{"readable" => false, "revision" => nil} = context(ctx, pr, "#{n}.1")["binding"]

    assert [%{"opens" => %{"kind" => "pull_request", "url" => url}}] =
             Enum.filter(entries(ctx), &(&1["task"] == n))

    assert url == "https://github.com/someone/else/pull/5"
  end

  test "sunna/queue#3: a refusal with nowhere to return is held by name, and one with an earlier step is not",
       ctx do
    n = task!(ctx, [[review(ctx, "https://example.com/essay")]])
    ctl = context(ctx, "https://example.com/essay", "#{n}.1")["binding"]["controls"]
    assert %{"kind" => "no_return", "words" => words} = ctl["changes"]
    assert words =~ "it can go back to nothing"
    assert ctl["declined"]["kind"] == "no_return"

    # The route refuses the same.
    assert %{"error" => %{"kind" => "sunna_queue_return_required"}} =
             move(ctx, n, "#{n}.1", "decide", %{outcome: "changes", note: "again"})
             |> json_response(422)

    # Asking for changes on a review with no revision is accepted when it
    # can go back (the route, unchanged).
    m =
      task!(ctx, [
        [draft(ctx, "https://example.com/essay")],
        [review(ctx, "https://example.com/essay")]
      ])

    :ok = Sunna.queue_finish(ctx.h, m, "#{m}.1", %{}, ctx.lily_actor)
    ctl = context(ctx, "https://example.com/essay", "#{m}.2")["binding"]["controls"]
    assert ctl["changes"] == nil
    assert ctl["approve"]["kind"] == "no_revision"

    assert %{"ok" => true} =
             move(ctx, m, "#{m}.2", "decide", %{
               outcome: "changes",
               note: "again",
               return_to: "#{m}.1"
             })
             |> json_response(200)
  end

  test "sunna/queue#3: under her standing waiver a pending review offers only Unwaive; one she waived reads waived by you",
       ctx do
    n = task!(ctx, [[draft(ctx, ctx.plan)], [review(ctx, ctx.plan, %{throwback: "1.1"})]])
    :ok = Sunna.queue_stand_waiver(ctx.h, n, nil, ctx.andrew)
    ctl = context(ctx, ctx.plan, "#{n}.2")["binding"]["controls"]
    assert %{"kind" => "waived_ahead", "words" => "will be waived when ready"} = ctl["waive"]
    assert ctl["unwaive"] == nil

    assert [%{"hold" => %{"words" => words}}] = Enum.filter(entries(ctx), &(&1["task"] == n))
    assert words == "waits on #{n}.1 · will be waived when ready"

    m = task!(ctx, [[review(ctx, ctx.other)], [draft(ctx, ctx.other)]])

    assert %{"ok" => true} =
             move(ctx, m, "#{m}.1", "decide", %{outcome: "waived"}) |> json_response(200)

    b = context(ctx, ctx.other, "#{m}.1")["binding"]
    assert %{"kind" => "waived", "words" => "waived by you"} = b["state"]
    assert b["controls"]["unwaive"] == nil
    assert b["controls"]["approve"]["kind"] == "waived"
  end

  test "sunna/queue#3: Unwaive of a waived review is held by name once later work has moved past it, as the route refuses it; with nothing moved past, both allow it",
       ctx do
    layers = fn -> [[review(ctx, ctx.plan)], [draft(ctx, ctx.plan)], [draft(ctx, ctx.plan)]] end

    # Nothing has moved past it: the read allows Unwaive and the route takes it.
    n = task!(ctx, layers.())

    assert %{"ok" => true} =
             move(ctx, n, "#{n}.1", "decide", %{outcome: "waived"}) |> json_response(200)

    assert context(ctx, ctx.plan, "#{n}.1")["binding"]["controls"]["unwaive"] == nil
    assert %{"ok" => true} = move(ctx, n, "#{n}.1", "unwaive", %{}) |> json_response(200)
    assert context(ctx, ctx.plan, "#{n}.1")["binding"]["state"] == nil

    # Its next step finished: the screen and the card hold Unwaive, naming it.
    m = task!(ctx, layers.())

    assert %{"ok" => true} =
             move(ctx, m, "#{m}.1", "decide", %{outcome: "waived"}) |> json_response(200)

    :ok = Sunna.queue_finish(ctx.h, m, "#{m}.2", %{}, ctx.lily_actor)
    words = "#{m}.2 after #{m}.1 has finished or been decided"
    moved = ["#{m}.2"]

    # The hold is the unwaive's own refusal, in its words (sunna/queue#27).
    assert %{"kind" => "moved_on", "words" => said, "moved" => ^moved} =
             context(ctx, ctx.plan, "#{m}.1")["binding"]["controls"]["unwaive"]

    assert String.starts_with?(said, words <> ": ")

    assert [%{"controls" => %{"unwaive" => %{"kind" => "moved_on", "words" => ^said}}}] =
             Enum.filter(entries(ctx), &(&1["task"] == m))

    # The route refuses the same move, by the same rule.
    assert %{"error" => %{"kind" => "sunna_queue_waiver_moved_on", "meaning" => ^said}} =
             move(ctx, m, "#{m}.1", "unwaive", %{}) |> json_response(422)

    assert %{"binding" => %{"state" => %{"kind" => "waived"}}} = context(ctx, ctx.plan, "#{m}.1")

    # A later review approved and waiting on its merge has moved past it
    # too (sunna#132): held the same, and refused the same.
    pr = "https://github.com/SwaggerAllen/Oneiroi/pull/78"
    Pulls.put(78, %{"number" => 78, "head" => %{"sha" => "eeee3333ffff"}}, [])

    k =
      task!(ctx, [
        [review(ctx, ctx.plan)],
        [review(ctx, pr, %{action: "merge", destination: "staging"})],
        [draft(ctx, ctx.plan)]
      ])

    assert %{"ok" => true} =
             move(ctx, k, "#{k}.1", "decide", %{outcome: "waived"}) |> json_response(200)

    assert %{"ok" => true} =
             move(ctx, k, "#{k}.2", "decide", %{
               outcome: "approved",
               note: "ship",
               pin: "eeee3333ffff"
             })
             |> json_response(200)

    assert %{"kind" => "moved_on", "moved" => moved} =
             context(ctx, ctx.plan, "#{k}.1")["binding"]["controls"]["unwaive"]

    assert moved == ["#{k}.2"]

    assert %{"error" => %{"kind" => "sunna_queue_waiver_moved_on"}} =
             move(ctx, k, "#{k}.1", "unwaive", %{}) |> json_response(422)
  end

  test "sunna/queue#3: a review on a task marked questionable holds every decision and the waiver by name, as the route refuses them; the mark withdrawn, the holds lift",
       ctx do
    n = task!(ctx, [[draft(ctx, ctx.plan)], [review(ctx, ctx.plan)]])
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{}, ctx.lily_actor)
    {:ok, _} = Sunna.queue_action(ctx.h, "mark", %{"task" => n, "question" => "Why?"}, ctx.andrew)
    words = "Questionable — #{ctx.me} asked Why?"

    b = context(ctx, ctx.plan, "#{n}.2")["binding"]
    assert %{"kind" => "marked", "words" => ^words} = b["state"]

    # Each control's hold is its own refusal, in its words (sunna/queue#27).
    for move <- ~w(approve changes declined waive) do
      assert %{"kind" => "marked", "words" => said} = b["controls"][move]
      assert String.starts_with?(said, words <> ": ")
    end

    assert b["controls"]["unwaive"]["kind"] == "not_waived"

    assert [%{"hold" => %{"kind" => "marked", "words" => ^words}}] =
             Enum.filter(entries(ctx), &(&1["task"] == n))

    sha = last(ctx, @plan)

    for body <- [
          %{outcome: "approved", note: "fine", pin: sha},
          %{outcome: "changes", note: "again", return_to: "#{n}.1"},
          %{outcome: "waived"}
        ] do
      assert %{"error" => %{"kind" => "sunna_queue_invalid"}} =
               move(ctx, n, "#{n}.2", "decide", body) |> json_response(422)
    end

    {:ok, _} =
      Sunna.queue_action(ctx.h, "mark_withdraw", %{"task" => n, "reason" => "gone"}, ctx.andrew)

    b = context(ctx, ctx.plan, "#{n}.2")["binding"]
    assert b["state"] == nil
    assert b["controls"]["approve"] == nil
    assert b["controls"]["waive"] == nil
  end

  test "sunna/queue#3: a waived review on a closed task answers no review, so offers no Unwaive, as the route refuses it",
       ctx do
    n = task!(ctx, [[review(ctx, ctx.plan)], [draft(ctx, ctx.plan)]])

    assert %{"ok" => true} =
             move(ctx, n, "#{n}.1", "decide", %{outcome: "waived"}) |> json_response(200)

    :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)

    assert %{"hold" => %{"kind" => "task_closed"}, "controls" => nil} =
             context(ctx, ctx.plan, "#{n}.1")["binding"]

    assert %{"error" => %{"kind" => "sunna_queue_no_such_task"}} =
             move(ctx, n, "#{n}.1", "unwaive", %{}) |> json_response(422)
  end

  test "sunna/queue#3: under her standing waiver a ready review the waiver could not waive still offers Unwaive, as the route takes it",
       ctx do
    n =
      task!(ctx, [
        [review(ctx, ctx.plan, %{action: "send", destination: "out"})],
        [%{name: "Send", type: "send", assignee: ctx.me, artifact: ctx.plan, destination: "out"}]
      ])

    :ok = Sunna.queue_stand_waiver(ctx.h, n, nil, ctx.andrew)
    b = context(ctx, ctx.plan, "#{n}.1")["binding"]
    # Gated, the standing waiver left it for her: not waived, still hers.
    assert b["state"] == nil
    assert b["controls"]["waive"]["kind"] == "gated"
    assert b["controls"]["unwaive"] == nil
    assert %{"ok" => true} = move(ctx, n, "#{n}.1", "unwaive", %{}) |> json_response(200)

    assert context(ctx, ctx.plan, "#{n}.1")["binding"]["controls"]["unwaive"]["kind"] ==
             "not_waived"
  end

  # The class (CLAUDE.md, a fault is fixed as a class): every decision
  # move the read allows the route takes, and every one it holds the route
  # refuses, over a seeded walk of moves on tasks mixing her reviews,
  # drafts, standing waivers and marks. What the read deliberately leaves
  # to the route (a note's citations, owed folded work, an approval at a
  # pin from before an outcome change, a head that moved while she read)
  # is not generated here.
  test "sunna/queue#3: over a seeded walk, each decision move the read allows the route takes, and each it holds the route refuses",
       ctx do
    :rand.seed(:exsss, {197, 8, 2})
    sha = last(ctx, @plan)

    tasks =
      for _ <- 1..8 do
        layers =
          for _ <- 1..Enum.random(3..5),
              do: [Enum.random([review(ctx, ctx.plan), draft(ctx, ctx.plan)])]

        task!(ctx, [[draft(ctx, ctx.plan)] | layers])
      end

    acts = fn n ->
      n |> then(&Sunna.queue_task(ctx.h, &1)) |> Map.fetch!(:layers) |> List.flatten()
    end

    world = fn n ->
      ready = for a <- acts.(n), a.type == "draft", a.view in ~w(ready active), do: a.act_id

      case Enum.random([:finish, :finish, :stand, :mark, :unmark, :none]) do
        :finish when ready != [] ->
          Sunna.queue_finish(ctx.h, n, Enum.random(ready), %{}, ctx.lily_actor)

        :stand ->
          Sunna.queue_stand_waiver(ctx.h, n, nil, ctx.andrew)

        :mark ->
          Sunna.queue_action(ctx.h, "mark", %{"task" => n, "question" => "Why?"}, ctx.andrew)

        :unmark ->
          Sunna.queue_action(ctx.h, "mark_withdraw", %{"task" => n, "reason" => "x"}, ctx.andrew)

        _ ->
          :ok
      end
    end

    body = fn move, a ->
      case move do
        "approve" -> {"decide", %{outcome: "approved", note: "fine", pin: sha}}
        "waive" -> {"decide", %{outcome: "waived"}}
        "unwaive" -> {"unwaive", %{}}
        refusal -> {"decide", %{outcome: refusal, note: "again", return_to: "#{a.task}.1"}}
      end
    end

    checked =
      for _ <- 1..120, reduce: MapSet.new() do
        seen ->
          n = Enum.random(tasks)
          _ = world.(n)

          case for(a <- acts.(n), a.type == "review", do: a) do
            [] ->
              seen

            reviews ->
              a = Enum.random(reviews)
              control = Enum.random(~w(approve changes declined waive unwaive))
              # A review the read answers none for (decided, skipped, its
              # task closed) holds every control with that hold.
              held =
                case context(ctx, ctx.plan, a.act_id)["binding"] do
                  %{"hold" => nil, "controls" => controls} -> controls[control]
                  %{"hold" => hold} -> hold
                end

              {what, b} = body.(control, a)
              res = move(ctx, n, a.act_id, what, b)

              allowed? = held == nil
              taken? = res.status == 200

              # Under her standing waiver only Unwaive is offered (sunna#184):
              # Waive held there is the screen's choice, not a refusal.
              assert allowed? == taken? or held["kind"] == "waived_ahead",
                     "#{a.act_id} #{control}: read #{inspect(held)}, route #{res.status} #{res.resp_body}"

              MapSet.put(seen, {control, held && held["kind"]})
          end
      end

    # The walk reached both sides of every move, and the holds this round
    # added among them.
    kinds = MapSet.new(checked, &elem(&1, 1))
    for c <- ~w(approve waive unwaive), do: assert({c, nil} in checked)
    assert {"changes", nil} in checked or {"declined", nil} in checked
    assert MapSet.subset?(MapSet.new(["marked", "moved_on", "not_waived"]), kinds)
  end

  # ---- sunna/queue#4 ----

  test "sunna/queue#4: the entries: none without a review of hers, one naming its target at its revision, two in order, a slot named, the screen's holds",
       ctx do
    lone = task!(ctx, [[draft(ctx, ctx.plan)]])
    one = task!(ctx, [[review(ctx, ctx.plan)]])
    two = task!(ctx, [[review(ctx, ctx.plan), review(ctx, ctx.other, %{name: "Other"})]])
    slot = task!(ctx, [[review(ctx, "slot:pr")]])
    all = entries(ctx)
    sha = last(ctx, @plan)

    assert Enum.filter(all, &(&1["task"] == lone)) == []

    assert [%{"artifact" => plan, "revision" => ^sha, "readable" => true, "hold" => nil} = e] =
             Enum.filter(all, &(&1["task"] == one))

    assert plan == ctx.plan
    assert e["opens"] == %{"kind" => "document", "url" => nil}

    assert ["#{two}.1", "#{two}.2"] ==
             all |> Enum.filter(&(&1["task"] == two)) |> Enum.map(& &1["act"])

    assert [%{"slot" => "pr", "revision" => nil, "hold" => h, "opens" => %{"kind" => "activity"}}] =
             Enum.filter(all, &(&1["task"] == slot))

    # The hold is the approval's own refusal (sunna/queue#22), in its words.
    assert %{"kind" => "no_artifact", "slot" => "pr", "site" => "sunna_queue_decide_slot"} = h
    assert h["words"] =~ "open slot"

    # The entry's holds are the document screen's for the same activity.
    for e <- all, e["artifact"] && not String.starts_with?(e["artifact"], "slot:") do
      b = context(ctx, e["artifact"], e["act"])["binding"]
      assert b["controls"] == e["controls"]
      assert b["state"] == e["state"]
      assert b["revision"] == e["revision"]
    end
  end

  test "sunna/queue#4: blocked and task-wait holds read in their words on the entry", ctx do
    n = task!(ctx, [[review(ctx, ctx.plan)]])
    :ok = Sunna.queue_block(ctx.h, n, "#{n}.1", "the house is moving", nil, ctx.andrew)

    assert [%{"hold" => %{"kind" => "blocked", "words" => "blocked: the house is moving"}}] =
             Enum.filter(entries(ctx), &(&1["task"] == n))
  end

  test "sunna/queue#3, #4: a review in a task still in triage holds every control by name on the screen and the card, and the route refuses it; accepted, the hold lifts",
       ctx do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "tri#{System.unique_integer([:positive])}",
          title: "t",
          outcome: "read",
          layers: [[review(ctx, ctx.plan)]]
        },
        ctx.andrew
      )

    words = "task ##{n} is in triage: it must be accepted first"

    # The screen's read.
    assert %{"binding" => %{"state" => %{"kind" => "in_triage", "words" => ^words}} = b} =
             context(ctx, ctx.plan, "#{n}.1")

    for move <- ~w(approve changes declined waive),
        do: assert(b["controls"][move]["kind"] == "in_triage")

    # The card's entry, read through the same two modules.
    assert [%{"hold" => %{"kind" => "in_triage", "words" => ^words}}] =
             Enum.filter(entries(ctx), &(&1["task"] == n))

    # The route stays the authority and refuses the same move.
    sha = last(ctx, @plan)
    refused = move(ctx, n, "#{n}.1", "decide", %{outcome: "approved", note: "fine", pin: sha})
    assert refused.status in 400..499

    {:ok, _} = Sunna.queue_triage_accept_standing(ctx.h, n, "accepted for the test")
    assert %{"binding" => %{"state" => nil}} = context(ctx, ctx.plan, "#{n}.1")
    assert [%{"hold" => nil}] = Enum.filter(entries(ctx), &(&1["task"] == n))
  end

  # Non-interference (CLAUDE.md, how a change is tested): what the viewer's
  # card and the document screen say about her own reviews is the same
  # whatever other readers' reviews, triaged tasks or blocked steps the
  # house holds beside them, and each entry is the screen's for its activity.
  test "sunna/queue#3, #4: her entries equal the entries of the world with the others' reviews removed, and each equals the screen's read",
       ctx do
    :rand.seed(:exsss, {17, 197, 9})
    lily = "resident:#{ctx.lily.id}"

    build = fn who, triage? ->
      layers =
        for _ <- 1..Enum.random(1..3),
            do:
              for(
                _ <- 1..Enum.random(1..2),
                do: review(ctx, Enum.random([ctx.plan, ctx.other]), %{assignee: Enum.random(who)})
              )

      attrs = %{
        project: "p",
        slug: "r#{System.unique_integer([:positive])}",
        title: "r",
        outcome: "read",
        layers: layers
      }

      if triage? do
        {:ok, n} = Sunna.queue_open_task(ctx.h, attrs, ctx.andrew)
        n
      else
        {:ok, n} = Fixtures.queue_open_task(ctx.h, attrs, ctx.andrew)

        if Enum.random([true, false]),
          do: Sunna.queue_block(ctx.h, n, "#{n}.1", "held", nil, ctx.andrew)

        n
      end
    end

    mine = for _ <- 1..8, do: build.([ctx.me], Enum.random([true, false, false]))
    view = fn -> ctx |> entries() |> Enum.filter(&(&1["task"] in mine)) end
    before = view.()
    assert before != []

    for _ <- 1..8, do: build.([lily, ctx.me], Enum.random([true, false]))
    new = Enum.filter(entries(ctx), &(&1["task"] in mine))
    assert new == before

    for e <- entries(ctx), e["artifact"] do
      b = context(ctx, e["artifact"], e["act"])["binding"]

      assert {b["controls"], b["state"], b["revision"]} ==
               {e["controls"], e["state"], e["revision"]}
    end

    # A task holding only the others' reviews is in no entry of hers.
    theirs = for _ <- 1..4, do: build.([lily], Enum.random([true, false]))
    assert Enum.filter(entries(ctx), &(&1["task"] in theirs)) == []
  end

  # ---- the pinned reads ----

  test "seshat/household#6: a read at the commit a review pins returns that commit's words after a later commit changed the file, and names it",
       ctx do
    old = last(ctx, @plan)
    {:ok, _} = Seshat.household_edit(ctx.andrew, @plan, %{"content" => "Draft two."})
    new = last(ctx, @plan)
    assert new != old

    at = ctx.conn |> get("/v1/household/read", %{path: @plan, at: old}) |> json_response(200)
    assert at["content"] =~ "Draft one of The plan."
    refute at["content"] =~ "Draft two."
    assert String.starts_with?(old, at["commit"]) or String.starts_with?(at["commit"], old)
    assert at["head"] == new

    now = ctx.conn |> get("/v1/household/read", %{path: @plan}) |> json_response(200)
    assert now["content"] =~ "Draft two."
    assert now["head"] == new

    # An unknown commit is refused by name, never answered at the head.
    assert %{"error" => %{"kind" => kind}} =
             ctx.conn
             |> get("/v1/household/read", %{
               path: @plan,
               at: "0123456789abcdef0123456789abcdef01234567"
             })
             |> json_response(404)

    assert kind == "seshat_commit_unknown"

    # A commit at which the path did not exist, the contract's before it:
    # refused, the shelf holding nothing at that path then.
    founding = last(ctx, "CONTRACT.md")

    assert %{"error" => %{"kind" => "seshat_household_no_such_document"}} =
             ctx.conn
             |> get("/v1/household/read", %{path: @plan, at: founding})
             |> json_response(404)
  end

  test "seshat/library#3: a read at a review's pin returns that commit's words after she changed the file, and names it",
       ctx do
    {:ok, _} = Seshat.write(ctx.lily.id, "design/x.md", "Her first words.", ctx.lily_actor)
    old = Seshat.document_last_changed(ctx.lily.id, "design/x.md")
    {:ok, _} = Seshat.write(ctx.lily.id, "design/x.md", "Her second words.", ctx.lily_actor)
    new = Seshat.document_last_changed(ctx.lily.id, "design/x.md")
    assert old != new

    path = "/v1/residents/#{ctx.lily.id}/library/documents/design/x.md"
    at = ctx.conn |> get(path, %{at: old}) |> json_response(200)
    assert at["content"] == "Her first words."
    assert String.starts_with?(at["commit"], old)
    assert at["head"] == new

    assert %{"content" => "Her second words.", "commit" => ^new, "head" => ^new} =
             ctx.conn |> get(path) |> json_response(200)

    assert %{"error" => %{"kind" => "seshat_commit_unknown"}} =
             ctx.conn |> get(path, %{at: "0123456789abcdef"}) |> json_response(422)

    # A commit at which the path did not exist yet.
    {:ok, _} = Seshat.write(ctx.lily.id, "design/y.md", "Later.", ctx.lily_actor)
    y = "/v1/residents/#{ctx.lily.id}/library/documents/design/y.md"

    assert %{"error" => %{"kind" => "seshat_path_absent_at_commit"}} =
             ctx.conn |> get(y, %{at: old}) |> json_response(422)

    # Her review at the pin answers that pin, readable here: the screen
    # reads the words above at it.
    cite = "#{ctx.lily.slug}:design/x.md"
    n = task!(ctx, [[review(ctx, cite <> "@" <> old)]])

    assert %{"revision" => ^old, "readable" => true} =
             context(ctx, cite, "#{n}.1")["binding"]

    # Unpinned, it answers her head, the commit that last changed it.
    m = task!(ctx, [[review(ctx, cite)]])
    assert %{"revision" => ^new} = context(ctx, cite, "#{m}.1")["binding"]
  end
end
