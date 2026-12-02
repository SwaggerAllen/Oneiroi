defmodule Oneiroi.Janus.StepThreadsTest do
  @moduledoc """
  The step threads are threads of the succession's own workspace
  (janus#104, seshat#119): each step's event and every remark written
  into `threads/step-<step>` there, read by its roster through the
  house's own reads, its rounds still Janus's; the room never written
  there; and what the succession's table held before the move read
  beside it, one entry by its place.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Store
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat

  setup do
    ctx = Succession.at(:forked)
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
    {:ok, Map.put(ctx, :ws, Janus.workspace_id(ctx.id, 1))}
  end

  test "a step's events and remarks are its workspace thread's, read through the house's reads",
       ctx do
    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, ctx.andrew)
    :ok = Janus.workspace_remark(ctx.id, "pool", "The cap reads high.", ctx.andrew)

    entries = Seshat.succession_step_entries(ctx.ws, "pool")
    assert Enum.any?(entries, &(&1.kind == "event" and &1.event == "EnvelopeSet"))
    assert Enum.any?(entries, &(&1.kind == "remark" and &1.text == "The cap reads high."))

    # Its judge reads the same thread as any thread of the workspace.
    assert {:ok, %{replies: replies}} =
             Seshat.household_read(ctx.scarlett.actor, "threads/step-pool",
               space: {:succession, ctx.ws}
             )

    assert Enum.any?(replies, &(&1.body =~ "The cap reads high."))

    # Janus's read is the same, and its table holds no new step entry.
    {:ok, read} = Janus.workspace_thread(ctx.id, "pool", ctx.lily.actor)
    assert Enum.any?(read, &(&1.kind == "remark" and &1.text == "The cap reads high."))

    assert Scope.resident(ctx.id, fn -> Store.thread(1, "pool") end) == []
  end

  test "a remark's round is still the succession's: it wakes the next resident from the workspace thread",
       ctx do
    :ok = Janus.workspace_remark(ctx.id, "questions", "Ask about the river.", ctx.andrew)

    notes =
      Scope.platform(fn ->
        Repo.all(
          from(j in Oban.Job,
            where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^ctx.id,
            select: j.args["note"]
          )
        )
      end)

    assert Enum.any?(notes, &(&1 =~ "said in its thread: “Ask about the river.”"))
  end

  test "what the table held before the move reads beside the workspace's, one entry by its place",
       ctx do
    old = %Store.ThreadEntry{
      resident_id: ctx.id,
      seq: 1,
      episode: 1,
      step: "c0",
      kind: "remark",
      event: "WorkspaceRemarked",
      party: "resident:" <> ctx.id,
      text: "Said before the move.",
      at: ~U[2026-10-26 11:00:00.000000Z]
    }

    Scope.resident(ctx.id, fn -> Repo.insert!(old) end)
    :ok = Janus.workspace_remark(ctx.id, "c0", "Said after it.", ctx.lily.actor)

    {:ok, read} = Janus.workspace_thread(ctx.id, "c0", ctx.lily.actor)
    texts = for e <- read, e.kind == "remark", do: e.text
    assert texts == ["Said before the move.", "Said after it."]
    assert %{"c0" => 2} = elem(Janus.workspace(ctx.id, ctx.lily.actor), 1).threads
  end
end
