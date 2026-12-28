defmodule Oneiroi.Sunna.QueueTriageDeskTest do
  @moduledoc """
  Triage through the queue's service and projection (sunna/queue#5 to
  #8, #12, sunna/backlog#3 and #4): filing, the hold, accept, fold and
  drop, and who decides. Each test names the sunna/queue#15 examples it
  runs, by number.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    :ok = Service.open_project(h, %{slug: "q", name: "Q"}, andrew)
    {:ok, batch} = Service.make_batch(h, "twelve", andrew)

    %{
      h: h,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_lily: "resident:#{lily.id}",
      a_andrew: "witness:#{witness.id}",
      batch: batch
    }
  end

  @work %{conversation: "k-work", surface: "work"}
  @main %{conversation: "k-main", surface: "main"}

  defp layers(ctx),
    do: [
      [%{name: "Draft it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
      [%{name: "Review it", type: "review", assignee: ctx.a_andrew, artifact: "lily:design/x"}]
    ]

  # A task of hers already accepted, 196 in the examples.
  defp source(ctx) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "q", slug: "src", title: "Source", outcome: "the source", layers: layers(ctx)},
        ctx.lily
      )

    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    n
  end

  defp file(ctx, slug, attrs, actor \\ nil) do
    Sunna.queue_open_task(
      ctx.h,
      Map.merge(
        %{
          project: "q",
          slug: slug,
          title: slug,
          outcome: "the #{slug} work",
          layers: layers(ctx)
        },
        attrs
      ),
      actor || ctx.lily
    )
  end

  defp row(ctx, n), do: Reads.task(ctx.h, n).task

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Reads.task(ctx.h, n).layers), &(&1.act_id == id))

  test "1: a filing from an open step opens in triage, attached, and holds the step", ctx do
    s = source(ctx)
    {:ok, f} = file(ctx, "found", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    assert %{triage: "open", filing: %{"attached" => %{"act" => act}}} = row(ctx, f)
    assert act == "#{s}.1"
    assert act(ctx, s, "#{s}.1").held_by == [f]
    assert %{count: 1, holding: 1} = Sunna.queue_triage_count(ctx.h)
  end

  test "2, 3: a chat's filing, or one naming a finished step, opens unattached and holds nothing",
       ctx do
    {:ok, a} = file(ctx, "chat", %{filing: @main})
    assert %{triage: "open", filing: %{"attached" => nil}} = row(ctx, a)

    s = source(ctx)
    :ok = Service.finish(ctx.h, s, "#{s}.1", %{}, ctx.lily)
    {:ok, b} = file(ctx, "late", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    assert %{filing: %{"attached" => nil, "named" => named}} = row(ctx, b)
    assert named =~ "filed naming #{s}.1, done at"
    assert act(ctx, s, "#{s}.1").held_by == []
  end

  test "4, 6, 7: proposals stay proposals, but a witness's complete filing is accepted at filing",
       ctx do
    {:ok, a} = file(ctx, "proposed", %{batch: ctx.batch, labels: ["bug"], filing: @work})

    assert %{triage: "open", batch: nil, filing: %{"batch" => b, "labels" => ["bug"]}} =
             row(ctx, a)

    assert b == ctx.batch

    {:ok, w} = file(ctx, "his", %{batch: ctx.batch, labels: ["bug"]}, ctx.andrew)
    assert %{triage: "accepted", batch: batch} = row(ctx, w)
    assert batch == ctx.batch

    {:ok, x} = file(ctx, "his-short", %{batch: ctx.batch}, ctx.andrew)
    assert %{triage: "open"} = row(ctx, x)
  end

  test "9, 16: nothing works a task in triage until it is accepted, and the accept releases the hold",
       ctx do
    s = source(ctx)
    {:ok, f} = file(ctx, "found", %{source: %{task: s, act: "#{s}.1"}, filing: @work})

    assert {:error, %{kind: :sunna_queue_in_triage}} =
             Service.take(ctx.h, f, "#{f}.1", ctx.lily)

    :ok = Service.finish(ctx.h, s, "#{s}.1", %{note: "drafted"}, ctx.lily)
    assert act(ctx, s, "#{s}.1").status == "active"
    assert %{"why" => "triage"} = act(ctx, s, "#{s}.1").held_close

    assert {:ok, ^f} =
             Sunna.queue_triage_accept(
               ctx.h,
               f,
               %{batch: ctx.batch, labels: ["bug"]},
               ctx.andrew,
               %{}
             )

    assert %{triage: "accepted", batch: batch} = row(ctx, f)
    assert batch == ctx.batch
    assert act(ctx, s, "#{s}.1").status == "done"
    assert act(ctx, s, "#{s}.1").held_by == []
  end

  test "12, 13, 14: a task in triage is waited on only by a sibling or its source", ctx do
    s = source(ctx)
    {:ok, a} = file(ctx, "a", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    {:ok, b} = file(ctx, "b", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    {:ok, loose} = file(ctx, "loose", %{filing: @main})

    {:ok, other} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "q", slug: "other", title: "o", outcome: "o", layers: layers(ctx)},
        ctx.lily
      )

    assert {:error, %{kind: :sunna_queue_wait_refused}} =
             Service.set_task_wait(ctx.h, other, a, "needs it", ctx.lily)

    assert {:error, %{kind: :sunna_queue_wait_refused}} =
             Service.set_task_wait(ctx.h, loose, a, "needs it", ctx.lily)

    assert :ok = Service.set_task_wait(ctx.h, b, a, "sibling", ctx.lily)
    assert {:error, _} = Service.set_task_wait(ctx.h, a, b, "a loop", ctx.lily)
    assert :ok = Service.set_task_wait(ctx.h, s, a, "its source", ctx.lily)
  end

  test "37, 38: an accept needs a label, and a batch or a rule batch that claims it", ctx do
    {:ok, f} = file(ctx, "f", %{filing: @work})

    assert {:error, %{site: :sunna_desk_no_label}} =
             Sunna.queue_triage_accept(ctx.h, f, %{batch: ctx.batch}, ctx.andrew, %{})

    assert {:error, %{site: :sunna_desk_no_batch}} =
             Sunna.queue_triage_accept(ctx.h, f, %{labels: ["bug"]}, ctx.andrew, %{})

    assert %{triage: "open", labels: []} = row(ctx, f)
  end

  test "41: several accepted together, each on its own", ctx do
    {:ok, a} = file(ctx, "a", %{filing: @work})
    {:ok, b} = file(ctx, "b", %{filing: @work})

    assert [{^a, {:ok, ^a}}, {^b, {:ok, ^b}}] =
             Sunna.queue_triage_accept_many(
               ctx.h,
               [a, b],
               %{batch: ctx.batch, labels: ["bug"]},
               ctx.andrew,
               %{}
             )

    assert [{^a, {:error, %{kind: :sunna_queue_triage_decided}}}] =
             Sunna.queue_triage_accept_many(
               ctx.h,
               [a],
               %{batch: ctx.batch, labels: ["bug"]},
               ctx.andrew,
               %{}
             )
  end

  test "39: another template picked at the accept rebuilds the task on it", ctx do
    :ok =
      Service.define_template(
        ctx.h,
        "spot-fix",
        %{
          title: "Spot fix",
          layers: [
            [%{name: "Fix it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}],
            [
              %{
                name: "Check it",
                type: "review",
                assignee: ctx.a_andrew,
                artifact: "lily:design/x"
              }
            ]
          ]
        },
        ctx.andrew
      )

    # A template without the task's review would change its reviews, which
    # only the gate act does (sunna/queue#29): the accept meets that refusal.
    :ok =
      Service.define_template(
        ctx.h,
        "no-review",
        %{
          title: "No review",
          layers: [
            [%{name: "Fix it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}]
          ]
        },
        ctx.andrew
      )

    {:ok, f} = file(ctx, "f", %{filing: @work})
    attrs = %{batch: ctx.batch, labels: ["bug"], template: "spot-fix"}

    # A resident picks one only on a task she owns.
    assert {:error, %{site: :sunna_queue_reset_not_owner}} =
             Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.scarlett, @main)

    assert %{triage: "open"} = row(ctx, f)

    # An unknown template is refused, and nothing is written.
    assert {:error, %{site: :sunna_queue_reset_template_absent}} =
             Sunna.queue_triage_accept(ctx.h, f, %{attrs | template: "nope"}, ctx.andrew, %{})

    assert %{triage: "open", labels: []} = row(ctx, f)

    assert {:error, %{site: :sunna_queue_reset_gates}} =
             Sunna.queue_triage_accept(
               ctx.h,
               f,
               %{attrs | template: "no-review"},
               ctx.andrew,
               %{}
             )

    assert %{triage: "open", labels: []} = row(ctx, f)

    assert {:ok, ^f} = Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.lily, @main)
    assert %{triage: "accepted", template: "spot-fix"} = row(ctx, f)

    assert [[%{type: "draft"}], [%{type: "review"}]] =
             Enum.map(Reads.task(ctx.h, f).layers, fn l -> Enum.map(l, &Map.take(&1, [:type])) end)

    assert %{"template" => "spot-fix"} = row(ctx, f).triage_decision
  end

  test "39 (sunna/queue#29): a pick that would change the reviews is refused naming the gate act, and the gate act on the task still in triage is the way through",
       ctx do
    :ok =
      Service.define_template(
        ctx.h,
        "no-review",
        %{
          title: "No review",
          layers: [
            [%{name: "Fix it", type: "draft", assignee: ctx.a_lily, artifact: "lily:design/x"}]
          ]
        },
        ctx.andrew
      )

    {:ok, f} = file(ctx, "f", %{filing: @work})
    attrs = %{batch: ctx.batch, labels: ["bug"], template: "no-review"}

    assert {:error, %{site: :sunna_queue_reset_gates, details: [named: named]}} =
             Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.andrew, %{})

    assert named =~ "only by the gate act"
    assert %{triage: "open"} = row(ctx, f)

    # The gate act works on a task still in triage: the witness drops the
    # review, one attributed act with its note, and the pick then lands.
    assert :ok =
             Service.change_gate(
               ctx.h,
               f,
               %{change: "drop", review: "#{f}.2", note: "a spot fix needs no review"},
               ctx.andrew
             )

    assert %{triage: "open"} = row(ctx, f)
    assert {:ok, ^f} = Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.andrew, %{})
    assert %{triage: "accepted", template: "no-review"} = row(ctx, f)

    assert [[%{type: "draft"}]] =
             Reads.task(ctx.h, f).layers
             |> Enum.map(fn l -> Enum.map(l, &Map.take(&1, [:type])) end)
  end

  test "44, 45, 46, 47: who decides", ctx do
    {:ok, f} = file(ctx, "f", %{filing: @main})
    attrs = %{batch: ctx.batch, labels: ["bug"]}

    assert {:error, %{site: :sunna_desk_filing_conversation}} =
             Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.lily, @main)

    assert {:error, %{site: :sunna_desk_filing_conversation}} =
             Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.lily, %{
               conversation: "k-session",
               surface: "session",
               fired_from: "k-main"
             })

    assert {:error, %{site: :sunna_desk_surface}} =
             Sunna.queue_triage_accept(ctx.h, f, attrs, ctx.scarlett, @work)

    {:ok, g} = file(ctx, "g", %{filing: @work})
    assert {:ok, ^g} = Sunna.queue_triage_accept(ctx.h, g, attrs, ctx.lily, @main)
    assert %{triage_decision: %{"conversation" => "k-main", "by" => by}} = row(ctx, g)
    assert by == ctx.a_lily
  end

  test "48, 24: a resident folds only into a source she owns; a fold writes the outcome", ctx do
    s = source(ctx)
    {:ok, f} = file(ctx, "found", %{source: %{task: s, act: "#{s}.1"}, filing: @work})

    assert {:error, %{site: :sunna_desk_not_owner}} =
             Sunna.queue_triage_fold(ctx.h, f, %{read: "the source"}, ctx.scarlett, @main)

    assert {:ok, ^f} =
             Sunna.queue_triage_fold(ctx.h, f, %{read: "the source"}, ctx.andrew, %{})

    assert %{triage: "folded", status: "folded"} = row(ctx, f)
    assert row(ctx, s).outcome =~ "Folded from ##{f}"
    assert %{} = row(ctx, s).owes
    assert act(ctx, s, "#{s}.1").held_by == []
  end

  test "drop: a reason is needed and stored, and the hold ends", ctx do
    s = source(ctx)
    {:ok, f} = file(ctx, "found", %{source: %{task: s, act: "#{s}.1"}, filing: @work})
    assert {:error, _} = Sunna.queue_triage_drop(ctx.h, f, "", ctx.andrew, %{})
    assert {:ok, ^f} = Sunna.queue_triage_drop(ctx.h, f, "not needed", ctx.andrew, %{})
    assert %{triage: "dropped", status: "dropped"} = row(ctx, f)
    assert act(ctx, s, "#{s}.1").held_by == []

    assert %{what: "dropped", note: "not needed"} =
             Enum.find(Sunna.queue_triage_list(ctx.h).decided, &(&1.number == f))
  end

  test "restart: a hold the stop left unwritten is written by reconcile", ctx do
    s = source(ctx)
    {:ok, f} = file(ctx, "found", %{source: %{task: s, act: "#{s}.1"}, filing: @work})

    :ok =
      Sunna.queue_triage_drop(ctx.h, f, "x", ctx.andrew, %{})
      |> then(fn {:ok, _} -> :ok end)

    assert :ok = Sunna.queue_triage_reconcile(ctx.h)
    assert act(ctx, s, "#{s}.1").held_by == []
  end
end
