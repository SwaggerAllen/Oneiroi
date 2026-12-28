defmodule Oneiroi.Seshat.CoderReplyAuthorTest do
  @moduledoc """
  A reply her coder writes from its conversation shows under her coder's
  name, `<resident>'s coder` (sunna/coder#3, sunna#217): a task's worker
  answering a mention in the task's thread reads as her coder, never as
  her. Example 12's attribution.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Queue.Service

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    {:ok, _} = Seshat.household_name(andrew, "nest#{System.unique_integer([:positive])}")
    h = Gaia.household_of(andrew)
    slug = "mira-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Mira", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Service.open_task(
        h,
        %{
          project: "p",
          slug: "t",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Read it", type: "review", assignee: "witness:#{witness.id}"}]]
        },
        andrew
      )

    :ok = perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => h, "task" => n})
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)
    %{andrew: andrew, mira: Actor.new(:resident, id), n: n}
  end

  test "(12) her coder's reply in the task's thread is shown as her coder's; her own as hers",
       ctx do
    thread = Seshat.task_thread_path(ctx.n)

    {:ok, coder} =
      Seshat.household_reply(ctx.mira, thread, %{"content" => "One per stream."}, coder: true)

    {:ok, own} = Seshat.household_reply(ctx.mira, thread, %{"content" => "Agreed."})

    {:ok, read} = Seshat.household_read(ctx.andrew, thread)
    text = inspect(read)
    assert text =~ "Reply ##{coder.number} by Mira's coder"
    assert text =~ "Reply ##{own.number} by Mira at"
  end
end
