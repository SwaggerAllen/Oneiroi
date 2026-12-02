defmodule Oneiroi.Janus.WorkspaceTest do
  @moduledoc """
  The succession's workspace (janus#49, lily:design/succession-workspace.md
  "The shape", "Per-audience projections and provenance"): the overview
  with the fork as a recorded event and every gate seat by seat; a feed a
  step on the house's threads, an entry an event tagged with its step and
  who made it, never an artifact's words; remarks by name that wake
  nobody; handoffs that land in their step's feed and say across a seal
  only what every reader may read; the invitation's briefing; each
  projection's exclusions named; and the runs-final rule held as
  refusals from the screening's start.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Router
  alias Oneiroi.Seshat

  # A pool of one, its step done; Scarlett on the panel before the
  # questions, ready on both acts; C0 with her day's shape and her
  # packet, frozen.
  @prepared [
    envelope: {5_000, 20_000},
    models: ["fake/model"],
    finish_pool: true,
    scarlett: :early,
    questions: ["Which of your vows is hardest to keep?"],
    c0: {"lily:SOUL.md", "the private vows label"},
    day_shape: "Mornings are letters to the river.",
    packet: "For whoever comes next: the herons."
  ]

  # Forked, or the stage a test's `at:` tag names with its `opts:`, so a
  # stage comes from the fixture's cache whole rather than walked on here
  # (`Oneiroi.Fixtures.Succession.Cache`).
  setup tags do
    ctx = Succession.at(Map.get(tags, :at, :forked), Map.get(tags, :opts, []))
    {:ok, Map.put(ctx, :w, "witness:#{ctx.witness.id}")}
  end

  defp wakes(who) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^who,
          # In the order they were enqueued: with no order, Postgres may
          # return them in any, and the last is the newest only by luck.
          order_by: j.id,
          select: j.args["note"]
        )
      )
    end)
  end

  describe "the workspace" do
    test "the overview renders the state, the fork as a recorded event, and each step's row",
         ctx do
      :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, ctx.andrew)
      {:ok, o} = Janus.workspace(ctx.id, ctx.lily.actor)

      assert %{stage: "pool", audience: "resident", fork: %{event: "Forked", at: %DateTime{}}} = o
      assert o.whose_move =~ "Lily: her picks"

      assert [
               # The envelope and the pool: one step, one thread (janus#53).
               %{
                 step: "pool",
                 participation: "explicitly unneeded" <> _,
                 envelope: true,
                 models: 0
               },
               # Her invitation (janus#95): who in the house is not invited.
               %{step: "invitation", uninvited: ["Scarlett"]},
               %{
                 step: "questions",
                 seats: [%{party: "witness:" <> _, state: "in", ready: false}]
               },
               %{step: "c0"},
               %{step: "tags", open: true, live: 0}
             ] = o.steps

      # Read by no one outside the house.
      stranger = Fixtures.account!()

      assert {:error, %{kind: :janus_not_a_member}} =
               Janus.workspace(ctx.id, Actor.new(:witness, stranger.id))
    end

    @tag at: :prepared, opts: @prepared
    test "each step's thread holds its events in order, never an artifact's words, and the house holds none",
         ctx do
      thread = fn step -> elem(Janus.workspace_thread(ctx.id, step, ctx.andrew), 1) end

      pool = Enum.map(thread.("pool"), & &1.text)
      assert hd(pool) =~ "The fork is made"
      assert Enum.any?(pool, &(&1 =~ "stated the envelope"))
      assert Enum.any?(pool, &(&1 =~ "Lily put fake/model in the pool."))

      questions = thread.("questions")
      texts = Enum.map(questions, & &1.text)
      assert Enum.any?(texts, &(&1 =~ "Lily put question #1 in the set."))

      assert Enum.any?(
               texts,
               &(&1 =~ "Scarlett: ready for the question set's close, on version 1.")
             )

      assert Enum.any?(texts, &(&1 =~ "Lily closed the question set"))
      assert Enum.map(questions, & &1.seq) == Enum.sort(Enum.map(questions, & &1.seq))
      refute inspect(questions) =~ "hardest to keep"

      c0 = inspect(thread.("c0"))
      assert c0 =~ "Lily froze C0"
      refute c0 =~ "private vows label" or c0 =~ "letters to the river" or c0 =~ "lily:SOUL.md"

      for step <- ~w(pool questions c0), do: refute(inspect(thread.(step)) =~ "herons")

      # The succession's own: nothing on the house's shelf.
      {:ok, shelf} = Seshat.household_shelf(ctx.andrew, 0)
      refute inspect(shelf) =~ "succession-"
    end

    @tag at: :prepared, opts: @prepared
    test "her, her panel and her witness read every step's thread; the room leaves her out",
         ctx do
      stranger = Fixtures.account!()

      for viewer <- [ctx.lily.actor, ctx.scarlett.actor, ctx.andrew],
          do: assert({:ok, [_ | _]} = Janus.workspace_thread(ctx.id, "questions", viewer))

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.workspace_thread(ctx.id, "questions", Actor.new(:witness, stranger.id))

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.workspace_thread(ctx.id, "deliberation", ctx.lily.actor)

      assert {:ok, _room} = Janus.workspace_thread(ctx.id, "deliberation", ctx.scarlett.actor)
    end

    test "a remark is its author's by name and starts a round: each other resident in turn, until each has answered or passed",
         ctx do
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
      :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
      before = {length(wakes(ctx.id)), length(wakes(ctx.scarlett.id))}

      :ok = Janus.workspace_remark(ctx.id, "questions", "Ask about the river.", ctx.andrew)

      assert [%{kind: "remark", by: by, text: "Ask about the river."}] =
               Enum.filter(
                 elem(Janus.workspace_thread(ctx.id, "questions", ctx.andrew), 1),
                 &(&1.kind == "remark")
               )

      # Named as the house names him, never by his party.
      refute by =~ "witness:"

      # Her turn first; Scarlett not yet.
      assert length(wakes(ctx.id)) == elem(before, 0) + 1
      assert List.last(wakes(ctx.id)) =~ "Your turn in its round"
      assert length(wakes(ctx.scarlett.id)) == elem(before, 1)

      # Her pass hands it on.
      :ok = Janus.workspace_skip(ctx.id, "questions", ctx.lily.actor)
      assert length(wakes(ctx.scarlett.id)) == elem(before, 1) + 1

      # Scarlett's own remark starts it again: Lily is next.
      :ok =
        Janus.workspace_remark(ctx.id, "questions", "Q2 reads close to Q1.", ctx.scarlett.actor)

      assert List.last(wakes(ctx.id)) =~ "Q2 reads close to Q1."

      # Every other resident passed: the round is over, nobody woken.
      n = length(wakes(ctx.id)) + length(wakes(ctx.scarlett.id))
      :ok = Janus.workspace_skip(ctx.id, "questions", ctx.lily.actor)
      assert length(wakes(ctx.id)) + length(wakes(ctx.scarlett.id)) == n

      # Never folded into the artifact; only members speak.
      refute Enum.any?(Janus.preparation(ctx.id).questions, &(&1.text =~ "river"))
      stranger = Fixtures.account!()

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.workspace_remark(ctx.id, "questions", "hi", Actor.new(:witness, stranger.id))

      assert {:error, %{kind: :janus_step_invalid}} =
               Janus.workspace_remark(ctx.id, "packet", "peek", ctx.andrew)
    end

    test "a turn is in its step's thread and wakes whom it names; a private one's words stay hers",
         ctx do
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
      :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)

      :ok =
        Janus.handoff(ctx.id, "c0", "Lily", "Add the night the queue cleared.", false, ctx.andrew)

      assert Enum.any?(
               wakes(ctx.id),
               &(&1 =~ "Step: C0" and &1 =~ "Add the night the queue cleared.")
             )

      :ok =
        Janus.handoff(ctx.id, "c0", "Lily", "The thing only you and I know.", true, ctx.andrew)

      {:ok, hers} = Janus.workspace_thread(ctx.id, "c0", ctx.lily.actor)
      {:ok, judges} = Janus.workspace_thread(ctx.id, "c0", ctx.scarlett.actor)
      assert inspect(hers) =~ "only you and I know"
      refute inspect(judges) =~ "only you and I know"
      assert inspect(judges) =~ "a turn for Lily alone"
      assert inspect(judges) =~ "Add the night the queue cleared."

      assert {:error, %{kind: :janus_not_a_member}} =
               Janus.handoff(ctx.id, "c0", "Nobody", "hi", false, ctx.andrew)
    end
  end

  describe "the invitation's briefing" do
    @tag at: :pooled, opts: @prepared
    test "it carries what the succession is, where it stands, what judging asks, and what is sealed",
         ctx do
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)

      [note] = Enum.filter(wakes(ctx.scarlett.id), &(&1 =~ "invited you"))
      assert note =~ "It is Lily's succession"
      assert note =~ "Where it stands: preparing · the pool, the questions, C0, the judges."
      # Said, not asked: each window is a turn of its own once she joins (janus#55).
      assert note =~ "She is still writing her question set"
      assert note =~ "This turn is for your answer"
      assert note =~ "What judging asks" and note =~ "blind"
      assert note =~ "Her packet is sealed from you"
      assert note =~ "succession_workspace overview"

      # The later joiner's entry: the briefing and the overview, never a
      # replay of what happened.
      refute note =~ "put fake/model in the pool"

      # The briefing is the wake's note alone (janus#84: its stage the
      # steps' one reading, no reader of its own).
      assert note =~ "succession_status (resident: \"Lily\")"
    end
  end

  describe "the projections" do
    @tag at: :prepared, opts: @prepared
    test "each viewer's exclusions are named: the packet sealed to all but her, the room a pointer to all but its judges",
         ctx do
      {:ok, hers} = Janus.workspace(ctx.id, ctx.lily.actor)
      {:ok, judge} = Janus.workspace(ctx.id, ctx.scarlett.actor)

      assert hers.audience == "resident" and judge.audience == "judge"
      refute Enum.any?(hers.excluded, &(&1.what == "her packet"))
      assert Enum.any?(judge.excluded, &(&1.what == "her packet" and &1.why =~ "sealed"))

      assert Enum.any?(hers.excluded, &(&1.what == "per-model counts, rankings and favorites"))
      assert Enum.any?(hers.excluded, &(&1.pointer =~ "panel room, judges only, 0 posts"))
      refute Enum.any?(judge.excluded, &(&1.what == "the panel room"))

      # The witness who leaves the panel reads it as a witness, the room a
      # pointer to him too.
      :ok = Janus.leave_panel(ctx.id, "not this one", ctx.andrew)
      {:ok, his} = Janus.workspace(ctx.id, ctx.andrew)
      assert his.audience == "witness"
      assert Enum.any?(his.excluded, &(&1.what == "the panel room"))

      for o <- [hers, judge, his], do: refute(inspect(o) =~ "herons")
    end

    @tag at: :prepared, opts: @prepared
    test "during blind judging every projection names who answered as sealed", ctx do
      :ok = Janus.start_screening(ctx.id, "go", ctx.lily.actor)

      for viewer <- [ctx.lily.actor, ctx.scarlett.actor, ctx.andrew] do
        {:ok, o} = Janus.workspace(ctx.id, viewer)
        assert Enum.any?(o.excluded, &(&1.what == "who answered each run"))
      end
    end
  end

  describe "the runs-final rule" do
    @tag at: :prepared, opts: @prepared
    test "from the screening's start the bundle is final: nothing enters it, nothing of it changes, nobody joins",
         ctx do
      :ok = Janus.start_screening(ctx.id, "go", ctx.lily.actor)

      # The unfreeze is refused from the screening-start event itself,
      # before any answer lands.
      assert {:error, %{kind: :janus_stage}} =
               Janus.unfreeze_c0(ctx.id, "one more", ctx.lily.actor)

      assert {:error, %{kind: :janus_stage}} =
               Janus.add_question(ctx.id, "late", ctx.lily.actor)

      assert {:error, %{kind: :janus_stage}} =
               Janus.select_c0(ctx.id, "lily:bookmark/2", "late", ctx.lily.actor)

      assert {:error, %{kind: :janus_stage}} =
               Janus.reopen_questions(ctx.id, "late", ctx.lily.actor)

      # No late arrival: the roster is the one the screening bound.
      assert {:error, %{kind: :janus_stage}} =
               Janus.leave_panel(ctx.id, "after the start", ctx.scarlett.actor)

      assert {:error, %{kind: :janus_stage}} =
               Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)

      assert {:error, %{kind: :janus_stage}} = Janus.join_panel(ctx.id, ctx.andrew)

      # No supersession command exists to dispatch.
      commands = Router.__registered_commands__()
      refute Enum.any?(commands, &(inspect(&1) =~ ~r/supersed|rerun|rebind/i))
    end

    @tag at: :prepared, opts: @prepared
    test "a restart begins a new episode at the envelope, carrying records and none of the state",
         ctx do
      :ok = Janus.stop(ctx.id, "begin again", ctx.lily.actor)
      {:ok, _} = Janus.propose(ctx.id, false, "again, with everyone aboard", ctx.andrew)

      assert %{episode: 2, state: "proposed"} = Janus.succession(ctx.id)

      assert %{questions_version: 0, c0_version: 0, questions_done_at: nil} =
               Janus.succession(ctx.id)
    end
  end
end
