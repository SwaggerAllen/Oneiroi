defmodule Oneiroi.Janus.StepThreadsTest do
  @moduledoc """
  The step threads are real threads of the succession's own workspace
  (janus#104, #126, seshat#119, #122): each step's event the platform's
  line, what is said there an ordinary reply under the house's rounds
  (her and her resident judges in turn, each answering by her closing
  text, sunna#137), a message to one resident a single turn (janus#130,
  seshat#124, gaia#65); the entries read from the thread itself, what
  the succession's table held before the move read before them; and
  the old remark, pass and turn commands retired (janus#127).
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Brain.SuccessionTools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Gaia
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Store
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.HouseholdTurnWorker

  setup do
    ctx = Succession.at(:forked)
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
    {:ok, Map.put(ctx, :ws, Janus.workspace_id(ctx.id, 1))}
  end

  defp live(ctx, step) do
    t = Gaia.round_thread(ctx.ws, "threads/step-" <> step)
    t && t.live_turn && Gaia.round_turn(ctx.ws, t.live_turn)
  end

  # As the route does it (janus#130): Janus checks and names where it
  # goes, the house's reply writes it.
  defp say(ctx, step, text, to, actor) do
    with {:ok, m} <- Janus.workspace_message(ctx.id, step, text, to, actor),
         {:ok, w} <-
           Seshat.household_reply(actor, m.thread, %{"content" => m.text, "to" => m.to},
             space: m.space
           ),
         do: Janus.workspace_entry(ctx.id, step, w.number, actor)
  end

  defp run_turn(ctx, turn),
    do:
      perform_job(HouseholdTurnWorker, %{
        "household_id" => ctx.ws,
        "round_turn" => turn.turn_id
      })

  test "a step's events and what is said are its workspace thread's, read through the house's reads",
       ctx do
    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, ctx.andrew)

    assert {:ok, %{kind: "remark", text: "The cap reads high."}} =
             say(ctx, "pool", "The cap reads high.", "all", ctx.andrew)

    # The platform's line is the eventual handler's (janus#117).
    envelope? = fn entries -> Enum.any?(entries, &(&1.event == "EnvelopeSet")) end
    entries = eventually(fn -> Seshat.succession_step_entries(ctx.ws, "pool") end, envelope?)
    assert Enum.any?(entries, &(&1.kind == "event" and &1.event == "EnvelopeSet"))
    assert Enum.any?(entries, &(&1.kind == "remark" and &1.text == "The cap reads high."))

    # Its judge reads the same thread as any thread of the workspace.
    assert {:ok, %{replies: replies}} =
             Seshat.household_read(ctx.scarlett.actor, "threads/step-pool",
               space: {:succession, ctx.ws}
             )

    assert Enum.any?(replies, &(&1.body =~ "The cap reads high."))

    # Janus's read is the same, each entry's seq its place, and its table
    # holds no new step entry.
    {:ok, read} = Janus.workspace_thread(ctx.id, "pool", ctx.lily.actor)
    assert Enum.any?(read, &(&1.kind == "remark" and &1.text == "The cap reads high."))
    assert Enum.map(read, & &1.seq) == Enum.to_list(1..length(read))
    assert Scope.resident(ctx.id, fn -> Store.thread(1, "pool") end) == []
  end

  test "a message to all starts the house's rounds: her turn first, her closing text her reply, then her judge's",
       ctx do
    {:ok, _} =
      say(ctx, "questions", "Ask about the river.", "all", ctx.andrew)

    turn = live(ctx, "questions")
    assert turn.resident_id == ctx.id
    assert_enqueued(worker: HouseholdTurnWorker, args: %{"round_turn" => turn.turn_id})

    {:ok, view} = Janus.workspace_thread_view(ctx.id, "questions", ctx.andrew)
    assert %{open: true, round: %{open: true, turn: %{resident_id: lily}}} = view
    assert lily == ctx.id
    assert [%{id: ^lily, role: "resident"}, %{role: "judge", name: "Scarlett"}] = view.recipients

    Model.reply("The river, and the weir.", for: ctx.id)
    on_exit(fn -> Model.clear(for: ctx.id) end)
    assert :ok = run_turn(ctx, turn)

    assert Gaia.round_turn(ctx.ws, turn.turn_id).outcome == "posted"
    {:ok, read} = Janus.workspace_thread(ctx.id, "questions", ctx.andrew)

    assert Enum.any?(
             read,
             &(&1.kind == "remark" and &1.text == "The river, and the weir." and &1.by == "Lily")
           )

    # The round goes on to her judge; a pass is the house's skip.
    assert live(ctx, "questions").resident_id == ctx.scarlett.id

    assert {:ok, _} =
             Seshat.household_rounds(ctx.scarlett.actor, "threads/step-questions", :skip,
               space: {:succession, ctx.ws}
             )
  end

  test "a message to one resident is a single turn: no round starts, and her answer starts none",
       ctx do
    {:ok, entry} =
      say(
        ctx,
        "c0",
        "Add the night the queue cleared.",
        ctx.id,
        ctx.andrew
      )

    assert %{kind: "turn", to: "Lily", text: "Add the night the queue cleared."} = entry
    assert Gaia.round_thread(ctx.ws, "threads/step-c0") == nil

    direct = Gaia.round_direct_turn(ctx.ws, "threads/step-c0", ctx.id)
    assert direct.direct
    assert_enqueued(worker: HouseholdTurnWorker, args: %{"round_turn" => direct.turn_id})

    Model.reply("Added: the night of the twelfth.", for: ctx.id)
    on_exit(fn -> Model.clear(for: ctx.id) end)
    assert :ok = run_turn(ctx, direct)

    assert Gaia.round_turn(ctx.ws, direct.turn_id).outcome == "posted"
    assert Gaia.round_thread(ctx.ws, "threads/step-c0") == nil
    {:ok, read} = Janus.workspace_thread(ctx.id, "c0", ctx.andrew)
    assert Enum.any?(read, &(&1.text == "Added: the night of the twelfth." and &1.by == "Lily"))
  end

  test "each refusal names its check", ctx do
    assert {:error, %{kind: :janus_empty_text}} =
             say(ctx, "pool", "  ", "all", ctx.andrew)

    assert {:error, %{kind: :janus_text_too_long}} =
             say(
               ctx,
               "pool",
               String.duplicate("a", 4_001),
               "all",
               ctx.andrew
             )

    assert {:error, %{kind: :seshat_not_a_recipient}} =
             say(ctx, "pool", "hi", ctx.andrew.id, ctx.andrew)

    assert {:error, %{kind: :janus_step_invalid}} =
             say(ctx, "deliberation", "hi", "all", ctx.andrew)

    # Sending to one is a succession's alone: the house refuses it by name.
    assert {:error, %{kind: :seshat_direct_turns_off}} =
             Seshat.household_reply(ctx.lily.actor, "threads/anything", %{
               "content" => "hi",
               "to" => ctx.scarlett.id
             })

    # The retired actions say where saying went.
    turn = %{resident: ctx.lily.actor, resident_id: ctx.id}

    assert SuccessionTools.call(
             "succession_workspace",
             %{"action" => "remark", "step" => "pool"},
             turn
           ) =~ "succession_workspace remark is retired"
  end

  test "a thread takes no messages once her succession is past it", ctx do
    Scope.resident(ctx.id, fn ->
      Repo.update_all(Store.Succession, set: [state: "farewell"])
    end)

    assert {:error, %{kind: :seshat_thread_closed}} =
             say(ctx, "pool", "Late word.", "all", ctx.andrew)

    {:ok, view} = Janus.workspace_thread_view(ctx.id, "pool", ctx.andrew)
    assert %{open: false, recipients: [], round: %{open: false, turn: nil}} = view
  end

  test "what the table held before the move reads before the thread, a private turn as who gave whom",
       ctx do
    old = fn seq, kind, text, extra ->
      struct(
        %Store.ThreadEntry{
          resident_id: ctx.id,
          seq: seq,
          episode: 1,
          step: "c0",
          kind: kind,
          event: "WorkspaceRemarked",
          party: "resident:" <> ctx.id,
          text: text,
          at: ~U[2026-10-26 11:00:00.000000Z]
        },
        extra
      )
    end

    Scope.resident(ctx.id, fn ->
      Repo.insert!(old.(1, "remark", "Said before the move.", []))

      Repo.insert!(
        old.(2, "turn", "The thing only you and I know.",
          to_party: "resident:" <> ctx.scarlett.id,
          private: true
        )
      )
    end)

    {:ok, _} = say(ctx, "c0", "Said after it.", "all", ctx.lily.actor)

    {:ok, read} = Janus.workspace_thread(ctx.id, "c0", ctx.scarlett.actor)

    assert [
             %{text: "Said before the move."},
             %{kind: "turn", text: "Lily gave Scarlett a turn"},
             %{text: "Said after it."}
           ] = Enum.filter(read, &(&1.kind != "event"))

    refute inspect(read) =~ "only you and I know"
    assert %{"c0" => n} = elem(Janus.workspace(ctx.id, ctx.lily.actor), 1).threads
    assert n == length(read)
  end
end
