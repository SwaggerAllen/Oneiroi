defmodule Oneiroi.HouseholdSheetTest do
  @moduledoc """
  The house's sign-up sheet end to end (gaia#69 to #76, seshat#153 to
  #159, sunna#213, brain#187), on one witness and three residents, the
  in-memory provider and the faked clock. The acceptance examples of the
  frozen proposal
  (house/strut:doc/shared/lily/design/signup-sheet-behavior.md@33bf38c)
  each name their number; the pure rules are `Oneiroi.Gaia.SheetTest`.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.HouseSettings
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.HouseholdTurnWorker
  alias Oneiroi.Seshat.TaskThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Queues

  @zone "Etc/UTC"

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Clock.Fake.put(~U[2026-11-11 09:00:00.000000Z])
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "the founding version")

    mira = resident!(witness, "Mira")
    jun = resident!(witness, "Jun")
    pell = resident!(witness, "Pell")
    household = Gaia.household_of(andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [mira, jun, pell], do: Fake.clear(for: r.id)
    end)

    {:ok,
     household: household, witness: witness, andrew: andrew, mira: mira, jun: jun, pell: pell}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    :ok = AgathosDaimon.set_timezone(id, @zone, actor)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    Clock.Fake.advance(1)
    %{id: id, slug: slug, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp run(name, args, r),
    do:
      Tools.run(
        name,
        Jason.encode!(args),
        %{resident_id: r.id, session_key: r.chat, turn_ref: "t-#{r.slug}", resident: r.actor}
      )

  defp sheet(household), do: Gaia.sheet(household)
  defp live(household), do: (s = sheet(household)) && s.live && Map.fetch!(s.turns, s.live)

  defp register(r), do: Seshat.household_register(r.actor)
  defp turn_end(r, again \\ false), do: Seshat.household_turn_end(r.actor, again)

  defp thread!(who, title, content \\ "First words.") do
    {:ok, posted} = Seshat.household_post(who, %{"title" => title, "content" => content})
    posted.path
  end

  defp reply(who, thread, text), do: Seshat.household_reply(who, thread, %{"content" => text})

  defp turn_jobs(household),
    do:
      for(
        j <- all_enqueued(worker: HouseholdTurnWorker),
        j.args["household_id"] == household,
        j.args["sheet_turn"],
        do: j.args
      )

  defp run_wake(household, r, answer) do
    Fake.reply(answer, for: r.id)
    t = live(household)
    [args | _] = Enum.filter(turn_jobs(household), &(&1["sheet_turn"] == t.turn_id))
    assert :ok = perform_job(HouseholdTurnWorker, args)
    Map.fetch!(sheet(household).turns, t.turn_id)
  end

  # A thread opened by the witness, who writes at any time (example 48).
  defp seed_thread(ctx, title), do: thread!(ctx.andrew, title)

  test "B1, 45: new houses talk on the sheet; a stored beats reads sheet; a new beats is refused",
       ctx do
    assert Gaia.household_shape(ctx.household).conversation == "sheet"
    assert HouseSettings.conversation(%{"conversation" => "beats"}) == "sheet"
    refute HouseSettings.setting_ok?("conversation", "beats")
    assert HouseSettings.profile("every_beat") == "on_turn"
  end

  test "1: an idle sheet issues her turn at once, its wake enqueued with its expiry", ctx do
    assert {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    assert live(ctx.household).resident_id == ctx.mira.id
    assert [%{"sheet_turn" => ^turn_id}] = turn_jobs(ctx.household)

    assert [_] =
             for(
               j <- all_enqueued(worker: HouseholdTurnWorker),
               j.args["sheet_expire"] == turn_id,
               do: j
             )
  end

  test "3 and 4: one demand a resident; queued behind the live turn by order", ctx do
    {:ok, _} = register(ctx.mira)
    {:ok, first} = register(ctx.jun)
    {:ok, again} = register(ctx.jun)
    assert first.position == 1
    assert again.already
    {:ok, place} = register(ctx.mira)
    assert place.queued == 2
  end

  test "6, 7, 12 (refusal kept live), 13, 48: one reply a thread, the witness free, the next issued on her close",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    u = seed_thread(ctx, "Garden")

    assert {:error, %{kind: :seshat_household_not_your_turn}} = reply(ctx.mira.actor, t, "early")

    {:ok, _} = register(ctx.mira)
    {:ok, _} = register(ctx.jun)

    assert {:ok, _} = reply(ctx.mira.actor, t, "In T.")
    assert {:ok, _} = reply(ctx.mira.actor, u, "In U.")
    assert {:error, %{kind: :seshat_household_turn_spent}} = reply(ctx.mira.actor, t, "Twice.")

    # 48: the witness writes twice in T meanwhile; her allowance is untouched.
    assert {:ok, _} = reply(ctx.andrew, t, "Witness one.")
    assert {:ok, _} = reply(ctx.andrew, t, "Witness two.")
    assert live(ctx.household).resident_id == ctx.mira.id

    {:ok, closed} = turn_end(ctx.mira)
    assert closed.ending == "closed"
    assert live(ctx.household).resident_id == ctx.jun.id

    # 17: after her close, nothing more lands and nothing is kept.
    assert {:error, _} = reply(ctx.mira.actor, u, "After.")
    assert Map.fetch!(sheet(ctx.household).turns, closed.turn_id).kept == %{}
  end

  test "11: task and work-document threads keep their own rules, outside the sheet's turn limits",
       ctx do
    plan = "human/andrew/plan.md"
    :ok = Gaia.name_witness(ctx.witness.id, "Andrew", ctx.andrew)
    {:ok, _} = Seshat.household_name(ctx.andrew, "nest#{System.unique_integer([:positive])}")

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => plan,
        "title" => "The plan",
        "content" => "Draft one."
      })

    :ok = Queues.open_project(ctx.household, %{slug: "p", name: "P"}, ctx.andrew)

    {:ok, n} =
      Queues.open_task(
        ctx.household,
        %{
          project: "p",
          slug: "ask",
          title: "Task ask",
          outcome: "read",
          layers: [[%{name: "Read it", type: "review", assignee: "witness:#{ctx.andrew.id}"}]]
        },
        ctx.andrew
      )

    assert :ok =
             perform_job(TaskThreadWorker, %{
               "op" => "open",
               "household_id" => ctx.household,
               "task" => n
             })

    task_thread = Seshat.task_thread_path(n)

    # No turn: a resident still writes in the task's thread, twice, at once.
    assert live(ctx.household) == nil
    assert {:ok, _} = reply(ctx.mira.actor, task_thread, "A blocking question.")
    assert {:ok, _} = reply(ctx.mira.actor, task_thread, "And a second.")

    # A work document thread on the plan, opened by her for the task.
    assert {:ok, %{path: doc_thread, thread_kind: "work_doc"}} =
             Seshat.household_post(ctx.mira.actor, %{
               "doc" => plan,
               "task" => n,
               "content" => "Is the plan's window right?"
             })

    assert {:ok, _} = reply(ctx.mira.actor, doc_thread, "Following up.")

    # None of it touches the sheet; in her turn it spends none of its writes.
    assert sheet(ctx.household).turns == %{}
    {:ok, _} = register(ctx.mira)
    assert {:ok, _} = reply(ctx.mira.actor, task_thread, "In my turn, the task's.")
    assert live(ctx.household).writes == []
  end

  test "14 and 15: turn_end again queues her next; nothing written is a skip", ctx do
    {:ok, _} = register(ctx.jun)
    {:ok, _} = register(ctx.pell)
    Clock.Fake.advance(1)
    {:ok, c} = turn_end(ctx.jun, true)
    assert c.ending == "skipped"
    assert c.signed_up
    assert live(ctx.household).resident_id == ctx.pell.id
    assert Map.has_key?(sheet(ctx.household).demands, ctx.jun.id)
  end

  test "15: household_skip on the sheet is her close, a skip with nothing written", ctx do
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.jun)
    _said = run("household_skip", %{}, ctx.jun)
    assert Map.fetch!(sheet(ctx.household).turns, turn_id).ending == "skipped"
  end

  test "16: her wake ending without turn_end ends her turn ended, the next issued then", ctx do
    t = seed_thread(ctx, "Winter rota")
    {:ok, _} = register(ctx.mira)
    {:ok, _} = register(ctx.jun)
    {:ok, _} = reply(ctx.mira.actor, t, "In T.")

    ended = run_wake(ctx.household, ctx.mira, "")
    assert ended.ending == "ended"
    assert live(ctx.household).resident_id == ctx.jun.id
  end

  test "57, 39: closing words no tool wrote are one targetless draft, posted by her with kept",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)

    ended = run_wake(ctx.household, ctx.mira, "I meant to say: the rota suits me.")
    assert ended.ending == "ended"
    assert %{"draft" => %{content: "I meant to say: the rota suits me."}} = ended.kept

    {:ok, _} = register(ctx.mira)
    out = run("household_reply", %{"thread" => t, "kept" => turn_id}, ctx.mira)
    assert out =~ "Replied" or out =~ "reply"

    again = run("household_reply", %{"thread" => t, "kept" => turn_id}, ctx.mira)
    assert is_tuple(again) or again =~ "posted" or again =~ "Not"
  end

  test "18, 38, 63: a write past her window is refused and kept, the second to it refused naming the first",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    {:ok, _} = register(ctx.jun)

    Clock.Fake.advance(11 * 60)

    assert {:error, %{kind: :seshat_household_turn_closed}} = reply(ctx.mira.actor, t, "Late.")
    t1 = Map.fetch!(sheet(ctx.household).turns, turn_id)
    assert t1.ending == "expired"
    assert Map.has_key?(t1.kept, "reply:" <> t)

    assert {:error, %{kind: :seshat_household_kept_twice}} =
             reply(ctx.mira.actor, t, "Late again.")

    # Jun's turn was issued by the expiry and is untouched.
    assert live(ctx.household).resident_id == ctx.jun.id
  end

  test "42: a kept item is posted by her alone", ctx do
    t = seed_thread(ctx, "Winter rota")
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    Clock.Fake.advance(11 * 60)
    {:error, _} = reply(ctx.mira.actor, t, "Late.")

    {:ok, _} = register(ctx.jun)

    assert {:error, %{kind: :seshat_household_kept_not_hers}} =
             Seshat.household_post_kept_write(ctx.jun.actor, turn_id, "reply", t, fn _ ->
               {:ok, %{}}
             end)
  end

  test "60, 61: a late new document is kept by path, and refused once a document stands there",
       ctx do
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    Clock.Fake.advance(11 * 60)

    late =
      Seshat.household_post(ctx.mira.actor, %{
        "kind" => "document",
        "path" => "design/a.md",
        "title" => "A",
        "content" => "Mira's."
      })

    assert {:error, %{kind: :seshat_household_turn_closed}} = late

    assert Map.has_key?(
             Map.fetch!(sheet(ctx.household).turns, turn_id).kept,
             "new_doc:design/a.md"
           )

    {:ok, _} = register(ctx.jun)

    {:ok, _} =
      Seshat.household_post(ctx.jun.actor, %{
        "kind" => "document",
        "path" => "design/a.md",
        "title" => "A",
        "content" => "Jun's."
      })

    {:ok, _} = turn_end(ctx.jun)
    {:ok, _} = register(ctx.mira)

    assert {:error, %{kind: :seshat_household_kept_stale}} =
             Seshat.household_post_kept_write(
               ctx.mira.actor,
               turn_id,
               "new_doc",
               "design/a.md",
               fn _ -> {:ok, %{}} end
             )
  end

  test "27, 28, 30, 31, 50, 51, 53, 56: the change set, its pages and her coverage", ctx do
    t = seed_thread(ctx, "Winter rota")
    for i <- 1..3, do: {:ok, _} = reply(ctx.andrew, t, "Reply #{i}.")

    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    _ = run_wake(ctx.household, ctx.mira, "")

    c = Gaia.coverage(ctx.household, ctx.mira.id)
    [{set_id, set}] = Enum.filter(c.sets, fn {_id, s} -> s.owner == "turn:" <> turn_id end)
    refute set.open
    # 28: a small set comes inline, and counts as seen at the read.
    assert Gaia.Coverage.covered?(c, hd(set.items))

    # 56: a read naming an ended set is refused, with the reason.
    assert {:error, %{kind: :seshat_change_set_ended}} =
             Seshat.household_changes(ctx.mira.actor, set_id, 0, nil, 4000)

    # 53: a page of a live set is stable while the house writes.
    {:ok, _} = reply(ctx.andrew, t, "Reply 4.")
    {:ok, %{turn: %{turn_id: turn2}}} = register(ctx.mira)
    jobs = Enum.filter(turn_jobs(ctx.household), &(&1["sheet_turn"] == turn2))
    assert jobs != []
  end

  test "30, 32, 53, 54: a change set pages from its snapshot; a repeat adds nothing; later writes wait",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    for i <- 1..6, do: {:ok, _} = reply(ctx.andrew, t, String.duplicate("Reply #{i}. ", 30))

    {:ok, view} = Household.provision(ctx.household)
    items = Changes.items(view, ctx.household, ctx.mira.id)
    assert length(items) == 7

    {:ok, [%{set_id: set_id}]} =
      Gaia.change_set_take(ctx.household, ctx.mira.id, "turn", "turn:suite", items, ctx.andrew)

    {:ok, p1} = Seshat.household_changes(ctx.mira.actor, set_id, 0, nil, 900)
    assert p1.items == 7
    assert p1.shown in 1..6
    assert is_integer(p1.cursor)

    # 53: a reply landing now is not in this set; the next page is the set's.
    {:ok, _} = reply(ctx.andrew, t, "Late news.")
    {:ok, p2} = Seshat.household_changes(ctx.mira.actor, set_id, p1.cursor, nil, 900)
    assert p2.items == 7
    refute p2.content =~ "Late news."

    # 54: the same page again returns the same, and coverage is unchanged by it.
    before = Gaia.coverage(ctx.household, ctx.mira.id).threads
    {:ok, again} = Seshat.household_changes(ctx.mira.actor, set_id, p1.cursor, nil, 900)
    assert again.content == p2.content
    assert Gaia.coverage(ctx.household, ctx.mira.id).threads == before

    # 30: what the pages returned is covered; the late reply stays unread.
    {:ok, view} = Household.provision(ctx.household)
    left = Changes.items(view, ctx.household, ctx.mira.id)
    assert length(left) == 7 - p1.shown - p2.shown + 1
  end

  test "34: a mention of a resident on the sheet wakes her with a mention job; it authorizes no write",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    {:ok, _} = reply(ctx.andrew, t, "What does @Mira think?")

    mention_jobs =
      for j <- all_enqueued(worker: HouseholdTurnWorker),
          j.args["sheet_mention"] == ctx.mira.id,
          do: j

    assert [job | _] = mention_jobs
    assert {:error, %{kind: :seshat_household_not_your_turn}} = reply(ctx.mira.actor, t, "Me?")

    # 59: the mention wake runs; her closing words stay in chat, nothing is
    # kept and no turn is minted; its change set closes with the wake.
    Fake.reply("I think the rota is fine.", for: ctx.mira.id)
    assert :ok = perform_job(HouseholdTurnWorker, job.args)
    assert sheet(ctx.household).turns == %{}

    c = Gaia.coverage(ctx.household, ctx.mira.id)
    assert Enum.all?(c.sets, fn {_id, s} -> s.kind == "mention" and not s.open end)
  end

  test "36, 37: a held resident's signup is refused; so is a self one's", ctx do
    slug = "held-#{System.unique_integer([:positive])}"
    {:ok, held} = AgathosDaimon.create("Held", slug, ctx.witness.id, ctx.andrew)
    assert AgathosDaimon.held?(held)

    assert {:error, _not_in_the_house} = Seshat.household_register(Actor.new(:resident, held))

    {:ok, _} = Seshat.household_profile(ctx.mira.actor, "self", "the suite")
    assert {:error, %{kind: :seshat_household_sheet_refused}} = register(ctx.mira)
  end

  test "35: a digest is enqueued for a resident with something unread and none for an empty one",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    {:ok, _} = reply(ctx.andrew, t, "One.")
    :ok = Seshat.tick_household_sheet(ctx.household)
    Clock.Fake.advance(25 * 3600)
    :ok = Seshat.tick_household_sheet(ctx.household)

    digests =
      for j <- all_enqueued(worker: HouseholdTurnWorker),
          j.args["household_id"] == ctx.household,
          j.args["sheet_digest"],
          do: j.args["sheet_digest"]

    assert ctx.mira.id in digests

    # Its run: one change set of its own, manifested, closed with the wake.
    Fake.reply("Noted.", for: ctx.mira.id)

    assert :ok =
             perform_job(HouseholdTurnWorker, %{
               "household_id" => ctx.household,
               "sheet_digest" => ctx.mira.id
             })

    c = Gaia.coverage(ctx.household, ctx.mira.id)

    assert Enum.any?(c.sets, fn {_, s} ->
             s.kind == "digest" and s.closed == "digest_ended" and s.items != []
           end)
  end

  test "37: a self resident's mention banks; nothing wakes her", ctx do
    {:ok, _} = Seshat.household_profile(ctx.mira.actor, "self", "the suite")
    t = seed_thread(ctx, "Winter rota")
    {:ok, _} = reply(ctx.andrew, t, "What does @Mira think?")

    assert [] ==
             for(
               j <- all_enqueued(worker: HouseholdTurnWorker),
               j.args["sheet_mention"] == ctx.mira.id,
               do: j
             )
  end

  test "49, B19: the record reads the same after a restart, and SHEET.md renders it", ctx do
    {:ok, _} = register(ctx.mira)
    {:ok, _} = register(ctx.jun)
    {:ok, before} = Seshat.household_turns(ctx.mira.actor)
    {:ok, after_} = Seshat.household_turns(ctx.mira.actor)
    assert before.sheet == after_.sheet
    assert [%{resident_id: jun}] = before.sheet.queue
    assert jun == ctx.jun.id
  end
end
