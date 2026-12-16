defmodule Oneiroi.Sunna.ClaudeCodeCapsTest do
  @moduledoc """
  Her Claude Code's two caps (sunna#215): a step it holds is code or
  docs by type, and is ready for her handoff only while its class has a
  free slot; past it, it waits, neither ready nor blocked, offered by no
  line. The count is read from statuses, handed off and still in
  progress. sunna#215's examples 1 to 9, then the rest of its rule: a
  question keeps the slot, an own-layer move, a reassignment and a drop
  free one, lowering and raising, her witness's setting and her read.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.CodeSlots
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.WorkLoop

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

    {:ok, _code} =
      Kumbukumbu.open_adapter(resident.id, "laptop", [h], me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    # Whatever the hour the suite runs at, her line is not held for it.
    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", andrew)

    %{id: resident.id, h: h, me: me, andrew: andrew, cc: "coder:#{resident.id}"}
  end

  # A task of one step of her Claude Code's (or the layers given): its
  # number and its first step's id.
  defp step(ctx, type \\ "implement", layers \\ nil) do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: layers || [[%{name: "Build", type: type, assignee: ctx.cc}]]
        },
        ctx.me
      )

    {n, "#{n}.1"}
  end

  # A step handed off: counted while it is in progress.
  defp handed(ctx, type \\ "implement") do
    {n, act} = step(ctx, type)
    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
    {n, act}
  end

  defp card(ctx, {n, act}),
    do: ctx.h |> QueueReads.activities(%{task: n}) |> Enum.find(&(&1.act == act))

  defp ready?(ctx, step), do: match?(%{view: "ready", slot_wait: nil}, card(ctx, step))

  defp waits(ctx, step) do
    case card(ctx, step) do
      %{view: "ready", slot_wait: %{words: words}} -> words
      _other -> nil
    end
  end

  defp words(ctx), do: WorkLoop.caps(ctx.id).words

  # Every task open in the backlog, in number order, so her line may
  # start any of them (sunna#143).
  defp open_all(ctx, steps) do
    entries = for {n, _act} <- steps, do: %{"task" => n, "open" => true}
    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
  end

  # Every entry open, so each step competes for its class's slot: only
  # what a line can be offered does (sunna#215, amended 2026-12-15).
  defp open_every(ctx) do
    entries =
      for e <- QueueReads.backlog(ctx.h).entries,
          e.kind == "task",
          do: %{"task" => e.number, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
  end

  describe "sunna#215's examples" do
    test "1: code holds 2 of 4 and an implement opens: it is ready, her line hands it off, and the read says code: 3 of 4",
         ctx do
      a = handed(ctx)
      b = handed(ctx)
      {n, act} = c = step(ctx)
      open_all(ctx, [a, b, c])

      assert ready?(ctx, c)
      assert {:started, ^act} = WorkLoop.check(ctx.id)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      assert words(ctx) == "code: 3 of 4 (#{elem(a, 1)}, #{elem(b, 1)}, #{act}); docs: 0 of 4"
    end

    test "2: code holds 4 of 4 and another opens: it waits for a code slot (4 of 4), and no wake, run or letter follows",
         ctx do
      held = for _ <- 1..4, do: handed(ctx)
      {_n, act} = w = step(ctx)
      open_all(ctx, held ++ [w])

      assert waits(ctx, w) == "waiting for a code slot (4 of 4)"
      assert %{explanation: "waiting for a code slot (4 of 4)"} = card(ctx, w)
      refute QueueReads.now?(card(ctx, w))

      # Never in her first group, and in Will come to me later with its words.
      assert Enum.all?(QueueReads.waiting_now(ctx.h, "resident:#{ctx.id}"), &(&1.act != act))

      assert %{until: "a code slot frees: waiting for a code slot (4 of 4)"} =
               ctx.h
               |> QueueReads.waiting_later("resident:#{ctx.id}")
               |> Enum.find(&(&1.act == act))

      # The task page says so too (sunna#148).
      assert %{^act => %{class: "code", count: 4, cap: 4}} =
               QueueReads.task(ctx.h, elem(w, 0)).slot_waits

      # Her line offers it nothing: no run starts, and the tick asks for none.
      refute WorkLoop.due?(ctx.id)
      refute match?({:started, _}, WorkLoop.check(ctx.id))
      assert Sunna.work_runs(ctx.id) == []
      assert words(ctx) =~ "waiting for code: #{act}"
    end

    test "3: a finish frees a slot: the waiting step becomes ready and her line hands it off",
         ctx do
      [{n1, a1} | _] = held = for _ <- 1..4, do: handed(ctx)
      {_n, act} = w = step(ctx)
      open_all(ctx, held ++ [w])
      refute ready?(ctx, w)

      :ok = Sunna.queue_finish(ctx.h, n1, a1, %{}, ctx.andrew)
      assert ready?(ctx, w)
      assert words(ctx) =~ "code: 3 of 4"
      assert WorkLoop.due?(ctx.id)
      assert {:started, ^act} = WorkLoop.check(ctx.id)
    end

    test "4: a block frees a slot; the blocked step reopened waits for one like any other", ctx do
      [{n1, a1} | _] = held = for _ <- 1..4, do: handed(ctx)
      w = step(ctx)
      open_all(ctx, held ++ [w])

      :ok = Sunna.queue_block(ctx.h, n1, a1, "stuck", nil, ctx.me)
      assert words(ctx) =~ "code: 3 of 4"
      assert ready?(ctx, w)

      :ok = Sunna.queue_hand_off(ctx.h, elem(w, 0), elem(w, 1), "letter", ctx.me)
      :ok = Sunna.queue_reopen(ctx.h, n1, a1, "unstuck", ctx.andrew)
      assert waits(ctx, {n1, a1}) == "waiting for a code slot (4 of 4)"
    end

    test "5: an implement finishing frees its slot; the resolve-conflicts it opens is ready only under the cap, else waits in order",
         ctx do
      held = for _ <- 1..3, do: handed(ctx)

      {x, x1} =
        step(ctx, nil, [
          [%{name: "Build", type: "implement", assignee: ctx.cc}],
          [%{name: "Resolve", type: "resolve-conflicts", assignee: ctx.cc}]
        ])

      :ok = Sunna.queue_hand_off(ctx.h, x, x1, "letter", ctx.me)
      # A waiter ahead of the resolve-conflicts in the one order.
      w = step(ctx)
      open_all(ctx, [w, {x, x1} | held])
      assert waits(ctx, w) == "waiting for a code slot (4 of 4)"

      :ok = Sunna.queue_finish(ctx.h, x, x1, %{}, ctx.andrew)
      x2 = {x, "#{x}.2"}
      assert ready?(ctx, w)
      assert waits(ctx, x2) == "waiting for a code slot (3 of 4)"
    end

    test "6: code full, a decision-transfer opens: docs has its own slots, so it is ready and docs reads 2 of 4",
         ctx do
      for _ <- 1..4, do: handed(ctx)
      _docs = handed(ctx, "decision-transfer")
      {n, act} = d = step(ctx, "decision-transfer")
      open_every(ctx)
      assert ready?(ctx, d)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      assert words(ctx) =~ "code: 4 of 4"
      assert words(ctx) =~ "docs: 2 of 4"
    end

    test "7: one free slot readies the first waiter alone; the second waits until the first's handoff counts and a further slot frees",
         ctx do
      [{n1, a1}, {n2, a2} | _] = held = for _ <- 1..4, do: handed(ctx)
      first = step(ctx)
      second = step(ctx)
      open_all(ctx, held ++ [first, second])

      :ok = Sunna.queue_finish(ctx.h, n1, a1, %{}, ctx.andrew)
      assert ready?(ctx, first)
      assert waits(ctx, second) == "waiting for a code slot (3 of 4)"

      # The first keeps its place until its handoff counts it.
      assert ready?(ctx, first)
      :ok = Sunna.queue_hand_off(ctx.h, elem(first, 0), elem(first, 1), "letter", ctx.me)
      assert waits(ctx, second) == "waiting for a code slot (4 of 4)"

      :ok = Sunna.queue_finish(ctx.h, n2, a2, %{}, ctx.andrew)
      assert ready?(ctx, second)
    end

    test "8: six at the deploy, or four when the witness lowers the cap to 2: nothing is taken back, and none is ready until under",
         ctx do
      held = for _ <- 1..6, do: handed(ctx)
      w = step(ctx)
      open_every(ctx)
      assert words(ctx) =~ "code: 6 of 4"
      assert waits(ctx, w) == "waiting for a code slot (6 of 4)"

      # Lowered under four held: still nothing taken back.
      for {n, act} <- Enum.take(held, 2),
          do: :ok = Sunna.queue_finish(ctx.h, n, act, %{}, ctx.andrew)

      assert {:ok, %{code: %{cap: 2, count: 4}}} =
               Sunna.work_set_caps(ctx.id, 2, 4, "smaller machine", ctx.andrew)

      assert waits(ctx, w) == "waiting for a code slot (4 of 2)"

      assert Enum.all?(
               Enum.drop(held, 2),
               &match?(%{handed_off: true, view: "ready"}, card(ctx, &1))
             )

      for {n, act} <- Enum.slice(held, 2, 2),
          do: :ok = Sunna.queue_finish(ctx.h, n, act, %{}, ctx.andrew)

      assert waits(ctx, w) == "waiting for a code slot (2 of 2)"
      {n, act} = Enum.at(held, 4)
      :ok = Sunna.queue_finish(ctx.h, n, act, %{}, ctx.andrew)
      assert ready?(ctx, w)
    end

    test "9: two handoffs racing on one free slot take code to 5 of 4; nothing is taken back, and no code step is ready until under 4",
         ctx do
      [{n1, a1} | _] = for _ <- 1..3, do: handed(ctx)
      a = step(ctx)
      b = step(ctx)
      c = step(ctx)
      open_every(ctx)
      assert ready?(ctx, a)

      # Both read a free slot: one by her line, one by hand as it raced
      # (the handoff itself gains no check).
      :ok = Sunna.queue_hand_off(ctx.h, elem(a, 0), elem(a, 1), "letter", ctx.me)
      :ok = Sunna.queue_hand_off(ctx.h, elem(b, 0), elem(b, 1), "letter", ctx.andrew)
      assert words(ctx) =~ "code: 5 of 4"
      assert waits(ctx, c) == "waiting for a code slot (5 of 4)"

      :ok = Sunna.queue_finish(ctx.h, n1, a1, %{}, ctx.andrew)
      assert waits(ctx, c) == "waiting for a code slot (4 of 4)"
      :ok = Sunna.queue_finish(ctx.h, elem(a, 0), elem(a, 1), %{}, ctx.andrew)
      assert ready?(ctx, c)
    end
  end

  describe "the rest of the rule" do
    test "closing a batch releases its docs slots while the handoffs survive", ctx do
      {next, _act} = waiting = step(ctx, "decision-transfer")
      held = for _ <- 1..4, do: handed(ctx, "decision-transfer")
      {:ok, batch} = Sunna.queue_make_batch(ctx.h, nil, ctx.andrew)

      arrange = fn open ->
        Sunna.queue_arrange(
          ctx.h,
          [
            %{"task" => next, "open" => true},
            %{"batch" => batch, "tasks" => Enum.map(held, &elem(&1, 0)), "open" => open}
          ],
          ctx.andrew
        )
      end

      :ok = arrange.(true)
      assert waits(ctx, waiting) == "waiting for a docs slot (4 of 4)"
      {_task, act} = waiting
      assert %{^act => %{holders: holders}} = QueueReads.task(ctx.h, next).slot_waits
      assert holders == Enum.map(held, &elem(&1, 1))
      assert WorkLoop.task_card(ctx.id, next) == nil

      :ok = arrange.(false)
      assert words(ctx) =~ "docs: 0 of 4"
      assert ready?(ctx, waiting)
      assert QueueReads.task(ctx.h, next).slot_waits == %{}
      assert %{act: ^act} = WorkLoop.task_card(ctx.id, next)
      assert Enum.all?(held, &match?(%{handed_off: true}, card(ctx, &1)))

      :ok = arrange.(true)
      assert waits(ctx, waiting) == "waiting for a docs slot (4 of 4)"
    end

    test "a step handed off and taken still counts; one taken with no handoff does not; a question beside a counted step keeps its slot",
         ctx do
      [{n1, a1} | _] = for _ <- 1..3, do: handed(ctx)
      {n0, a0} = step(ctx)
      :ok = Sunna.queue_take(ctx.h, n0, a0, ctx.me)
      open_every(ctx)
      assert words(ctx) =~ "code: 3 of 4"
      {n4, a4} = handed(ctx)
      :ok = Sunna.queue_take(ctx.h, n4, a4, ctx.me)
      w = step(ctx)
      open_every(ctx)
      assert waits(ctx, w) == "waiting for a code slot (4 of 4)"

      {:ok, _q} =
        Sunna.queue_add_question(
          ctx.h,
          n1,
          %{
            asks: a1,
            decision: "Which shape?",
            lean: "The draft's.",
            answerer: "witness:#{ctx.h}"
          },
          ctx.me
        )

      assert words(ctx) =~ "code: 4 of 4"
      assert waits(ctx, w) == "waiting for a code slot (4 of 4)"
    end

    test "an own-layer move, a reassignment and a drop each free a slot", ctx do
      {n, _} =
        step(ctx, nil, [
          [
            %{name: "A", type: "implement", assignee: ctx.cc},
            %{name: "B", type: "implement", assignee: ctx.cc}
          ]
        ])

      for act <- ["#{n}.1", "#{n}.2"],
          do: :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)

      {m, b} = handed(ctx)
      {d, _} = handed(ctx)
      w = step(ctx)
      open_every(ctx)
      assert words(ctx) =~ "code: 4 of 4"

      :ok = Sunna.queue_own_layer(ctx.h, n, "#{n}.2", "after A", ctx.andrew)
      assert words(ctx) =~ "code: 3 of 4"
      assert ready?(ctx, w)
      :ok = Sunna.queue_hand_off(ctx.h, elem(w, 0), elem(w, 1), "letter", ctx.me)

      :ok = Sunna.queue_assign(ctx.h, m, b, "unknown", "not hers", ctx.andrew)
      assert words(ctx) =~ "code: 3 of 4"

      :ok = Sunna.queue_drop(ctx.h, d, "not needed", ctx.andrew)
      assert words(ctx) =~ "code: 2 of 4"
    end

    test "lowering sends a ready step not yet handed off back to waiting; raising readies the next waiters at once and asks her line to check",
         ctx do
      for _ <- 1..2, do: handed(ctx)
      a = step(ctx)
      b = step(ctx)
      open_every(ctx)
      assert ready?(ctx, a) and ready?(ctx, b)

      {:ok, _} = Sunna.work_set_caps(ctx.id, 3, 4, "slower", ctx.andrew)
      assert ready?(ctx, a)
      assert waits(ctx, b) == "waiting for a code slot (2 of 3)"

      {:ok, _} = Sunna.work_set_caps(ctx.id, 2, 4, "slower still", ctx.andrew)
      assert waits(ctx, a) == "waiting for a code slot (2 of 2)"

      clear = fn ->
        Scope.platform(fn -> Repo.delete_all(Oban.Job) end)
      end

      clear.()
      {:ok, _} = Sunna.work_set_caps(ctx.id, 4, 4, nil, ctx.andrew)
      assert ready?(ctx, a) and ready?(ctx, b)
      assert_enqueued(worker: Oneiroi.Sunna.WorkWorker, args: %{"resident_id" => ctx.id})
    end

    test "her witness alone sets the caps, each a whole number from 1 with no ceiling; the refusal names the cap",
         ctx do
      assert {:error, %{kind: :sunna_work_not_a_party}} =
               Sunna.work_set_caps(ctx.id, 2, 2, "mine", ctx.me)

      assert {:error, %{kind: :sunna_work_caps_invalid, details: [cap: :code]}} =
               Sunna.work_set_caps(ctx.id, 0, 2, "none", ctx.andrew)

      assert {:error, %{kind: :sunna_work_caps_invalid, details: [cap: :docs]}} =
               Sunna.work_set_caps(ctx.id, 2, 1.5, "half", ctx.andrew)

      assert %{code: %{cap: 4}, docs: %{cap: 4}} = WorkLoop.caps(ctx.id)

      assert {:ok, %{code: %{cap: 40}, docs: %{cap: 1}}} =
               Sunna.work_set_caps(ctx.id, 40, 1, nil, ctx.andrew)

      # Recorded as N is: on her work stream, the witness's, with a note.
      {:ok, events} = Oneiroi.EventStore.read_stream_forward("work-#{ctx.id}")

      assert [%{code: 40, docs: 1, note: "code cap 40, docs cap 1", actor: %{kind: :witness}}] =
               for(%{data: %Sunna.Events.ClaudeCodeCapsSet{} = e} <- events, do: e)
    end

    test "her read: work_list says what her Claude Code holds against each cap, and the line answers it beneath N",
         ctx do
      {_, a} = handed(ctx)
      {_, d} = handed(ctx, "decision-transfer")
      {:ok, _} = Sunna.work_set_caps(ctx.id, 1, 4, "one build at a time", ctx.andrew)
      {_, w} = step(ctx)
      open_every(ctx)

      assert %{caps: %{words: words, code: %{counted: [^a], waiting: [^w]}}} =
               Sunna.work_line(ctx.id)

      assert words == "code: 1 of 1 (#{a}); docs: 1 of 4 (#{d}); waiting for code: #{w}"

      turn = %{resident_id: ctx.id, session_key: "k", turn_ref: "t", resident: ctx.me}
      text = Tools.run("work_list", "{}", turn)
      assert text =~ "Your Claude Code's caps"
      assert text =~ words
    end
  end

  test "the classes by type: decision-transfer is docs; implement, resolve-conflicts and any other type code" do
    assert CodeSlots.class("decision-transfer") == :docs

    for type <- ["implement", "resolve-conflicts", "review", "something-new"],
        do: assert(CodeSlots.class(type) == :code)
  end
end
