defmodule Oneiroi.Janus.ReadAuthorityTest do
  @moduledoc """
  A candidate run's read authority (the evaluation framework, decisions
  8 and 12, "read authority, one rule"; janus#13, #70): the outgoing
  resident's own, through her read tools on the fork copy. Read-only:
  no write, outbound or action succeeds, each answered and never run,
  on the copy or on her. Nothing of the run's context is kept beyond
  its answer and its operational record.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seal

  # A word only her record holds, so a run's reading it can be traced.
  @marker "zephyrine"
  @since ~U[2026-10-01 00:00:00.000000Z]

  setup do
    ctx = Succession.house()
    lily = ctx.lily
    Model.clear()
    on_exit(fn -> Model.clear(for: lily.id) end)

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

    ctx = Succession.advance(ctx, :forked)
    %{copy_id: copy, episode: episode} = Janus.Successions.status(lily.id)
    assert is_binary(copy)

    # The fork's own tail lands after the walk returns: its step line in
    # the succession's workspace is an eventual handler's (janus#117), and
    # that commit's rows the house model's, eventual too (seshat#162). The
    # walk's writes, not the trial's: the seal is read once they are in.
    ws = Janus.workspace_id(lily.id, episode)
    assert eventually(fn -> folded?(ws) end)

    {:ok, Map.put(ctx, :copy, copy)}
  end

  # The workspace's step line folded, and its head at its last commit.
  defp folded?(ws) do
    Scope.platform(fn ->
      head =
        Repo.one(
          from(s in "seshat_house_space",
            where: s.space_id == type(^ws, :binary_id),
            select: s.head_seq
          )
        )

      last =
        Repo.one(
          from(c in "seshat_house_commit",
            where: c.space_id == type(^ws, :binary_id),
            select: max(c.seq)
          )
        )

      line? =
        Repo.exists?(
          from(p in "seshat_house_post",
            where: p.space_id == type(^ws, :binary_id) and p.thread == "threads/step-pool"
          )
        )

      line? and is_integer(head) and head == last
    end)
  end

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

    Succession.advance(ctx, :prepared, models: ["fake/dear"], scarlett: false)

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
