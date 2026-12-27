defmodule Oneiroi.Seshat.TaskRoundThreadsTest do
  @moduledoc """
  Rounds in a task's work document threads through the house's own post
  and reply (task #257, part C): seshat/turns#2 (a round a thread,
  counted apart from the task's thread's, the answer stamped with the
  draft it answers; a house document thread keeps the house's rules),
  seshat/turns#3 (a single session named there) and seshat/household#7
  (every post there adds one link line to the task's thread, whoever
  wrote it). Under a house whose conversation is round-robin, which a
  task's threads do not follow. Each acceptance example is named by its
  number in task #257's decisions. The in-memory provider; no network.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Work.TaskTurnWorker

  @plan "human/andrew/plan.md"

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat, m: "resident:#{id}"}
    end

    lily = resident.("Lily")
    wren = resident.("Wren")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    {:ok, _} = Seshat.household_name(andrew, "nest#{System.unique_integer([:positive])}")

    {:ok, _} =
      Seshat.household_post(andrew, %{
        "kind" => "human",
        "path" => @plan,
        "title" => "The plan",
        "content" => "Draft one."
      })

    h = Gaia.household_of(andrew)
    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Service.open_task(
        h,
        %{
          project: "p",
          slug: "plan",
          title: "The plan",
          outcome: "agreed",
          layers: [
            [%{name: "Draft it", type: "draft", assignee: lily.m}],
            [%{name: "Review it", type: "review", assignee: wren.m}]
          ]
        },
        andrew
      )

    :ok = perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => h, "task" => n})

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, wren], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, andrew: andrew, lily: lily, wren: wren, h: h, n: n, thread: Seshat.task_thread_path(n)}
  end

  defp doc_thread!(ctx, content) do
    {:ok, %{path: path, thread_kind: "work_doc"} = posted} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "task" => ctx.n, "content" => content})

    {path, posted}
  end

  # A post from her task session.
  defp from_session(r, thread, text),
    do: Seshat.household_reply(r.actor, thread, %{"content" => text}, origin: :work)

  defp replies(ctx, thread) do
    {:ok, t} = Seshat.household_read(ctx.andrew, thread)
    t.replies
  end

  defp links(ctx), do: for(r <- replies(ctx, ctx.thread), r.meta["by_kind"] == "link", do: r)

  defp turns(kind, thread),
    do:
      for(
        j <- all_enqueued(worker: TaskTurnWorker),
        j.args["kind"] == kind and j.args["thread"] == thread,
        do: j.args
      )

  defp rounds(ctx), do: Enum.map(Sunna.task_rounds(ctx.h, ctx.n), & &1.thread)

  test "(25) the witness posts in the work document thread: each session takes its turn there; the task's thread gets a link line a post and no round",
       ctx do
    {doc, _} = doc_thread!(ctx, "Is section two right?")

    assert rounds(ctx) == [doc]
    assert [%{"resident_id" => first}] = turns("round", doc)
    assert first == ctx.lily.id

    # Each session answers there, from her task session.
    {:ok, _} = from_session(ctx.lily, doc, "It is, as drafted.")
    {:ok, _} = from_session(ctx.wren, doc, "Agreed.")

    assert length(links(ctx)) == 3
    assert Enum.all?(links(ctx), &(&1.meta["link_thread"] == doc))
    assert rounds(ctx) == [doc]
    assert turns("round", ctx.thread) == []
  end

  test "(26) @T<n>-<reviewer> in the work document thread: only her session, one turn, no round; her answer stamped with the draft",
       ctx do
    {doc, _} = doc_thread!(ctx, "Notes.")
    :ok = Sunna.task_round_stop(ctx.h, ctx.n, doc)

    {:ok, %{number: asked}} =
      Seshat.household_reply(ctx.andrew, doc, %{
        "content" => "@T#{ctx.n}-Wren is the third section what you meant?"
      })

    assert [%{"resident_id" => wren, "reply" => ^asked}] = turns("mention", doc)
    assert wren == ctx.wren.id
    assert rounds(ctx) == []

    {:ok, %{number: answer}} = from_session(ctx.wren, doc, "Yes.")
    reply = Enum.find(replies(ctx, doc), &(&1.meta["reply"] == Integer.to_string(answer)))
    assert is_binary(reply.meta["doc_commit"])
  end

  test "(27) the reviewer posts in the document thread from her session with no round: who can act is woken, a link line, no round in either",
       ctx do
    {doc, _} = doc_thread!(ctx, "Notes.")
    :ok = Sunna.task_round_stop(ctx.h, ctx.n, doc)
    before = length(links(ctx))

    {:ok, %{number: r}} = from_session(ctx.wren, doc, "One question on section three.")

    assert_enqueued(
      worker: TaskPostWorker,
      args: %{"recipient" => ctx.lily.m, "ref" => "post:#{doc}##{r}", "kind" => "post"}
    )

    assert length(links(ctx)) == before + 1
    assert rounds(ctx) == []
  end

  test "(28) a round in the task's thread, then the witness posts in the document thread: a second round, each answer to its own thread",
       ctx do
    {:ok, _} = Seshat.household_reply(ctx.andrew, ctx.thread, %{"content" => "Where are we?"})
    {doc, _} = doc_thread!(ctx, "And here?")

    assert Enum.sort(rounds(ctx)) == Enum.sort([ctx.thread, doc])
    assert [%{"resident_id" => a}] = turns("round", ctx.thread)
    assert [%{"resident_id" => b, "note" => note}] = turns("round", doc)
    assert a == ctx.lily.id and b == ctx.lily.id
    assert note =~ "The thread is on the document #{@plan}"
  end

  test "(29) a post in the proposal's house document thread starts a house round in the main chats; the task's sessions get nothing",
       ctx do
    {:ok, %{path: house_doc}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "content" => "For the whole house."})

    assert %{stopped: false} = Gaia.round_thread(ctx.h, house_doc)
    assert all_enqueued(worker: TaskTurnWorker) == []
    assert rounds(ctx) == []
  end

  test "a post from her coder's conversation in the document thread is the worker's: it adds its link line and starts no round",
       ctx do
    {doc, _} = doc_thread!(ctx, "Notes.")
    :ok = Sunna.task_round_stop(ctx.h, ctx.n, doc)
    before = length(links(ctx))

    {:ok, _} = Seshat.household_reply(ctx.lily.actor, doc, %{"content" => "Built."}, coder: true)

    assert length(links(ctx)) == before + 1
    assert rounds(ctx) == []
  end
end
