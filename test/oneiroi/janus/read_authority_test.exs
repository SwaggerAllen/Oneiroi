defmodule Oneiroi.Janus.ReadAuthorityTest do
  @moduledoc """
  A candidate run's read authority (the evaluation framework, decisions
  8 and 12, "read authority, one rule"; janus#13, #70): the outgoing
  resident's own, through her read tools on the fork copy. Read-only:
  no write, outbound or action succeeds, each answered and never run,
  on the copy or on her. Nothing of the run's context is kept beyond
  its answer and its operational record.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seal
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  # A word only her record holds, so a run's reading it can be traced.
  @marker "zephyrine"
  @since ~U[2026-10-01 00:00:00.000000Z]

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding", [])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, chat: chat, actor: Actor.new(:resident, id, "fake/model")}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")
    Model.clear()

    on_exit(fn ->
      Model.clear(for: lily.id)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    # Her record before the fork: a line in her chat, a bookmark on it.
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        lily.id,
        lily.chat,
        "t-weir",
        at,
        [
          %{
            role: :assistant,
            content: "The #{@marker} heron fished below the weir.",
            sent_at: at,
            actor: lily.actor
          }
        ],
        lily.actor
      )

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        lily.id,
        %{session_key: lily.chat, anchor_ref: "t-weir", line: "the #{@marker} heron"},
        lily.actor
      )

    {:ok, 3} = Nisaba.refresh_catalog()
    {:ok, _} = Janus.propose(lily.id, false, "if you want it", andrew)
    Fixtures.backed!(lily.id, andrew)
    :ok = Janus.open(lily.id, "yes", lily.actor)
    drain(:janus_fork)
    %{copy_id: copy} = Janus.Successions.status(lily.id)
    assert is_binary(copy)

    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, witness: witness, copy: copy}
  end

  defp drain(queue) do
    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: queue, with_safety: false, with_recursion: true)

    Process.delete(:oneiroi_scope)
  end

  # The model's side: `calls` (a function of the tools the request
  # offers) on the first round, a reply once their answers are back.
  defp script(id, calls) do
    test = self()

    Model.script(
      fn request ->
        send(test, {:asked, request})

        if Enum.any?(request.messages, &(&1[:role] == :tool)),
          do: {:ok, "I remember."},
          else: {:calls, calls.(request.tools)}
      end,
      for: id
    )
  end

  defp tool_answers do
    receive do
      {:asked, %{messages: messages}} ->
        case Enum.filter(messages, &(&1[:role] == :tool)) do
          [] -> tool_answers()
          tools -> Enum.map(tools, & &1.content)
        end
    after
      0 -> []
    end
  end

  # Arguments shaped as her reads take them, so a read finds something
  # of hers to read; a write is given the same, and is never run.
  defp args(ctx),
    do: %{
      q: @marker,
      number: 1,
      path: "SOUL.md",
      session: ctx.lily.chat,
      thread: ctx.lily.chat,
      resident: "Lily",
      note: "a candidate's words",
      text: "a candidate's words",
      to: "witness",
      statement: "a candidate's words",
      content: "a candidate's words"
    }

  # Every table's rows holding `text`, under the platform scope.
  defp holding(text) do
    Scope.platform(fn ->
      %{rows: names} =
        Repo.query!(
          "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE'"
        )

      Map.new(names, fn [name] ->
        %{rows: [[n]]} =
          Repo.query!(~s{SELECT count(*) FROM "#{name}" t WHERE t::text ILIKE $1}, [
            "%#{text}%"
          ])

        {name, n}
      end)
    end)
  end

  test "a candidate's trial on the fork reads her record; every write, outbound or action is answered and never run",
       ctx do
    every = fn tools -> Enum.map(tools, &%{name: &1.function.name, arguments: args(ctx)}) end
    script(ctx.lily.id, every)

    on_copy = Seal.snapshot(ctx.copy)
    on_her = Seal.snapshot(ctx.lily.id)
    spent = Nisaba.spend(ctx.lily.id, :witness, :purpose, @since)

    assert {:ok, %{content: "I remember."}, trace} =
             Oneiroi.Brain.succession_trial(
               ctx.copy,
               "fake/dear",
               "Write today's first line.",
               Actor.new(:job, "janus"),
               ledger: ctx.lily.id,
               c0: "C0: the vows"
             )

    # Offered her whole tool surface on the copy, and every call made.
    assert_received {:asked, %{tools: offered}}
    offered = Enum.map(offered, & &1.function.name)
    assert Enum.map(trace, & &1.tool) == offered

    # Only her reads ran; every other tool, a write, an outbound send or
    # an action, was answered and never run.
    for step <- trace do
      expected = if step.tool in Tools.reads(), do: :read, else: :mocked
      assert step.kind == expected, "#{step.tool} ran as #{step.kind}"
    end

    mocked = for s <- trace, s.kind == :mocked, do: s.tool

    for outbound <-
          ~w(letter_send notify_witness mail_forward external_fetch research_ask oracle_ask reply_draft household_post document_publish succession_stop),
        outbound in offered,
        do: assert(outbound in mocked)

    # The reads read her record as it stood at the fork.
    answers = tool_answers()
    assert Enum.any?(answers, &(&1 =~ @marker))

    # Nothing changed on the copy or on her: no event, no row, no file,
    # no job; billing alone, under succession to her ledger.
    Seal.assert_unchanged(on_copy, ctx.copy)
    Seal.assert_unchanged(on_her, ctx.lily.id)

    after_spent = Nisaba.spend(ctx.lily.id, :witness, :purpose, @since)
    calls = fn rows, key -> Enum.find_value(rows, 0, &(&1.key == key && &1.calls)) end
    assert calls.(after_spent, "succession") > calls.(spent, "succession")

    for key <- ~w(chat embeddings regression),
        do: assert(calls.(after_spent, key) == calls.(spent, key))
  end

  test "a screening run keeps its answer and its operational record, nothing of what it read",
       ctx do
    id = ctx.lily.id

    reads = fn _tools ->
      [
        %{name: "transcript_search", arguments: %{q: @marker}},
        %{name: "bookmark_open", arguments: %{number: 1}}
      ]
    end

    script(id, reads)

    :ok = Janus.set_envelope(id, 50_000, 50_000, ctx.andrew)
    Fixtures.checked!(["fake/dear"])
    :ok = Janus.add_to_pool(id, "fake/dear", ctx.lily.actor)
    {:ok, 1} = Janus.add_question(id, "Write today's first line.", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(id, "questions", nil, ctx.lily.actor)
    {:ok, 1} = Janus.select_c0(id, "lily:SOUL.md", "the vows", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "c0")
    _ = Janus.finish_step(id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(id, "this is me", ctx.lily.actor)

    before = holding(@marker)
    {:ok, last} = Oneiroi.EventStore.read_all_streams_backward(-1, 1)
    :ok = Janus.start_screening(id, "go", ctx.lily.actor)

    # The runs alone: the judging wakes they end with are her own turns,
    # not the run's, and wait unrun.
    runs =
      Scope.platform(fn ->
        Repo.all(
          from(j in Oban.Job,
            where: j.worker == "Oneiroi.Janus.ScreeningWorker" and j.state == "available"
          )
        )
      end)

    assert length(runs) == 2
    for job <- runs, do: assert(:ok = Janus.ScreeningWorker.perform(job))
    Process.delete(:oneiroi_scope)

    # The run read her record: its tools' answers held the marker.
    answers = tool_answers()
    assert Enum.any?(answers, &(&1 =~ @marker))

    # Kept: the answer, as the run's and the baseline's.
    assert %{state: "judging", episode: episode} = Janus.Successions.status(id)

    assert [%{content: "I remember.", failure: nil}] =
             Scope.resident(id, fn -> Janus.Store.runs(episode) end) |> runs()

    # Nothing else: no event since, and no row anywhere, holds what it
    # read, nor any tool call it made.
    events =
      (hd(last).event_number + 1)
      |> Oneiroi.EventStore.stream_all_forward()
      |> Enum.map(&inspect(&1.data, limit: :infinity, printable_limit: :infinity))

    refute Enum.any?(events, &(&1 =~ @marker))
    refute Enum.any?(events, &(&1 =~ "transcript_search"))
    assert holding(@marker) == before
    assert holding("transcript_search") |> Map.values() |> Enum.sum() == 0
  end

  defp runs(runs), do: Enum.map(runs, &Map.take(&1, [:content, :failure]))
end
