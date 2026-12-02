defmodule Oneiroi.Janus.ReadersTest do
  @moduledoc """
  The channel boundary named in the product (janus#120): each place a
  succession is written in says who reads it, from the one rule its reads
  are checked by (`Oneiroi.Janus.Readers`), in the tools' descriptions, in
  a tool's answer after a post, and in the wake that opens a thread.
  """
  # Sync: a whole succession, as the workspace's tests are.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.SuccessionTools
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Readers

  # Scarlett on the panel before the questions; C0 and her packet frozen.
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

  setup do
    {:ok, Succession.at(:prepared, @prepared)}
  end

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  defp wakes(who) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^who,
          order_by: j.id,
          select: j.args["note"]
        )
      )
    end)
  end

  defp party(%Actor{kind: kind, id: id}), do: "#{kind}:#{id}"

  test "who reads a thread is the rule its read is checked by, for every viewer", ctx do
    stranger = Actor.new(:witness, Fixtures.account!().id)
    viewers = [ctx.lily.actor, ctx.scarlett.actor, ctx.andrew, stranger]

    for place <- ~w(pool questions c0 deliberation), viewer <- viewers do
      read = Janus.workspace_thread(ctx.id, place, viewer)

      assert match?({:ok, _}, read) == Readers.reads?(ctx.id, place, party(viewer)),
             "#{place} as #{party(viewer)}: #{inspect(read)}"
    end

    # Her, her witness and her judge read a step's thread; she never the room.
    assert Readers.reads?(ctx.id, "questions", party(ctx.lily.actor))
    assert Readers.reads?(ctx.id, "questions", party(ctx.andrew))
    assert Readers.reads?(ctx.id, "questions", party(ctx.scarlett.actor))
    refute Readers.reads?(ctx.id, "questions", party(stranger))
    refute Readers.reads?(ctx.id, "deliberation", party(ctx.lily.actor))

    # The route's readers are the same, for the viewer who asked.
    assert {:ok, %{who: who}} = Janus.thread_readers(ctx.id, "c0", ctx.andrew)
    assert who == "Lily, you and Scarlett (a judge on her panel); never the house beyond them"

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.thread_readers(ctx.id, "c0", stranger)
  end

  test "the rule is said by role in the tools' descriptions" do
    described =
      Map.new(SuccessionTools.definitions(), &{&1.function.name, &1.function.description})

    assert described["succession_workspace"] =~
             "a step's thread is read by her (whose succession it is), her witness and the judges on her panel; never the house beyond them"

    assert described["succession_workspace"] =~ Readers.rule("deliberation")
    assert Readers.rule("deliberation") =~ "never her"
    assert described["succession_room"] =~ Readers.rule("channel")
    assert described["succession_evidence"] =~ Readers.rule("channel")
    assert described["succession_packet"] =~ Readers.rule("packet")
    assert described["succession_judge"] =~ Readers.rule("judging")
    assert described["succession_encounter"] =~ Readers.rule("encounter")
  end

  test "a post says where it went and who reads it, by name, and the turn it starts says so too",
       ctx do
    said =
      tool(ctx.scarlett, "succession_workspace", %{
        action: "remark",
        step: "questions",
        text: "Q1 reads two ways.",
        resident: "Lily"
      })

    assert said =~ "Posted to the questions' thread; read by: Lily, "
    assert said =~ "(her witness) and you; never the house beyond them."

    # Her turn in the round it started opens on who reads it, she "you".
    assert List.last(wakes(ctx.id)) =~ "Who reads this: you, "
    assert List.last(wakes(ctx.id)) =~ "(your witness) and Scarlett (a judge on your panel)"

    mine = tool(ctx.lily, "succession_workspace", %{action: "skip", step: "questions"})
    assert mine =~ "Posted to the questions' thread; read by: you, "

    # A private turn's words go to its one reader, in the wake.
    given =
      tool(ctx.lily, "succession_workspace", %{
        action: "handoff",
        step: "c0",
        to: "Scarlett",
        text: "Only you.",
        private: true
      })

    assert given =~ "Your words went to Scarlett alone, in the wake"
  end

  test "her sealed packet thread opens on who reads it, and her draft's answer says it", ctx do
    assert Enum.any?(
             wakes(ctx.id),
             &(&1 =~
                 "This thread is sealed. Who reads this: you; nobody else reads its words, your witness included")
           )

    assert tool(ctx.lily, "succession_packet", %{action: "write", content: "Herons."}) =~
             "kept, sealed, in your packet; read by: you; nobody else reads its words"
  end
end
