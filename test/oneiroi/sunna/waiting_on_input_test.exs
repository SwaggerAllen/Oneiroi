defmodule Oneiroi.Sunna.WaitingOnInputTest do
  @moduledoc """
  Waiting on input (sunna/queue#48) and the slots it frees
  (sunna/coder#5): each of the four cases shows on its task with whom it
  waits on, and clears when answered, decided or ended; a plain ready
  review and a working step with an open question show nothing; a step
  resting on its question or with its finish held by triage leaves its
  class's count, the next candidate is offered, and it counts again once
  answered or released.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use Oneiroi.DataCase, async: false
  use ExUnitProperties

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Input
  alias Oneiroi.Sunna.Rules.Slots
  alias Oneiroi.Sunna.Work.Loop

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
    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", andrew)
    {:ok, batch} = Sunna.queue_make_batch(h, "twelve", andrew)

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      batch: batch,
      cc: "coder:#{resident.id}",
      lily: "resident:#{resident.id}",
      witness: "witness:#{witness.id}"
    }
  end

  defp step(ctx, layers \\ nil) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: layers || [[%{name: "Build", type: "implement", assignee: ctx.cc}]]
        },
        ctx.me
      )

    {n, "#{n}.1"}
  end

  defp handed(ctx) do
    {n, act} = step(ctx)
    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
    {n, act}
  end

  defp open_every(ctx) do
    entries =
      for e <- Reads.backlog(ctx.h).entries,
          e.kind == "task",
          do: %{"task" => e.number, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
  end

  defp input(ctx, n), do: Map.get(Sunna.queue_waiting_on_input(ctx.h), n, [])

  defp words(ctx), do: Loop.caps(ctx.id).words

  defp card(ctx, {n, act}),
    do: ctx.h |> Reads.activities(%{task: n}) |> Enum.find(&(&1.act == act))

  defp waits(ctx, s) do
    case card(ctx, s) do
      %{view: "ready", slot_wait: %{words: words}} -> words
      _other -> nil
    end
  end

  defp ask(ctx, n, act) do
    {:ok, _q} =
      Sunna.queue_add_question(
        ctx.h,
        n,
        %{asks: act, decision: "Which shape?", lean: "The draft's.", answerer: ctx.witness},
        ctx.me
      )

    "#{act}/q1"
  end

  defp file(ctx, slug, source, extra \\ %{}) do
    {:ok, f} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: [[%{type: "draft", assignee: ctx.lily}]],
          source: source,
          filing: Map.merge(%{conversation: "k-work", surface: "work"}, extra)
        },
        ctx.me
      )

    f
  end

  defp accept(ctx, f, attrs \\ %{}),
    do:
      Sunna.queue_triage_accept(
        ctx.h,
        f,
        Map.merge(%{batch: ctx.batch, labels: ["bug"]}, attrs),
        ctx.andrew,
        %{}
      )

  describe "the four cases" do
    test "1: a step resting on its open question waits on its answerer; answered, it clears and counts again",
         ctx do
      [{n, act} | _] = held = for _ <- 1..4, do: handed(ctx)
      w = step(ctx)
      open_every(ctx)
      assert waits(ctx, w) == "waiting for a code slot (4 of 4)"

      q = ask(ctx, n, act)
      # Working on, not resting: no input, and the slot kept.
      assert input(ctx, n) == []
      assert words(ctx) =~ "code: 4 of 4"

      assert {:ok, :rested} = Queue.rest_step(ctx.h, n, act, "k/t1")

      assert [%{kind: "question", act: ^act, question: ^q, task: nil, who: who}] = input(ctx, n)
      assert who == ctx.witness

      # Its slot frees, the next candidate is offered, and the line says why.
      others = held |> tl() |> Enum.map_join(", ", &elem(&1, 1))

      assert words(ctx) ==
               "code: 3 of 4 (#{others}), not counting #{act} (waiting on input); docs: 0 of 4"

      assert waits(ctx, w) == nil
      assert %{view: "ready", slot_wait: nil} = card(ctx, w)

      holdings = Queue.coder_holdings(ctx.id)
      assert Enum.map(holdings.code.input, & &1.act) == [act]
      assert Enum.map(holdings.code.ready, & &1.act) == [elem(w, 1)]

      :ok = Sunna.queue_answer_question(ctx.h, n, q, "The draft's, as it is.", ctx.andrew)
      assert input(ctx, n) == []
      assert words(ctx) =~ "code: 4 of 4"
      assert waits(ctx, w) == "waiting for a code slot (4 of 4)"
    end

    test "2: a finish held by a filing in triage waits on triage and frees its slot; the accept clears it",
         ctx do
      [{s, act} | _] = held = for _ <- 1..4, do: handed(ctx)
      w = step(ctx)
      open_every(ctx)
      f = file(ctx, "found", %{task: s, act: act})

      # Filed, not yet finished: the step still works, and counts.
      assert input(ctx, s) == []
      assert words(ctx) =~ "code: 4 of 4"

      :ok = Sunna.queue_finish(ctx.h, s, act, %{note: "built"}, ctx.andrew)
      # A held finish is no status: the step stays ready or active, its close recorded.
      assert %{view: view, held_close: %{"why" => "triage"}} = card(ctx, {s, act})
      assert view in ["ready", "active"]
      assert [%{kind: "triage", act: ^act, task: ^f, who: nil, question: nil}] = input(ctx, s)
      assert words(ctx) =~ "code: 3 of 4"
      assert words(ctx) =~ "not counting #{act} (waiting on input)"
      assert %{view: "ready", slot_wait: nil} = card(ctx, w)
      assert length(held) == 4

      assert {:ok, ^f} = accept(ctx, f)
      assert input(ctx, s) == []
      refute words(ctx) =~ "waiting on input"
    end

    test "3: a questionable mark waits on its answerer; answered, it clears", ctx do
      {n, _act} = step(ctx)

      assert {:ok, _} =
               Sunna.queue_action(
                 ctx.h,
                 "mark",
                 %{"task" => n, "question" => "Still needed?"},
                 ctx.andrew
               )

      assert [%{kind: "mark", act: nil, who: who}] = input(ctx, n)
      assert who == ctx.witness

      assert {:ok, _} =
               Sunna.queue_action(
                 ctx.h,
                 "mark_answer",
                 %{"task" => n, "answer" => "proceed", "note" => "yes"},
                 ctx.andrew
               )

      assert input(ctx, n) == []
    end

    test "4: a source waiting on its own spin-off in triage waits on triage; accepted, it clears",
         ctx do
      {s, act} = step(ctx, [[%{name: "Draft", type: "draft", assignee: ctx.lily}]])
      :ok = Sunna.queue_take(ctx.h, s, act, ctx.me)
      f = file(ctx, "needed", %{task: s, act: act}, %{source_waits: true})

      assert Enum.any?(input(ctx, s), &match?(%{kind: "spin_off", task: ^f, who: nil}, &1))

      assert {:ok, ^f} = accept(ctx, f)
      refute Enum.any?(input(ctx, s), &(&1.kind == "spin_off"))
    end
  end

  # Her line's checks asked, still waiting to run.
  defp checks(ctx) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and j.state in ["available", "scheduled"],
          select: j.args
        )
      )
    end)
    |> Enum.filter(&(&1["resident_id"] == ctx.id and &1["turn"] == "check"))
  end

  defp clear_jobs do
    Scope.platform(fn ->
      Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end

  test "a rest and a held finish each free a slot, so each asks her line's check at once", ctx do
    {n, act} = handed(ctx)
    _q = ask(ctx, n, act)
    # The setup's own moves ask too; their asks land first.
    assert [_ | _] = eventually(fn -> checks(ctx) end)
    clear_jobs()
    assert {:ok, :rested} = Queue.rest_step(ctx.h, n, act, "k/t1")
    assert [_ | _] = eventually(fn -> checks(ctx) end)

    {s, a} = handed(ctx)
    _f = file(ctx, "found", %{task: s, act: a})
    assert [_ | _] = eventually(fn -> checks(ctx) end)
    clear_jobs()
    :ok = Sunna.queue_finish(ctx.h, s, a, %{note: "built"}, ctx.andrew)
    assert [_ | _] = eventually(fn -> checks(ctx) end)
  end

  test "a plain ready review and a working step with an open question are not waiting on input",
       ctx do
    {n, act} =
      step(ctx, [
        [%{name: "Draft", type: "draft", assignee: ctx.lily}],
        [%{name: "Review", type: "review", assignee: ctx.witness}]
      ])

    :ok = Sunna.queue_take(ctx.h, n, act, ctx.me)
    _q = ask(ctx, n, act)
    assert input(ctx, n) == []

    {m, draft} =
      step(ctx, [
        [%{name: "Draft", type: "draft", assignee: ctx.lily}],
        [%{name: "Review", type: "review", assignee: ctx.witness}]
      ])

    :ok = Sunna.queue_take(ctx.h, m, draft, ctx.me)
    :ok = Sunna.queue_finish(ctx.h, m, draft, %{note: "drafted"}, ctx.me)
    assert Enum.any?(List.flatten(Reads.task(ctx.h, m).layers), &(&1.view == "ready"))
    assert input(ctx, m) == []
  end

  # A step as a card carries it: the facts the count and the input both read.
  defp step_gen do
    gen all(
          view <- member_of(~w(ready active waiting done skipped blocked failed listening)),
          handed <- boolean(),
          resting <- boolean(),
          asked <- list_of(member_of(["witness:w", "resident:r"]), max_length: 2),
          held <- member_of([nil, %{}, %{"why" => "triage"}, %{"why" => "spin_off"}]),
          by <- list_of(integer(1..9), max_length: 2)
        ) do
      rest =
        if resting,
          do: %{
            since: nil,
            questions: Enum.map(Enum.with_index(asked), fn {_, i} -> "1.1/q#{i + 1}" end),
            asked:
              Enum.map(Enum.with_index(asked), fn {a, i} ->
                %{citation: "1.1/q#{i + 1}", answerer: a}
              end)
          }

      %{act: "1.1", view: view, handed_off: handed, rest: rest, held_close: held, held_by: by}
    end
  end

  property "no step is both counted against a slot and freed by waiting on input" do
    check all(s <- step_gen()) do
      waiting = Rules.input_step(s) != []
      refute Slots.counted?(s) and waiting
      # A live handed-off step is exactly one of the two.
      if Slots.live?(s), do: assert(Slots.counted?(s) != waiting)
      assert Input.frees_slot?(s) == waiting
    end
  end
end
