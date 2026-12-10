defmodule Oneiroi.Sunna.QueueResetTest do
  @moduledoc """
  The two reset buttons (sunna#205, #206), a witness's on one task: the
  template reset rebuilds a task that has not started on its template's
  current version, refused naming the first fact that shows it started;
  the document reset detaches what the task generated, cancels a taken
  step openly, withdraws an open question as the platform (sunna#197),
  and rebuilds the task
  as not started. Each writes one reset event, its inventory on the page.
  The proposal's acceptance examples are named "example N".
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.QuestionWorker
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.Queues

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    _scarlett = Fixtures.resident!(witness)

    {:ok, _code} =
      Kumbukumbu.open_adapter(
        lily.id,
        "laptop",
        [witness.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    andrew = Actor.new(:witness, witness.id)
    :ok = Queues.open_project(witness.id, %{slug: "q", name: "Q"}, andrew)

    ctx = %{
      h: witness.id,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      cc_lily: "claude-code:#{lily.id}"
    }

    :ok = Queues.define_template(ctx.h, "flow", %{title: "Flow", layers: layers(false)}, andrew)
    ctx
  end

  defp layers(resolve?) do
    [
      [%{name: "Draft", type: "draft", role: "author", artifact: "design"}],
      [%{name: "Review it", type: "review", role: "peer", artifact: "design"}],
      [%{name: "Build it", type: "implement", role: "builder", artifact: "pr"}],
      if(resolve?,
        do: [%{name: "Resolve", type: "resolve-conflicts", role: "builder", artifact: "pr"}]
      ),
      [%{name: "Release", type: "release", role: "witness", artifact: "pr", destination: "main"}]
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp open(ctx) do
    {:ok, t} =
      Queues.open_task(
        ctx.h,
        %{
          project: "q",
          slug: "t",
          title: "T",
          outcome: "done",
          owner: ctx.a_lily,
          template: "flow"
        },
        ctx.lily
      )

    t
  end

  defp page(ctx, t), do: QueueReads.task(ctx.h, t)
  defp acts(ctx, t), do: page(ctx, t).layers |> List.flatten()
  defp act(ctx, t, name), do: Enum.find(acts(ctx, t), &(&1.name == name))

  test "example 11: a template reset of a task not started rebuilds it on the template's current version, touching no document, one reset event",
       ctx do
    t = open(ctx)
    assert page(ctx, t).task.template_version == 1
    refute page(ctx, t).task.resolve_conflicts
    before = Enum.map(acts(ctx, t), & &1.act_id)

    :ok =
      Queues.define_template(ctx.h, "flow", %{title: "Flow", layers: layers(true)}, ctx.andrew)

    :ok = Sunna.queue_reset_template(ctx.h, t, nil, ctx.andrew)

    p = page(ctx, t)
    assert p.task.template_version == 2
    assert p.task.resolve_conflicts
    assert act(ctx, t, "Resolve").type == "resolve-conflicts"
    # New ids, numbered on: no old id is reused.
    assert MapSet.disjoint?(MapSet.new(before), MapSet.new(Enum.map(acts(ctx, t), & &1.act_id)))

    assert [
             %{kind: "template", version_before: 1, version_after: 2, detached: [], reason: nil} =
               r
           ] =
             p.resets

    assert r.actor_kind == "witness"
    assert length(r.record) == length(before)
    assert Enum.count(p.history, &(&1.what == "reset")) == 1
  end

  test "example 12: a template reset of a task that started is refused naming the first fact, and nothing changes",
       ctx do
    t = open(ctx)
    draft = act(ctx, t, "Draft")
    :ok = Sunna.queue_take(ctx.h, t, draft.act_id, ctx.lily)
    :ok = Sunna.queue_finish(ctx.h, t, draft.act_id, %{note: "drafted"}, ctx.lily)

    assert {:error, %{kind: :sunna_queue_reset_started} = e} =
             Sunna.queue_reset_template(ctx.h, t, nil, ctx.andrew)

    assert Keyword.get(e.details, :named) == "#{draft.act_id} done"
    assert page(ctx, t).resets == []
  end

  test "a template reset is a witness's alone, and refused for a task opened from no template",
       ctx do
    t = open(ctx)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_reset_template(ctx.h, t, nil, ctx.lily)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_reset_documents(ctx.h, t, nil, ctx.lily)

    {:ok, bare} =
      Queues.open_task(
        ctx.h,
        %{
          project: "q",
          slug: "bare",
          title: "Bare",
          outcome: "done",
          owner: ctx.a_lily,
          layers: [[%{name: "Do", type: "draft", assignee: ctx.a_lily}]]
        },
        ctx.lily
      )

    assert {:error, %{kind: :sunna_queue_reset_no_template}} =
             Sunna.queue_reset_template(ctx.h, bare, nil, ctx.andrew)
  end

  test "example 13: a document reset cancels a taken step and withdraws an open question as the platform (sunna#197), each told; a later move on the step is refused naming the reset",
       ctx do
    t = open(ctx)
    draft = act(ctx, t, "Draft")
    :ok = Sunna.queue_take(ctx.h, t, draft.act_id, ctx.lily)

    {:ok, q} =
      Sunna.queue_add_question(
        ctx.h,
        t,
        %{
          asks: draft.act_id,
          decision: "Which shape?",
          lean: "The shape in the draft.",
          answerer: ctx.a_andrew
        },
        ctx.lily
      )

    :ok = Sunna.queue_reset_documents(ctx.h, t, "onto current flow", ctx.andrew)

    [r] = page(ctx, t).resets
    assert r.kind == "documents"
    assert r.reason == "onto current flow"
    assert [%{"act_id" => cancelled}] = r.cancelled
    assert cancelled == draft.act_id
    assert [%{"question" => ^q}] = r.closed

    assert Enum.any?(
             page(ctx, t).history,
             &(&1.what == "cancelled" and &1.act_id == draft.act_id)
           )

    assert Enum.any?(page(ctx, t).history, &(&1.what == "#{q} withdrawn"))

    assert [%{citation: ^q, status: "withdrawn", closed_by: "platform", removed: true} = wq] =
             page(ctx, t).questions

    assert wq.note =~ "document reset"

    assert_enqueued(
      worker: QuestionWorker,
      args: %{"direction" => "cancelled", "act" => draft.act_id}
    )

    assert_enqueued(worker: QuestionWorker, args: %{"direction" => "closed", "act" => q})

    assert {:error, %{kind: :sunna_queue_step_cancelled} = e} =
             Sunna.queue_finish(ctx.h, t, draft.act_id, %{note: "done anyway"}, ctx.lily)

    assert Keyword.get(e.details, :named) =~ "cancelled by the document reset"
    assert Keyword.get(e.details, :named) =~ "onto current flow"
  end

  test "example 14: a document reset rebuilds the task as not started, every activity waiting with no holder, no decision, empty slots and no questions; a template reset then passes",
       ctx do
    t = open(ctx)
    draft = act(ctx, t, "Draft")
    :ok = Sunna.queue_take(ctx.h, t, draft.act_id, ctx.lily)
    :ok = Sunna.queue_finish(ctx.h, t, draft.act_id, %{note: "drafted"}, ctx.lily)
    :ok = Sunna.queue_fill_slot(ctx.h, t, "pr", "github:pr/777", ctx.andrew)

    :ok = Sunna.queue_reset_documents(ctx.h, t, "onto current flow", ctx.andrew)
    p = page(ctx, t)
    [r] = p.resets
    assert "github:pr/777" in r.detached
    assert r.slots["pr"] == "github:pr/777"

    for a <- acts(ctx, t) do
      assert a.status == "pending"
      assert a.assignee in [nil, "unknown"]
      assert a.approved_pin == nil
      if a.slot, do: assert(a.artifact == "slot:#{a.slot}")
    end

    :ok =
      Queues.define_template(ctx.h, "flow", %{title: "Flow", layers: layers(true)}, ctx.andrew)

    :ok = Sunna.queue_reset_template(ctx.h, t, nil, ctx.andrew)
    assert length(page(ctx, t).resets) == 2
    assert page(ctx, t).task.resolve_conflicts
  end
end
