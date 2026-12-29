defmodule Oneiroi.Brain.QueueTaskWaitDisclosureTest do
  @moduledoc """
  A task wait's reason meets the house's policies as a block's does
  (sunna#144, brain#126; the witness, 2026-12-04): a reason the house may
  not hear refuses the wait as withheld, and nothing is recorded; a
  reason it may hear is set, and the task's page and the reverse listing
  carry it whole (its clearing names task numbers alone:
  `queue_release_test.exs`). A witness's wait, set on his screen, is his words, not
  hers, and is not reviewed.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  defmodule FakeJudge do
    @behaviour Oneiroi.Kumbukumbu.Domains.DisclosureJudge

    @impl true
    def judge_disclosure(_resident_id, request) do
      if request.candidate =~ "meeting",
        do:
          {:ok,
           %{
             verdict: :discloses,
             reasons: "names the meeting",
             quote: "the meeting",
             model: "fake/judge"
           }},
        else: {:ok, %{verdict: :clean, reasons: "carries none of it", model: "fake/judge"}}
    end
  end

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(recovery garden))
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    ctx = %{
      id: id,
      key: key,
      andrew: andrew,
      lily: Actor.new(:resident, id),
      him: "account:" <> witness.id,
      household: Gaia.household_of(andrew)
    }

    say(ctx, "t-1", "The meeting at noon, ninety days.", "recovery")
    # What the turn's memory lanes held, as its assembly keeps them.
    :ok = Kumbukumbu.note_sections(id, "t-now", %{"index" => "#7 the meeting at noon"})
    {:ok, ctx}
  end

  defp say(ctx, ref, words, domain) do
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, ref, nil, domain, ctx.andrew)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        ref,
        at,
        [
          %{role: :user, content: "about #{words}", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: words, sent_at: at, actor: ctx.lily}
        ],
        ctx.lily
      )
  end

  defp judge(port) do
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:kumbukumbu, :disclosure_judge}, port))
  end

  defp tool_turn(ctx),
    do: %{resident_id: ctx.id, session_key: ctx.key, turn_ref: "t-now", resident: ctx.lily}

  defp wait(ctx, args),
    do: Tools.run("queue_task_wait", Jason.encode!(args), tool_turn(ctx))

  defp open(ctx, slug) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.household,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "done",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.id}"}]]
        },
        ctx.lily
      )

    n
  end

  test "a reason the house may not hear refuses the wait, as any write is; one it may hear sets it",
       ctx do
    judge(FakeJudge)
    :ok = Sunna.queue_open_project(ctx.household, %{slug: "p", name: "P"}, ctx.lily)
    a = open(ctx, "a")
    b = open(ctx, "b")

    said = wait(ctx, %{task: b, on: a, reason: "until the meeting is over"})
    assert said =~ "withheld"
    refute said =~ "kept between you and your witness"
    assert Sunna.queue_task(ctx.household, b).waits_on == []

    said = wait(ctx, %{task: b, on: a, reason: "after the outline lands"})
    assert said =~ "Task ##{b} waits on task ##{a}"
    assert said =~ "after the outline lands"

    # Task b's head and task a's reverse listing carry the reason whole.
    assert [%{reason: "after the outline lands"}] = Sunna.queue_task(ctx.household, b).waits_on

    assert [%{number: ^b, reason: "after the outline lands"}] =
             Sunna.queue_task(ctx.household, a).waiting_tasks
  end

  test "a witness's wait is his words, set on his screen without the review", ctx do
    judge(FakeJudge)
    :ok = Sunna.queue_open_project(ctx.household, %{slug: "p", name: "P"}, ctx.lily)
    a = open(ctx, "a")
    b = open(ctx, "b")

    :ok = Sunna.queue_task_wait(ctx.household, b, a, "after the meeting", ctx.andrew)
    assert [%{reason: "after the meeting"}] = Sunna.queue_task(ctx.household, b).waits_on
  end

  test "the tool clears a wait, and a block naming a task is refused by name", ctx do
    judge(FakeJudge)
    :ok = Sunna.queue_open_project(ctx.household, %{slug: "p", name: "P"}, ctx.lily)
    a = open(ctx, "a")
    b = open(ctx, "b")
    :ok = Sunna.queue_task_wait(ctx.household, b, a, "after a", ctx.lily)

    said = wait(ctx, %{task: b, on: a, clear: true, note: "not after all"})
    assert said =~ "Task ##{b} no longer waits on task ##{a}"

    said =
      Tools.run(
        "queue_move",
        Jason.encode!(%{task: b, act: "#{b}.1", move: "block", reason: "after a", waits_on: a}),
        tool_turn(ctx)
      )

    assert said =~ "task waits on whole tasks"
    assert said =~ ~s|queue (action: "task_wait")|
  end
end
