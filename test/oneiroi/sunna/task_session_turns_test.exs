defmodule Oneiroi.Sunna.TaskSessionTurnsTest do
  @moduledoc """
  A resident's task session's turns (task #257, part B): one assignment a
  wake (sunna/wakes#6), the state and the since-you-last-ran summary at
  the head of every turn (sunna/work#4), a round's or a mention's turn
  held as work is held (sunna/work#5), and the rule that talk decides
  nothing in every prompt a task session reads (sunna/questions#4). Each
  acceptance example is named by its number in task #257's decisions.

  The wake port is the test's (`Port`): each wake is told to the test
  with its note and recall, and its turn's end recorded on the session as
  a captured turn records it (`SessionTurns.ended/3`). Pins are the
  port's too, set by the test as a document's head would move.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Wakes.TaskRounds
  alias Oneiroi.Sunna.Work.Brief
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.SessionTurns
  alias Oneiroi.Sunna.Work.TaskTurns

  defmodule Port do
    @moduledoc false
    # The wake port as a session meets it, in the test's own process.
    def wake(resident_id, key, note, purpose), do: wake_for(resident_id, key, note, purpose, [])

    def wake_for(resident_id, key, note, purpose, opts) do
      send(self(), {:woke, key, purpose, note, opts[:recall]})
      _ = SessionTurns.ended(resident_id, key, Clock.now())

      if purpose == :work and Process.get(:carry, false),
        do: {:ok, %{rounds_spent: true}},
        else: {:ok, %{}}
    end

    # A document's head, as the test moves it.
    def task_artifact_head(household_id, citation),
      do: :persistent_term.get({__MODULE__, household_id, citation}, nil)

    def task_posts_since(household_id, _task, _since),
      do: :persistent_term.get({__MODULE__, household_id, :posts}, [])

    def task_posted_since?(household_id, thread, member, _since),
      do: :persistent_term.get({__MODULE__, household_id, thread, member}, false)
  end

  defmodule Outlasted do
    @moduledoc false
    # A wake that outlasts the wait (brain#97): her turn runs on in the
    # session, its answer handed to `late` when it ends (brain#166).
    alias Oneiroi.Brain.Error

    def wake(resident_id, key, note, purpose), do: wake_for(resident_id, key, note, purpose, [])

    def wake_for(_resident_id, _key, _note, _purpose, opts) do
      send(self(), {:late, opts[:late]})
      {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
    end

    defdelegate task_artifact_head(household_id, citation), to: Port
    defdelegate task_posts_since(household_id, task, since), to: Port
    defdelegate task_posted_since?(household_id, thread, member, since), to: Port
  end

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    wren = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)

    for r <- [lily, wren] do
      Fixtures.agreed!(r.id, witness.id)
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
      on_exit(fn -> File.rm_rf!(dir) end)
      :ok = Sunna.set_work_in_quiet_hours(r.id, "on", andrew)
    end

    h = witness.id
    me = Actor.new(:resident, lily.id, "fake/model")
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    configure(%{{:sunna, :wake} => Port, {:sunna, :work_runs_a_day} => 1000})
    at!("10:00")

    %{
      h: h,
      id: lily.id,
      wren: wren.id,
      andrew: andrew,
      me: me,
      her: "resident:#{lily.id}",
      wren_m: "resident:#{wren.id}",
      his: "witness:#{witness.id}",
      wren_actor: Actor.new(:resident, wren.id, "fake/model")
    }
  end

  # ---- helpers ----

  defp at!(hhmm), do: Clock.Fake.put(DateTime.from_iso8601("2026-10-26T#{hhmm}:00Z") |> elem(1))

  defp head!(ctx, citation, pin), do: :persistent_term.put({Port, ctx.h, citation}, pin)

  defp open(ctx, layers, extra \\ %{}) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        Map.merge(
          %{
            project: "p",
            slug: "t#{System.unique_integer([:positive])}",
            title: "The task",
            outcome: "done well",
            layers: layers
          },
          extra
        ),
        ctx.me
      )

    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
    n
  end

  defp step(who, type \\ "draft", extra \\ %{}),
    do: Map.merge(%{type: type, assignee: who}, extra)

  defp turn(ctx, id, n, kind \\ "mention", extra \\ %{}) do
    Map.merge(
      %{
        "household_id" => ctx.h,
        "task" => n,
        "resident_id" => id,
        "kind" => kind,
        "thread" => "threads/work-task-#{n}",
        "reply" => 1,
        "by" => ctx.his,
        "round_id" => nil,
        "chain" => 0,
        "note" => "What do you think of the plan?"
      },
      extra
    )
  end

  defp session(id, key), do: Scope.resident(id, fn -> Store.work_session_by_key(key) end)

  defp woke! do
    assert_received {:woke, key, purpose, note, recall}
    %{key: key, purpose: purpose, note: note, recall: recall}
  end

  # ---- sunna/work#4: the brief ----

  describe "the brief at the head of every turn (sunna/work#4)" do
    test "(18) a session's first turn on a task shows the state and no summary", ctx do
      n =
        open(ctx, [
          [step(ctx.her, "draft", %{artifact: "house/home:doc/a.md"})],
          [step(ctx.his, "review", %{artifact: "house/home:doc/a.md"})]
        ])

      head!(ctx, "house/home:doc/a.md", "aaaa1111aaaa1111")

      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n))
      %{note: note, purpose: :work} = woke!()

      assert note =~ "**Where task ##{n} stands now**"
      assert note =~ "#{n}.1 draft, ready, held by"
      assert note =~ "current pin aaaa1111aaaa"
      assert note =~ "decided pin: no pin (undecided)"
      assert note =~ "Waiting on you: #{n}.1."
      refute note =~ "Since you last ran"
    end

    test "nothing changed: one line", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n))
      _ = woke!()
      at!("10:05")
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n, "mention", %{"reply" => 2}))
      %{note: note} = woke!()

      assert note =~
               "**Since you last ran** (after 2026-10-26 10:00 UTC): nothing has changed on the task."
    end

    test "(16) idle while the first step finishes, the pin moves twice and a question is answered: not woken; her review opens on the state and one summary with the first and last pin and the answer",
         ctx do
      doc = "house/home:doc/plan.md"

      n =
        open(ctx, [
          [step(ctx.her, "draft", %{artifact: doc})],
          [step(ctx.wren_m, "review", %{artifact: doc})]
        ])

      act = "#{n}.1"
      review = "#{n}.2"
      head!(ctx, doc, "p1p1p1p1p1p1p1p1")

      # She is on the task (its reviewer), and had a turn: the session saw P1.
      assert :ok = TaskTurns.run(turn(ctx, ctx.wren, n))
      %{key: key} = woke!()
      assert %{pins_seen: %{^doc => "p1p1p1p1p1p1p1p1"}} = session(ctx.wren, key)

      # Idle: the step finishes, the pin moves twice, a question is answered.
      at!("10:10")

      {:ok, q} =
        Sunna.queue_add_question(
          ctx.h,
          n,
          %{asks: act, answerer: ctx.his, decision: "one limit or many", lean: "one"},
          ctx.me
        )

      :ok = Sunna.queue_answer_question(ctx.h, n, q, "one limit for every task", ctx.andrew)
      head!(ctx, doc, "p2p2p2p2p2p2p2p2")
      :ok = Sunna.queue_finish(ctx.h, n, act, %{note: "drafted"}, ctx.me)
      head!(ctx, doc, "p3p3p3p3p3p3p3p3")

      # Nothing woke her: no wake told, no run of hers.
      refute_received {:woke, _, _, _, _}
      assert Sunna.work_runs(ctx.wren) == []

      # Her review opens: its run's first note.
      at!("10:20")
      assert {:started, ^review} = Loop.check(ctx.wren)
      [%{run_id: run_id, key: ^key}] = Sunna.work_runs(ctx.wren)
      _ = Loop.activity_turn(ctx.wren, run_id, ctx.h, n, review, 1)
      %{note: note} = woke!()

      assert note =~ "**Where task ##{n} stands now**"
      assert [_one] = Regex.scan(~r/Since you last ran/, note)
      assert note =~ "- #{doc}: pin p1p1p1p1p1p1 → p3p3p3p3p3p3"
      refute note =~ "p2p2p2p2p2p2"
      assert note =~ "#{q} answered: one limit for every task"
      assert note =~ "- #{act} is now done"
      assert note =~ "**This activity.** #{review}"
    end

    test "(17) a step blocked and reopened between her turns shows active, its block mentioned once",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.wren_m, "review")]])
      act = "#{n}.1"
      :ok = Sunna.queue_take(ctx.h, n, act, ctx.me)
      assert :ok = TaskTurns.run(turn(ctx, ctx.wren, n))
      _ = woke!()

      at!("10:10")
      :ok = Sunna.queue_block(ctx.h, n, act, "the schema is unclear", nil, ctx.me)
      :ok = Sunna.queue_reopen(ctx.h, n, act, "clear now", ctx.andrew)

      at!("10:20")
      assert :ok = TaskTurns.run(turn(ctx, ctx.wren, n, "mention", %{"reply" => 2}))
      %{note: note} = woke!()
      [_state, summary] = String.split(note, "**Since you last ran**", parts: 2)

      assert summary =~ ~r/- #{Regex.escape(act)} is now (ready|active)/
      assert [_one] = Regex.scan(~r/the schema is unclear/, summary)
    end

    test "(36) a release with no artifact shows no pin; an approval at P1 whose document moved to P2 still reads P1, the move and the lapse reported as their own events",
         ctx do
      doc = "house/home:doc/design.md"

      n =
        open(ctx, [
          [step(ctx.her, "draft", %{artifact: doc})],
          [
            step(ctx.his, "review", %{
              artifact: doc,
              destination: "house",
              action: "promote-to-house"
            })
          ],
          [step(ctx.her, "promote-to-house", %{artifact: doc, destination: "house"})],
          [step(ctx.her, "release")]
        ])

      head!(ctx, doc, "p1p1p1p1p1p1p1p1")
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: "p1p1p1p1p1p1p1p1", head: "p1p1p1p1p1p1p1p1", note: "yes"},
          ctx.andrew
        )

      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n))
      %{note: first} = woke!()
      assert first =~ "#{n}.4 release, waiting, held by"
      assert first =~ ~r/#{Regex.escape(n |> to_string())}\.4 release[^\n]*: no artifact, no pin/
      assert first =~ "decided pin p1p1p1p1p1p1 (approved)"

      # The document moves to P2; the gated step's execution lapses the
      # approval by sunna#82's own rule.
      at!("10:10")
      head!(ctx, doc, "p2p2p2p2p2p2p2p2")

      assert {:error, _} =
               Sunna.queue_finish(
                 ctx.h,
                 n,
                 "#{n}.3",
                 %{pin: "p1p1p1p1p1p1p1p1", head: "p2p2p2p2p2p2p2p2", promoted: "shared/x"},
                 ctx.me
               )

      at!("10:20")
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n, "mention", %{"reply" => 2}))
      %{note: note} = woke!()

      assert note =~ "#{doc}, current pin p2p2p2p2p2p2; decided pin p1p1p1p1p1p1 (approved)"
      assert note =~ "#{n}.4 release, waiting"
      assert note =~ "- #{doc}: pin p1p1p1p1p1p1 → p2p2p2p2p2p2"
      assert note =~ "- event: #{n}.2's approval lapsed"
    end

    test "(37) a frozen proposal approved at P1 whose document is edited to P2: both pins labelled, the frozen one P1",
         ctx do
      doc = "house/home:doc/proposal.md"

      n =
        open(ctx, [
          [step(ctx.her, "draft", %{artifact: doc})],
          [step(ctx.his, "review", %{artifact: doc})],
          [step(ctx.her, "decision-transfer", %{artifact: "house/home:doc/systems.md"})]
        ])

      head!(ctx, doc, "p1p1p1p1p1p1p1p1")
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{
            outcome: "approved",
            pin: "p1p1p1p1p1p1p1p1",
            head: "p1p1p1p1p1p1p1p1",
            note: "frozen"
          },
          ctx.andrew
        )

      head!(ctx, doc, "p2p2p2p2p2p2p2p2")
      brief = Brief.brief(ctx.h, n, ctx.id, nil)

      assert brief =~
               "Frozen proposal: #{doc}, frozen pin p1p1p1p1p1p1 (approved by #{n}.2); its current pin p2p2p2p2p2p2"
    end

    test "too long: decisions and pins kept first, what was left out named", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n))
      _ = woke!()
      at!("10:10")

      for i <- 1..30 do
        :ok =
          Sunna.queue_note_task(ctx.h, n, String.duplicate("a long note #{i} ", 20), ctx.andrew)
      end

      at!("10:20")
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n, "mention", %{"reply" => 2}))
      %{note: note} = woke!()
      assert note =~ "Left out for length: task edits."
      assert note =~ "Read them in task ##{n}'s history on its page, and in its thread."
    end
  end

  # ---- sunna/work#3, #5: a conversation turn ----

  describe "a round's or a mention's turn (sunna/work#3, sunna/work#5)" do
    test "opens her task session when she is on the task with no step yet, and claims no run",
         ctx do
      n = open(ctx, [[step(ctx.wren_m)], [step(ctx.his, "review")]])
      runs = Sunna.work_line(ctx.id).runs_today
      assert Sunna.work_session(ctx.id, ctx.h, n) == nil

      # The owner is on the task.
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n))
      %{key: key, note: note, recall: recall} = woke!()
      assert %{session_key: ^key} = Sunna.work_session(ctx.id, ctx.h, n)
      assert note =~ "named you in the task's thread"
      assert note =~ "What do you think of the plan?"
      assert note =~ "Talk decides nothing"
      assert "What do you think of the plan?" in recall
      assert Sunna.work_runs(ctx.id) == []
      assert Sunna.work_line(ctx.id).runs_today == runs
      assert {:ok, ^key} = Sunna.open_task_session_for(ctx.h, n, ctx.id)
    end

    test "a resident not on the task: no turn, no session; a closed task: refused", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      assert :ok = TaskTurns.run(turn(ctx, ctx.wren, n))
      refute_received {:woke, _, _, _, _}
      assert Sunna.work_session(ctx.wren, ctx.h, n) == nil

      assert {:error, %{kind: :sunna_task_turn_not_on_task}} =
               Sunna.open_task_session_for(ctx.h, n, ctx.wren)

      :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)

      assert {:error, %{kind: :sunna_task_turn_task_closed}} =
               Sunna.open_task_session_for(ctx.h, n, ctx.id)
    end

    test "held by quiet hours as work is: the job waits, nothing woken", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      :ok = Sunna.set_work_in_quiet_hours(ctx.id, "held", ctx.andrew)
      :ok = Sunna.set_quiet_hours(ctx.id, "09:00", "11:00", ctx.andrew)
      assert {:snooze, wait} = TaskTurns.run(turn(ctx, ctx.id, n))
      assert wait > 0
      refute_received {:woke, _, _, _, _}
    end

    test "a round's turn: a no-op end while no round module exists", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

      assert :ok =
               TaskTurns.run(turn(ctx, ctx.id, n, "round", %{"round_id" => Ecto.UUID.generate()}))

      %{note: note} = woke!()
      assert note =~ "started a round in the task's thread, and this is your turn in it"
    end

    test "task_turn enqueues one job for one assignment, and refuses by name", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

      attrs = %{
        household_id: ctx.h,
        task: n,
        resident_id: ctx.id,
        kind: "mention",
        thread: "threads/work-task-#{n}",
        reply: 3,
        by: ctx.his,
        round_id: nil,
        chain: 0,
        note: "hi"
      }

      assert :ok = Sunna.task_turn(attrs)
      assert :ok = Sunna.task_turn(attrs)

      jobs =
        Scope.platform(fn ->
          Repo.all(
            from(j in Oban.Job,
              where:
                j.worker == "Oneiroi.Sunna.Work.TaskTurnWorker" and
                  fragment("(?->>'task')::int", j.args) == ^n
            )
          )
        end)

      assert [_one] = jobs

      assert {:error, %{kind: :sunna_task_turn_kind}} = Sunna.task_turn(%{attrs | kind: "chat"})
      assert {:error, %{kind: :sunna_task_turn_round}} = Sunna.task_turn(%{attrs | kind: "round"})
    end
  end

  # ---- sunna/wakes#6: one assignment a wake ----

  test "(24) two reviews ready on one task: two wakes, each naming one review with its own memory lookup",
       ctx do
    n =
      open(ctx, [
        [step(ctx.her)],
        [
          step(ctx.wren_m, "review", %{artifact: "house/home:doc/one.md"}),
          step(ctx.wren_m, "review", %{artifact: "house/home:doc/two.md"})
        ]
      ])

    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.me)

    wakes =
      for _ <- 1..2 do
        assert {:started, act} = Loop.check(ctx.wren)
        [%{run_id: run_id}] = Sunna.work_runs(ctx.wren)
        _ = Loop.activity_turn(ctx.wren, run_id, ctx.h, n, act, 1)
        w = woke!()

        :ok =
          Sunna.queue_decide(
            ctx.h,
            n,
            act,
            %{outcome: "approved", pin: "abc1234", head: "abc1234", note: "fine"},
            ctx.wren_actor
          )

        _ = Loop.activity_turn(ctx.wren, run_id, ctx.h, n, act, 2)
        assert Sunna.work_runs(ctx.wren) == []
        {act, w}
      end

    [{a1, w1}, {a2, w2}] = wakes
    assert a1 != a2
    assert w1.note =~ "**This activity.** #{a1}"
    refute w1.note =~ "**This activity.** #{a2}"
    assert w2.note =~ "**This activity.** #{a2}"

    assert Enum.any?(w1.recall, &(&1 =~ "doc/one.md")) !=
             Enum.any?(w2.recall, &(&1 =~ "doc/one.md"))

    assert w1.recall != w2.recall
  end

  # ---- sunna/questions#4: what the platform controls ----

  describe "talk decides nothing (sunna/questions#4)" do
    test "every prompt a task session reads says so: a step's first note and a conversation turn",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      assert {:started, _} = Loop.check(ctx.id)
      [%{run_id: run_id}] = Sunna.work_runs(ctx.id)
      _ = Loop.activity_turn(ctx.id, run_id, ctx.h, n, "#{n}.1", 1)
      %{note: step_note} = woke!()

      for rule <- [
            "Talk decides nothing",
            "recorded by the builder; subject to the decider's correction",
            "its reason naming the decider and the decision needed",
            "A correction of wording alone is corrected in a new post and blocks nothing"
          ] do
        assert step_note =~ rule
      end

      assert step_note =~ "**Where task ##{n} stands now**"
    end

    test "(20) (30) an \"approved\" from a session moves nothing: the drafter cannot decide his review",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.me)

      assert {:error, _} =
               Sunna.queue_decide(
                 ctx.h,
                 n,
                 "#{n}.2",
                 %{outcome: "approved", note: "he said go ahead"},
                 ctx.me
               )

      review =
        Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == "#{n}.2"))

      assert review.approved_pin == nil
      assert review.status != "done"
    end

    test "(32) a block naming the decider and the decision is taken from her task session, and stays until he moves",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      act = "#{n}.1"
      assert {:started, ^act} = Loop.check(ctx.id)

      reason =
        "blocked: Andrew corrected the copy (one limit per resident, not per task); needs his answer on the limit's scope"

      :ok = Sunna.queue_block(ctx.h, n, act, reason, nil, ctx.me)

      a = Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == act))
      assert a.status == "blocked"
      assert a.reason == reason
    end
  end

  # ---- a round's turn that outlasts the wake's wait (seshat/turns#2) ----

  describe "a round's turn and its round (seshat/turns#2, brain#97)" do
    test "a turn that outlasts the wait is still hers: the round waits for her answer, then counts her post",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.wren_m, "review")]])
      thread = "threads/work-task-#{n}"
      {:started, id} = start_round(ctx, n)
      assert %{current: lily} = round(ctx, n)
      assert lily == ctx.id

      configure(%{{:sunna, :wake} => Outlasted})
      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n, "round", %{"round_id" => "#{id}/1"}))

      # Still her turn: the round neither moved on nor ended quiet.
      assert %{current: ^lily, pass: 1} = round(ctx, n)
      assert_received {:late, late} when is_function(late, 1)

      # Her answer lands in the thread, and her turn ends with it.
      :persistent_term.put({Port, ctx.h, thread, ctx.her}, true)
      late.({:ok, %{}})
      assert %{current: wren, pass: 1} = round(ctx, n)
      assert wren == ctx.wren

      # Her post counted: a quiet turn from the reviewer gives another pass.
      :ok = TaskRounds.turn_ended(ctx.h, "#{id}/1", ctx.wren, false)
      assert %{pass: 2} = round(ctx, n)
    end

    test "a round's turn whose round has moved on wakes nobody: a stale job never runs a turn twice",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.wren_m, "review")]])
      {:started, id} = start_round(ctx, n)
      # Moved on without it (the sweep, or the witness's stop).
      :ok = TaskRounds.turn_ended(ctx.h, "#{id}/1", ctx.id, false)

      assert :ok = TaskTurns.run(turn(ctx, ctx.id, n, "round", %{"round_id" => "#{id}/1"}))
      refute_received {:woke, _, _, _, _}
    end
  end

  # The round's rows keep microseconds: the fake clock is given them.
  defp start_round(ctx, n) do
    Clock.Fake.put(~U[2026-10-26 10:00:00.000000Z])

    TaskRounds.person_post(ctx.h, %{
      task: n,
      thread: "threads/work-task-#{n}",
      reply: 1,
      by: ctx.his,
      starter: nil,
      named: [],
      worker: false
    })
  end

  defp round(ctx, n) do
    t = "threads/work-task-#{n}"
    Enum.find(Sunna.task_rounds(ctx.h, n), &(&1.thread == t))
  end
end
