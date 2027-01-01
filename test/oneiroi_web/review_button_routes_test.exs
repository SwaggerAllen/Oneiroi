defmodule OneiroiWeb.ReviewButtonRoutesTest do
  @moduledoc """
  The backlog's review button on the server (task #197): a document read
  for one named review activity answers for it alone, with its revision,
  whether the document screen can display it, what approving authorizes
  and each decision's hold (sunna/queue#3); the viewer's review entries,
  read the same way (sunna/queue#52); and the pinned reads the screen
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
  alias Oneiroi.Sunna.Work.StepRuns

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

  # A step whose work cannot be done twice: its plugin refuses a reopen
  # (sunna/queue#32, #33; the suite's `test.once`).
  defp once(ctx, artifact),
    do: %{
      name: "Once",
      type: "test-once",
      plugin: "test.once@1",
      assignee: "resident:#{ctx.lily.id}",
      artifact: artifact
    }

  defp returns(ctx, citation, act), do: context(ctx, citation, act)["returns"]

  defp target_hold(returns, act),
    do: Enum.find_value(returns["targets"], &(&1["act"] == act && {:hold, &1["hold"]}))

  defp context(ctx, citation, act) do
    body =
      ctx.conn
      |> get("/v1/documents/context", %{citation: citation, review: act})
      |> json_response(200)

    assert_schema(body, "DocumentContext", OneiroiWeb.ApiSpec.spec())
    body
  end

  # The unbound read, as the activity page's Review it opens it.
  defp context(ctx, citation) do
    body =
      ctx.conn
      |> get("/v1/documents/context", %{citation: citation})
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
    # takes a review of a waiting task by hand (sunna/queue#55), and the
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

  test "apsu#101: an address with an @ in its path is pinned at its last @, and has no pin without one",
       ctx do
    pinned = "https://example.com/notes/@lily/today@fed4321"
    n = task!(ctx, [[review(ctx, pinned)]])

    c = context(ctx, pinned, "#{n}.1")

    assert %{
             "revision" => "fed4321",
             "binding" => %{"revision" => "fed4321", "readable" => false}
           } = c

    assert c["binding"]["controls"]["approve"] == nil

    bare = "https://example.com/notes/@lily/today"
    m = task!(ctx, [[review(ctx, bare)]])

    b = context(ctx, bare, "#{m}.1")["binding"]
    assert %{"revision" => nil, "readable" => false} = b

    assert %{"kind" => "no_revision", "words" => "no revision the platform can read"} =
             b["controls"]["approve"]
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

  # ---- a return the route refuses is held (sunna/queue#3, #32) ----

  test "sunna/queue#3, #32: a review after a done step that refuses a reopen holds changes and declined in the route's words, and the route refuses them",
       ctx do
    :ok = Sunna.queue_enable_plugin(ctx.h, "test", %{}, "the suite's", ctx.andrew)

    for throwback <- [nil, :once] do
      extra = if throwback, do: %{throwback: "1.1"}, else: %{}
      n = task!(ctx, [[once(ctx, ctx.plan)], [review(ctx, ctx.plan, extra)]])
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{}, ctx.lily_actor)

      ctl = context(ctx, ctx.plan, "#{n}.2")["binding"]["controls"]
      assert %{"kind" => "return_refused", "words" => words} = ctl["changes"]
      assert ctl["declined"] == ctl["changes"]
      assert words =~ "#{n}.1 cannot be reopened: its work cannot be done twice"
      assert words =~ "block your review with your reason"

      r = returns(ctx, ctx.plan, "#{n}.2")
      assert r["initial"] == nil
      assert {:hold, %{"kind" => "return_refused"}} = target_hold(r, "#{n}.1")

      # The route refuses the same, in the same words, and records nothing.
      body = if throwback, do: %{}, else: %{return_to: "#{n}.1"}

      for outcome <- ~w(changes declined) do
        assert %{
                 "error" => %{
                   "kind" => "sunna_queue_return_refused",
                   "meaning" => said
                 }
               } =
                 move(
                   ctx,
                   n,
                   "#{n}.2",
                   "decide",
                   Map.merge(%{outcome: outcome, note: "no"}, body)
                 )
                 |> json_response(422)

        assert said =~ words
      end

      assert Enum.at(Sunna.queue_task(ctx.h, n).layers, 0) |> hd() |> Map.fetch!(:status) ==
               "done"
    end
  end

  test "sunna/queue#3, #32: a return past a done step that refuses a reopen is held, though its own target could reopen",
       ctx do
    :ok = Sunna.queue_enable_plugin(ctx.h, "test", %{}, "the suite's", ctx.andrew)
    n = task!(ctx, [[draft(ctx, ctx.plan)], [once(ctx, ctx.plan)], [review(ctx, ctx.plan)]])
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{}, ctx.lily_actor)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.2", %{}, ctx.lily_actor)

    ctl = context(ctx, ctx.plan, "#{n}.3")["binding"]["controls"]
    assert %{"kind" => "return_refused", "words" => words} = ctl["changes"]
    # The screen's first choice is the nearest step that is no review.
    assert words =~ "#{n}.2 cannot be reopened"

    r = returns(ctx, ctx.plan, "#{n}.3")
    assert {:hold, %{"words" => past}} = target_hold(r, "#{n}.1")
    assert past =~ "would put #{n}.2 back to waiting"

    assert %{"error" => %{"kind" => "sunna_queue_return_refused"}} =
             move(ctx, n, "#{n}.3", "decide", %{
               outcome: "changes",
               note: "no",
               return_to: "#{n}.1"
             })
             |> json_response(422)
  end

  test "sunna/queue#3, #32: where some returns are taken and some refused, only those taken are offered, the throwback first only when taken",
       ctx do
    :ok = Sunna.queue_enable_plugin(ctx.h, "test", %{}, "the suite's", ctx.andrew)

    n =
      task!(ctx, [
        [once(ctx, ctx.plan)],
        [draft(ctx, ctx.plan)],
        [review(ctx, ctx.plan, %{throwback: "1.1"})]
      ])

    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{}, ctx.lily_actor)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.2", %{}, ctx.lily_actor)

    ctl = context(ctx, ctx.plan, "#{n}.3")["binding"]["controls"]
    assert ctl["changes"] == nil and ctl["declined"] == nil

    r = returns(ctx, ctx.plan, "#{n}.3")
    assert r["initial"] == "#{n}.2"
    assert {:hold, %{"kind" => "return_refused"}} = target_hold(r, "#{n}.1")
    assert {:hold, nil} = target_hold(r, "#{n}.2")

    # The unbound read (no review named) answers the same returns.
    unbound =
      ctx.conn
      |> get("/v1/documents/context", %{citation: ctx.plan})
      |> json_response(200)

    assert unbound["binding"] == nil and unbound["returns"] == r

    # The route: the throwback refused, the taken target taken.
    assert %{"error" => %{"kind" => "sunna_queue_return_refused"}} =
             move(ctx, n, "#{n}.3", "decide", %{outcome: "changes", note: "no"})
             |> json_response(422)

    assert %{"ok" => true} =
             move(ctx, n, "#{n}.3", "decide", %{
               outcome: "changes",
               note: "no",
               return_to: "#{n}.2"
             })
             |> json_response(200)
  end

  test "sunna/queue#3: a review whose plugin names the step it guards reads as authorizing it and unwaivable, by its plugin, never by its type alone",
       ctx do
    :ok = Sunna.queue_enable_plugin(ctx.h, "test", %{}, "the suite's", ctx.andrew)

    n =
      task!(ctx, [
        [draft(ctx, ctx.plan)],
        [
          review(ctx, ctx.plan, %{
            plugin: "test.guard@1",
            destination: "outside",
            action: "send"
          })
        ],
        [
          %{
            name: "Send",
            type: "test-guarded",
            plugin: "test.guarded@1",
            assignee: "resident:#{ctx.lily.id}",
            artifact: ctx.plan
          }
        ]
      ])

    # The screen's read and the card's entry both.
    binding = context(ctx, ctx.plan, "#{n}.2")["binding"]
    entry = Enum.find(entries(ctx), &(&1["act"] == "#{n}.2"))

    for read <- [binding, entry] do
      assert %{"kind" => "gated", "gated" => [%{"act" => gated}]} = read["authorizes"]
      assert gated == "#{n}.3"
      assert %{"kind" => "gated", "gated" => [^gated]} = read["controls"]["waive"]
    end

    # The route refuses the waiver the read holds.
    assert %{"error" => _} =
             move(ctx, n, "#{n}.2", "decide", %{outcome: "waived"}) |> json_response(422)
  end

  test "sunna/queue#3, #32, #35: a step skipped for having nothing to do holds a return to it, and refuses its reopen, saying why",
       ctx do
    :ok = Sunna.queue_enable_plugin(ctx.h, "test.runs", %{}, "the suite's", ctx.andrew)

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "[nothing]",
          outcome: "read",
          layers: [
            [
              %{
                name: "Pass",
                type: "test-run",
                assignee: "resident:#{ctx.lily.id}",
                artifact: ctx.plan
              }
            ],
            [review(ctx, ctx.plan)]
          ]
        },
        ctx.andrew
      )

    :ok = StepRuns.advance(ctx.h, n)
    [pass, _] = List.flatten(Sunna.queue_task(ctx.h, n).layers)
    assert pass.status == "skipped" and pass.nothing_to_do == "the test says so"

    ctl = context(ctx, ctx.plan, "#{n}.2")["binding"]["controls"]
    assert %{"kind" => "return_refused", "words" => words} = ctl["changes"]
    assert words =~ "it was skipped because it had nothing to do (the test says so)"

    assert %{"error" => %{"kind" => "sunna_queue_return_refused"}} =
             move(ctx, n, "#{n}.2", "decide", %{
               outcome: "changes",
               note: "no",
               return_to: "#{n}.1"
             })
             |> json_response(422)

    assert %{
             "error" => %{"kind" => "sunna_queue_reopen_refused", "meaning" => said}
           } =
             move(ctx, n, "#{n}.1", "reopen", %{note: "again"}) |> json_response(422)

    assert said =~ "nothing to do"

    # The task page says so on its row, by the reopen's own rule, so it
    # offers no Reopen the route refuses (sunna/queue#33).
    page = ctx.conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())
    [[row], [review_row]] = page["layers"]

    assert row["reopen_refused"] ==
             "it was skipped because it had nothing to do (the test says so)"

    assert review_row["reopen_refused"] == nil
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
    words = "Questionable — Andrew asked Why?"

    b = context(ctx, ctx.plan, "#{n}.2")["binding"]
    assert %{"kind" => "marked", "words" => ^words} = b["state"]

    # Each control's hold is its own refusal, in its words (sunna/queue#44).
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
    checked =
      walk!(ctx,
        seed: {197, 8, 2},
        tasks: 8,
        first: fn -> draft(ctx, ctx.plan) end,
        steps: [review(ctx, ctx.plan), draft(ctx, ctx.plan)],
        controls: ~w(approve changes declined waive unwaive),
        moves: 120,
        to: :first
      )

    # The walk reached both sides of every move, and the holds this round
    # added among them.
    kinds = MapSet.new(checked, &elem(&1, 1))
    for c <- ~w(approve waive unwaive), do: assert({c, nil} in checked)
    assert {"changes", nil} in checked or {"declined", nil} in checked
    assert MapSet.subset?(MapSet.new(["marked", "moved_on", "not_waived"]), kinds)
  end

  # The same walk over tasks holding a step whose plugin refuses a reopen
  # (sunna/queue#32), each refusal naming an earlier activity at random:
  # the read holds a return the route refuses, and offers one it takes.
  test "sunna/queue#3, #32: over a seeded walk of tasks holding a step that refuses a reopen, each return the read allows the route takes, and each it holds the route refuses",
       ctx do
    :ok = Sunna.queue_enable_plugin(ctx.h, "test", %{}, "the suite's", ctx.andrew)

    checked =
      walk!(ctx,
        seed: {150, 8, 3},
        tasks: 10,
        first: fn -> Enum.random([draft(ctx, ctx.plan), once(ctx, ctx.plan)]) end,
        steps: [review(ctx, ctx.plan), draft(ctx, ctx.plan), once(ctx, ctx.plan)],
        # Refusals weighted, so a refusal meets a step that refuses a reopen.
        controls: ~w(approve changes declined changes declined waive unwaive),
        moves: 200,
        to: :random
      )

    assert {"changes", nil} in checked or {"declined", nil} in checked
    assert {"changes", "return_refused"} in checked or {"declined", "return_refused"} in checked
  end

  defp walk!(ctx, o) do
    :rand.seed(:exsss, o[:seed])
    sha = last(ctx, @plan)

    tasks =
      for _ <- 1..o[:tasks] do
        layers = for _ <- 1..Enum.random(3..5), do: [Enum.random(o[:steps])]
        task!(ctx, [[o[:first].()] | layers])
      end

    Enum.reduce(1..o[:moves], MapSet.new(), fn _, seen -> walk_move(ctx, o, sha, tasks, seen) end)
  end

  defp walk_move(ctx, o, sha, tasks, seen) do
    n = Enum.random(tasks)
    _ = walk_world(ctx, n)

    case for(a <- walk_acts(ctx, n), a.type == "review", do: a) do
      [] -> seen
      reviews -> walk_check(ctx, o, sha, n, Enum.random(reviews), seen)
    end
  end

  defp walk_acts(ctx, n),
    do: n |> then(&Sunna.queue_task(ctx.h, &1)) |> Map.fetch!(:layers) |> List.flatten()

  defp walk_world(ctx, n) do
    ready =
      for a <- walk_acts(ctx, n),
          a.type in ~w(draft test-once),
          a.view in ~w(ready active),
          do: a.act_id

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

  defp walk_check(ctx, o, sha, n, a, seen) do
    control = Enum.random(o[:controls])
    read = context(ctx, ctx.plan, a.act_id)
    earlier = for x <- walk_acts(ctx, n), x.layer < a.layer, do: x.act_id
    to = if o[:to] == :random and earlier != [], do: Enum.random(earlier), else: "#{n}.1"
    held = walk_held(read, control, to)
    {what, b} = walk_body(control, to, sha)
    res = move(ctx, n, a.act_id, what, b)

    allowed? = held == nil
    taken? = res.status == 200

    # Under her standing waiver only Unwaive is offered (sunna#184):
    # Waive held there is the screen's choice, not a refusal.
    assert allowed? == taken? or held["kind"] == "waived_ahead",
           "#{a.act_id} #{control}: read #{inspect(held)}, route #{res.status} #{res.resp_body}"

    MapSet.put(seen, {control, held && held["kind"]})
  end

  # A review the read answers none for (decided, skipped, its task
  # closed) holds every control with that hold; a refusal is held by its
  # control, or by the hold on a return to the activity it names
  # (sunna/queue#32).
  defp walk_held(%{"binding" => %{"hold" => nil, "controls" => controls}} = read, control, to) do
    controls[control] ||
      if(control in ~w(changes declined), do: to_hold(read["returns"], to))
  end

  defp walk_held(%{"binding" => %{"hold" => hold}}, _control, _to), do: hold

  defp walk_body("approve", _to, sha),
    do: {"decide", %{outcome: "approved", note: "fine", pin: sha}}

  defp walk_body("waive", _to, _sha), do: {"decide", %{outcome: "waived"}}
  defp walk_body("unwaive", _to, _sha), do: {"unwaive", %{}}

  defp walk_body(refusal, to, _sha),
    do: {"decide", %{outcome: refusal, note: "again", return_to: to}}

  # A return's hold on the target named, nil when the route would take it.
  defp to_hold(nil, _to), do: nil

  defp to_hold(returns, to),
    do: Enum.find_value(returns["targets"], &(&1["act"] == to && &1["hold"]))

  # ---- sunna/queue#52 ----

  test "sunna/queue#52: the entries: none without a review of hers, one naming its target at its revision, two in order, a slot named, the screen's holds",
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

  test "sunna/queue#52: blocked and task-wait holds read in their words on the entry", ctx do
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

  # ---- sunna/queue#52 ----

  # The flag the card's one Review button reads: hers to submit now.
  defp flagged(ctx, n),
    do: for(e <- entries(ctx), e["task"] == n, do: {e["act"], e["submittable"]})

  defp approve(ctx, n, act, sha),
    do: move(ctx, n, act, "decide", %{outcome: "approved", note: "fine", pin: sha}).status

  test "sunna/queue#52: only a review hers to submit now is flagged; held, waiting, question-held and waived ones are not, an external page or pull request at a pin is, and two ready ones are both, in layer order",
       ctx do
    sha = last(ctx, @plan)
    ready = task!(ctx, [[review(ctx, ctx.plan)]])
    blocked = task!(ctx, [[review(ctx, ctx.plan)]])

    :ok =
      Sunna.queue_block(ctx.h, blocked, "#{blocked}.1", "the house is moving", nil, ctx.andrew)

    later = task!(ctx, [[draft(ctx, ctx.plan)], [review(ctx, ctx.plan)]])
    asked = task!(ctx, [[review(ctx, ctx.plan)]])

    {:ok, _q} =
      Service.add_question(
        ctx.h,
        asked,
        %{asks: "#{asked}.1", answerer: ctx.me, decision: "Which wording?", lean: "The first."},
        ctx.andrew
      )

    waived = task!(ctx, [[review(ctx, ctx.plan)], [draft(ctx, ctx.plan)]])
    assert move(ctx, waived, "#{waived}.1", "decide", %{outcome: "waived"}).status == 200
    external = task!(ctx, [[review(ctx, "https://example.com/essay@abc1234")]])
    unpinned = task!(ctx, [[review(ctx, "https://example.com/unpinned")]])
    pr = "https://github.com/someone/else/pull/5@def5678"
    pull = task!(ctx, [[review(ctx, pr)]])
    # A house document and one of hers with no words at the pin: their
    # words are what is approved, and the screen cannot show them.
    gone_house = String.replace(ctx.plan, @plan, "human/andrew/missing.md") <> "@" <> sha
    gone_hers = "#{ctx.lily.slug}:design/missing.md@#{sha}"
    gone = task!(ctx, [[review(ctx, gone_house), review(ctx, gone_hers, %{name: "Hers"})]])
    two = task!(ctx, [[review(ctx, ctx.plan), review(ctx, ctx.other, %{name: "Other"})]])

    assert flagged(ctx, ready) == [{"#{ready}.1", true}]
    assert flagged(ctx, blocked) == [{"#{blocked}.1", false}]
    assert flagged(ctx, later) == [{"#{later}.2", false}]
    assert flagged(ctx, asked) == [{"#{asked}.1", false}]
    assert flagged(ctx, waived) == [{"#{waived}.1", false}]
    # Read only on its own page, its approval held by nothing: flagged,
    # and taken where its activity page's Review it opens it.
    assert flagged(ctx, external) == [{"#{external}.1", true}]
    assert flagged(ctx, pull) == [{"#{pull}.1", true}]
    # With no revision the platform can read, its approval is held.
    assert flagged(ctx, unpinned) == [{"#{unpinned}.1", false}]

    for e <- entries(ctx), e["task"] == gone do
      assert e["readable"] == false and e["controls"]["approve"] == nil, inspect(e)
    end

    assert flagged(ctx, gone) == [{"#{gone}.1", false}, {"#{gone}.2", false}]
    assert flagged(ctx, two) == [{"#{two}.1", true}, {"#{two}.2", true}]

    # A flagged entry is readable on the document screen bound to it, or
    # read only on its own page, where the screen bound to it (the
    # activity page's Review it, sunna/queue#52) answers this review at its
    # revision and says it is read on its own page.
    for e <- entries(ctx), e["submittable"] do
      if e["readable"] do
        assert e["opens"] == %{"kind" => "document", "url" => nil}
        assert e["own_page"] == false
      else
        assert e["own_page"] == true
        c = context(ctx, e["artifact"], e["act"])
        assert c["review"]["act"] == e["act"]
        assert c["revision"] == e["revision"]
        assert %{"own_page" => true, "readable" => false, "hold" => nil} = c["binding"]
      end
    end

    # A house or member document unreadable at its revision is no own page.
    for e <- entries(ctx), e["task"] == gone, do: assert(e["own_page"] == false)

    # The route agrees: each readable review flagged is approved, each not refused.
    assert approve(ctx, blocked, "#{blocked}.1", sha) in 400..499
    assert approve(ctx, later, "#{later}.2", sha) in 400..499
    assert approve(ctx, asked, "#{asked}.1", sha) in 400..499
    assert approve(ctx, ready, "#{ready}.1", sha) == 200
    assert approve(ctx, external, "#{external}.1", "abc1234") == 200
    assert approve(ctx, pull, "#{pull}.1", "def5678") == 200
    # Approved, it has left her: no entry, so no button.
    assert flagged(ctx, ready) == []
  end

  # The class: over a seeded walk of moves, every entry the server flags
  # as hers to submit now is one the decide route approves, and every
  # readable one it leaves unflagged the route refuses.
  test "sunna/queue#52: over a seeded walk, an entry is flagged hers to submit now exactly when the decide route takes its approval",
       ctx do
    :rand.seed(:exsss, {44, 12, 29})
    sha = last(ctx, @plan)
    # A house document and an external page read only on its own page.
    steps = [
      review(ctx, ctx.plan),
      review(ctx, "https://example.com/walk@abc1234"),
      draft(ctx, ctx.plan)
    ]

    tasks =
      for _ <- 1..8 do
        layers = for _ <- 1..Enum.random(2..4), do: [Enum.random(steps)]
        task!(ctx, [[draft(ctx, ctx.plan)] | layers])
      end

    seen =
      Enum.reduce(1..100, MapSet.new(), fn _, seen ->
        n = Enum.random(tasks)
        _ = walk_world(ctx, n)

        case Enum.filter(entries(ctx), &(&1["task"] == n)) do
          [] ->
            seen

          es ->
            e = Enum.random(es)
            status = approve(ctx, n, e["act"], e["revision"] || sha)

            assert e["submittable"] == (status == 200),
                   "#{e["act"]}: flagged #{e["submittable"]}, hold #{inspect(e["hold"])}, route #{status}"

            MapSet.put(seen, e["submittable"])
        end
      end)

    # Both sides were reached.
    assert seen == MapSet.new([true, false])
  end

  test "sunna/queue#52: two of her reviews of one pull request, and of one external page, each answer their own bound read, read on its own page, and deciding one leaves the other",
       ctx do
    for artifact <- [
          "https://github.com/someone/else/pull/7@def5678",
          "https://example.com/two@abc1234"
        ] do
      pin = artifact |> String.split("@") |> List.last()
      n = task!(ctx, [[review(ctx, artifact), review(ctx, artifact, %{name: "Again"})]])
      [a1, a2] = ["#{n}.1", "#{n}.2"]

      for a <- [a1, a2] do
        assert %{
                 "review" => %{"act" => ^a},
                 "revision" => ^pin,
                 "binding" => %{
                   "activity" => ^a,
                   "own_page" => true,
                   "readable" => false,
                   "hold" => nil,
                   "controls" => %{"approve" => nil}
                 }
               } = context(ctx, artifact, a)
      end

      # The unbound read answers the first alone: what Review it used to open for both.
      assert %{"review" => %{"act" => ^a1}, "binding" => nil} = context(ctx, artifact)

      assert approve(ctx, n, a2, pin) == 200
      assert %{"binding" => %{"hold" => %{"kind" => "decided"}}} = context(ctx, artifact, a2)

      assert %{
               "review" => %{"act" => ^a1},
               "binding" => %{"hold" => nil, "controls" => %{"approve" => nil}}
             } =
               context(ctx, artifact, a1)

      assert [%{"act" => ^a1, "submittable" => true}] =
               Enum.filter(entries(ctx), &(&1["task"] == n))
    end
  end

  test "sunna/queue#52: a house document's bound read is no own page", ctx do
    n = task!(ctx, [[review(ctx, ctx.plan)]])

    assert %{"binding" => %{"own_page" => false, "readable" => true}} =
             context(ctx, ctx.plan, "#{n}.1")

    # A read naming no review of hers here says no own page either.
    assert %{"binding" => %{"own_page" => false, "hold" => %{"kind" => _}}} =
             context(ctx, ctx.plan, "#{n}.9")
  end

  # The class: over generated artifacts each under several of her reviews,
  # every bound read answers its own activity, and approving one at its
  # bound revision leaves each other one answering itself, undecided.
  test "sunna/queue#52: over artifacts with several reviews each, each bound read answers its own review, and approving one leaves the others open",
       ctx do
    :rand.seed(:exsss, {52, 12, 30})

    kinds = [
      {ctx.plan, false},
      {"https://github.com/someone/else/pull/9@def5678", true},
      {"github/someone/else:pr/11@abc1234", true},
      {"https://example.com/walk?draft=2@fed4321", true}
    ]

    seen =
      for round <- 1..8, reduce: MapSet.new() do
        seen ->
          {artifact, own} = Enum.at(kinds, rem(round, length(kinds)))
          count = Enum.random(2..4)
          n = task!(ctx, [for(i <- 1..count, do: review(ctx, artifact, %{name: "R#{i}"}))])
          acts = for i <- 1..count, do: "#{n}.#{i}"

          revisions =
            Map.new(acts, fn a ->
              assert %{
                       "review" => %{"act" => ^a},
                       "binding" => %{"activity" => ^a, "hold" => nil, "own_page" => ^own} = b
                     } =
                       context(ctx, artifact, a)

              {a, b["revision"]}
            end)

          chosen = Enum.random(acts)
          assert approve(ctx, n, chosen, revisions[chosen]) == 200

          for a <- acts, a != chosen do
            assert %{
                     "review" => %{"act" => ^a},
                     "binding" => %{"hold" => nil, "controls" => %{"approve" => nil}}
                   } =
                     context(ctx, artifact, a),
                   "#{artifact}: #{a} after approving #{chosen}"
          end

          MapSet.put(seen, own)
      end

    assert seen == MapSet.new([true, false])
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
