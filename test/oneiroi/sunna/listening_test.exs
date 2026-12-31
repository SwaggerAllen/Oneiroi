defmodule Oneiroi.Sunna.ListeningTest do
  @moduledoc """
  A step listening for named arrivals, and the answers nobody listens
  for (sunna#216): its 22 examples, each named by its number, example 13
  the regression (an answer to a task session with no run live and a
  blocked step, stranded until the task closed). Each example that names
  a chat notice asserts her chat's delivered letter wake (sunna#62,
  #168), never the letter alone, and the release adds no second notice
  and no second wake.

  The suite's clock is the fake clock's epoch, Mon 2026-10-26 12:00 UTC (a
  run's tool call reads it from its own process), her zone UTC.
  """
  # Its handler is eventual and its jobs are read off the shared queue;
  # the clock is the test process's own.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Clock.Ticks
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Questions.ListenWakes
  alias Oneiroi.Sunna.Questions.ListenWorker
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Store.Queue, as: S
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker
  alias Oneiroi.Sunna.Wakes.TaskWakes
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.WaitingAnswers

  @monday ~U[2026-10-26 12:00:00.000000Z]

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    Fixtures.agreed!(lily.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    :ok = AgathosDaimon.set_timezone(lily.id, "Etc/UTC", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(lily.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: lily.id) end)
    Oneiroi.ToolCallFixture.script(fn _request -> {:ok, "Noted."} end, for: lily.id)
    Clock.Fake.put(@monday)

    {:ok, _code} =
      Kumbukumbu.open_adapter(lily.id, "laptop", [witness.id], Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    me = Actor.new(:resident, lily.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, andrew)

    %{
      id: lily.id,
      h: h,
      me: me,
      andrew: andrew,
      witness: witness,
      chat: chat,
      her: "resident:#{lily.id}",
      cc: "coder:#{lily.id}",
      his: "witness:#{witness.id}"
    }
  end

  # ---- the queue ----

  defp open(ctx, layers) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Task #{System.unique_integer([:positive])}",
          outcome: "done",
          layers: layers
        },
        ctx.me
      )

    # Open in the backlog, so her line may run it beside the others.
    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
    n
  end

  defp step(who, type \\ "draft"), do: %{type: type, assignee: who}

  # A task of hers, a draft and the witness's review after it.
  defp task!(ctx), do: open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

  defp card(ctx, act) do
    Enum.find(Reads.activities(ctx.h, %{}), &(&1.act == act))
  end

  defp listen_row(ctx, act) do
    Scope.platform(fn ->
      Repo.one(
        from(l in S.Listen,
          where: l.household_id == ^ctx.h and l.act_id == ^act,
          order_by: [desc: l.started_at],
          limit: 1
        )
      )
    end)
  end

  defp runs_of(ctx, act),
    do: Map.get(Scope.resident(ctx.id, fn -> Store.work_activity_runs() end), act, 0)

  # ---- her runs ----

  # Her line starts the step's run: its run id and its session's key.
  defp start!(ctx, act) do
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{run_id: run_id, key: key}] = Enum.filter(Sunna.work_runs(ctx.id), &(&1.act == act))
    {run_id, key}
  end

  # One turn of the run in which she makes one queue move, then says so.
  defp turn!(ctx, {run_id, _key}, n, act, move) do
    script!(ctx, [%{name: "queue_move", arguments: Map.merge(%{task: n, act: act}, move)}])
    assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, n, act, 1)
    Oneiroi.ToolCallFixture.script(fn _request -> {:ok, "Noted."} end, for: ctx.id)
  end

  defp script!(ctx, calls) do
    {:ok, agent} = Agent.start_link(fn -> [{:calls, calls}] end)

    Oneiroi.ToolCallFixture.script(
      fn _request ->
        Agent.get_and_update(agent, fn
          [next | rest] -> {next, rest}
          [] -> {{:ok, "Done."}, []}
        end)
      end,
      for: ctx.id
    )
  end

  # She asks research from her session and her run listens for it.
  defp listening!(ctx, n, events_of, hours \\ 24) do
    act = "#{n}.1"
    {run_id, key} = start!(ctx, act)
    {events, extra} = events_of.(key)
    turn!(ctx, {run_id, key}, n, act, %{move: "listen", events: events, hours: hours})
    assert Enum.filter(Sunna.work_runs(ctx.id), &(&1.act == act)) == []
    assert %{view: "listening"} = card(ctx, act)
    Map.merge(%{act: act, key: key}, extra)
  end

  defp research!(ctx, key) do
    {:ok, r} = Seshat.ask_research(ctx.id, key, "When do herons fish?", [], ctx.me)
    {["research #{r}"], %{r: r}}
  end

  # An answer of one of the four kinds, written as its sender writes it.
  defp answer!(ctx, key, kind, number, path \\ nil) do
    {:ok, %{number: n}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        key,
        "The reader, on #{kind} ##{number}: the secret words.",
        Actor.platform(),
        %{answer: %{kind: kind, number: number, path: path}}
      )

    n
  end

  defp landed!(ctx, n),
    do:
      :ok =
        perform_job(ListenWorker, %{"trigger" => "landed", "resident_id" => ctx.id, "number" => n})

  defp deadline!(ctx, listen),
    do:
      :ok =
        perform_job(ListenWorker, %{
          "trigger" => "deadline",
          "household_id" => ctx.h,
          "listen" => listen
        })

  # The jobs of a worker not yet run, each run once and marked so.
  defp run_jobs(worker) do
    for job <- all_enqueued(worker: worker) do
      result = perform_job(worker, job.args)

      Scope.platform(fn ->
        Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id), set: [state: "completed"])
      end)

      {job.args, result}
    end
  end

  # The handler is eventual: what it enqueues is waited for, then run.
  defp delivered!(kind) do
    assert_enqueued([worker: TaskPostWorker, args: %{"kind" => kind}], 5_000)
    run_jobs(TaskPostWorker)
  end

  defp timeout!(listen) do
    args = %{"trigger" => "timeout", "listen" => listen}
    assert_enqueued([worker: ListenWorker, args: args], 5_000)
    for {%{"trigger" => "timeout"} = args, :ok} <- run_jobs(ListenWorker), do: args
  end

  # ---- her chat ----

  defp chat_letters(ctx),
    do: Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.to_session == ctx.chat))

  defp notices(ctx, n), do: Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.notice_of == n))

  # Her chat's letter wake (sunna#62, #168), run by the tick: the wake
  # rows, delivered, that carried letter `n`.
  defp wakes_for(ctx, n),
    do:
      Enum.filter(
        Sunna.wakes([ctx.id], 500),
        &(&1.channel == "letter" and &1.delivered and
            Enum.any?(&1.causes || [], fn c -> c["kind"] == "letter" and c["number"] == n end))
      )

  defp tick!(ctx) do
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
  end

  defp witness_notices(ctx),
    do: Scope.platform(fn -> Repo.all(from(n in S.Notice, where: n.household_id == ^ctx.h)) end)

  # ---- 1 to 5: listen, and the arrival by the one destination ----

  test "example 1: she listens and the run ends, no place held and no run counted; the answer lands and a run of her step starts, counted, its first turn naming it",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    act = l.act
    assert runs_of(ctx, act) == 1

    # Later and uncounted, with what it waits for and until when.
    assert Reads.waiting_now(ctx.h, ctx.her) == []
    assert [later] = Reads.waiting_later(ctx.h, ctx.her)
    assert later.act == act and later.until =~ "research ##{l.r} arrives"
    assert later.until =~ "2026-10-27 12:00 UTC"
    assert %{events: [%{"kind" => "research"}], deadline_at: deadline} = later.listen
    assert DateTime.compare(deadline, ~U[2026-10-27 12:00:00Z]) == :eq

    # Her line has nothing to run while it listens: no run, no place.
    refute match?({:started, _}, Loop.check(ctx.id))
    assert Sunna.work_runs(ctx.id) == []
    assert runs_of(ctx, act) == 1

    # The deadline's job waits at the deadline.
    row = listen_row(ctx, act)

    assert_enqueued(
      [worker: ListenWorker, args: %{"trigger" => "deadline", "listen" => row.listen_id}],
      5_000
    )

    # 19:52: the answer lands.
    Clock.Fake.put(~U[2026-10-26 19:52:00.000000Z])
    letter = answer!(ctx, l.key, "research", l.r, "research/herons")
    landed!(ctx, letter)

    assert %{view: "active", assignee: her} = card(ctx, act)
    assert her == ctx.her
    assert %{cause: "arrival", letter: ^letter} = listen_row(ctx, act)

    assert [{%{"kind" => "arrival"}, :ok}] = delivered!("arrival")
    assert [%{act: ^act, key: key}] = Sunna.work_runs(ctx.id)
    assert key == l.key
    assert runs_of(ctx, act) == 2
    assert WaitingAnswers.paragraph(ctx.id, key) =~ "##{letter}"

    # No notice of it anywhere.
    assert notices(ctx, letter) == []
  end

  test "example 2: a failure wakes too", ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    Clock.Fake.advance(600)

    :ok = Seshat.fail_research(ctx.id, l.r, "the page was gone", Actor.new(:hands, "reader"))
    [failed] = Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.answer["number"] == l.r))
    assert failed.text =~ "failed: the page was gone"
    landed!(ctx, failed.number)

    assert %{cause: "arrival"} = listen_row(ctx, l.act)
    assert [{_, :ok}] = delivered!("arrival")
    assert [%{act: act}] = Sunna.work_runs(ctx.id)
    assert act == l.act
  end

  test "example 3: with her places full the step is active, not ready, no run starts, and the next run of it names the answer",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))

    # Her one place taken by another task's run.
    m = task!(ctx)
    other = "#{m}.1"
    {other_run, _} = start!(ctx, other)

    Clock.Fake.advance(600)
    letter = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, letter)
    assert [{_, :ok}] = delivered!("arrival")

    assert %{view: "active"} = card(ctx, l.act)
    assert [%{act: ^other}] = Sunna.work_runs(ctx.id)
    assert runs_of(ctx, l.act) == 1
    assert notices(ctx, letter) == []

    # The other run ends; her line's next run of the step names it.
    turn!(ctx, {other_run, nil}, m, other, %{move: "finish", note: "done"})
    assert {:started, act} = Loop.check(ctx.id)
    assert act == l.act
    assert [%{key: key}] = Sunna.work_runs(ctx.id)
    assert WaitingAnswers.paragraph(ctx.id, key) =~ "##{letter}"
  end

  test "example 4: under a quiet hold, and again under a care hold, no run and no notice; the run after the hold names it",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))

    # Quiet hours now, work held in them.
    :ok = Sunna.set_quiet_hours(ctx.id, "12:00", "14:00", ctx.andrew)
    Clock.Fake.advance(600)
    letter = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, letter)
    assert [{_, :ok}] = delivered!("arrival")
    assert %{view: "active"} = card(ctx, l.act)
    assert Sunna.work_runs(ctx.id) == []
    assert notices(ctx, letter) == []

    # A care hold: her free time live.
    :ok = Sunna.set_quiet_hours(ctx.id, nil, nil, ctx.andrew)
    pass!(ctx)
    refute match?({:started, _}, Loop.check(ctx.id))
    assert Sunna.work_runs(ctx.id) == []

    # The hold over: the run names it.
    Clock.Fake.advance(3_600)
    assert {:started, act} = Loop.check(ctx.id)
    assert act == l.act
    [%{key: key}] = Sunna.work_runs(ctx.id)
    assert WaitingAnswers.paragraph(ctx.id, key) =~ "##{letter}"
    assert notices(ctx, letter) == []
  end

  test "example 5: with the step's runs spent, no run starts and nothing is counted", ctx do
    configure(%{{:sunna, :work_runs_an_activity} => 1})
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))

    Clock.Fake.advance(600)
    letter = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, letter)
    assert [{_, :ok}] = delivered!("arrival")
    assert %{view: "active"} = card(ctx, l.act)
    assert Sunna.work_runs(ctx.id) == []
    assert runs_of(ctx, l.act) == 1
    assert notices(ctx, letter) == []
  end

  test "example 5: with the day's runs spent, no run starts and nothing is counted", ctx do
    configure(%{{:sunna, :work_runs_a_day} => 1})
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))

    Clock.Fake.advance(600)
    letter = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, letter)
    assert [{_, :ok}] = delivered!("arrival")
    assert %{view: "active"} = card(ctx, l.act)
    assert Sunna.work_runs(ctx.id) == []
    assert runs_of(ctx, l.act) == 1
    assert notices(ctx, letter) == []
  end

  # ---- 6: the deadline ----

  test "example 6: nothing lands by the deadline; the step is blocked with the platform's reason, one timeout notice wakes her chat, nothing to the witness",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    row = listen_row(ctx, l.act)

    Clock.Fake.put(~U[2026-10-27 12:00:00.000000Z])
    deadline!(ctx, row.listen_id)

    assert %{view: "blocked", reason: reason} = card(ctx, l.act)
    assert reason == "listened for research ##{l.r} from Mon 12:00 for 24h; it never came"
    assert %{cause: "deadline"} = listen_row(ctx, l.act)

    before = chat_letters(ctx)
    assert [_one] = timeout!(row.listen_id)
    assert [notice] = chat_letters(ctx) -- before
    assert notice.text =~ "#{l.act}" and notice.text =~ "research ##{l.r}"
    assert notice.text =~ "blocked"

    tick!(ctx)
    assert [_wake] = wakes_for(ctx, notice.number)
    assert witness_notices(ctx) == []

    # The deadline's job again, a retry: nothing more.
    deadline!(ctx, row.listen_id)

    assert run_jobs(ListenWorker) |> Enum.filter(&match?({%{"trigger" => "timeout"}, _}, &1)) ==
             []

    assert [_] = chat_letters(ctx) -- before
    assert %{view: "blocked"} = card(ctx, l.act)
  end

  # ---- 7 and 13 to 16: the fallback ----

  test "example 7: an answer no listen names, her only step there listening for something else, is noticed to her chat as it lands, with the wake",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))

    Clock.Fake.advance(600)
    oracle = answer!(ctx, l.key, "oracle", 4, "oracle/4.md")
    landed!(ctx, oracle)

    assert %{ended_at: nil} = listen_row(ctx, l.act)
    assert [notice] = notices(ctx, oracle)
    assert notice.to_session == ctx.chat
    assert notice.text =~ "task ##{n}" and notice.text =~ "#{l.act} is listening"
    assert notice.text =~ "letter ##{oracle}" and notice.text =~ "oracle/4.md"
    refute notice.text =~ "secret words"
    tick!(ctx)
    assert [_wake] = wakes_for(ctx, notice.number)
  end

  test "example 13, the regression: a blocked step and an open session; the answer is noticed to her chat as it lands, with the wake, and the release writes no second notice and no second wake",
       ctx do
    n = task!(ctx)
    act = "#{n}.1"
    {run_id, key} = start!(ctx, act)
    {:ok, r} = Seshat.ask_research(ctx.id, key, "When do herons fish?", [], ctx.me)
    turn!(ctx, {run_id, key}, n, act, %{move: "block", reason: "waiting on the reader"})
    assert Sunna.work_runs(ctx.id) == []
    assert %{view: "blocked"} = card(ctx, act)

    Clock.Fake.advance(600)
    letter = answer!(ctx, key, "research", r, "research/herons")
    landed!(ctx, letter)

    assert [notice] = notices(ctx, letter)
    assert notice.to_session == ctx.chat
    assert notice.text =~ "task ##{n}"
    assert notice.text =~ "#{act} is blocked"
    assert notice.text =~ "letter ##{letter}" and notice.text =~ "research/herons"
    tick!(ctx)
    assert [_wake] = wakes_for(ctx, notice.number)

    # The task closes: its session released, no second notice, no second wake.
    :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)
    args = %{"step" => "release", "household_id" => ctx.h, "task" => n}
    assert_enqueued([worker: TaskSessionWorker, args: args], 5_000)
    run_jobs(TaskSessionWorker)

    :ok =
      perform_job(Oneiroi.Sunna.Questions.LateAnswerWorker, %{
        "trigger" => "released",
        "resident_id" => ctx.id,
        "key" => key
      })

    assert [^notice] = notices(ctx, letter)
    tick!(ctx)
    assert [_one] = wakes_for(ctx, notice.number)

    assert length(
             Enum.filter(
               Sunna.wakes([ctx.id], 500),
               &(&1.channel == "letter" and &1.delivered)
             )
           ) == 1
  end

  test "example 14: an answer at her task session with her step ready and no run starts a run of it, counted as a post's, with no chat notice",
       ctx do
    b = open(ctx, [[step(ctx.her)], [step(ctx.her)]])
    {run_id, key} = start!(ctx, "#{b}.1")
    turn!(ctx, {run_id, key}, b, "#{b}.1", %{move: "finish", note: "done"})
    assert Sunna.work_runs(ctx.id) == []
    assert %{view: "ready"} = card(ctx, "#{b}.2")
    before = chat_letters(ctx)

    letter = answer!(ctx, key, "oracle", 7)
    landed!(ctx, letter)
    assert [{%{"kind" => "answer"}, :ok}] = delivered!("answer")

    assert [%{act: act, key: ^key}] = Sunna.work_runs(ctx.id)
    assert act == "#{b}.2"
    assert runs_of(ctx, act) == 1
    assert chat_letters(ctx) == before
    assert notices(ctx, letter) == []
  end

  test "example 15: her Claude Code holds the step, handed off, and she nothing actionable; the answer is noticed to her chat with the wake, nothing to the Claude Code",
       ctx do
    b = open(ctx, [[step(ctx.cc, "implement")], [step(ctx.his, "review")]])
    act = "#{b}.1"
    {run_id, key} = start!(ctx, act)
    :ok = Sunna.queue_hand_off(ctx.h, b, act, "go", ctx.me)
    assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, b, act, 1)
    assert Sunna.work_runs(ctx.id) == []

    letter = answer!(ctx, key, "research", 3)
    landed!(ctx, letter)

    assert [notice] = notices(ctx, letter)
    assert notice.to_session == ctx.chat
    assert notice.text =~ "handed to your coder"
    refute_enqueued(worker: TaskPostWorker)
    tick!(ctx)
    assert [_wake] = wakes_for(ctx, notice.number)
    assert Sunna.work_runs(ctx.id) == []
  end

  test "example 16: an answer at a key with a live run starts no run and writes no notice; the next turn names it",
       ctx do
    n = task!(ctx)
    act = "#{n}.1"
    {_run_id, key} = start!(ctx, act)

    letter = answer!(ctx, key, "external", 2)
    landed!(ctx, letter)

    assert [%{act: ^act}] = Sunna.work_runs(ctx.id)
    assert notices(ctx, letter) == []
    refute_enqueued(worker: TaskPostWorker)
    assert WaitingAnswers.paragraph(ctx.id, key) =~ "##{letter}"
  end

  # ---- 8 to 12: what is an arrival, and what is refused ----

  test "example 8: a reply by watermark: a reply in her letter's thread above the watermark wakes the step; one outside the thread, or her own, does not",
       ctx do
    n = task!(ctx)

    l =
      listening!(ctx, n, fn key ->
        {:ok, %{number: mine}} =
          Kumbukumbu.send_letter(
            ctx.id,
            key,
            %{to: "Oneiroi chat", text: "Is the doc due?"},
            ctx.me
          )

        # A later letter: the watermark.
        {:ok, %{number: _w}} =
          Kumbukumbu.send_letter(ctx.id, nil, %{to: "Oneiroi chat", text: "Hello."}, ctx.andrew)

        {["reply #{mine}"], %{mine: mine}}
      end)

    assert [%{"kind" => "reply", "root" => root, "watermark" => mark}] =
             listen_row(ctx, l.act).events

    assert root == l.mine and mark > l.mine
    Clock.Fake.advance(60)

    # Outside the thread, from the same sender: not an arrival.
    {:ok, %{number: outside}} =
      Kumbukumbu.send_letter(ctx.id, nil, %{to: "Oneiroi chat", text: "Unrelated."}, ctx.andrew)

    landed!(ctx, outside)
    assert %{ended_at: nil} = listen_row(ctx, l.act)

    # Her own reply in the thread: not an arrival.
    {:ok, %{number: own}} =
      Kumbukumbu.send_letter(
        ctx.id,
        l.key,
        %{to: "Oneiroi chat", text: "More.", in_reply_to: l.mine},
        ctx.me
      )

    landed!(ctx, own)
    assert %{ended_at: nil} = listen_row(ctx, l.act)

    # His reply in the thread: the arrival.
    {:ok, %{number: reply}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "Oneiroi chat", text: "Due Friday.", in_reply_to: l.mine},
        ctx.andrew
      )

    landed!(ctx, reply)
    assert %{cause: "arrival", letter: ^reply} = listen_row(ctx, l.act)
    assert [{%{"about" => %{"letter" => ^reply}}, :ok}] = delivered!("arrival")
    assert %{view: "active"} = card(ctx, l.act)
  end

  describe "a listen that could never be satisfied is refused, naming why" do
    setup ctx do
      n = task!(ctx)
      act = "#{n}.1"
      :ok = Sunna.queue_take(ctx.h, n, act, ctx.me)
      Map.merge(ctx, %{n: n, act: act})
    end

    test "example 9: research already answered, its letter landed read or unread, is refused naming that letter; the step stays active",
         ctx do
      letter = answer!(ctx, ctx.chat, "research", 12)

      refused =
        listen(ctx, [%{kind: "research", number: 12, request: %{status: "answered"}}])

      assert {:error, %{kind: :sunna_queue_listen_settled}} = refused
      assert named(refused) =~ "letter ##{letter}"

      # Its letter here, its row still open: refused naming the letter.
      refused = listen(ctx, [%{kind: "research", number: 12, request: %{status: "open"}}])
      assert named(refused) == "research #12's answer is already here, letter ##{letter}"
      assert %{view: "active"} = card(ctx, ctx.act)
    end

    test "example 10: an oracle question that failed is refused, naming the failure", ctx do
      refused =
        listen(ctx, [
          %{kind: "oracle", number: 3, request: %{status: "failed", reason: "no sources read"}}
        ])

      assert {:error, %{kind: :sunna_queue_listen_settled}} = refused
      assert named(refused) == "oracle question #3 is already failed: no sources read"
      assert %{view: "active"} = card(ctx, ctx.act)
    end

    test "example 11: an external with no fetch outstanding is refused, saying to ask first; with one asked, its next letter ends the listen and an earlier fetch's does not",
         ctx do
      refused = listen(ctx, [%{kind: "external", number: 5, request: %{status: "fetched"}}])
      assert {:error, %{kind: :sunna_queue_listen_no_fetch, remedy: remedy}} = refused
      assert remedy =~ ~s|source (action: "external_fetch") first|

      # An earlier fetch's letter, sent before the listen.
      key = ctx.chat
      earlier = answer!(ctx, key, "external", 5)
      Clock.Fake.advance(60)
      asked = %{status: "asked", asked_at: Clock.now()}
      assert {:ok, %{id: _}} = listen(ctx, [%{kind: "external", number: 5, request: asked}])
      landed!(ctx, earlier)
      assert %{ended_at: nil} = listen_row(ctx, ctx.act)

      Clock.Fake.advance(60)
      fetched = answer!(ctx, key, "external", 5)
      landed!(ctx, fetched)
      assert %{cause: "arrival", letter: ^fetched} = listen_row(ctx, ctx.act)
    end

    test "example 12: listening for several, the first arrival ends it, and her run may listen again for the rest",
         ctx do
      asked = %{status: "asked"}
      events = for x <- [1, 2, 3], do: %{kind: "external", number: x, request: asked}
      assert {:ok, _} = listen(ctx, events)
      Clock.Fake.advance(60)
      y = answer!(ctx, ctx.chat, "external", 2)
      landed!(ctx, y)
      assert %{cause: "arrival", letter: ^y} = listen_row(ctx, ctx.act)
      assert %{view: "active"} = card(ctx, ctx.act)

      assert {:ok, %{events: again}} = listen(ctx, [Enum.at(events, 0), Enum.at(events, 2)])
      assert Enum.map(again, & &1["number"]) == [1, 3]
      assert %{view: "listening"} = card(ctx, ctx.act)
    end

    test "one refused event refuses the listen whole; a digest, a missing letter, a deadline out of bounds and her Claude Code are refused by name",
         ctx do
      ok = %{kind: "external", number: 1, request: %{status: "asked"}}
      bad = %{kind: "external", number: 2, request: nil}
      assert {:error, %{kind: :sunna_queue_listen_no_request}} = refused = listen(ctx, [ok, bad])
      assert named(refused) == "external source #2"
      assert listen_row(ctx, ctx.act) == nil

      assert {:error, %{kind: :sunna_queue_listen_event}} =
               listen(ctx, [%{kind: "digest", number: 1, request: nil}])

      assert {:error, %{kind: :sunna_queue_listen_no_letter}} =
               listen(ctx, [%{kind: "reply", number: 9_999}])

      assert {:error, %{kind: :sunna_queue_listen_deadline}} = listen(ctx, [ok], 0.5)
      assert {:error, %{kind: :sunna_queue_listen_deadline}} = listen(ctx, [ok], 169)
      assert {:ok, _} = listen(ctx, [ok], 168)
      assert %{view: "listening"} = card(ctx, ctx.act)

      # Already listening: a second listen is refused as the step is not active.
      assert {:error, %{kind: :sunna_queue_listen_not_active}} = listen(ctx, [ok])

      # Her Claude Code, or the witness, never sets her step listening.
      other = task!(ctx)
      :ok = Sunna.queue_take(ctx.h, other, "#{other}.1", ctx.me)

      assert {:error, %{kind: :sunna_queue_listen_not_hers}} =
               Sunna.queue_listen(
                 ctx.h,
                 other,
                 "#{other}.1",
                 %{events: [ok], hours: nil},
                 Actor.new(:hands, ctx.id)
               )

      assert {:error, %{kind: :sunna_queue_listen_not_hers}} =
               Sunna.queue_listen(
                 ctx.h,
                 other,
                 "#{other}.1",
                 %{events: [ok], hours: nil},
                 ctx.andrew
               )
    end
  end

  # ---- 17 to 21: one end a listen ----

  test "example 17: a witness's block or reassignment ends the listen with cause move, its deadline job does nothing, and a later arrival goes by the fallback",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    row = listen_row(ctx, l.act)

    # A reopen applies as it would to an active step: refused, the listen open.
    assert {:error, _} = Sunna.queue_reopen(ctx.h, n, l.act, "again", ctx.andrew)
    assert %{ended_at: nil} = listen_row(ctx, l.act)

    :ok = Sunna.queue_block(ctx.h, n, l.act, "his call", nil, ctx.andrew)
    assert %{cause: "move", ended_at: %DateTime{}} = listen_row(ctx, l.act)
    assert %{view: "blocked", reason: "his call"} = card(ctx, l.act)

    Clock.Fake.put(~U[2026-10-27 13:00:00.000000Z])
    deadline!(ctx, row.listen_id)
    assert %{view: "blocked", reason: "his call"} = card(ctx, l.act)
    assert %{cause: "move"} = listen_row(ctx, l.act)

    letter = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, letter)
    assert [_notice] = notices(ctx, letter)

    # A reassignment carries no listen to the new holder.
    m = task!(ctx)
    lm = listening!(ctx, m, &research!(ctx, &1))
    :ok = Sunna.queue_assign(ctx.h, m, lm.act, ctx.his, "mine now", ctx.andrew)
    assert %{cause: "move"} = listen_row(ctx, lm.act)
    assert %{view: "active", assignee: his} = card(ctx, lm.act)
    assert his == ctx.his
  end

  test "example 18: the task dropped while a step listens ends it with cause close, no block and no timeout notice; the release runs as before",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    row = listen_row(ctx, l.act)
    before = chat_letters(ctx)

    :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)
    assert %{cause: "close"} = listen_row(ctx, l.act)

    args = %{"step" => "release", "household_id" => ctx.h, "task" => n}
    assert_enqueued([worker: TaskSessionWorker, args: args], 5_000)
    run_jobs(TaskSessionWorker)
    assert Sunna.work_session(ctx.id, ctx.h, n) == nil

    Clock.Fake.put(~U[2026-10-27 13:00:00.000000Z])
    deadline!(ctx, row.listen_id)
    assert %{cause: "close"} = listen_row(ctx, l.act)
    refute_enqueued(worker: ListenWorker, args: %{"trigger" => "timeout"})
    assert chat_letters(ctx) == before
  end

  test "example 19: the answer sent a second before the deadline wins even when the deadline's job runs first",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    row = listen_row(ctx, l.act)

    Clock.Fake.put(~U[2026-10-27 11:59:59.000000Z])
    letter = answer!(ctx, l.key, "research", l.r)
    Clock.Fake.put(~U[2026-10-27 12:00:01.000000Z])
    deadline!(ctx, row.listen_id)

    assert %{cause: "arrival", letter: ^letter} = listen_row(ctx, l.act)
    assert %{view: "active"} = card(ctx, l.act)

    # The landing's own job after it: nothing more, no fallback beside it.
    landed!(ctx, letter)
    assert [{%{"kind" => "arrival"}, :ok}] = delivered!("arrival")
    refute_enqueued(worker: TaskPostWorker, args: %{"kind" => "answer"})
    assert notices(ctx, letter) == []
  end

  test "example 19: a letter sent after the deadline is no arrival, and the deadline's job blocks",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    row = listen_row(ctx, l.act)

    Clock.Fake.put(~U[2026-10-27 12:00:01.000000Z])
    late = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, late)
    assert %{ended_at: nil} = listen_row(ctx, l.act)

    deadline!(ctx, row.listen_id)
    assert %{cause: "deadline"} = listen_row(ctx, l.act)
    assert %{view: "blocked"} = card(ctx, l.act)
  end

  test "example 20: past the deadline across a restart, the sweep at boot blocks the step and writes one timeout notice, unless an arrival sent before it is found",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    m = task!(ctx)
    lm = listening!(ctx, m, &research!(ctx, &1))

    # The second's answer, sent before the deadline, never folded.
    Clock.Fake.put(~U[2026-10-27 11:00:00.000000Z])
    sent = answer!(ctx, lm.key, "research", lm.r)

    Clock.Fake.put(~U[2026-10-27 13:00:00.000000Z])
    before = chat_letters(ctx)
    :ok = perform_job(ListenWorker, %{})

    assert %{view: "blocked", reason: "listened for research #" <> _} = card(ctx, l.act)
    assert %{cause: "deadline"} = listen_row(ctx, l.act)
    assert %{cause: "arrival", letter: ^sent} = listen_row(ctx, lm.act)
    assert %{view: "active"} = card(ctx, lm.act)

    assert [_one] = timeout!(listen_row(ctx, l.act).listen_id)
    assert [notice] = chat_letters(ctx) -- before
    tick!(ctx)
    assert [_wake] = wakes_for(ctx, notice.number)

    # The tick's sweep again: nothing more.
    :ok = perform_job(ListenWorker, %{})
    assert [_] = chat_letters(ctx) -- before
  end

  test "example 21: replaying the work and letter streams writes no second run, notice, wake, block or listen end",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    Clock.Fake.advance(600)
    letter = answer!(ctx, l.key, "research", l.r)
    landed!(ctx, letter)
    assert [{_, :ok}] = delivered!("arrival")
    assert [_run] = Sunna.work_runs(ctx.id)
    row = listen_row(ctx, l.act)

    # The events again, and every job again.
    ended = %E.ListenEnded{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.h,
      task: n,
      act: l.act,
      listen: row.listen_id,
      resident: ctx.id,
      cause: "arrival",
      letter: letter
    }

    :ok = ListenWakes.handle(ended, %{})
    landed!(ctx, letter)
    deadline!(ctx, row.listen_id)
    assert run_jobs(TaskPostWorker) == []

    history = for h <- Sunna.queue_task(ctx.h, n).history, h.what == "listen ended", do: h
    assert [_one] = history
    assert [_run] = Sunna.work_runs(ctx.id)
    assert notices(ctx, letter) == []
    assert %{view: "active"} = card(ctx, l.act)
  end

  # ---- 22: other sessions ----

  test "example 22: a listen outside her household's queue is refused, and an answer to a run that is not a house task's keeps sunna#183's rule",
       ctx do
    other_witness = Fixtures.account!()
    andrew2 = Actor.new(:witness, other_witness.id)
    :ok = Sunna.queue_open_project(other_witness.id, %{slug: "w", name: "W"}, andrew2)

    {:ok, w} =
      Oneiroi.Fixtures.queue_open_task(
        other_witness.id,
        %{project: "w", slug: "w1", title: "W", outcome: "x", layers: [[step(ctx.her)]]},
        andrew2
      )

    assert {:error, %{kind: :sunna_queue_listen_not_house}} =
             Sunna.queue_listen(
               other_witness.id,
               w,
               "#{w}.1",
               %{
                 events: [%{kind: "external", number: 1, request: %{status: "asked"}}],
                 hours: nil
               },
               ctx.me
             )

    # A run's own conversation, no task session: the fallback leaves it to
    # sunna#183's triggers.
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], Actor.platform(),
        label: "a workspace run",
        work: %{task: w, act: "#{w}.1", space: other_witness.id, space_name: "W"}
      )

    letter = answer!(ctx, key, "research", 8)
    landed!(ctx, letter)
    assert notices(ctx, letter) == []
    refute_enqueued(worker: TaskPostWorker)
  end

  # ---- a post while it listens (sunna/wakes#5) ----

  test "a session's post outside a round does not wake a listening step's holder; it waits in her task session, waking nothing; a round's turn still reaches her and leaves the listen",
       ctx do
    n = task!(ctx)
    l = listening!(ctx, n, &research!(ctx, &1))
    in_session = Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.to_session == l.key))

    assert {:ok, %{woken: []}} =
             TaskWakes.post(ctx.h, n, %{
               poster: "resident:#{Ecto.UUID.generate()}",
               thread: "threads/work-task-#{n}",
               reply: 4,
               origin: "session"
             })

    assert [{%{"kind" => "listening", "recipient" => her}, :ok}] = run_jobs(TaskPostWorker)
    assert her == ctx.her
    assert Sunna.work_runs(ctx.id) == []

    assert [_post | _] =
             Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.to_session == l.key)) -- in_session

    assert %{view: "listening"} = card(ctx, l.act)

    # A person's post: the round's turn reaches her (sunna/wakes#5), and
    # the listen stands.
    assert {:ok, %{round: round}} =
             TaskWakes.post(ctx.h, n, %{
               poster: ctx.andrew,
               thread: "threads/work-task-#{n}",
               reply: 5,
               origin: "composer"
             })

    assert is_binary(round)

    assert_enqueued(
      worker: Oneiroi.Sunna.Work.TaskTurnWorker,
      args: %{"resident_id" => ctx.id, "kind" => "round"}
    )

    assert %{view: "listening"} = card(ctx, l.act)
  end

  defp listen(ctx, events, hours \\ nil),
    do: Sunna.queue_listen(ctx.h, ctx.n, ctx.act, %{events: events, hours: hours}, ctx.me)

  defp named({:error, %{details: details}}), do: Keyword.get(details, :named)

  # A free-time pass begun now: live for fifteen minutes (sunna#96).
  defp pass!(ctx) do
    now = Clock.now()

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Sunna.Commands.RecordFreeTime{
        actor: Actor.new(:job, "sunna_free_time"),
        at: now,
        id: ctx.id,
        day: Date.to_iso8601(DateTime.to_date(now)),
        slot: Ticks.now_hhmm(now),
        session_key: "pass-#{System.unique_integer([:positive])}"
      })

    :ok
  end
end
