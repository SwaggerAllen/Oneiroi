defmodule Oneiroi.Sunna.WaitingAnswersTest do
  @moduledoc """
  Every turn and wrap of a work run names the answers waiting at its key
  (sunna#187, kumbukumbu#143), on the suite's clock. Each acceptance
  example is named by its number in the frozen proposal (task #38), as
  the decision transfer's contract maps them.

  A run's steps are its real jobs, run here as Oban runs them (as
  `Oneiroi.Sunna.WorkQuietTest` does): a held step snoozes or is held for
  the resume, and the note is the one the wake port is handed, so each
  test reads what the run was told, rendered after its hold let it go.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Wakes.TaskWakes

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.Session
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Questions.LateAnswers
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.QueueGuidance
  alias Oneiroi.Sunna.Work.WaitingAnswers
  alias Oneiroi.Sunna.Work.Worker

  defmodule Port do
    @moduledoc false
    use Oneiroi.WorkTurnSession
    # The wake port as a run meets it, in the test's own process: each
    # wake told to the test with the note it was handed. What the turn
    # does inside (`{:during, key}`, a function run once) and what it
    # answers (`{:result, key}`) are the test's; else a work turn carries
    # on (its rounds spent) unless `:carry` is off.
    def wake(resident_id, key, note, purpose) do
      send(self(), {:woke, key, purpose, note})

      Scope.resident(resident_id, fn ->
        Repo.update_all(
          from(s in Session, where: s.key == ^key),
          set: [last_turn_at: Clock.now()]
        )
      end)

      case Process.delete({:during, key}) do
        during when is_function(during, 0) -> during.()
        nil -> :ok
      end

      case Process.get({:result, key}) do
        nil ->
          if purpose == :work and Process.get(:carry, true),
            do: {:ok, %{rounds_spent: true}},
            else: {:ok, %{}}

        result ->
          result
      end
    end
  end

  # These checksums pin the four prompts without the `{{waiting}}` slot,
  # including the tool-family wording (brain#192). The
  # continuing note and the wrap as sunna#210 changed them: a cause and a
  # gap slot in the one, a gap slot in the other.
  @before %{
    "queue_work" => "d75935aa5b7db4fbf51580c6c147c48097ea871c18c1cad22073235de1613a8c",
    # Its coder words since sunna#217, and its conversation choice since
    # sunna#219's task #181 amendment (the rule's own text unchanged).
    "queue_handoff" => "96853d60da29b3d00d5b3d63193f887f45210445d06935d9a0cc31099f42db82",
    "queue_work_continue" => "a7066d92ee04c0e78873137440ad2898252a23d43699928eb6f439bd68da0cfd",
    "queue_work_wrap" => "dae8e53c823cafa810ba6d254c749af2770841460f3cf35a2465c484ef9491de"
  }

  # The paragraph's opening, one answer or several.
  @told ~r/this run asked for (is|are) waiting, unread/

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    housemate = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id
    {:ok, chat} = Kumbukumbu.main_session(resident.id, witness.id, andrew)
    {:ok, theirs} = Kumbukumbu.main_session(housemate.id, witness.id, andrew)

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    n = task!(%{h: h, id: resident.id, andrew: andrew}, "brief")
    wake = Oneiroi.Config.fetch!(:sunna, :wake)

    configure(%{
      {:sunna, :wake} => Port,
      {:sunna, :work_runs_a_day} => 1000,
      {:sunna, :work_parallel_runs} => 2
    })

    # Work runs through quiet hours unless a test holds it (sunna#173).
    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", andrew)

    %{
      id: resident.id,
      h: h,
      n: n,
      act: "#{n}.1",
      me: me,
      andrew: andrew,
      chat: chat,
      wake: wake,
      lily: %{id: resident.id, name: "Lily"},
      scarlett: %{id: housemate.id, name: "Scarlett"},
      scarlett_chat: theirs
    }
  end

  # ---- the clock, the run, its jobs ----

  defp at!(hhmm, day \\ "2026-10-26"),
    do: Clock.Fake.put(DateTime.from_iso8601("#{day}T#{hhmm}:00Z") |> elem(1))

  # A task of hers, open in the backlog: a draft of hers, then his review.
  defp task!(ctx, slug) do
    me = Actor.new(:resident, ctx.id, "fake/model")

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "drafted",
          layers: [
            [%{type: "draft", assignee: "resident:#{ctx.id}"}],
            [%{type: "review", assignee: "witness:#{ctx.h}"}]
          ]
        },
        me
      )

    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
    n
  end

  defp run_of(ctx, act), do: Enum.find(Sunna.work_runs(ctx.id), &(&1.act == act))

  # Two runs at once: A (the setup's task) and B (a second task's), each
  # claimed by one check.
  defp two_runs(ctx) do
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two at once", ctx.andrew)
    m = task!(ctx, "second")
    b = "#{m}.1"
    a = ctx.act
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka} = run_of(ctx, a)
    %{key: kb} = run_of(ctx, b)
    {ka, kb, m}
  end

  # A stop on A (her safe word or his Stop, sunna#165): A's turn ends
  # stopped, and B pauses with it.
  defp stop!(ka, kb, ctx) do
    Process.put({:result, ka}, {:ok, %{stopped: :witness}})
    assert :ok = run!(step(ka))
    assert_received {:woke, ^ka, :work, _}
    assert %{key: ^kb, state: :paused} = Enum.find(Sunna.work_runs(ctx.id), &(&1.key == kb))
  end

  # His Resume (sunna#165), and the held step of B run as the resume's
  # own job runs it (the job Resume enqueues for the held step, PR #223).
  defp resumed!(ctx, kb, _m, turn) do
    :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert %{key: ^kb, state: :running} = Enum.find(Sunna.work_runs(ctx.id), &(&1.key == kb))

    case turn do
      "wrap" -> told!(kb, :planning)
      _n -> told!(kb)
    end
  end

  defp jobs(key) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and
              fragment("? @> ?", j.args, ^%{"session_key" => key}),
          order_by: j.id,
          select: %{id: j.id, state: j.state, at: j.scheduled_at, args: j.args}
        )
      )
    end)
  end

  # The run's one job not yet done: the step that carries it.
  defp step(key) do
    assert [job] = Enum.filter(jobs(key), &(&1.state in ~w(available scheduled)))
    job
  end

  # Runs a job as Oban runs it; a snooze puts the same job off.
  defp run!(%{id: id, args: args}) do
    set_job(id, state: "executing", attempted_at: Clock.now())
    result = Worker.run(Map.delete(args, "trace_id"))

    case result do
      {:snooze, seconds} ->
        set_job(id, state: "scheduled", scheduled_at: DateTime.add(Clock.now(), seconds, :second))

      {:error, _} ->
        set_job(id, state: "discarded")

      _done ->
        set_job(id, state: "completed")
    end

    result
  end

  defp set_job(id, set),
    do:
      Scope.platform(fn ->
        Repo.update_all(from(j in Oban.Job, where: j.id == ^id), set: set)
      end)

  # The step run, and the note the run was handed.
  defp told!(key, purpose \\ :work) do
    assert :ok = run!(step(key))
    assert_received {:woke, ^key, ^purpose, note}
    note
  end

  defp work_events(ctx) do
    case Oneiroi.EventStore.read_stream_forward("work-" <> ctx.id, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  # ---- the answers ----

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

  defp letter(ctx, n), do: Kumbukumbu.letter(ctx.id, n)

  defp landed(ctx, n), do: Local.stamp(Local.zone(ctx.id), letter(ctx, n).sent_at)

  defp notices(ctx, n), do: Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.notice_of == n))

  # The ended run's end trigger, as its job runs it (sunna#183).
  defp ended!(ctx, key) do
    run = LateAnswers.ended_run(ctx.id, key)
    assert %DateTime{} = run.ended_at
    :ok = LateAnswers.ended(ctx.id, run)
  end

  defp tool(ctx, key, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: "t-#{key}-#{System.unique_integer([:positive])}",
        resident: Actor.new(:resident, ctx.id)
      })

  # ---- examples ----

  test "example 1: an oracle answer landing while a run is paused is named on its resumed turn, and stays unread",
       ctx do
    at!("10:00")
    {ka, kb, m} = two_runs(ctx)
    _ = told!(kb)
    at!("10:02")
    stop!(ka, kb, ctx)

    # B's next turn, due while paused, is held for the resume.
    assert :ok = run!(step(kb))
    refute_received {:woke, ^kb, _, _}

    at!("10:10")
    n = answer!(ctx, kb, "oracle", 40)
    assert notices(ctx, n) == []

    at!("11:00")
    note = resumed!(ctx, kb, m, 2)

    assert note =~
             "An answer this run asked for is waiting, unread: oracle question #40 (letter ##{n}), landed #{landed(ctx, n)}."

    assert note =~
             ~s|`letter (action: "inbox")` reads it, or `letter (action: "list", number: #{n})`.|

    refute note =~ "secret words"

    # Telling is not reading: unread for its key, untouched.
    assert %{read_sessions: [], read_by: [], to_session: ^kb} = letter(ctx, n)
    assert n in Enum.map(Kumbukumbu.inbox(ctx.id, kb), & &1.number)
  end

  test "example 2: read with letter_inbox in the run, the next turn is bare and its end notices nothing",
       ctx do
    {ka, kb, m} = two_runs(ctx)
    _ = told!(kb)
    stop!(ka, kb, ctx)
    assert :ok = run!(step(kb))
    n = answer!(ctx, kb, "oracle", 40)

    # She reads it in the resumed turn.
    Process.put({:during, kb}, fn ->
      assert tool(ctx, kb, "letter_inbox", %{}) =~ "secret words"
    end)

    assert resumed!(ctx, kb, m, 2) =~ "oracle question #40 (letter ##{n})"
    assert kb in letter(ctx, n).read_sessions

    # The next turn has no paragraph; the run then ends.
    Process.put(:carry, false)
    refute told!(kb) =~ @told
    refute told!(kb, :planning) =~ @told
    ended!(ctx, kb)
    assert notices(ctx, n) == []
  end

  test "example 3: never read, it is named on every remaining turn and the wrap, and noticed at the end",
       ctx do
    {ka, kb, m} = two_runs(ctx)
    _ = told!(kb)
    stop!(ka, kb, ctx)
    assert :ok = run!(step(kb))
    n = answer!(ctx, kb, "oracle", 40)

    named = "oracle question #40 (letter ##{n})"
    assert resumed!(ctx, kb, m, 2) =~ named
    assert told!(kb) =~ named
    Process.put(:carry, false)
    assert told!(kb) =~ named
    assert told!(kb, :planning) =~ named

    assert letter(ctx, n).read_sessions == []
    ended!(ctx, kb)

    # Its run was in her task session: the session's release, not the
    # run's end, gives the notice (sunna#188, the witness's answer to 50.16).
    assert notices(ctx, n) == []
    :ok = TaskWakes.release(ctx.h, m, "done")
    :ok = LateAnswers.released(ctx.id, kb)
    assert [notice] = notices(ctx, n)
    assert notice.to_session == ctx.chat
  end

  test "example 4: with her letters plugin off, the turn still names it", ctx do
    # The real wake, a real turn: the note is in what the model is sent.
    configure(%{{:sunna, :wake} => ctx.wake})
    :ok = Oneiroi.Gaia.store_key(ctx.h, "sk-or-test", ctx.andrew)
    test = self()

    Fake.script(
      fn request ->
        send(test, {:asked, request.messages})
        {:ok, "Working."}
      end,
      for: ctx.id
    )

    on_exit(fn -> Fake.clear(for: ctx.id) end)

    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: key} = run_of(ctx, act)
    n = answer!(ctx, key, "oracle", 40)

    # With the plugin on, its count rides beside the paragraph.
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, act, 1)
    assert_received {:asked, messages}
    assert inspect(messages) =~ "1 house letter waits for this conversation"
    assert inspect(messages) =~ "oracle question #40 (letter ##{n})"

    # Off: a memory slot goes off by an agreed proposal (brain#68).
    {:ok, p} =
      Oneiroi.Brain.propose_plugin(
        ctx.id,
        "letters",
        "off",
        "not now",
        Actor.new(:resident, ctx.id)
      )

    :ok = Oneiroi.Brain.answer_plugin(ctx.id, p, true, "agreed", ctx.andrew)
    assert %{on: false} = Enum.find(Oneiroi.Brain.plugins(ctx.id).plugins, &(&1.key == "letters"))

    # A turn starts once (sunna/work#13): the next turn is the one rendered.
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, act, 2)
    assert_received {:asked, messages}
    sent = inspect(messages)
    assert sent =~ "oracle question #40 (letter ##{n})"
    refute sent =~ "house letter waits for this conversation"
  end

  test "example 5: a wrap held at a stop names a research answer that landed meanwhile, with its path",
       ctx do
    configure(%{{:sunna, :work_turns} => 1})
    {ka, kb, m} = two_runs(ctx)
    # Its last allowed turn spent its rounds: its wrap is next.
    _ = told!(kb)
    assert %{args: %{"turn" => "wrap"}} = step(kb)
    stop!(ka, kb, ctx)

    # The wrap, due while paused, is held; nothing is said to her.
    assert :ok = run!(step(kb))
    refute_received {:woke, ^kb, _, _}

    n = answer!(ctx, kb, "research", 61, "research/61-the-brief.md")
    note = resumed!(ctx, kb, m, "wrap")
    # The pause is told after the wrap's first sentence (sunna#210).
    assert note =~ "has ended. This run was paused at "
    assert note =~ "before acting on what you knew. Record where it stands"

    assert note =~
             "research #61 (letter ##{n}), landed #{landed(ctx, n)}, kept at `research/61-the-brief.md`."
  end

  test "example 6: a first turn held before it began names the answer beside its usual content",
       ctx do
    {ka, kb, m} = two_runs(ctx)
    # A stops before B's first turn begins.
    stop!(ka, kb, ctx)
    assert %{args: %{"turn" => 1}} = step(kb)
    assert :ok = run!(step(kb))
    refute_received {:woke, ^kb, _, _}

    n = answer!(ctx, kb, "external", 12)
    note = resumed!(ctx, kb, m, 1)
    assert note =~ "This is a run of your work line"
    assert note =~ "**The task.** ##{m}"
    assert note =~ "external source #12 (letter ##{n})"

    # Its place: after the activity's paragraph, before the layers.
    [head, tail] = String.split(note, "**The task's layers, in order**")
    assert head =~ @told
    refute tail =~ @told
  end

  test "example 6: beside the cut-off line, the paragraph follows it", ctx do
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: first, run_id: run_id} = run_of(ctx, act)

    # The run cut off (sunna#100), its activity still hers: the next run
    # of it is told where the cut-off one was.
    {:ok, _} =
      WorkRouter.dispatch_sited(%Sunna.Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: run_id,
        act: act,
        cut: true,
        touched: true,
        failure: "its turn ended without finishing the run (a restart or a crash)"
      })

    # The cut run's own leftover turn, in the session the next run shares
    # (sunna#188), does nothing now that its run has ended.
    assert :ok = run!(step(first))
    refute_received {:woke, ^first, _, _}

    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: second, run_id: next_run} = run_of(ctx, act)
    # A new run in her one session for the task (sunna#188).
    assert second == first and next_run != run_id
    n = answer!(ctx, second, "digest", 3)

    note = told!(second)
    paragraph = WaitingAnswers.paragraph(ctx.id, second)
    assert paragraph =~ "digest #3 (letter ##{n})"

    assert note =~
             ~r/read it with transcript \(action: "read"\) before redoing anything, and carry on from where it got to\.\n\nAn answer this run asked for/

    assert note =~ "`#{first}`"
  end

  test "example 7: a turn held overnight for quiet hours names, in the morning, a digest that landed in the night",
       ctx do
    # Held in quiet hours (sunna#173), 22:00 to 07:00 in her zone.
    :ok = Sunna.set_work_in_quiet_hours(ctx.id, "held", ctx.andrew)
    at!("21:50")
    :ok = Sunna.set_quiet_hours(ctx.id, "22:00", "07:00", ctx.andrew)
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: key} = run_of(ctx, act)
    _ = told!(key)

    # Turn 2, due at 22:05, is the same job put off to 07:00.
    at!("22:05")
    %{id: job, args: %{"turn" => 2}} = step(key)
    assert {:snooze, _} = run!(step(key))
    refute_received {:woke, ^key, _, _}

    at!("23:30")
    n = answer!(ctx, key, "digest", 930)

    at!("07:00", "2026-10-27")
    assert %{id: ^job} = step(key)
    note = told!(key)
    assert note =~ "turn 2 of at most"
    assert note =~ "digest #930 (letter ##{n}), landed #{landed(ctx, n)}"

    # No resume took place: the hold alone.
    refute Enum.any?(work_events(ctx), &match?(%Events.ActivityRunResumed{}, &1))
    assert letter(ctx, n).read_sessions == []
  end

  test "example 8: a housemate's letter and the house queue's answer to a question at the run's key are not named",
       ctx do
    {ka, kb, m} = two_runs(ctx)
    _ = told!(kb)
    stop!(ka, kb, ctx)
    assert :ok = run!(step(kb))

    # B wrote to Scarlett before the stop; her reply comes to B's key.
    {:ok, %{number: asked}} =
      Kumbukumbu.send_sibling_letter(
        ctx.lily,
        kb,
        ctx.scarlett,
        %{text: "Can you check?"},
        Actor.new(:resident, ctx.id)
      )

    {:ok, %{number: hers}} =
      Kumbukumbu.send_sibling_letter(
        ctx.scarlett,
        ctx.scarlett_chat,
        ctx.lily,
        %{text: "Checked.", in_reply_to: asked, open: true},
        Actor.new(:resident, ctx.scarlett.id)
      )

    assert %{to_session: ^kb, from_session: nil, answer: nil} = letter(ctx, hers)
    title = letter(ctx, hers).to_name

    {:ok, %{number: queue}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: title, to_session: kb, text: "The answer to your question."},
        Actor.new(:job, "house_queue")
      )

    assert %{to_session: ^kb} = letter(ctx, queue)
    note = resumed!(ctx, kb, m, 2)
    refute note =~ @told
    assert WaitingAnswers.paragraph(ctx.id, kb) == ""

    # The letters section's source reads them as today.
    inbox = Enum.map(Kumbukumbu.inbox(ctx.id, kb), & &1.number)
    assert queue in inbox
    assert hers in inbox
  end

  test "example 9: nothing waiting, a first turn, a later turn and the wrap render as before this rule",
       ctx do
    for {name, hash} <- @before do
      text = File.read!(Prompt.path(name))
      assert length(String.split(text, "{{waiting}}")) == 2, name
      # The wrap's `{{resting}}` slot is sunna#225's, taken out too; the
      # first notes' `{{brief}}` and `{{authority}}` slots are
      # sunna/work#4's and sunna/questions#4's, and the handoff's
      # `{{worker_brief}}` slot (sunna/coder#3) is filled only for a
      # handoff. `{{reads}}` (sunna/work#3) is put back as the words it
      # replaced, those of a session her witness reads.
      stripped =
        ~w({{waiting}} {{resting}} {{brief}} {{authority}} {{worker_brief}})
        |> Enum.reduce(text, fn slot, t -> String.replace(t, slot, "") end)
        |> String.replace("{{reads}}", readable(name))

      assert Base.encode16(:crypto.hash(:sha256, stripped), case: :lower) == hash, name
    end

    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: key} = run_of(ctx, act)
    assert WaitingAnswers.paragraph(ctx.id, key) == ""

    # The first turn and a later one, each rendered with nothing waiting
    # and again with an answer waiting: they differ by the paragraph alone.
    first = told!(key)
    refute first =~ @told
    second = told!(key)
    refute second =~ @told
    assert second =~ "turn 2 of at most"

    n = answer!(ctx, key, "research", 5)
    paragraph = WaitingAnswers.paragraph(ctx.id, key)
    assert paragraph =~ "research #5 (letter ##{n})"

    # The same notes rendered again. A turn starts once (sunna/work#13),
    # so the first note is rendered as its turn renders it, and the later
    # one is the next turn's, as its job runs it, its number the one
    # difference beside the paragraph.
    page = Sunna.queue_task(ctx.h, ctx.n)
    a = Enum.find(List.flatten(page.layers), &(&1.act_id == act))
    again = Loop.first_note(ctx.id, key, page, a)
    assert String.replace(again, paragraph, "") == first
    assert again != first

    third = told!(key)

    assert String.replace(third, paragraph, "") ==
             String.replace(second, "turn 2 of at most", "turn 3 of at most")

    assert third =~ paragraph

    # Read, it is waiting no more: the wrap is as before this rule.
    _ = tool(ctx, key, "letter_list", %{number: n})
    assert WaitingAnswers.paragraph(ctx.id, key) == ""
    Process.put(:carry, false)
    _ = told!(key)
    wrap = told!(key, :planning)
    refute wrap =~ @told

    assert wrap ==
             Prompt.render!("queue_work_wrap", %{
               act: act,
               task: ctx.n,
               asking: QueueGuidance.asking(ctx.n, act),
               gap: "",
               waiting: "",
               resting: ""
             })
  end

  test "example 9: nothing waiting, her handoff's first turn renders as before this rule", ctx do
    {:ok, _code} =
      Kumbukumbu.open_adapter(ctx.id, "laptop", [ctx.h], ctx.me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    :ok =
      Sunna.queue_edit_layers(
        ctx.h,
        ctx.n,
        [
          [%{id: ctx.act}],
          [%{name: "Build", type: "implement", assignee: "coder:#{ctx.id}"}],
          # The review stays: a task's reviews change only by the gate
          # act (sunna/queue#31), so the edit keeps it, after the build.
          [%{id: "#{ctx.n}.2"}]
        ],
        "her Claude Code builds it",
        ctx.andrew
      )

    :ok = Sunna.queue_skip(ctx.h, ctx.n, ctx.act, "not this one", ctx.andrew)
    build = "#{ctx.n}.3"
    assert {:started, ^build} = Loop.check(ctx.id)
    %{key: key} = run_of(ctx, build)

    bare = told!(key)
    assert bare =~ "held by your coder"
    refute bare =~ @told
    # The task's first coding step: its brief is full (sunna/coder#3).
    assert bare =~ "**The brief: full**"
    assert bare =~ "read the document at that pin before it changes anything"

    n = answer!(ctx, key, "oracle", 8)
    # Rendered as its turn renders it: a turn starts once (sunna/work#13).
    page = Sunna.queue_task(ctx.h, ctx.n)

    told =
      Loop.first_note(
        ctx.id,
        key,
        page,
        Enum.find(List.flatten(page.layers), &(&1.act_id == build))
      )

    assert told =~ "oracle question #8 (letter ##{n})"
    assert String.replace(told, WaitingAnswers.paragraph(ctx.id, key), "") == bare
  end

  test "in her task session, an answer unread at a run's end is named on the next run's first turn, and noticed only at the session's release (sunna#188)",
       ctx do
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: key, run_id: first_run} = run_of(ctx, act)
    _ = told!(key)
    n = answer!(ctx, key, "oracle", 40)

    # The run ends with it unread (cut off, sunna#100, so the activity is
    # still hers and her next run is of the same task).
    {:ok, _} =
      WorkRouter.dispatch_sited(%Sunna.Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: first_run,
        act: act,
        cut: true,
        # The cut names the turn it judged (sunna/work#13): turn 1 ran.
        seen_turn: 1,
        touched: true,
        failure: "its turn ended without finishing the run (a restart or a crash)"
      })

    assert :ok = run!(step(key))
    refute_received {:woke, ^key, _, _}

    # The run's end and the answer's landing both look; neither notices it:
    # the answer is the session's, not the run's.
    ended!(ctx, key)
    :ok = LateAnswers.landed(ctx.id, n)
    assert notices(ctx, n) == []
    assert letter(ctx, n).read_sessions == []

    # Her next run of the task, a new run id in the same session: its
    # first turn names the answer, still without a notice.
    assert {:started, ^act} = Loop.check(ctx.id)
    assert %{key: ^key, run_id: next_run} = run_of(ctx, act)
    assert next_run != first_run

    note = told!(key)
    assert note =~ "This is a run of your work line"
    assert note =~ "oracle question #40 (letter ##{n}), landed #{landed(ctx, n)}"
    assert notices(ctx, n) == []

    # The session's release at the task's close is the one notice.
    :ok = TaskWakes.release(ctx.h, ctx.n, "done")
    :ok = LateAnswers.released(ctx.id, key)
    assert [notice] = notices(ctx, n)
    assert notice.to_session == ctx.chat
  end

  test "the paragraph names several answers once each, in letter order, and ends once", ctx do
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    %{key: key} = run_of(ctx, act)
    a = answer!(ctx, key, "research", 1, "research/1.md")
    b = answer!(ctx, key, "oracle", 2)

    note = told!(key)

    assert note =~
             "Answers this run asked for are waiting, unread: research #1 (letter ##{a}), landed #{landed(ctx, a)}, kept at `research/1.md`; oracle question #2 (letter ##{b}), landed #{landed(ctx, b)}. Nothing of them is copied here: `letter (action: \"inbox\")` reads them, or `letter (action: \"list\", number)` with a letter's number."

    assert length(String.split(note, ~s|letter (action: "inbox")` reads|)) == 2
    refute note =~ "secret words"
  end

  # The words `{{reads}}` replaced in each prompt (sunna/work#3).
  defp readable("queue_handoff"), do: " is one your witness can read"
  defp readable("queue_work"), do: ", which your witness can read"
  defp readable(_prompt), do: ""
end
