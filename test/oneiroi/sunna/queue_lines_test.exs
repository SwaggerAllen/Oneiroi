defmodule Oneiroi.Sunna.QueueLinesTest do
  @moduledoc """
  What a closed task says happened, each note from its own event
  (sunna#147), on its page, the index document and her tool; and what a
  card says of who holds it and since when, from the rows (sunna#148).
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat.Household.QueueIndex
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.Queues

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id
    l = Actor.new(:resident, lily.id)
    :ok = Queues.open_project(h, %{slug: "p", name: "P"}, l)

    %{
      h: h,
      l: l,
      s: Actor.new(:resident, scarlett.id),
      w: Actor.new(:witness, witness.id),
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}"
    }
  end

  defp open(ctx, slug, layers \\ nil) do
    {:ok, n} =
      Queues.open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "done",
          layers:
            layers ||
              [
                [%{name: "One", type: "draft", assignee: ctx.a_lily}],
                [%{name: "Two", type: "draft", assignee: ctx.a_lily}]
              ]
        },
        ctx.l
      )

    n
  end

  defp finish_all(ctx, n) do
    :ok = Queues.finish(ctx.h, n, "#{n}.1", %{}, ctx.l)
    :ok = Queues.finish(ctx.h, n, "#{n}.2", %{}, ctx.l)
  end

  defp line(ctx, n), do: QueueReads.task(ctx.h, n).closed

  defp index(ctx, n),
    do: QueueIndex.text(QueueReads.task(ctx.h, n), %{})

  defp lines_of(ctx, tasks), do: QueueReads.closed_lines(ctx.h, tasks)

  describe "the closed line" do
    test "the five forms, each note from its own event", ctx do
      complete = open(ctx, "complete")
      finish_all(ctx, complete)

      dropped = open(ctx, "dropped")
      :ok = Queues.drop(ctx.h, dropped, "not needed", ctx.l)

      archived_complete = open(ctx, "archived-complete")
      finish_all(ctx, archived_complete)
      :ok = Queues.archive(ctx.h, archived_complete, "made twice", ctx.l)

      archived_dropped = open(ctx, "archived-dropped")
      :ok = Queues.drop(ctx.h, archived_dropped, "out of scope", ctx.l)
      :ok = Queues.archive(ctx.h, archived_dropped, "made by mistake", ctx.l)

      archived_open = open(ctx, "archived-open")
      :ok = Queues.archive(ctx.h, archived_open, "a typo of a task", ctx.l)

      expected = %{
        complete => "complete: every layer done or skipped",
        dropped => "dropped: not needed",
        archived_complete => "complete: every layer done or skipped · archived: made twice",
        archived_dropped => "dropped: out of scope · archived: made by mistake",
        archived_open => "dropped at archiving: a typo of a task · archived: a typo of a task"
      }

      for {n, words} <- expected do
        assert line(ctx, n) == words
        # The index document's status line and her tool's first line.
        assert index(ctx, n) =~ "· #{words}"
      end

      # The task row's note is the archive's, which overwrote the drop's;
      # the line never reads it.
      assert QueueReads.task(ctx.h, archived_dropped).task.note == "made by mistake"

      # The overview's rows carry the lines too (an archived task is in
      # no list, read by its number).
      tasks = QueueReads.tasks(ctx.h)
      assert %{^complete => _, ^dropped => _} = lines_of(ctx, tasks)
      refute Enum.any?(tasks, &(&1.number == archived_open))
      assert QueueReads.task(ctx.h, archived_open).task.archived_at
    end

    test "reopened it reads open; completed again, its latest completion", ctx do
      n = open(ctx, "again")
      finish_all(ctx, n)
      assert line(ctx, n) == "complete: every layer done or skipped"

      :ok = Queues.reopen(ctx.h, n, "#{n}.2", "one more pass", ctx.l)
      assert line(ctx, n) == nil
      assert index(ctx, n) =~ "· open"

      :ok = Queues.finish(ctx.h, n, "#{n}.2", %{}, ctx.l)
      assert line(ctx, n) == "complete: every layer done or skipped"
    end

    test "a dropped task cannot be reopened, so its line is final", ctx do
      n = open(ctx, "final")
      :ok = Queues.finish(ctx.h, n, "#{n}.1", %{}, ctx.l)
      :ok = Queues.drop(ctx.h, n, "stopped", ctx.l)

      assert {:error, %{site: :sunna_queue_task_dropped}} =
               Queues.reopen(ctx.h, n, "#{n}.1", "back", ctx.l)

      assert line(ctx, n) == "dropped: stopped"
    end
  end

  describe "the card" do
    defp card(ctx, n, act) do
      ctx.h
      |> QueueReads.activities(%{who: "anyone"})
      |> Enum.find(&(&1.task == n and &1.act == act))
    end

    test "taken comes from the latest take, never a reopen, and a re-take resets it", ctx do
      n = open(ctx, "taken")
      m = open(ctx, "other")
      act = "#{n}.1"

      # Several tasks of one holder: never matched by act id alone.
      :ok = Queues.take(ctx.h, m, "#{m}.1", ctx.l)
      :ok = Queues.take(ctx.h, n, act, ctx.l)
      %{taken_at: first, line: nil} = card(ctx, n, act)
      assert %DateTime{} = first
      assert card(ctx, m, "#{m}.1").taken_at != nil

      :ok = Queues.fail(ctx.h, n, act, "the build broke", ctx.l)
      assert card(ctx, n, act).taken_at == nil
      :ok = Queues.reopen(ctx.h, n, act, "fixed", ctx.l)
      assert card(ctx, n, act).taken_at == nil

      :ok = Queues.take(ctx.h, n, act, ctx.l)
      %{taken_at: again} = card(ctx, n, act)
      assert DateTime.compare(again, first) != :lt
    end

    test "an active step with no take of its own has no taken time", ctx do
      n =
        open(ctx, "review", [
          [
            %{name: "Review", type: "review", assignee: ctx.a_scarlett, artifact: "lily:design/x"}
          ],
          [%{name: "After", type: "draft", assignee: ctx.a_lily}]
        ])

      # Approved on a merge's watch, a review is active with no take
      # (sunna#118); here a ready review simply stays untaken.
      assert %{view: "ready", taken_at: nil} = card(ctx, n, "#{n}.1")
    end

    test "another's taken step says whose, and the server still refuses the take", ctx do
      n =
        open(ctx, "hers", [
          [%{name: "One", type: "draft", assignee: "unknown"}],
          [%{name: "Two", type: "draft", assignee: ctx.a_lily}]
        ])

      :ok = Queues.take(ctx.h, n, "#{n}.1", ctx.s)
      assert %{assignee: who, view: "active", taken_at: %DateTime{}} = card(ctx, n, "#{n}.1")
      assert who == ctx.a_scarlett

      assert {:error, %{kind: :sunna_queue_not_ready}} =
               Queues.take(ctx.h, n, "#{n}.1", ctx.l)
    end
  end
end
