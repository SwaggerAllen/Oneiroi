defmodule Oneiroi.Sunna.PluginsGatesServiceTest do
  @moduledoc """
  The gate act through the queue's service (sunna/queue#29, #30): a
  template's gate dropped by the act and carried onto the tasks opened
  after, the template's reviews changed by no other path, layers given
  whole beside a template held to its reviews, and the gate sheet read
  off the task with the person and note behind each state.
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
    andrew = Actor.new(:witness, witness.id)
    :ok = Service.open_project(witness.id, %{slug: "q", name: "Q"}, andrew)

    %{
      h: witness.id,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}"
    }
  end

  defp day(ctx),
    do: [
      [%{name: "Pass", type: "draft", assignee: ctx.a_lily, artifact: "day"}],
      [
        %{
          name: "Review",
          type: "review",
          assignee: ctx.a_scarlett,
          artifact: "day",
          destination: "outside",
          action: "send"
        }
      ],
      [
        %{
          name: "Deliver",
          type: "send",
          assignee: ctx.a_lily,
          artifact: "day",
          destination: "outside"
        }
      ]
    ]

  defp open(ctx, slug, extra \\ %{}) do
    Fixtures.queue_open_task(
      ctx.h,
      Map.merge(
        %{
          project: "q",
          slug: slug,
          title: "Day",
          outcome: "sent",
          owner: ctx.a_lily,
          template: "day"
        },
        extra
      ),
      ctx.lily
    )
  end

  defp types(ctx, n), do: Reads.task(ctx.h, n).layers |> List.flatten() |> Enum.map(& &1.type)

  test "A47: the template's review dropped by the gate act; the next task opens with two steps and the drop, other paths refused",
       ctx do
    :ok = Service.define_template(ctx.h, "day", %{title: "Day", layers: day(ctx)}, ctx.andrew)
    {:ok, before} = open(ctx, "monday")

    # A resident's drop of the template's gate is refused: the witness's alone.
    assert {:error, %{site: :sunna_queue_template_gate_witness_only}} =
             Sunna.queue_template_gate(
               ctx.h,
               "day",
               %{change: "drop", review: "2.1", note: "n"},
               ctx.lily
             )

    # A redefinition taking the review out by any other path is refused.
    assert {:error, %{kind: :sunna_queue_gate_act_required}} =
             Service.define_template(
               ctx.h,
               "day",
               %{title: "Day", layers: [hd(day(ctx)), List.last(day(ctx))]},
               ctx.andrew
             )

    # Layers given whole beside the template, its review left out: refused.
    assert {:error, %{site: :sunna_queue_open_gates}} =
             open(ctx, "given", %{layers: [hd(day(ctx)), List.last(day(ctx))]})

    {:ok, still} = open(ctx, "tuesday")
    assert types(ctx, still) == ~w(draft review send)

    :ok =
      Sunna.queue_template_gate(
        ctx.h,
        "day",
        %{change: "drop", review: "2.1", note: "trusted days"},
        ctx.andrew
      )

    {:ok, after_drop} = open(ctx, "wednesday")
    assert types(ctx, after_drop) == ~w(draft send)
    assert types(ctx, before) == ~w(draft review send)

    assert Enum.any?(
             Reads.task(ctx.h, after_drop).history,
             &(&1.what == "drops carried" and &1.note =~ "trusted days")
           )

    # The delivery finishes under the drop, on the pin it names.
    :ok = Service.finish(ctx.h, after_drop, "#{after_drop}.1", %{pin: "p1"}, ctx.lily)
    :ok = Service.finish(ctx.h, after_drop, "#{after_drop}.2", %{pin: "abc123"}, ctx.lily)

    assert Enum.any?(
             Reads.task(ctx.h, after_drop).history,
             &(&1.what == "finished under drop" and &1.pin == "abc123" and
                 &1.outcome == "#{after_drop}/drop1")
           )
  end

  test "A4 and A30: the drop's one line on the history, and the sheet's states with the person and note behind them",
       ctx do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "sheet",
          title: "Sheet",
          outcome: "read",
          owner: ctx.a_lily,
          layers: [
            [%{name: "Draft", type: "draft", assignee: ctx.a_lily, artifact: "d"}],
            [%{name: "Peer", type: "review", assignee: ctx.a_scarlett, artifact: "d"}],
            [%{name: "Second", type: "review", assignee: ctx.a_scarlett, artifact: "d"}],
            [%{name: "Third", type: "review", assignee: ctx.a_lily, artifact: "d"}]
          ]
        },
        ctx.lily
      )

    :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: "abc", note: "fine", waive_rest: true},
        ctx.scarlett
      )

    :ok =
      Service.change_gate(
        ctx.h,
        n,
        %{change: "drop", review: "#{n}.4", note: "peer review waived for this one"},
        ctx.andrew
      )

    assert Enum.any?(
             Reads.task(ctx.h, n).history,
             &(&1.what == "gate dropped" and
                 &1.note == "the witness dropped gate #{n}.4: peer review waived for this one")
           )

    sheet = Service.gate_sheet(ctx.h, n, ctx.andrew)
    waived = Enum.find(sheet.reviews, &(&1.id == "#{n}.3"))
    assert %{state: "waived", drop: {:refused, _}, add: :offered, by: "resident:" <> _} = waived
    decided = Enum.find(sheet.reviews, &(&1.id == "#{n}.2"))
    assert %{state: "decided", drop: {:refused, words}} = decided
    assert words == "#{n}.2 already approved; reopen it to change it"

    assert [%{id: dropped, note: "peer review waived for this one"}] = sheet.dropped
    assert dropped == "#{n}/drop1"
  end
end
