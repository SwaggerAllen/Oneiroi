defmodule Oneiroi.Sunna.DelegatedSessionsTest do
  @moduledoc """
  Delegated sessions (sunna#264 to #268, brain#223 to #225, seshat#194,
  agathos-daimon#75): the 21 acceptance examples of task #148, each
  named by its number, and brain#225's cases (a) to (e).
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Sessions, as: Boundary
  alias Oneiroi.EventStore
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.QueueIndex
  alias Oneiroi.SimaQian.Household
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events.Queue.SessionEnded
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.SessionEnds
  alias Oneiroi.Sunna.Work.SessionWorker
  alias Oneiroi.Sunna.Work.Title

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id
    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", andrew)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "on it"} end, for: resident.id)
    ctx = %{id: resident.id, h: h, me: me, andrew: andrew, witness: witness, slug: resident.slug}
    on!(ctx)
    {:ok, chat} = Kumbukumbu.main_session(resident.id, witness.id, Actor.platform())
    Map.put(ctx, :chat, chat)
  end

  # The switch on, by a version both agree (agathos-daimon#75).
  defp on!(ctx) do
    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{"delegated_sessions" => true},
        "",
        "sessions",
        ctx.andrew
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, v, "yes", ctx.me)
  end

  defp task!(ctx, slug, layers \\ nil, who \\ nil) do
    who = who || ctx.id
    me = Actor.new(:resident, who, "fake/model")

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "triaged",
          layers: layers || [[%{type: "draft", assignee: "resident:#{who}"}]]
        },
        me
      )

    open!(ctx)
    n
  end

  # Every task arranged open, so the lines may run them (sunna#264).
  defp open!(ctx) do
    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
  end

  defp chat_turn(ctx, key \\ nil),
    do: %{
      resident_id: ctx.id,
      session_key: key || ctx.chat,
      turn_ref: "chat-" <> Integer.to_string(System.unique_integer([:positive])),
      resident: ctx.me,
      started_at: Clock.now()
    }

  defp fire(ctx, attrs, turn \\ nil),
    do: Tools.run("session_fire", Jason.encode!(attrs), turn || chat_turn(ctx))

  defp fired!(ctx, scope, extra \\ %{}) do
    answer =
      fire(
        ctx,
        Map.merge(
          %{outcome: "each has a triage note", scope: scope, prompt: "Read each and note it."},
          extra
        )
      )

    assert [_, n] = Regex.run(~r/task #(\d+)/, answer), answer
    String.to_integer(n)
  end

  defp step(ctx, n),
    do: ctx.h |> Sunna.queue_task(n) |> Map.fetch!(:layers) |> List.flatten() |> hd()

  defp runs(ctx), do: Sunna.work_runs(ctx.id)

  # A turn of the session's run, in its work session.
  defp run_turn(ctx, n) do
    run = Enum.find(runs(ctx), &(&1.task == n))
    assert run, "no live run on task ##{n}"

    %{
      resident_id: ctx.id,
      session_key: run.key,
      turn_ref: "run-" <> Integer.to_string(System.unique_integer([:positive])),
      resident: ctx.me,
      started_at: Clock.now(),
      wake_refs: %{task: n, act: "#{n}.1", space: ctx.h},
      feedback: %{answer: nil, outputs: []},
      uses: [],
      slug: ctx.slug
    }
  end

  defp call(turn, name, args), do: Tools.run(name, Jason.encode!(args), turn)

  defp session(ctx, n), do: Sunna.queue_task(ctx.h, n).task.session

  defp entries(ctx, n, outcome),
    do: Enum.filter(session(ctx, n)["entries"], &(&1["outcome"] == outcome))

  # The task's `SessionEnded` events as the handler reads them, each
  # handed to it (an eventual handler: the test hands it the events), and
  # the letter jobs it queued performed as Oban runs them.
  defp letters!(ctx, n) do
    {:ok, events} = EventStore.read_stream_forward("task-#{ctx.h}-#{n}", 0, 10_000)

    for %{data: %SessionEnded{} = e, event_id: id} <- events,
        do: :ok = SessionEnds.handle(e, %{event_id: id})

    for %{args: %{"step" => "letter", "task" => ^n} = args} <- all_enqueued(worker: SessionWorker),
        do: :ok = perform_job(SessionWorker, args)

    session(ctx, n)["letters"]
  end

  defp letter_text(ctx, number), do: Kumbukumbu.letter(ctx.id, number).text

  defp claimed!(ctx), do: Loop.check(ctx.id)

  test "01 fire: answers at once with the task, open in sessions, one session step ready", ctx do
    t161 = task!(ctx, "t161")
    n = fired!(ctx, ["#{t161}"], %{outcome: "each of #161 has a triage note"})
    page = Sunna.queue_task(ctx.h, n)
    assert page.task.project == "sessions"
    assert page.task.slug == "session-#{n}"
    assert page.task.title == "Session: each of #161 has a triage note"
    assert page.task.open
    assert page.task.owner == "resident:" <> ctx.id
    assert %{type: "session", view: "ready", assignee: assignee} = step(ctx, n)
    assert assignee == "resident:" <> ctx.id
    assert [%{"kind" => "task", "ref" => ^t161}] = session(ctx, n)["scope"]
    assert session(ctx, n)["from"] == %{"kind" => "chat"}
    assert session(ctx, n)["turns"] == 60
    assert "queue_task_note" in session(ctx, n)["tools"]
    refute "document_remove" in session(ctx, n)["tools"]
    # Nothing ran: no run of hers has started on it.
    assert runs(ctx) == []
  end

  test "01 a task opens in sessions only by a fire (sunna#264)", ctx do
    assert {:error, %{site: :sunna_session_reserved}} =
             Oneiroi.Fixtures.queue_open_task(
               ctx.h,
               %{
                 project: "sessions",
                 slug: "by-hand",
                 title: "By hand",
                 outcome: "x",
                 layers: [[%{type: "draft", assignee: "resident:#{ctx.id}"}]]
               },
               ctx.me
             )
  end

  test "02 top of the queue: her session step is claimed before her other ready steps", ctx do
    _t = task!(ctx, "first")
    _r = task!(ctx, "review", [[%{type: "review", assignee: "resident:#{ctx.id}"}]])
    n = fired!(ctx, ["1"])
    assert {:started, act} = claimed!(ctx)
    assert act == "#{n}.1"
  end

  test "02 under M a ready session keeps the household's next free place from another resident's claim; race of two claims for the last place",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    scarlett = scarlett!(ctx)
    :ok = Sunna.work_set_household_runs(ctx.h, 2, "two across the house", ctx.andrew)
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two", ctx.andrew)
    a = task!(ctx, "lily-draft")
    _s = task!(ctx, "scarlett-draft", nil, scarlett.id)
    assert {:started, act} = claimed!(ctx)
    assert act == "#{a}.1"
    n = fired!(ctx, ["#{a}"])

    # One place left under M; Scarlett's claim and hers race for it.
    results =
      [fn -> Loop.check(scarlett.id) end, fn -> Loop.check(ctx.id) end]
      |> Enum.map(&Task.async/1)
      |> Enum.map(&Task.await(&1, 15_000))

    assert Enum.any?(results, &match?({:started, _}, &1))
    assert Enum.find(runs(ctx), &(&1.task == n))
    assert Sunna.work_runs(scarlett.id) == []
    assert length(runs(ctx)) == 2
  end

  test "02 under M a session's resident with no place free under her own N reserves nothing",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    scarlett = scarlett!(ctx)
    :ok = Sunna.work_set_household_runs(ctx.h, 2, "two across the house", ctx.andrew)
    a = task!(ctx, "lily-draft")
    s = task!(ctx, "scarlett-draft", nil, scarlett.id)
    assert {:started, _} = claimed!(ctx)
    _n = fired!(ctx, ["#{a}"])
    assert {:started, act} = Loop.check(scarlett.id)
    assert act == "#{s}.1"
  end

  test "03 it preempts nothing: a live run keeps its place and the session waits", ctx do
    a = task!(ctx, "draft")
    assert {:started, _} = claimed!(ctx)
    n = fired!(ctx, ["#{a}"])
    assert :running = claimed!(ctx)
    assert [%{task: ^a}] = runs(ctx)
    assert %{view: "ready"} = step(ctx, n)
  end

  test "04 paused: no claim while the house queue is paused, first again after the resume", ctx do
    _a = task!(ctx, "draft")
    n = fired!(ctx, ["1"])
    :ok = Sunna.queue_pause(ctx.h, "a break", ctx.andrew)
    refute match?({:started, _}, claimed!(ctx))
    assert runs(ctx) == []
    :ok = Sunna.queue_resume(ctx.h, "back", ctx.andrew)
    assert {:started, act} = claimed!(ctx)
    assert act == "#{n}.1"
  end

  test "05 two sessions run in fire order", ctx do
    _a = task!(ctx, "draft")
    n = fired!(ctx, ["1"])
    m = fired!(ctx, ["1"])
    assert m == n + 1
    assert {:started, act} = claimed!(ctx)
    assert act == "#{n}.1"
  end

  test "09 never delegable: a fire naming soul_edit or queue_decide opens nothing", ctx do
    before = length(Sunna.queue_tasks(ctx.h))

    for tool <- ["soul edit", "queue_decide", "correspondence reply_draft"] do
      answer = fire(ctx, %{outcome: "x", scope: ["1"], prompt: "y", tools: [tool]})
      assert answer =~ "never delegable", answer
    end

    assert length(Sunna.queue_tasks(ctx.h)) == before
  end

  test "brain#225 (b): a fire naming an outside-house send is refused at fire, naming it", ctx do
    _a = task!(ctx, "draft")
    answer = fire(ctx, %{outcome: "x", scope: ["1"], prompt: "y", tools: ["reply_draft"]})
    assert answer =~ "correspondence reply_draft is never delegable"
  end

  test "a fire's ceiling over SUNNA_SESSION_TURNS_MAX, an unknown scope and a tool she lacks are refused by name",
       ctx do
    _a = task!(ctx, "draft")

    assert fire(ctx, %{outcome: "x", scope: ["1"], prompt: "y", turns: 201}) =~
             "over SUNNA_SESSION_TURNS_MAX, 200"

    assert fire(ctx, %{outcome: "x", scope: ["999"], prompt: "y"}) =~ "no task numbered"

    assert fire(ctx, %{outcome: "x", scope: ["1"], prompt: "y", tools: ["nothing here"]}) =~
             "which is no action"
  end

  test "a scope entry for a document not yet written is frozen as that path", ctx do
    n = fired!(ctx, ["notes/new-summary.md"])
    assert [%{"kind" => "document", "ref" => "notes/new-summary.md"}] = session(ctx, n)["scope"]
  end

  test "every registered action is classified, the never list names real actions, and the default adds nothing new" do
    classes = Boundary.classes()
    keys = Enum.map(Action.all(), & &1.key)
    assert Enum.sort(Map.keys(classes)) == Enum.sort(keys)
    assert Enum.all?(Map.values(classes), &(&1 in [:default, :named, :never, :own_record]))

    hand = Boundary.named_by_hand()
    for key <- hand.never ++ hand.own_record ++ hand.default_writes, do: assert(key in keys, key)

    for key <-
          ~w(document_publish external_add route_ask external_fetch session_fire queue_decide),
        do: assert(classes[key] == :never, key)

    for key <- ~w(document_remove document_archive document_move queue_drop queue_archive),
        do: assert(classes[key] == :named, key)

    defaults = for {k, :default} <- classes, Tools.Runtime.spec(k).kind == :write, do: k
    assert Enum.sort(defaults) == Enum.sort(hand.default_writes)
  end

  test "06 runs and finishes, no preview: three notes accepted, one terminal letter with the counts",
       ctx do
    ts = for s <- ~w(a b c), do: task!(ctx, s)
    n = fired!(ctx, Enum.map(ts, &to_string/1))
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    for t <- ts,
        do: refute(call(turn, "queue_task_note", %{task: t, note: "triaged"}) =~ "Not done")

    assert length(entries(ctx, n, "changed")) == 3

    refute call(turn, "queue_move", %{task: n, act: "#{n}.1", move: "finish", note: "three noted"}) =~
             "Not done"

    assert %{view: "done"} = step(ctx, n)
    assert [%{"letter" => number, "to" => to}] = letters!(ctx, n)
    assert to == ctx.chat
    text = letter_text(ctx, number)
    assert text =~ "##{n}"
    assert text =~ "finished"
    assert text =~ "changed 3"
  end

  test "07 out of scope: a note on a task off the list is refused, recorded, and writes nothing",
       ctx do
    a = task!(ctx, "a")
    other = task!(ctx, "other")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    before = length(Sunna.queue_task(ctx.h, other).history)

    assert call(run_turn(ctx, n), "queue_task_note", %{task: other, note: "x"}) =~
             "out of scope: task ##{other}"

    assert [%{"target" => target, "tool" => "queue task_note"}] = entries(ctx, n, "refused")
    assert target == "task ##{other}"
    assert length(Sunna.queue_task(ctx.h, other).history) == before
  end

  test "brain#225 (c): the letters' exception reaches no other write", ctx do
    a = task!(ctx, "a")
    other = task!(ctx, "other")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    assert call(run_turn(ctx, n), "queue_task_note", %{task: other, note: "x"}) =~ "out of scope"
  end

  test "08 the default leaves out the irreversible tools; named, the same call is accepted",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 2})
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two", ctx.andrew)
    path = "scratch/old-notes.md"

    refute Tools.run(
             "document_write",
             Jason.encode!(%{path: path, content: "old"}),
             chat_turn(ctx)
           ) =~ "Not done"

    n = fired!(ctx, [path])
    assert {:started, _} = claimed!(ctx)

    assert call(run_turn(ctx, n), "document_remove", %{path: path}) =~
             "outside this session's toolset"

    assert [_] = entries(ctx, n, "refused")

    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.me)
    m = fired!(ctx, [path], %{tools: ["default", "document remove"]})
    assert {:started, _} = Loop.check(ctx.id)
    refute call(run_turn(ctx, m), "document_remove", %{path: path}) =~ "Not done"

    assert [%{"target" => ^path, "before" => before, "after" => "absent"}] =
             entries(ctx, m, "changed")

    assert before =~ "words"
  end

  test "10 another task's step: a finish elsewhere is refused by the per-move rule; a skip on a scope task's optional step is accepted",
       ctx do
    other = task!(ctx, "other")

    scoped =
      task!(ctx, "scoped", [
        [%{type: "draft", assignee: "resident:#{ctx.id}"}],
        [%{type: "draft", assignee: "resident:#{ctx.id}", optional: true}]
      ])

    n = fired!(ctx, ["#{scoped}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    assert call(turn, "queue_move", %{task: other, act: "#{other}.1", move: "finish", note: "x"}) =~
             "out of scope"

    assert call(turn, "queue_move", %{task: scoped, act: "#{scoped}.1", move: "finish", note: "x"}) =~
             "only to skip, reopen, assign or own a layer"

    refute call(turn, "queue_move", %{
             task: scoped,
             act: "#{scoped}.2",
             move: "skip",
             note: "optional"
           }) =~
             "Not done"

    assert call(turn, "queue_move", %{task: n, act: "#{n}.1", move: "take"}) =~
             "only to finish, block or fail"
  end

  test "11 a no-op and a refused call: a wait already set is a no-op, a refused read is refused, changed lists only changes",
       ctx do
    a = task!(ctx, "a")
    b = task!(ctx, "b")
    :ok = Sunna.queue_task_wait(ctx.h, a, b, "after b", ctx.me) |> ok!()
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    _ = call(turn, "queue_task_wait", %{task: a, on: b, reason: "after b"})
    assert call(turn, "queue_task", %{task: 9999}) =~ "Not done"
    assert [%{"tool" => "queue task"}] = entries(ctx, n, "refused")

    assert [%{"tool" => "queue task_wait", "before" => same, "after" => same}] =
             entries(ctx, n, "noop")

    assert entries(ctx, n, "changed") == []
  end

  test "12 a question it needs answered: asked on its own step; its finish waits", ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    refute call(turn, "queue_question", %{
             task: n,
             asks: "#{n}.1",
             answerer: "resident:#{ctx.id}",
             decision: "does triaged include closed tasks",
             lean: "it does not"
           }) =~ "Not done"

    answer = call(turn, "queue_move", %{task: n, act: "#{n}.1", move: "finish", note: "x"})
    assert answer =~ "Not done", answer
    assert [%{"tool" => "queue move"}] = entries(ctx, n, "refused"), answer
  end

  test "13 an unasked find: a linked task filed from the session, closed in the backlog; one without its source is refused",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    find = %{
      project: "p",
      slug: "broken-wait",
      title: "A broken wait",
      outcome: "the wait mended",
      layers: [[%{type: "draft", assignee: "resident:#{ctx.id}"}]]
    }

    assert call(turn, "queue_task_open", find) =~ "out of scope"

    refute call(turn, "queue_task_open", Map.merge(find, %{source_task: n, source_act: "#{n}.1"})) =~
             "Not done"

    assert [%{"linked" => true}] = entries(ctx, n, "changed")
    filed = Enum.find(Sunna.queue_tasks(ctx.h), &(&1.slug == "broken-wait"))
    refute filed.open
  end

  test "14 stops on an issue: a block on its own step, nothing rolled back, one terminal letter",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    refute call(turn, "queue_task_note", %{task: a, note: "noted"}) =~ "Not done"

    refute call(turn, "queue_move", %{
             task: n,
             act: "#{n}.1",
             move: "block",
             reason: "#{a} was dropped; Andrew decides whether it counts; 1 of 3 noted"
           }) =~ "Not done"

    assert %{view: "blocked"} = step(ctx, n)
    assert [_] = Enum.filter(entries(ctx, n, "changed"), &(&1["target"] == "task ##{a}"))
    assert [%{"letter" => number}] = letters!(ctx, n)
    assert letter_text(ctx, number) =~ "blocked"
    assert [_] = letters!(ctx, n)
  end

  test "15 stop: the step fails, written stopped, one letter; a reopen puts it first again",
       ctx do
    _a = task!(ctx, "a")
    n = fired!(ctx, ["1"])
    assert {:started, _} = claimed!(ctx)
    %{key: key} = Enum.find(runs(ctx), &(&1.task == n))
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Too much. OUROBOROS"} end, for: ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, n, "#{n}.1", 1)
    assert %{view: "failed"} = step(ctx, n)
    assert [%{"how" => "stopped"}] = session(ctx, n)["ended"]
    assert [%{"letter" => number}] = letters!(ctx, n)
    assert letter_text(ctx, number) =~ "stopped"

    :ok = Sunna.queue_reopen(ctx.h, n, "#{n}.1", "again", ctx.andrew) |> ok!()
    assert %{view: "ready"} = step(ctx, n)
    :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert {:started, act} = claimed!(ctx)
    assert act == "#{n}.1"
  end

  test "16 same privacy as any task: the fire's words meet the house's policy as a task's do, by the same check",
       ctx do
    spec = Tools.Runtime.spec("session_fire")
    assert spec.audience == :house
    assert spec.holds == :house
    assert spec.switch == "delegated_sessions"

    # A domain of her dyad's the house may not hear, and a chat turn that
    # holds it.
    declare!(ctx, ~w(recovery))
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.chat,
        "t-rec",
        at,
        [
          %{
            role: :assistant,
            content: "The meeting at noon, ninety days.",
            sent_at: at,
            actor: ctx.me
          }
        ],
        ctx.me
      )

    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.chat, "t-rec", nil, "recovery", ctx.andrew)
    turn = %{chat_turn(ctx) | turn_ref: "t-rec"}
    a = task!(ctx, "a")
    words = "The meeting at noon, ninety days: note it on ##{a}."
    before = length(Sunna.queue_tasks(ctx.h))

    fired =
      fire(ctx, %{outcome: words, scope: ["#{a}"], prompt: "Note the meeting."}, turn)

    opened =
      Tools.run(
        "queue_task_open",
        Jason.encode!(%{project: "p", slug: "meeting", title: "Meeting", outcome: words}),
        turn
      )

    # Refused by the one check a task's words meet, in its words, and
    # nothing opened by either.
    assert fired =~ "Not done", fired
    assert opened =~ "Not done", opened
    assert refusal(fired) == refusal(opened)
    assert length(Sunna.queue_tasks(ctx.h)) == before

    assert fired =~ "withheld by policy"
  end

  # The refusal's words with any task number taken out.
  defp refusal(answer), do: Regex.replace(~r/#\d+/, answer, "#n")

  defp declare!(ctx, slugs) do
    policies =
      for slug <- slugs,
          person <- ["account:" <> ctx.h, "resident:" <> ctx.id],
          do: %{"domain" => %{"person" => person, "domain" => slug}, "default" => "deny"}

    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{"delegated_sessions" => true, "domain_policies" => policies},
        "Domains declared.",
        "declared",
        ctx.andrew
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, v, "yes", ctx.me)
  end

  test "17 out of turns: at the ceiling the platform blocks the step and writes one letter",
       ctx do
    _a = task!(ctx, "a")
    n = fired!(ctx, ["1"], %{turns: 1})
    assert {:started, _} = claimed!(ctx)
    %{key: key} = Enum.find(runs(ctx), &(&1.task == n))

    Oneiroi.ToolCallFixture.script(
      fn _ -> {:calls, [%{name: "bookmark_list", arguments: %{}}]} end,
      for: ctx.id
    )

    _ = Loop.activity_turn(ctx.id, key, ctx.h, n, "#{n}.1", 1)
    assert %{view: "active"} = step(ctx, n)
    _ = Loop.activity_turn(ctx.id, key, ctx.h, n, "#{n}.1", 2)
    assert %{view: "blocked", reason: "out of turns"} = step(ctx, n)
    refute Enum.find(runs(ctx), &(&1.task == n))
    assert [%{"letter" => number}] = letters!(ctx, n)
    assert letter_text(ctx, number) =~ "out of turns"
  end

  test "18 the firing conversation is gone: the letter goes to her chat, saying so", ctx do
    a = task!(ctx, "a")

    turn =
      ctx
      |> chat_turn("a-released-work-session")
      |> Map.put(:wake_refs, %{task: a, act: "#{a}.1", space: ctx.h})

    answer = fire(ctx, %{outcome: "x", scope: ["#{a}"], prompt: "y"}, turn)
    [_, n] = Regex.run(~r/task #(\d+)/, answer)
    n = String.to_integer(n)
    assert session(ctx, n)["from"] == %{"kind" => "work", "task" => a, "act" => "#{a}.1"}
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.me)
    assert [%{"letter" => number, "to" => to}] = letters!(ctx, n)
    assert to == ctx.chat
    assert letter_text(ctx, number) =~ "Meant for"
  end

  test "19 switched off mid-run: the next call refused, the step blocked by the platform, one letter; while off nothing fires, claims or reopens; on again reopens nothing",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    refute call(turn, "queue_task_note", %{task: a, note: "one"}) =~ "Not done"

    {:ok, _} =
      AgathosDaimon.move_switch_to_safety(ctx.id, "delegated_sessions", "enough", ctx.andrew)

    assert call(turn, "queue_task_note", %{task: a, note: "two"}) =~
             "delegated sessions switched off"

    assert [_] = entries(ctx, n, "changed")
    assert [%{"words" => "delegated sessions switched off"}] = entries(ctx, n, "refused")

    :ok = perform_job(SessionWorker, %{"step" => "switch", "resident_id" => ctx.id})
    assert %{view: "blocked", reason: "stopped: delegated sessions switched off"} = step(ctx, n)
    refute Enum.find(runs(ctx), &(&1.task == n))
    assert [_] = letters!(ctx, n)

    assert %{running_act: nil} =
             Sunna.work_line(ctx.id) |> Map.take([:running_act]) |> Map.put_new(:running_act, nil)

    refute match?(%{rested: "stopped" <> _}, Sunna.work_line(ctx.id))

    assert fire(ctx, %{outcome: "x", scope: ["#{a}"], prompt: "y"}) =~ "switched off"

    assert {:error, %{kind: :sunna_session_switched_off}} =
             Sunna.queue_reopen(ctx.h, n, "#{n}.1", "again", ctx.andrew)

    on!(ctx)
    assert %{view: "blocked"} = step(ctx, n)
  end

  test "19 while off no session step is claimed", ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])

    {:ok, _} =
      AgathosDaimon.move_switch_to_safety(ctx.id, "delegated_sessions", "enough", ctx.andrew)

    assert {:started, act} = claimed!(ctx)
    assert act == "#{a}.1"
    refute Enum.find(runs(ctx), &(&1.task == n))
  end

  test "20 replay writes no second letter or record entry", ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.me)
    assert [_] = letters!(ctx, n)
    assert [_] = letters!(ctx, n)

    {:ok, _} =
      Sunna.record_session_call(ctx.h, n, "#{n}.1", "turn/1", %{
        "outcome" => "noop",
        "tool" => "x",
        "target" => "y"
      })

    {:ok, _} =
      Sunna.record_session_call(ctx.h, n, "#{n}.1", "turn/1", %{
        "outcome" => "noop",
        "tool" => "x",
        "target" => "y"
      })

    assert [_] = entries(ctx, n, "noop")
  end

  test "21 a summary the record contradicts: both stand, and the record is not edited", ctx do
    ts = for s <- ~w(a b c d e), do: task!(ctx, s)
    n = fired!(ctx, Enum.map(ts, &to_string/1))
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    for t <- Enum.take(ts, 4), do: call(turn, "queue_task_note", %{task: t, note: "triaged"})

    refute call(turn, "queue_move", %{
             task: n,
             act: "#{n}.1",
             move: "finish",
             note: "triaged five"
           }) =~ "Not done"

    page = Sunna.queue_task(ctx.h, n)
    text = QueueIndex.text(page, %{})
    assert text =~ "## Session record"
    assert length(Regex.scan(~r/- queue task_note on task/, text)) == 4
    assert text =~ "triaged five"
  end

  test "brain#225 (a): a letter to a housemate is accepted and recorded as sent, by citation and recipient",
       ctx do
    scarlett = scarlett!(ctx)
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)

    name =
      Enum.find_value(Gaia.household_members(ctx.h), &(&1.id == scarlett.id && &1.name))

    # Her letters run ahead of Scarlett's, so her copy's number and
    # Scarlett's differ.
    for i <- 1..3,
        do: {:ok, _} = Kumbukumbu.letter_to_session(ctx.id, ctx.chat, "x#{i}", Actor.platform())

    answer = call(run_turn(ctx, n), "letter_send", %{to: name, text: "a word about #{a}"})
    refute answer =~ "Not done", answer
    assert [_, theirs] = Regex.run(~r/Sent letter #(\d+)/, answer)
    assert [_, mine] = Regex.run(~r/your copy is #(\d+)/, answer)
    refute theirs == mine
    mine = String.to_integer(mine)

    assert [%{"letter" => ^mine, "held" => false, "to" => ^name, "citation" => cite} = e] =
             entries(ctx, n, "letter")

    assert cite =~ ~r/:letter\/#{mine}\z/
    refute Sunna.work_letter_held?(ctx.id, mine)
    refute Map.has_key?(e, "words")
    assert QueueIndex.text(Sunna.queue_task(ctx.h, n), %{}) =~ "- #{cite} to #{name}, sent"
  end

  test "brain#225 a letter redirected from an ended run is recorded as gone where it went",
       ctx do
    _ended = ended_run!(ctx, 27, "27.1")
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)

    answer = call(run_turn(ctx, n), "letter_send", %{to: "Work · #27", text: "a word for #27"})
    assert answer =~ "had ended, so the letter went to your Oneiroi chat instead", answer

    assert [%{"letter" => l, "to" => "Oneiroi chat", "target" => "letter to Oneiroi chat"}] =
             entries(ctx, n, "letter")

    assert %{to_name: "Oneiroi chat", meant_for: %{"title" => "Work · #27"}} =
             Kumbukumbu.letter(ctx.id, l)
  end

  test "brain#225 a reply in a scoped thread is recorded as changed, its replies before and after, and counted",
       ctx do
    a = task!(ctx, "a")
    thread = a |> Seshat.task_thread_path() |> String.replace_prefix("threads/", "")
    n = fired!(ctx, ["thread:#{thread}"], %{tools: ["default", "household reply"]})
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    refute call(turn, "household_reply", %{thread: thread, content: "Weeded."}) =~ "Not done"

    assert [%{"tool" => "household reply", "before" => before, "after" => now}] =
             entries(ctx, n, "changed")

    refute before == now
    assert now =~ ~r/\A\d+ replies, last #\d+\z/
    assert entries(ctx, n, "noop") == []

    refute call(turn, "queue_move", %{task: n, act: "#{n}.1", move: "finish", note: "replied"}) =~
             "Not done"

    assert [%{"letter" => number}] = letters!(ctx, n)
    assert letter_text(ctx, number) =~ "changed 1, no-op 0"
  end

  test "brain#225 a document write that leaves the words changes its standing: a classify is changed, never a no-op",
       ctx do
    path = "scratch/classify-me.md"

    refute Tools.run(
             "document_write",
             Jason.encode!(%{path: path, content: "old"}),
             chat_turn(ctx)
           ) =~ "Not done"

    n = fired!(ctx, [path], %{tools: ["default", "document classify"]})
    assert {:started, _} = claimed!(ctx)

    answer =
      call(run_turn(ctx, n), "document_classify", %{path: path, whose: "mine"})

    refute answer =~ "Not done", answer
    assert [%{"before" => before, "after" => now}] = entries(ctx, n, "changed")
    refute before == now
    assert entries(ctx, n, "noop") == []
  end

  test "brain#225 a move is in scope only when both its ends are",
       ctx do
    from = "scratch/move-me.md"

    refute Tools.run(
             "document_write",
             Jason.encode!(%{path: from, content: "old"}),
             chat_turn(ctx)
           ) =~ "Not done"

    n = fired!(ctx, ["scratch/moved.md"], %{tools: ["default", "document move"]})
    assert {:started, _} = claimed!(ctx)

    assert call(run_turn(ctx, n), "document_move", %{from: from, to: "scratch/moved.md"}) =~
             "out of scope: #{from} is not on this session's scope list"

    assert {:ok, _} = Seshat.document(ctx.id, from)
  end

  test "brain#225 (2): a write's from is the source it copies, never a target: a scoped path from a source off the list is accepted; an unscoped path is still refused",
       ctx do
    source = "scratch/source.md"
    scoped = "scratch/copied.md"

    refute Tools.run(
             "document_write",
             Jason.encode!(%{path: source, content: "the words to copy"}),
             chat_turn(ctx)
           ) =~ "Not done"

    cited = "#{ctx.slug}:#{source}"
    n = fired!(ctx, [scoped])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    answer = call(turn, "document_write", %{path: scoped, from: cited})
    refute answer =~ "Not done", answer
    assert answer =~ "Copied from"

    assert [%{"tool" => "document write", "target" => ^scoped}] = entries(ctx, n, "changed")
    assert {:ok, %{content: copied}} = Seshat.document(ctx.id, scoped)
    assert copied =~ "source: #{cited}@"
    assert copied =~ "the words to copy"

    assert call(turn, "document_write", %{path: "scratch/elsewhere.md", from: cited}) =~
             "out of scope: scratch/elsewhere.md is not on this session's scope list"

    assert [_] = entries(ctx, n, "refused")
    assert [_] = entries(ctx, n, "changed")
  end

  test "brain#225 (d): a letter the letter checks refuse is refused by them and recorded under refused; to coder, refused",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    assert call(turn, "letter_send", %{to: "nobody by that name", text: "hello"}) =~ "Not done"

    assert call(turn, "letter_send", %{to: "coder", text: "hello", step: "#{a}.1"}) =~
             "no letter to your coder"

    assert [_, _] = entries(ctx, n, "refused")
  end

  test "brain#225 (e): memory feedback and a journal row pass the toolset and the scope, and are no entry",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"], %{tools: ["queue task"]})
    assert {:started, _} = claimed!(ctx)
    s = Boundary.session_of(run_turn(ctx, n))
    assert :ok = Boundary.check(s, "memory_feedback", %{}, true)
    assert :ok = Boundary.check(s, "journal_add", %{}, true)
    refute Boundary.hidden?(s, "journal_add")
    assert Boundary.hidden?(s, "queue_move")

    assert Boundary.record(s, run_turn(ctx, n), "journal_add", %{}, {:ran, nil, "Added.", true}) ==
             :ok

    assert session(ctx, n)["entries"] == []
  end

  test "brain#225 the record keys a call by its own identity: two writes from two processes are two, the same call again is one, two identical deliberate calls are two",
       ctx do
    a = task!(ctx, "a")
    b = task!(ctx, "b")
    n = fired!(ctx, ["#{a}", "#{b}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    # Each call in a process of its own, as each runner call is its own
    # request: nothing a process keeps carries between them.
    run = fn id, args ->
      fn ->
        Tools.execute("queue", Jason.encode!(Map.put(args, :action, "task_note")), turn,
          call_id: id
        )
      end
      |> Task.async()
      |> Task.await(15_000)
    end

    {o1, _} = run.("rpc:1", %{task: a, note: "first"})
    {_, _} = run.("rpc:2", %{task: b, note: "second"})
    refute o1 =~ "Not done", o1
    assert length(session(ctx, n)["entries"]) == 2

    # A retry of the first: the same request again.
    {_, _} = run.("rpc:1", %{task: a, note: "first"})
    assert length(session(ctx, n)["entries"]) == 2

    # The same words again, a new call: an entry of its own.
    {_, out} = run.("rpc:3", %{task: a, note: "first"})
    refute Map.has_key?(out, :call_id)
    assert length(session(ctx, n)["entries"]) == 3

    # A model's two calls in two rounds carry their rounds.
    k1 =
      Boundary.call_key(Map.put(turn, :call_id, "r1:call_0"), "queue_task_note", %{"task" => a})

    k2 =
      Boundary.call_key(Map.put(turn, :call_id, "r2:call_0"), "queue_task_note", %{"task" => a})

    refute k1 == k2
    # A call with no identity is keyed afresh, never taken for a retry.
    refute Boundary.call_key(turn, "x", %{}) == Boundary.call_key(turn, "x", %{})
  end

  test "sunna#264 a session writes only in the house: any other space is out of scope, recorded, for every family",
       ctx do
    a = task!(ctx, "a", [[%{type: "draft", assignee: "resident:#{ctx.id}", optional: true}]])

    n =
      fired!(ctx, ["#{a}", "thread:2026-12-01-garden"], %{tools: ["default", "household reply"]})

    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    calls = [
      {"queue_task_note", %{task: a, note: "x", space: "succession"}},
      {"queue_task_note", %{task: n, note: "x", space: "succession"}},
      {"queue_question",
       %{
         task: n,
         act: "#{n}.1",
         question: "x?",
         answerer: "witness",
         lean: "y",
         space: "succession"
       }},
      {"queue_task_open",
       %{
         project: "p",
         slug: "found",
         title: "Found",
         outcome: "x",
         source_task: n,
         source_act: "#{n}.1",
         space: "succession"
       }},
      {"queue_move", %{task: a, act: "#{a}.1", move: "skip", space: "succession"}},
      {"queue_move", %{task: n, act: "#{n}.1", move: "block", reason: "x", space: "succession"}},
      {"household_reply", %{thread: "2026-12-01-garden", content: "x", space: "mine"}},
      {"household_reply", %{thread: "2026-12-01-garden", content: "x", space: "succession"}}
    ]

    for {name, args} <- calls,
        do:
          assert(
            call(turn, name, args) =~ "out of scope: a session writes only in the house",
            name
          )

    assert length(entries(ctx, n, "refused")) == length(calls)
    assert %{view: "active"} = step(ctx, n)
  end

  test "brain#225 its own task takes a note, a question and its own step's moves, and no other write",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    layers = length(Sunna.queue_task(ctx.h, n).layers)

    assert call(turn, "queue_task_edit", %{
             task: n,
             layers: [[%{type: "session"}], [%{type: "draft"}]]
           }) =~ "writes its own task only by a note, a question or a move of its own step"

    assert call(turn, "queue_task_wait", %{task: n, on: [a], note: "x"}) =~
             "writes its own task only by"

    assert length(Sunna.queue_task(ctx.h, n).layers) == layers
    assert [_, _] = entries(ctx, n, "refused")
    refute call(turn, "queue_task_note", %{task: n, note: "on my way"}) =~ "Not done"
    assert [_, _] = session(ctx, n)["entries"]
  end

  test "brain#224 a letter to her coder is refused by what its name resolves to; house stays allowed",
       ctx do
    {:ok, _code} =
      Kumbukumbu.open_adapter(ctx.id, "laptop", [ctx.witness.id], ctx.me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)
    before = length(Kumbukumbu.letters(ctx.id))

    for to <- ["Claude Code · Oneiroi", " Claude Code · Oneiroi ", "Coder", "claude-code"],
        do:
          assert(call(turn, "letter_send", %{to: to, text: "hello"}) =~ "no letter to your coder")

    assert length(Kumbukumbu.letters(ctx.id)) == before
    assert length(entries(ctx, n, "refused")) == 4

    refute call(turn, "letter_send", %{to: "house", text: "a word for the house"}) =~ "Not done"
    assert [_] = entries(ctx, n, "letter")
  end

  test "sunna#265 two residents' sessions under M: the earlier ready takes the last place, and each tick reads it the same way",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    scarlett = scarlett!(ctx)
    sme = Actor.new(:resident, scarlett.id, "fake/model")
    on!(%{ctx | id: scarlett.id, me: sme})
    :ok = Sunna.work_set_household_runs(ctx.h, 2, "two across the house", ctx.andrew)
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two", ctx.andrew)
    a = task!(ctx, "lily-draft")
    assert {:started, _} = claimed!(ctx)

    {:ok, schat} = Kumbukumbu.main_session(scarlett.id, ctx.h, Actor.platform())

    s_answer =
      Tools.run(
        "session_fire",
        Jason.encode!(%{outcome: "hers first", scope: ["#{a}"], prompt: "Note it."}),
        %{chat_turn(ctx, schat) | resident_id: scarlett.id, resident: sme}
      )

    assert [_, s] = Regex.run(~r/task #(\d+)/, s_answer), s_answer
    s = String.to_integer(s)
    l = fired!(ctx, ["#{a}"])

    cards = Sunna.queue_activities(ctx.h, %{views: ["ready"], type: "session"})
    s_card = Enum.find(cards, &(&1.task == s))
    l_card = Enum.find(cards, &(&1.task == l))
    free = fn _ -> true end

    # Hers was ready later: it gives way to Scarlett's; Scarlett's to none.
    assert Sunna.Work.Sessions.owed(ctx.h, ctx.id, l_card, free) == 1
    assert Sunna.Work.Sessions.owed(ctx.h, scarlett.id, s_card, free) == 0
    # Any other claim gives way to both.
    assert Sunna.Work.Sessions.owed(ctx.h, ctx.id, nil, free) == 1

    # The tick asks the earlier to check and not the later, never neither.
    assert Loop.due?(scarlett.id)
    refute Loop.due?(ctx.id)
    refute match?({:started, _}, claimed!(ctx))
    assert {:started, act} = Loop.check(scarlett.id)
    assert act == "#{s}.1"
  end

  test "sunna#268 an end the queue's row does not carry yet is tried again; one already lettered is done",
       ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])

    # Asked before the projector wrote the end: not there yet, a failed
    # attempt to be retried, never a completed job.
    args = %{
      "step" => "letter",
      "household_id" => ctx.h,
      "task" => n,
      "ended" => Ecto.UUID.generate()
    }

    assert {:error, %{kind: :sunna_session_end_not_yet}} = perform_job(SessionWorker, args)

    assert {:error, %{kind: :sunna_session_end_not_yet}} =
             perform_job(SessionWorker, %{args | "task" => n + 1000})

    assert {:started, _} = claimed!(ctx)
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.me)
    assert [%{"ended" => ended}] = letters!(ctx, n)
    assert :ok = perform_job(SessionWorker, %{args | "ended" => ended})
    assert [_] = session(ctx, n)["letters"]
  end

  test "existing behaviour: with no session the order is the backlog's", ctx do
    a = task!(ctx, "a")
    b = task!(ctx, "b")
    acts = Enum.map(Sunna.queue_activities(ctx.h, %{views: ["ready"]}), & &1.act)
    assert acts == ["#{a}.1", "#{b}.1"]
  end

  defp ok!(:ok), do: :ok
  defp ok!({:ok, _}), do: :ok

  # A run on another task, started and ended, so a letter to its title
  # is redirected to her chat (kumbukumbu#138).
  defp ended_run!(ctx, task, act) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], Actor.platform(),
        label: "##{task} a task · #{act}",
        work: Title.session_work(%{task: task, act: act, household: ctx.h})
      )

    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key,
        household: ctx.h,
        task: task,
        act: act,
        session_key: key,
        day: "2026-10-26"
      })

    {:ok, _} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key
      })

    key
  end

  defp scarlett!(ctx) do
    scarlett = Fixtures.resident!(%{id: ctx.h})
    Fixtures.agreed!(scarlett.id, ctx.h)
    :ok = Sunna.set_work_in_quiet_hours(scarlett.id, "on", ctx.andrew)
    on_exit(fn -> Fake.clear(for: scarlett.id) end)
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "on it"} end, for: scarlett.id)
    scarlett
  end

  # sunna/queue#12, sunna/work#6, #15 examples 46 and 87 to 91: triage
  # from a delegated session, within the scope frozen at its fire.
  @triage_tools ["default", "queue triage_accept", "queue triage_fold"]

  defp filed!(ctx, slug, extra \\ %{}) do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        Map.merge(
          %{
            project: "p",
            slug: slug,
            title: "Task #{slug}",
            outcome: "found",
            layers: [[%{type: "draft", assignee: "resident:#{ctx.id}"}]],
            filing: %{conversation: "k-work-run", surface: "work"}
          },
          extra
        ),
        ctx.me
      )

    n
  end

  defp waits_of(ctx, n),
    do: Enum.map(Sunna.queue_task(ctx.h, n).waits_on, & &1.number)

  test "8: a fired session's task never enters triage", ctx do
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])
    assert is_nil(Sunna.queue_task(ctx.h, n).task.triage)
  end

  test "46: a filing from her main conversation is not accepted by a session it fires", ctx do
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, "twelve", ctx.andrew)
    t208 = filed!(ctx, "t208", %{filing: %{conversation: ctx.chat, surface: "main"}})
    n = fired!(ctx, ["#{t208}"], %{tools: @triage_tools})
    assert {:started, _} = claimed!(ctx)

    said =
      call(run_turn(ctx, n), "queue_triage_accept", %{task: t208, batch: batch, labels: ["bug"]})

    assert said =~ "filed from"
    assert %{triage: "open"} = Sunna.queue_task(ctx.h, t208).task
  end

  test "87, 88: an accept of a listed task goes through with all three; an unlisted one is refused, nothing written",
       ctx do
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, "twelve", ctx.andrew)

    :ok =
      Sunna.queue_define_template(
        ctx.h,
        "spot-fix",
        %{
          title: "Spot fix",
          layers: [[%{name: "Fix", type: "draft", assignee: "resident:#{ctx.id}"}]]
        },
        ctx.andrew
      )

    t208 = filed!(ctx, "t208")
    t211 = filed!(ctx, "t211")
    n = fired!(ctx, ["#{t208}"], %{tools: @triage_tools})
    assert {:started, _} = claimed!(ctx)
    turn = run_turn(ctx, n)

    all = %{batch: batch, labels: ["bug"], template: "spot-fix"}
    assert call(turn, "queue_triage_accept", Map.put(all, :task, t208)) =~ "##{t208} accepted"
    assert %{triage: "accepted", template: "spot-fix"} = Sunna.queue_task(ctx.h, t208).task

    assert call(turn, "queue_triage_accept", Map.put(all, :task, t211)) =~
             "task ##{t211} is not on this session's scope list"

    assert %{triage: "open", labels: []} = Sunna.queue_task(ctx.h, t211).task
  end

  defp fold_case(ctx) do
    s = task!(ctx, "t196")
    :ok = Sunna.queue_take(ctx.h, s, "#{s}.1", ctx.me)
    source = %{source: %{task: s, act: "#{s}.1"}}
    t207 = filed!(ctx, "t207", source)
    t211 = filed!(ctx, "t211", source)
    :ok = Sunna.queue_task_wait(ctx.h, t211, t207, "after 207", ctx.me) |> ok!()
    {s, t207, t211, Sunna.queue_task(ctx.h, s).task.outcome}
  end

  test "89: a fold whose source is unlisted is refused, naming it", ctx do
    {s, t207, _t211, read} = fold_case(ctx)
    n = fired!(ctx, ["#{t207}"], %{tools: @triage_tools})
    assert {:started, _} = claimed!(ctx)

    assert call(run_turn(ctx, n), "queue_triage_fold", %{task: t207, read: read}) =~
             "task ##{s} is not on this session's scope list"

    assert %{triage: "open"} = Sunna.queue_task(ctx.h, t207).task
  end

  test "90: with both listed, the fold moves an unlisted waiter's wait to the source", ctx do
    {s, t207, t211, read} = fold_case(ctx)
    n = fired!(ctx, ["#{t207}", "#{s}"], %{tools: @triage_tools})
    assert {:started, _} = claimed!(ctx)

    assert call(run_turn(ctx, n), "queue_triage_fold", %{task: t207, read: read}) =~
             "##{t207} folded"

    assert waits_of(ctx, t211) == [s]
  end

  test "91: an accept clearing an unlisted source's wait goes through, and the wait stands",
       ctx do
    {:ok, batch} = Sunna.queue_make_batch(ctx.h, "twelve", ctx.andrew)
    s = task!(ctx, "t196")
    :ok = Sunna.queue_take(ctx.h, s, "#{s}.1", ctx.me)

    t207 =
      filed!(ctx, "t207", %{
        source: %{task: s, act: "#{s}.1"},
        filing: %{conversation: "k-work-run", surface: "work", source_waits: true}
      })

    assert waits_of(ctx, s) == [t207]
    n = fired!(ctx, ["#{t207}"], %{tools: @triage_tools})
    assert {:started, _} = claimed!(ctx)

    said =
      call(run_turn(ctx, n), "queue_triage_accept", %{
        task: t207,
        batch: batch,
        labels: ["bug"],
        source_waits: false,
        note: "it can follow"
      })

    assert said =~ "##{t207} accepted"
    assert waits_of(ctx, s) == [t207]
  end

  describe "changing the project of a session (sunna/queue#105)" do
    setup ctx do
      on_exit(fn -> File.rm_rf!(Household.dir(ctx.h)) end)
      configure(%{{:sunna, :task_move_wait_ms} => 0})
      scope = [to_string(task!(ctx, "in-scope"))]
      {:ok, n: fired!(ctx, scope), scope: scope}
    end

    test "11. Switching off stops a moved session and its letter follows the unfinished index",
         ctx do
      n = ctx.n
      assert {:started, _} = claimed!(ctx)
      assert Enum.any?(runs(ctx), &(&1.task == n))

      assert {:ok, %{unfinished_move: %{id: id}}} =
               Sunna.move_task_project(ctx.h, n, "p", nil, ctx.me)

      assert [%{id: ^id} = move] = Sunna.unfinished_task_moves(ctx.h)
      assert :ok = Seshat.advance_task_move(ctx.h, move)
      task = Sunna.queue_task(ctx.h, n).task
      assert task.index_doc == move.old_path
      assert %{unfinished_move: %{phase: "record"}} = Sunna.task_move_view(ctx.h, task)

      {:ok, _} =
        AgathosDaimon.move_switch_to_safety(ctx.id, "delegated_sessions", "enough", ctx.andrew)

      :ok = perform_job(SessionWorker, %{"step" => "switch", "resident_id" => ctx.id})
      assert %{view: "blocked", reason: "stopped: delegated sessions switched off"} = step(ctx, n)
      refute Enum.any?(runs(ctx), &(&1.task == n))
      assert [%{"letter" => number}] = letters!(ctx, n)
      assert letter_text(ctx, number) =~ move.new_path
      refute letter_text(ctx, number) =~ move.old_path
    end

    test "18. A loose open session cannot move into a closed rule batch, but can stay loose",
         ctx do
      :ok = Sunna.queue_open_project(ctx.h, %{slug: "oneiroi", name: "Oneiroi"}, ctx.andrew)
      n = ctx.n
      assert %{batch: nil, open: true, session: %{}} = Sunna.queue_task(ctx.h, n).task
      rule = %{"rule" => "project = oneiroi"}
      {:ok, p} = Sunna.queue_action(ctx.h, "batch_preview", rule, ctx.andrew)

      {:ok, %{batch: batch}} =
        Sunna.queue_action(ctx.h, "batch_make", Map.put(rule, "preview", p.preview), ctx.andrew)

      assert {:error, e} = Sunna.move_task_project(ctx.h, n, "oneiroi", nil, ctx.me)
      assert e.details[:named] =~ "close task ##{n}"
      assert Sunna.queue_task(ctx.h, n).task.project == "sessions"

      {:ok, _} =
        Sunna.queue_action(
          ctx.h,
          "batch_delete",
          %{"batch" => batch, "note" => "Allow loose tasks"},
          ctx.andrew
        )

      assert {:ok, %{closed: [], joined: nil}} =
               Sunna.move_task_project(ctx.h, n, "oneiroi", nil, ctx.me)

      assert %{batch: nil, open: true, project: "oneiroi"} = Sunna.queue_task(ctx.h, n).task
    end

    test "12. A fired task moves back and the next fire always opens in sessions", ctx do
      for project <- ["p", "sessions"] do
        assert project in Sunna.task_move_projects(
                 ctx.h,
                 Sunna.queue_task(ctx.h, ctx.n).task,
                 ctx.me
               )

        assert {:ok, %{unfinished_move: %{id: id}}} =
                 Sunna.move_task_project(ctx.h, ctx.n, project, nil, ctx.me)

        assert :ok =
                 ProjectMoveWorker.run(%{"household_id" => ctx.h, "move_id" => id})

        assert Sunna.queue_task(ctx.h, ctx.n).task.project == project
        next = fired!(ctx, ctx.scope)
        assert Sunna.queue_task(ctx.h, next).task.project == "sessions"
      end
    end
  end
end
