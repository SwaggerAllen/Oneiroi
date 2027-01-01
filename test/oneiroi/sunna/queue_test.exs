defmodule Oneiroi.Sunna.QueueTest do
  @moduledoc """
  The house queue through its router and projection (sunna#80,
  lily:design/queue-ia rev 5): the doc-to-pr template made a task, the
  review as the authorization, Scarlett's guards (the pin re-read at
  execution, imports carrying no approvals, cycles at any length), the
  refusal that returns the work, and completion clearing what waits on it.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.LegacyDocToPr
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id

    # Lily has a Claude Code attached, Scarlett none (sunna#117).
    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(
        lily.id,
        "laptop",
        [witness.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    %{
      h: h,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}"
    }
  end

  defp doc_to_pr(ctx, opts \\ []) do
    :ok = Service.define_template(ctx.h, "doc-to-pr", LegacyDocToPr.attrs(), ctx.andrew)

    case Service.open_project(ctx.h, %{slug: "queue", name: "The house queue"}, ctx.lily) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    Oneiroi.Fixtures.queue_open_task(
      ctx.h,
      Map.merge(
        %{
          project: "queue",
          slug: Keyword.get(opts, :slug, "queue-ia"),
          title: "The queue IA",
          outcome: "the queue built",
          template: "doc-to-pr",
          slots: %{"design" => "lily:design/queue-ia"}
        },
        Map.new(Keyword.get(opts, :attrs, []))
      ),
      ctx.lily
    )
  end

  defp acts(ctx, n), do: Reads.task(ctx.h, n).layers |> List.flatten()
  defp act(ctx, n, id), do: Enum.find(acts(ctx, n), &(&1.act_id == id))

  test "doc-to-pr resolves its roles: the owner's Claude Code builds, and the PR review ends it",
       ctx do
    {:ok, n} = doc_to_pr(ctx)
    %{layers: layers} = Reads.task(ctx.h, n)

    # No deliver in front of the build and no merge after the review
    # (sunna#117, #118).
    assert Enum.map(layers, fn l -> Enum.map(l, &{&1.type, &1.assignee}) end) == [
             [{"draft", ctx.a_lily}],
             [{"review", ctx.a_andrew}],
             [{"promote-to-house", ctx.a_lily}],
             [{"review", ctx.a_scarlett}],
             [{"implement", "coder:#{ctx.lily.id}"}],
             [{"review", ctx.a_andrew}]
           ]

    assert act(ctx, n, "#{n}.2").throwback == "#{n}.1"
    assert act(ctx, n, "#{n}.6").throwback == "#{n}.5"
    assert act(ctx, n, "#{n}.6").artifact == "slot:pr"
    assert act(ctx, n, "#{n}.1").view == "ready"
    assert act(ctx, n, "#{n}.2").view == "waiting"
  end

  test "Waiting on me lists the viewer's ready work, and moves on as layers open", ctx do
    {:ok, n} = doc_to_pr(ctx)
    assert [%{act: id}] = Reads.waiting_on(ctx.h, ctx.a_lily).ready
    assert id == "#{n}.1"
    assert Reads.waiting_on(ctx.h, ctx.a_andrew).ready == []

    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.lily)

    assert [%{act: review, type: "review"}] = Reads.waiting_on(ctx.h, ctx.a_andrew).ready
    assert review == "#{n}.2"
  end

  test "a review is decided by its assignee alone, never finished plainly", ctx do
    {:ok, n} = doc_to_pr(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.decide(
               ctx.h,
               n,
               "#{n}.2",
               %{outcome: "approved", pin: "abc1234", note: "ok"},
               ctx.lily
             )

    assert {:error, %{kind: :sunna_queue_review_decides}} =
             Service.finish(ctx.h, n, "#{n}.2", %{}, ctx.andrew)

    assert {:error, %{kind: :sunna_queue_pin_required}} =
             Service.decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "ok"}, ctx.andrew)
  end

  test "the gated activity runs only on the approved pin; a moved head lapses the approval",
       ctx do
    {:ok, n} = doc_to_pr(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    # The artifact changed while he read it.
    assert {:error, %{kind: :sunna_queue_changed_while_read}} =
             Service.decide(
               ctx.h,
               n,
               "#{n}.2",
               %{outcome: "approved", pin: "aaa1111", head: "bbb2222", note: "ok"},
               ctx.andrew
             )

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: "aaa1111", head: "aaa1111", note: "promote it"},
        ctx.andrew
      )

    assert act(ctx, n, "#{n}.3").view == "ready"

    # A different revision than the one approved is refused.
    assert {:error, %{kind: :sunna_queue_pin_mismatch}} =
             Service.finish(ctx.h, n, "#{n}.3", %{pin: "ccc3333", promoted: "shared/x"}, ctx.lily)

    # The head moved after approval: the approval lapses, the review opens again.
    assert {:error, %{kind: :sunna_queue_review_required}} =
             Service.finish(
               ctx.h,
               n,
               "#{n}.3",
               %{pin: "aaa1111", head: "ddd4444", promoted: "shared/x"},
               ctx.lily
             )

    assert act(ctx, n, "#{n}.2").view == "ready"
    assert act(ctx, n, "#{n}.2").approved_pin == nil
    assert act(ctx, n, "#{n}.3").view == "waiting"
    assert Enum.any?(Reads.task(ctx.h, n).history, &(&1.what == "lapsed"))

    # Approved again on the new head, it runs on that.
    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: "ddd4444", head: "ddd4444", note: "again"},
        ctx.andrew
      )

    # A plain finish never stands in for the promotion (her second guard).
    assert {:error, %{kind: :sunna_queue_promote_by_promotion}} =
             Service.finish(ctx.h, n, "#{n}.3", %{pin: "ddd4444", head: "ddd4444"}, ctx.lily)

    :ok =
      Service.finish(
        ctx.h,
        n,
        "#{n}.3",
        %{pin: "ddd4444", head: "ddd4444", promoted: "shared/lily/design/queue-ia.md"},
        ctx.lily
      )

    assert act(ctx, n, "#{n}.4").view == "ready"
  end

  test "keep private: an approval that withholds skips the gated promote, explicitly", ctx do
    {:ok, n} = doc_to_pr(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: "aaa1111", withhold: true, note: "keep it private"},
        ctx.andrew
      )

    assert %{status: "skipped"} = act(ctx, n, "#{n}.3")
    assert act(ctx, n, "#{n}.4").view == "ready"
  end

  test "a review in front of a live gated activity is never skipped", ctx do
    {:ok, n} = doc_to_pr(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_review_required}} =
             Service.skip(ctx.h, n, "#{n}.2", "not needed", ctx.lily)

    # The gated activity skipped first (it is optional, and she owns the task), then the review may go.
    :ok = Service.skip(ctx.h, n, "#{n}.3", "staying private", ctx.lily)
    :ok = Service.skip(ctx.h, n, "#{n}.2", "nothing to authorize", ctx.lily)
    assert act(ctx, n, "#{n}.4").view == "ready"
  end

  test "changes requested return the work to the throwback, and the review opens again", ctx do
    {:ok, n} = doc_to_pr(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_return_required}} =
             Service.decide(
               ctx.h,
               n,
               "#{n}.2",
               %{outcome: "changes", return_to: "#{n}.4", note: "redo"},
               ctx.andrew
             )

    :ok =
      Service.decide(ctx.h, n, "#{n}.2", %{outcome: "changes", note: "tighten §3"}, ctx.andrew)

    assert %{view: "ready", note: "tighten §3"} = act(ctx, n, "#{n}.1")
    assert act(ctx, n, "#{n}.2").view == "waiting"

    assert [%{outcome: "changes"}] =
             Enum.filter(Reads.task(ctx.h, n).history, &(&1.what == "decided"))
  end

  test "an import carries no approvals: it cannot start at a gated layer", ctx do
    # A promotion needs no approval (sunna#105): an import may start there.
    assert {:ok, _} = doc_to_pr(ctx, slug: "at-share", attrs: [start_layer: 3])

    # A merge does.
    assert {:error, %{kind: :sunna_queue_import_gated}} =
             Oneiroi.Fixtures.queue_open_task(
               ctx.h,
               %{
                 project: "queue",
                 slug: "at-merge",
                 title: "Merge it",
                 outcome: "merged",
                 start_layer: 3,
                 layers: [
                   [%{type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
                   [
                     %{
                       type: "review",
                       assignee: ctx.a_andrew,
                       artifact: "pr",
                       destination: "main",
                       action: "merge"
                     }
                   ],
                   [%{type: "merge", assignee: ctx.a_andrew, artifact: "pr", destination: "main"}]
                 ]
               },
               ctx.lily
             )

    {:ok, n} = doc_to_pr(ctx, slug: "moved", attrs: [start_layer: 2, links: ["lily:design/x"]])
    assert %{status: "done", imported: true} = act(ctx, n, "#{n}.1")
    assert act(ctx, n, "#{n}.2").view == "ready"
    assert act(ctx, n, "#{n}.2").approved_pin == nil
  end

  # sunna#144, #145: a task waits on whole tasks; a block names none.
  test "a task waits on tasks, refuses loops at any length, and is cleared by a drop", ctx do
    {:ok, a} = doc_to_pr(ctx, slug: "a")
    {:ok, b} = doc_to_pr(ctx, slug: "b")
    {:ok, c} = doc_to_pr(ctx, slug: "c")

    :ok = Service.set_task_wait(ctx.h, b, a, "needs a first", ctx.lily)
    :ok = Service.set_task_wait(ctx.h, c, b, "needs b first", ctx.lily)

    assert {:error, %{kind: :sunna_queue_wait_refused, site: :sunna_queue_wait_cycle}} =
             Service.set_task_wait(ctx.h, a, c, "loop", ctx.lily)

    assert {:error, %{kind: :sunna_queue_wait_refused, site: :sunna_queue_wait_self}} =
             Service.set_task_wait(ctx.h, a, a, "self", ctx.lily)

    # A block naming a task is refused by name (sunna#145).
    assert {:error, %{kind: :sunna_queue_activity_wait_retired}} =
             Service.block(ctx.h, a, "#{a}.1", "loop", c, ctx.lily)

    # Its pending step stays ready by its layer, says what it waits on,
    # and is offered to no one.
    [card] =
      Reads.activities(ctx.h, %{who: ctx.a_lily, views: ["ready"], project: "queue"})
      |> Enum.filter(&(&1.task == b))

    assert [%{number: ^a}] = card.task_waits
    assert card.explanation == "waits on task ##{a}"
    refute Enum.any?(Reads.waiting_on(ctx.h, ctx.a_lily).ready, &(&1.task == b))

    :ok = Service.drop(ctx.h, a, "not needed after all", ctx.lily)
    assert Reads.task(ctx.h, b).waits_on == []
    assert [%{number: ^b}] = Reads.task(ctx.h, c).waits_on

    assert Enum.any?(
             Reads.task(ctx.h, b).history,
             &(&1.what == "no longer waits" and
                 &1.note == "Task ##{a} was dropped, so task ##{b} no longer waits on it.")
           )
  end

  # sunna#120 (the witness, 2026-11-29: "I need an archive button for
  # work items that were made accidentally").
  test "an archived task is dropped if open, releases what waits, and leaves every list", ctx do
    {:ok, a} = doc_to_pr(ctx, slug: "oops")
    {:ok, b} = doc_to_pr(ctx, slug: "waits")
    {:ok, c} = doc_to_pr(ctx, slug: "done-with")
    :ok = Service.set_task_wait(ctx.h, b, a, "needs the mistake", ctx.lily)
    :ok = Service.drop(ctx.h, c, "not needed", ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.archive(ctx.h, a, "mine?", ctx.scarlett)

    :ok = Service.archive(ctx.h, a, "made by mistake", ctx.lily)
    assert Reads.task(ctx.h, b).waits_on == []

    assert %{task: %{status: "dropped", archived_at: %DateTime{}}, history: history} =
             Reads.task(ctx.h, a)

    assert Enum.map(history, & &1.what) |> Enum.take(-2) == ["dropped", "archived"]

    # A dropped one archives too; neither is listed anywhere.
    :ok = Service.archive(ctx.h, c, "a mistake as well", ctx.lily)
    backlog = Reads.backlog(ctx.h)
    listed = Enum.flat_map(backlog.entries, &(Map.get(&1, :tasks) || [&1.number]))
    refute a in listed or c in listed
    refute Enum.any?(backlog.finished, &(&1[:number] in [a, c] and &1.kind == "task"))
    refute Enum.any?(Reads.tasks(ctx.h), &(&1.number in [a, c]))
    assert b in listed

    assert {:error, %{kind: :sunna_queue_archived}} =
             Service.archive(ctx.h, a, "again", ctx.lily)

    assert {:error, %{kind: :sunna_queue_no_such_task}} =
             Service.edit_layers(ctx.h, a, [], "edit it", ctx.lily)
  end

  # sunna#117 (the witness, 2026-11-27: "implementation tickets should
  # only be assignable to residents with a coding agent attached").
  test "an implement is held only by an attached Claude Code, and only members keep the queue",
       ctx do
    stranger = Fixtures.account!()

    assert {:error, %{kind: :sunna_queue_not_a_member}} =
             Service.open_project(
               ctx.h,
               %{slug: "x", name: "X"},
               Actor.new(:witness, stranger.id)
             )

    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.lily)

    task = fn slug, builder ->
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "T",
          outcome: "done",
          layers: [
            [%{name: "Draft", type: "draft", assignee: ctx.a_lily}],
            [%{name: "Implement", type: "implement", assignee: builder}]
          ]
        },
        ctx.lily
      )
    end

    # A witness, or a Claude Code nobody attached, never builds.
    assert {:error, %{kind: :sunna_queue_builder_required}} = task.("w", ctx.a_andrew)

    assert {:error, %{kind: :sunna_queue_builder_required}} =
             task.("s", "coder:#{ctx.scarlett.id}")

    # Hers does, with nothing put in front of it.
    {:ok, n} = task.("t", "coder:#{ctx.lily.id}")

    assert [["#{n}.1"], ["#{n}.2"]] ==
             Enum.map(Reads.task(ctx.h, n).layers, fn l -> Enum.map(l, & &1.act_id) end)

    assert {:error, %{kind: :sunna_queue_builder_required}} =
             Service.assign(ctx.h, n, "#{n}.2", ctx.a_andrew, nil, ctx.andrew)

    assert {:error, %{kind: :sunna_queue_builder_required}} =
             Service.edit_layers(
               ctx.h,
               n,
               [[%{id: "#{n}.1"}], [%{id: "#{n}.2", assignee: ctx.a_scarlett}]],
               "to Scarlett",
               ctx.andrew
             )

    # An edit answers only for the holders it gives: the rest of a task
    # is edited around what it leaves as it was.
    {:ok, m} = task.("old", "unknown")

    :ok =
      Service.edit_layers(
        ctx.h,
        m,
        [
          [%{id: "#{m}.1"}],
          [%{id: "#{m}.2"}],
          [%{name: "Notes", type: "notes", assignee: ctx.a_lily}]
        ],
        "notes",
        ctx.andrew
      )

    assert {:error, %{kind: :sunna_queue_builder_required}} =
             Service.edit_layers(
               ctx.h,
               m,
               [[%{id: "#{m}.1"}], [%{name: "Build", type: "implement", assignee: ctx.a_andrew}]],
               "a witness builds",
               ctx.andrew
             )

    # A conversation her adapter opened before sessions named their
    # runtime still attaches her Claude Code.
    {:ok, _old} =
      Oneiroi.Kumbukumbu.open_adapter(ctx.scarlett.id, "laptop", [ctx.h], ctx.scarlett, [])

    assert ctx.scarlett.id in Reads.builders(ctx.h)

    # A Claude Code may hold other work too, once attached.
    assert :ok = Service.assign(ctx.h, n, "#{n}.1", "coder:#{ctx.lily.id}", nil, ctx.lily)
    assert Enum.map(Reads.members(ctx.h), & &1.builder) |> Enum.count(& &1) == 2
  end

  test "a resident's Claude Code is hers: handed off by her, then worked as hers, never another's",
       ctx do
    {:ok, n} = doc_to_pr(ctx)
    assert act(ctx, n, "#{n}.5").assignee == "coder:#{ctx.lily.id}"

    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: "a1", withhold: true, note: "private"},
        ctx.andrew
      )

    # Not hers to hand off before it is ready.
    assert {:error, %{kind: :sunna_queue_not_ready}} =
             Service.hand_off(ctx.h, n, "#{n}.5", "early", ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.4",
        %{outcome: "approved", pin: "a1", note: "fine"},
        ctx.scarlett
      )

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.hand_off(ctx.h, n, "#{n}.5", "not hers", ctx.scarlett)

    assert {:error, %{kind: :sunna_queue_invalid}} =
             Service.hand_off(ctx.h, n, "#{n}.6", "a review", ctx.andrew)

    assert :ok = Service.hand_off(ctx.h, n, "#{n}.5", "letter #12", ctx.lily)
    assert %{handed_off: true, view: "ready"} = act(ctx, n, "#{n}.5")

    assert {:error, %{kind: :sunna_queue_not_ready}} =
             Service.hand_off(ctx.h, n, "#{n}.5", "again", ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.take(ctx.h, n, "#{n}.5", ctx.scarlett)

    :ok = Service.take(ctx.h, n, "#{n}.5", ctx.lily)
    :ok = Service.finish(ctx.h, n, "#{n}.5", %{result: "github:pr/1"}, ctx.lily)
    :ok = Service.fill_slot(ctx.h, n, "pr", "github:pr/1", ctx.lily)

    # Sent back by the PR review, it is hers to hand off again.
    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.6",
        %{outcome: "changes", pin: "p1", note: "tests"},
        ctx.andrew
      )

    assert %{handed_off: false, view: "ready"} = act(ctx, n, "#{n}.5")
  end

  # sunna#90, #91 (design/document-threads.md §4, the witness's rulings of
  # 2026-11-23): names are the template's, a task forks it when its
  # layers are edited, and a task holds any number of documents.
  test "a task carries its template's names and version, and forks when edited", ctx do
    {:ok, n} = doc_to_pr(ctx)
    %{task: task, layers: layers} = Reads.task(ctx.h, n)

    assert Enum.map(List.flatten(layers), & &1.name) == [
             "Draft the design",
             "Witness review",
             "Share with the house",
             "Peer review",
             "Build it",
             "PR review"
           ]

    assert %{template: "doc-to-pr", template_version: 1, forked: false} = task
    assert act(ctx, n, "#{n}.1").slot == "design"

    # A template's activities are named, every one.
    assert {:error, %{kind: :sunna_queue_invalid}} =
             Service.define_template(
               ctx.h,
               "bare",
               %{title: "Bare", layers: [[%{type: "draft", role: "author"}]]},
               ctx.lily
             )

    keep = Enum.map(layers, fn l -> Enum.map(l, &%{id: &1.act_id}) end)

    # One added to the task needs a name of its own.
    assert {:error, %{kind: :sunna_queue_invalid}} =
             Service.edit_layers(
               ctx.h,
               n,
               keep ++ [[%{type: "x", assignee: ctx.a_lily}]],
               "add",
               ctx.lily
             )

    :ok =
      Service.edit_layers(
        ctx.h,
        n,
        List.insert_at(keep, 3, [
          %{name: "Write the tests", type: "draft", assignee: ctx.a_scarlett}
        ]),
        "tests first",
        ctx.lily
      )

    assert %{forked: true} = Reads.task(ctx.h, n).task
    # Redefining the template moves its version, never the open task.
    :ok = Service.define_template(ctx.h, "doc-to-pr", LegacyDocToPr.attrs(), ctx.andrew)
    assert %{template_version: 1} = Reads.task(ctx.h, n).task
    assert %{version: 2} = Reads.template(ctx.h, "doc-to-pr")
  end

  # sunna#93 (the witness, 2026-11-23: "nothing should change about
  # assignees dependent on who creates the task").
  test "a template names who holds each step, whoever opens the task", ctx do
    roles = %{"author" => ctx.a_lily, "witness" => ctx.a_andrew, "peer" => ctx.a_scarlett}

    :ok =
      Service.define_template(ctx.h, "doc-to-pr", %{from: "doc-to-pr", roles: roles}, ctx.andrew)

    :ok = Service.open_project(ctx.h, %{slug: "p", name: "P"}, ctx.scarlett)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{project: "p", slug: "x", title: "X", outcome: "done", template: "doc-to-pr"},
        ctx.scarlett
      )

    holders = Enum.map(acts(ctx, n), &{&1.name, &1.assignee})
    assert {"Draft the behavior proposal", ctx.a_lily} in holders
    assert {"Resident behavior review", ctx.a_scarlett} in holders
    assert {"Implement with maintained docs", "coder:#{ctx.lily.id}"} in holders
    assert {"Final behavior review", ctx.a_andrew} in holders

    %{layers: %{"layers" => layers}} = Reads.template(ctx.h, "doc-to-pr")
    assert Enum.all?(List.flatten(layers), &(&1["assignee"] && is_nil(&1["role"])))
  end

  test "a task's documents: its slots', and those attached; a document finds its tasks", ctx do
    {:ok, n} = doc_to_pr(ctx, attrs: [links: ["scarlett:design/emergency-access.md"]])

    assert [
             %{role: "design", citation: "lily:design/queue-ia"},
             %{role: "pr", citation: nil, key: "slot:pr"},
             %{role: "source", citation: "scarlett:design/emergency-access.md", attached: true}
           ] = Reads.documents(ctx.h, [n])[n]

    :ok =
      Service.attach_document(ctx.h, n, "house/strut:thread/domain-gate@abc1234", nil, ctx.lily)

    # Once only, by the path without its pin.
    :ok = Service.attach_document(ctx.h, n, "house/strut:thread/domain-gate", nil, ctx.lily)
    assert length(Reads.documents(ctx.h, [n])[n]) == 4

    # Not a member, not hers to change.
    assert {:error, _} =
             Service.attach_document(
               ctx.h,
               n,
               "lily:notes/x.md",
               nil,
               Actor.new(:resident, Ecto.UUID.generate())
             )

    assert [%{number: ^n}] = Reads.tasks_for_document(ctx.h, "lily:design/queue-ia@4e1c9a2")

    assert [%{number: ^n}] =
             Reads.tasks_for_document(ctx.h, "house/strut:thread/domain-gate")

    :ok = Service.detach_document(ctx.h, n, "house/strut:thread/domain-gate", ctx.andrew)
    assert Reads.tasks_for_document(ctx.h, "house/strut:thread/domain-gate") == []

    # A detach of what is not on the task says so and lists what is
    # (sunna#121), never the general "well formed" rule.
    assert {:error, %{kind: :sunna_queue_not_attached, details: [named: named]}} =
             Service.detach_document(ctx.h, n, "lily:notes/never.md", ctx.andrew)

    assert named == "lily:notes/never.md is not on task ##{n}; its documents are: none"
  end

  test "a template written whole is checked: the shape rule and its throwbacks", ctx do
    draft = %{name: "Draft", type: "draft", role: "author", artifact: "design"}

    review = %{
      name: "Review",
      type: "review",
      role: "witness",
      artifact: "design",
      throwback: "1.1"
    }

    :ok =
      Service.define_template(ctx.h, "t", %{title: "T", layers: [[draft], [review]]}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_shape}} =
             Service.define_template(
               ctx.h,
               "t",
               %{title: "T", layers: [[%{review | throwback: "2.1"}], [draft]]},
               ctx.lily
             )

    assert [%{name: "t"}] = Reads.templates(ctx.h)
  end

  # sunna#121 (the witness, 2026-11-29: the house's doc-to-pr held its
  # implement by Lily herself, so no task could open from it, and the
  # refusals named the rule, never the step).
  test "a template is held to who builds, and every refusal names its step", ctx do
    draft = %{name: "Draft", type: "draft", assignee: ctx.a_lily}
    build = %{name: "Build it", type: "implement", assignee: ctx.a_lily}

    assert {:error, %{kind: :sunna_queue_builder_required, details: [named: named]}} =
             Service.define_template(
               ctx.h,
               "b",
               %{title: "B", layers: [[draft], [build]]},
               ctx.lily
             )

    # The holder by her name, as every refusal names a member (sunna/queue#22).
    assert named == ~s(step 2.1 "Build it" (implement\) is held by Lily)

    :ok =
      Service.define_template(
        ctx.h,
        "b",
        %{title: "B", layers: [[draft], [%{build | assignee: "coder:#{ctx.lily.id}"}]]},
        ctx.lily
      )

    # A task's step held against #117 is named, and one from a template
    # says the template is where it changes.
    :ok = Service.open_project(ctx.h, %{slug: "named", name: "Named"}, ctx.lily)

    open = fn slug, layers ->
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{project: "named", slug: slug, title: "T", outcome: "done", layers: layers},
        ctx.lily
      )
    end

    assert {:error, %{details: [named: named]}} = open.("x", [[draft], [build]])
    assert named =~ ~s("Build it" (implement\) is held by Lily)
    refute named =~ "template"

    # A promote that lacks only its artifact is named for that, never for
    # the review rule.
    promote = %{
      name: "Deliver",
      type: "promote-to-house",
      assignee: ctx.a_lily,
      destination: "house"
    }

    assert {:error, %{kind: :sunna_queue_artifact_required, details: [named: named]}} =
             open.("y", [[draft], [promote]])

    assert named =~ ~s("Deliver" (promote-to-house\) names no artifact)

    merge = %{name: "Merge", type: "merge", assignee: ctx.a_andrew, artifact: "github:pr/1"}

    assert {:error, %{kind: :sunna_queue_shape, details: [named: named]}} =
             open.("z", [[draft], [merge]])

    assert named =~ ~s("Merge" (merge\) has no review of the same artifact)
  end

  # sunna#115 (the witness, 2026-11-27: "I can't skip it even after
  # assigning it to myself"): a witness skips an activity as the owner
  # does; another member still cannot.
  test "a witness skips an activity of a task he does not own; another member cannot", ctx do
    :ok = Service.open_project(ctx.h, %{slug: "k", name: "K"}, ctx.lily)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "k",
          slug: "s",
          title: "S",
          outcome: "done",
          layers: [
            [%{name: "Draft", type: "draft", assignee: ctx.a_lily}],
            [%{name: "Notes", type: "notes", assignee: ctx.a_lily}]
          ]
        },
        ctx.lily
      )

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.skip(ctx.h, n, "#{n}.1", "not hers to skip", ctx.scarlett)

    assert :ok = Service.skip(ctx.h, n, "#{n}.1", "We can skip this one.", ctx.andrew)
    assert %{view: "skipped"} = act(ctx, n, "#{n}.1")
    assert %{view: "ready"} = act(ctx, n, "#{n}.2")
  end

  # sunna#116 (the witness, 2026-11-27, task #15: Finish hit on 15.6 when
  # he meant Reassign).
  defp two_steps(ctx) do
    :ok =
      case Service.open_project(ctx.h, %{slug: "r", name: "R"}, ctx.lily) do
        :ok -> :ok
        {:error, %{kind: :sunna_queue_project_exists}} -> :ok
      end

    Oneiroi.Fixtures.queue_open_task(
      ctx.h,
      %{
        project: "r",
        slug: "s#{System.unique_integer([:positive])}",
        title: "S",
        outcome: "done",
        layers: [
          [%{name: "Draft", type: "draft", assignee: ctx.a_lily}],
          [%{name: "Notes", type: "notes", assignee: ctx.a_lily}]
        ]
      },
      ctx.lily
    )
  end

  test "a finished step reopens while nothing after it has moved, by its owner or a witness",
       ctx do
    {:ok, n} = two_steps(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
    assert %{view: "ready"} = act(ctx, n, "#{n}.2")

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.reopen(ctx.h, n, "#{n}.1", "not hers", ctx.scarlett)

    assert :ok = Service.reopen(ctx.h, n, "#{n}.1", "Finish meant Reassign.", ctx.andrew)
    assert %{view: view} = act(ctx, n, "#{n}.1")
    assert view in ["ready", "active"]
    assert %{view: "waiting"} = act(ctx, n, "#{n}.2")

    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
    :ok = Service.finish(ctx.h, n, "#{n}.2", %{}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_ready, site: :sunna_queue_reopen_moved_on}} =
             Service.reopen(ctx.h, n, "#{n}.1", "too late", ctx.andrew)
  end

  # sunna#132 (the witness, 2026-12-01, task #22: a skipped step could not
  # reopen while a review after it was blocked out of runs).
  test "a finished or skipped step reopens past later work taken or blocked, which waits again",
       ctx do
    {:ok, n} = layered(ctx, [[step(ctx, "Draft"), step(ctx, "Share")], [step(ctx, "Read")]])
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
    :ok = Service.skip(ctx.h, n, "#{n}.2", "shared by hand", ctx.andrew)
    :ok = Service.block(ctx.h, n, "#{n}.3", "out of runs: 20 runs", nil, ctx.lily)

    assert :ok = Service.reopen(ctx.h, n, "#{n}.2", "share it properly", ctx.andrew)
    assert %{view: "ready"} = act(ctx, n, "#{n}.2")
    assert %{status: "pending", view: "waiting", reason: nil} = act(ctx, n, "#{n}.3")

    assert Enum.any?(
             Reads.task(ctx.h, n).history,
             &(&1.act_id == "#{n}.3" and &1.what == "returned to waiting")
           )

    # Finished after it, it has moved past: the reopen is refused, naming it.
    :ok = Service.skip(ctx.h, n, "#{n}.2", "again", ctx.andrew)
    :ok = Service.finish(ctx.h, n, "#{n}.3", %{}, ctx.lily)

    assert {:error, %{site: :sunna_queue_reopen_moved_on, details: details}} =
             Service.reopen(ctx.h, n, "#{n}.2", "too late", ctx.andrew)

    assert details[:named] =~ "#{n}.3 after #{n}.2 has finished or been decided"
  end

  defp step(ctx, name, extra \\ %{}),
    do: Map.merge(%{name: name, type: "notes", assignee: ctx.a_lily}, extra)

  defp layered(ctx, layers) do
    :ok =
      case Service.open_project(ctx.h, %{slug: "r", name: "R"}, ctx.lily) do
        :ok -> :ok
        {:error, %{kind: :sunna_queue_project_exists}} -> :ok
      end

    Oneiroi.Fixtures.queue_open_task(
      ctx.h,
      %{
        project: "r",
        slug: "l#{System.unique_integer([:positive])}",
        title: "L",
        outcome: "done",
        layers: layers
      },
      ctx.lily
    )
  end

  defp ids(ctx, n),
    do: Enum.map(Reads.task(ctx.h, n).layers, fn l -> Enum.map(l, & &1.act_id) end)

  # sunna#131 (the witness, 2026-12-01, task #22: the promote ran beside
  # the draft it shared).
  describe "an activity moved to its own layer" do
    test "goes into a new layer directly after its own, the later layers shifting down", ctx do
      {:ok, n} =
        layered(ctx, [
          [step(ctx, "Draft"), step(ctx, "Share")],
          [step(ctx, "Read"), step(ctx, "Check")],
          [step(ctx, "Last")]
        ])

      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
      :ok = Service.skip(ctx.h, n, "#{n}.2", "done by hand", ctx.andrew)
      :ok = Service.take(ctx.h, n, "#{n}.3", ctx.lily)
      :ok = Service.block(ctx.h, n, "#{n}.4", "stuck", nil, ctx.lily)

      assert :ok = Service.own_layer(ctx.h, n, "#{n}.2", "share after the draft", ctx.lily)

      assert ids(ctx, n) == [
               ["#{n}.1"],
               ["#{n}.2"],
               ["#{n}.3", "#{n}.4"],
               ["#{n}.5"]
             ]

      # The skipped step opens again; what was taken or blocked after it waits.
      assert %{status: "pending", view: "ready"} = act(ctx, n, "#{n}.2")
      assert %{status: "pending", view: "waiting"} = act(ctx, n, "#{n}.3")
      assert %{status: "pending", view: "waiting", reason: nil} = act(ctx, n, "#{n}.4")
      assert %{task: %{open_layer: 1}, history: history} = Reads.task(ctx.h, n)

      assert Enum.any?(
               history,
               &(&1.act_id == "#{n}.2" and &1.what == "moved to its own layer" and
                   &1.note == "share after the draft")
             )

      :ok = Service.finish(ctx.h, n, "#{n}.2", %{}, ctx.lily)
      assert %{view: "ready"} = act(ctx, n, "#{n}.3")
    end

    test "a pending one moves and stays pending; a witness may move it", ctx do
      {:ok, n} = layered(ctx, [[step(ctx, "Draft"), step(ctx, "Share")]])
      assert :ok = Service.own_layer(ctx.h, n, "#{n}.2", "after", ctx.andrew)
      assert ids(ctx, n) == [["#{n}.1"], ["#{n}.2"]]
      assert %{view: "waiting"} = act(ctx, n, "#{n}.2")
    end

    test "is refused, each time naming the check", ctx do
      {:ok, n} =
        layered(ctx, [[step(ctx, "Draft"), step(ctx, "Share")], [step(ctx, "Read")]])

      assert {:error, %{kind: :sunna_queue_not_yours, details: d}} =
               Service.own_layer(ctx.h, n, "#{n}.2", "mine", ctx.scarlett)

      assert d[:named] =~ "owner or a witness"

      assert {:error, %{site: :sunna_queue_own_layer_alone, details: d}} =
               Service.own_layer(ctx.h, n, "#{n}.3", "alone", ctx.lily)

      assert d[:named] =~ "alone in its layer"

      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

      assert {:error, %{site: :sunna_queue_own_layer_done, details: d}} =
               Service.own_layer(ctx.h, n, "#{n}.1", "again", ctx.lily)

      assert d[:named] =~ "is a reopen first"

      :ok = Service.skip(ctx.h, n, "#{n}.2", "skip", ctx.lily)
      :ok = Service.take(ctx.h, n, "#{n}.3", ctx.lily)
      :ok = Service.finish(ctx.h, n, "#{n}.3", %{}, ctx.lily)

      # The task is complete: no move on it.
      assert {:error, %{kind: :sunna_queue_no_such_task}} =
               Service.own_layer(ctx.h, n, "#{n}.2", "late", ctx.lily)
    end

    test "is refused while work after it has finished or been decided", ctx do
      {:ok, n} =
        layered(ctx, [
          [step(ctx, "Draft"), step(ctx, "Share")],
          [step(ctx, "Read"), step(ctx, "Check")]
        ])

      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
      :ok = Service.skip(ctx.h, n, "#{n}.2", "skip", ctx.lily)
      :ok = Service.finish(ctx.h, n, "#{n}.3", %{}, ctx.lily)

      assert {:error, %{site: :sunna_queue_own_layer_moved_on, details: d}} =
               Service.own_layer(ctx.h, n, "#{n}.2", "late", ctx.lily)

      assert d[:named] == "#{n}.3 after #{n}.2 has finished or been decided"
      assert ids(ctx, n) == [["#{n}.1", "#{n}.2"], ["#{n}.3", "#{n}.4"]]
    end

    test "is refused where the move would part a gated step from its review", ctx do
      review =
        step(ctx, "Approve", %{
          type: "review",
          assignee: ctx.a_andrew,
          artifact: "lily:design/x",
          destination: "email",
          action: "send"
        })

      send = step(ctx, "Send", %{type: "send", artifact: "lily:design/x", destination: "email"})

      {:ok, n} = layered(ctx, [[review], [send, step(ctx, "Note")]])

      assert {:error, %{kind: :sunna_queue_shape, site: :sunna_queue_own_layer_shape}} =
               Service.own_layer(ctx.h, n, "#{n}.2", "later", ctx.lily)
    end
  end

  test "reopening the last step of a completed task opens the task again", ctx do
    {:ok, n} = two_steps(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
    :ok = Service.finish(ctx.h, n, "#{n}.2", %{}, ctx.lily)
    assert %{task: %{status: "complete"}} = Reads.task(ctx.h, n)

    assert :ok = Service.reopen(ctx.h, n, "#{n}.2", "not done after all", ctx.lily)
    assert %{task: %{status: "open", completed_at: nil}} = Reads.task(ctx.h, n)
    assert %{view: "ready"} = act(ctx, n, "#{n}.2")
  end

  # sunna#114 (the witness, 2026-11-27, task #15: the peer review and his
  # final review shared a layer; his refusal sent the draft back, and her
  # approval of the text sent back stood, so her review never came round
  # again).
  test "a refusal sends back the reviews beside it in its layer, approvals and all", ctx do
    :ok = Service.open_project(ctx.h, %{slug: "s", name: "S"}, ctx.lily)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "s",
          slug: "w",
          title: "W",
          outcome: "designed",
          layers: [
            [%{name: "Draft", type: "draft", assignee: ctx.a_lily}],
            [
              %{name: "Peer review", type: "review", assignee: ctx.a_scarlett, throwback: "1.1"},
              %{name: "Final review", type: "review", assignee: ctx.a_andrew, throwback: "1.1"}
            ]
          ]
        },
        ctx.lily
      )

    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    :ok =
      Service.decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "fine"}, ctx.scarlett)

    assert %{view: "done"} = act(ctx, n, "#{n}.2")

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.3",
        %{outcome: "changes", note: "rescope", return_to: "#{n}.1"},
        ctx.andrew
      )

    # The draft is open again, and both reviews wait on it: hers no longer
    # stands on the text he sent back.
    assert %{view: "ready"} = act(ctx, n, "#{n}.1")
    assert %{view: "waiting", approved_pin: nil} = act(ctx, n, "#{n}.2")
    assert %{view: "waiting"} = act(ctx, n, "#{n}.3")

    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
    assert %{view: "ready"} = act(ctx, n, "#{n}.2")
  end

  describe "editing a task's layers (sunna#85)" do
    setup ctx do
      :ok = Service.open_project(ctx.h, %{slug: "e", name: "E"}, ctx.lily)

      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          ctx.h,
          %{
            project: "e",
            slug: "t",
            title: "T",
            outcome: "done",
            layers: [
              [%{name: "Draft", type: "draft", assignee: ctx.a_lily}],
              [
                %{name: "Research", type: "research", assignee: ctx.a_lily},
                %{name: "Notes", type: "notes", assignee: ctx.a_scarlett}
              ],
              [%{name: "Review", type: "review", assignee: ctx.a_andrew}]
            ]
          },
          ctx.lily
        )

      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)
      %{n: n}
    end

    defp ids(ctx),
      do: Enum.map(Reads.task(ctx.h, ctx.n).layers, fn l -> Enum.map(l, & &1.act_id) end)

    test "pending work is changed, moved, removed and added to; new ids continue", ctx do
      n = ctx.n

      :ok =
        Service.edit_layers(
          ctx.h,
          n,
          [
            [%{id: "#{n}.1"}],
            [
              %{id: "#{n}.2", type: "deep research"},
              %{name: "Outline", type: "outline", assignee: ctx.a_lily}
            ],
            [%{name: "Fact-check", type: "fact-check", assignee: ctx.a_scarlett}],
            [%{id: "#{n}.4"}]
          ],
          "notes folded into research; a fact-check before review",
          ctx.lily
        )

      assert ids(ctx) == [["#{n}.1"], ["#{n}.2", "#{n}.5"], ["#{n}.6"], ["#{n}.4"]]

      assert %{type: "deep research", view: "ready"} =
               act(ctx, n, "#{n}.2")

      assert act(ctx, n, "#{n}.6").view == "waiting"
      assert Enum.any?(Reads.task(ctx.h, n).history, &(&1.what == "layers edited"))

      # A removed id is never given again.
      :ok =
        Service.edit_layers(
          ctx.h,
          n,
          [[%{id: "#{n}.1"}], [%{id: "#{n}.2"}], [%{id: "#{n}.4"}]],
          "trim",
          ctx.lily
        )

      :ok =
        Service.edit_layers(
          ctx.h,
          n,
          [
            [%{id: "#{n}.1"}],
            [%{id: "#{n}.2"}, %{name: "X", type: "x", assignee: ctx.a_lily}],
            [%{id: "#{n}.4"}]
          ],
          "add",
          ctx.lily
        )

      assert ids(ctx) == [["#{n}.1"], ["#{n}.2", "#{n}.7"], ["#{n}.4"]]
    end

    test "what started stays put, the closed layers stay, and only the owner or a witness edits",
         ctx do
      n = ctx.n
      refused = &match?({:error, %{kind: :sunna_queue_edit_refused}}, &1)

      # The done draft removed, moved, or changed.
      assert refused.(
               Service.edit_layers(
                 ctx.h,
                 n,
                 [[%{id: "#{n}.2"}, %{id: "#{n}.3"}], [%{id: "#{n}.4"}]],
                 "x",
                 ctx.lily
               )
             )

      assert refused.(
               Service.edit_layers(
                 ctx.h,
                 n,
                 [[%{id: "#{n}.2"}], [%{id: "#{n}.1"}, %{id: "#{n}.3"}], [%{id: "#{n}.4"}]],
                 "x",
                 ctx.lily
               )
             )

      assert refused.(
               Service.edit_layers(
                 ctx.h,
                 n,
                 [
                   [%{id: "#{n}.1", type: "rewrite"}],
                   [%{id: "#{n}.2"}, %{id: "#{n}.3"}],
                   [%{id: "#{n}.4"}]
                 ],
                 "x",
                 ctx.lily
               )
             )

      # Something new in a closed layer.
      assert refused.(
               Service.edit_layers(
                 ctx.h,
                 n,
                 [
                   [%{id: "#{n}.1"}, %{name: "Late", type: "late", assignee: ctx.a_lily}],
                   [%{id: "#{n}.2"}, %{id: "#{n}.3"}],
                   [%{id: "#{n}.4"}]
                 ],
                 "x",
                 ctx.lily
               )
             )

      # An active one moved.
      :ok = Service.take(ctx.h, n, "#{n}.2", ctx.lily)

      assert refused.(
               Service.edit_layers(
                 ctx.h,
                 n,
                 [[%{id: "#{n}.1"}], [%{id: "#{n}.3"}], [%{id: "#{n}.2"}, %{id: "#{n}.4"}]],
                 "x",
                 ctx.lily
               )
             )

      assert {:error, %{kind: :sunna_queue_not_yours}} =
               Service.edit_layers(
                 ctx.h,
                 n,
                 [[%{id: "#{n}.1"}], [%{id: "#{n}.2"}, %{id: "#{n}.3"}], [%{id: "#{n}.4"}]],
                 "x",
                 ctx.scarlett
               )

      :ok =
        Service.edit_layers(
          ctx.h,
          n,
          [[%{id: "#{n}.1"}], [%{id: "#{n}.2"}, %{id: "#{n}.3"}], [%{id: "#{n}.4"}]],
          "as was",
          ctx.andrew
        )
    end

    test "the shape rule holds after an edit, and removing the last pending work completes the task",
         ctx do
      n = ctx.n

      assert {:error, %{kind: :sunna_queue_shape}} =
               Service.edit_layers(
                 ctx.h,
                 n,
                 [
                   [%{id: "#{n}.1"}],
                   [%{id: "#{n}.2"}, %{id: "#{n}.3"}],
                   [%{id: "#{n}.4"}],
                   [
                     %{
                       name: "Send",
                       type: "send",
                       assignee: ctx.a_lily,
                       artifact: "lily:writing/x",
                       destination: "email"
                     }
                   ]
                 ],
                 "send it straight",
                 ctx.lily
               )

      # The review leaves only by the gate act (sunna/queue#29, #31); then
      # the edit removing the last pending work completes the task.
      :ok =
        Service.change_gate(
          ctx.h,
          n,
          %{change: "drop", review: "#{n}.4", note: "no review needed"},
          ctx.andrew
        )

      :ok =
        Service.edit_layers(
          ctx.h,
          n,
          [[%{id: "#{n}.1"}]],
          "the draft was the whole of it",
          ctx.lily
        )

      assert %{task: %{status: "complete"}} = Reads.task(ctx.h, n)
    end
  end

  test "a slot is filled, and the PR review's merge completes the task", ctx do
    {:ok, n} = doc_to_pr(ctx)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: "a1", withhold: true, note: "private"},
        ctx.andrew
      )

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.4",
        %{outcome: "approved", pin: "a1", note: "fine"},
        ctx.scarlett
      )

    :ok = Service.hand_off(ctx.h, n, "#{n}.5", "letter sent", ctx.lily)
    :ok = Service.take(ctx.h, n, "#{n}.5", ctx.lily)
    :ok = Service.finish(ctx.h, n, "#{n}.5", %{result: "github:pr/120"}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_slot_open}} =
             Service.decide(
               ctx.h,
               n,
               "#{n}.6",
               %{outcome: "approved", pin: "b2", note: "ok"},
               ctx.andrew
             )

    :ok = Service.fill_slot(ctx.h, n, "pr", "github:pr/120", ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.6",
        %{outcome: "approved", pin: "b2", note: "merge it"},
        ctx.andrew
      )

    # Approved, the review waits on the merge (sunna#118): the task is
    # open until it lands, and only the platform settles it.
    assert %{status: "active", awaiting_merge: true, approved_pin: "b2"} = act(ctx, n, "#{n}.6")
    assert %{task: %{status: "open"}} = Reads.task(ctx.h, n)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Service.settle_merge(ctx.h, n, "#{n}.6", "b2", ctx.andrew)

    watch = Actor.new(:job, "brain_merge_watch")
    :ok = Service.settle_merge(ctx.h, n, "#{n}.6", "b2", watch)

    assert %{task: %{status: "complete", open_layer: nil}} = Reads.task(ctx.h, n)

    # A second settle finds the task done.
    assert {:error, %{kind: :sunna_queue_no_such_task}} =
             Service.settle_merge(ctx.h, n, "#{n}.6", "b2", watch)
  end
end
