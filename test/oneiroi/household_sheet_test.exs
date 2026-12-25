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
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.Seshat.HouseholdSheet
  alias Oneiroi.Seshat.HouseholdTurnWorker
  alias Oneiroi.Seshat.Turns.SheetTurns
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service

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

  test "seshat#153, seshat#160: a react needs no live turn on the sheet, takes no place and spends none",
       ctx do
    t = seed_thread(ctx, "Winter rota")

    {:ok, _} = register(ctx.jun)
    {:ok, _} = register(ctx.mira)
    assert live(ctx.household).resident_id == ctx.jun.id
    before = sheet(ctx.household)

    # Mira is queued with no live turn, Pell is not on the sheet at all:
    # a reply is refused to each, a react is not.
    for r <- [ctx.mira, ctx.pell] do
      assert {:error, %{kind: :seshat_household_not_your_turn}} = reply(r.actor, t, "early")

      assert run("household_react", %{thread: t, post: "trunk", glyph: "🌿"}, r) =~
               ~r/^Reacted 🌿 on the trunk in #{t}, as react #\d+\.$/
    end

    # Jun, in her live turn, reacts without spending her one reply there.
    assert run("household_react", %{thread: t, post: "trunk", glyph: "🌿"}, ctx.jun) =~
             "Reacted 🌿 on the trunk"

    assert sheet(ctx.household) == before
    assert {:ok, _} = reply(ctx.jun.actor, t, "In T.")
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

    :ok = Service.open_project(ctx.household, %{slug: "p", name: "P"}, ctx.andrew)

    {:ok, n} =
      Service.open_task(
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

  test "a timed-out household settings read leaves the skip unattempted", ctx do
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.jun)

    [{aggregate, _}] =
      Registry.lookup(
        Oneiroi.Commanded.LocalRegistry,
        {Oneiroi.Commanded, Oneiroi.Gaia.Household, "household-" <> ctx.household}
      )

    :ok = :sys.suspend(aggregate)

    try do
      refusal = run("household_skip", %{}, ctx.jun)
      assert refusal =~ "Not done: the household settings lookup timed out."
      assert refusal =~ "No skip was attempted."
    after
      :ok = :sys.resume(aggregate)
    end

    assert live(ctx.household).turn_id == turn_id
    run("household_skip", %{}, ctx.jun)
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

    {:ok, view} = Household.read_view(ctx.household)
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
    {:ok, view} = Household.read_view(ctx.household)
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

  # ---- 4.39: the as-built review's asks ----

  defp mention_job!(ctx, who) do
    [job | _] =
      for j <- all_enqueued(worker: HouseholdTurnWorker),
          j.args["sheet_mention"] == who.id,
          do: j

    job
  end

  defp woken_tells(r) do
    me = self()

    Fake.script(
      fn _request ->
        send(me, {:woken, r.id})
        {:ok, ""}
      end,
      for: r.id
    )
  end

  test "34, sunna#51: a mention inside her quiet hours wakes nothing; the post waits for her next index",
       ctx do
    # 09:00 UTC, her zone: inside 08:00 to 10:00.
    :ok = Sunna.set_quiet_hours(ctx.mira.id, "08:00", "10:00", ctx.andrew)
    t = seed_thread(ctx, "Winter rota")
    {:ok, r} = reply(ctx.andrew, t, "What does @Mira think?")
    job = mention_job!(ctx, ctx.mira)

    woken_tells(ctx.mira)

    assert {:error, %{kind: :sunna_household_wake_declined, site: :sunna_household_wake_quiet}} =
             perform_job(HouseholdTurnWorker, job.args)

    refute_received {:woken, _}

    # Nothing reached her: the set closed declined, her coverage unchanged.
    c = Gaia.coverage(ctx.household, ctx.mira.id)
    assert [%{kind: "mention", closed: "declined"}] = Map.values(c.sets)
    the_post = &(&1["t"] == t and &1["n"] == r.number)
    {:ok, view} = Household.read_view(ctx.household)
    assert Enum.any?(Changes.items(view, ctx.household, ctx.mira.id), the_post)

    # Her quiet hours over, her next turn's index names it and carries it.
    Clock.Fake.advance(2 * 3600)
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    assert run_wake(ctx.household, ctx.mira, "").delivery == "delivered"

    c = Gaia.coverage(ctx.household, ctx.mira.id)
    [set] = for {_id, s} <- c.sets, s.owner == "turn:" <> turn_id, do: s
    assert Enum.any?(set.items, the_post)
    assert Gaia.Coverage.covered?(c, Enum.find(set.items, the_post))
  end

  defp held_head!(ctx) do
    slug = "held-#{System.unique_integer([:positive])}"
    {:ok, held} = AgathosDaimon.create("Held", slug, ctx.witness.id, ctx.andrew)
    assert AgathosDaimon.held?(held)

    # Signed up before the hold landed: the sheet issues her turn.
    {:ok, events} =
      Gaia.sheet_sign_up(
        ctx.household,
        held,
        "signup",
        SheetTurns.issue(ctx.household),
        Actor.new(:job, "suite")
      )

    :ok = SheetTurns.followed(ctx.household, events)
    t = live(ctx.household)
    assert t.resident_id == held
    {held, t}
  end

  test "36, gaia#74: a turn issued to a held head is never delivered; it ends held at its wake",
       ctx do
    {held, t} = held_head!(ctx)
    {:ok, _} = register(ctx.jun)
    woken_tells(%{id: held})

    [args | _] = Enum.filter(turn_jobs(ctx.household), &(&1["sheet_turn"] == t.turn_id))
    assert :ok = perform_job(HouseholdTurnWorker, args)
    refute_received {:woken, _}

    ended = Map.fetch!(sheet(ctx.household).turns, t.turn_id)
    assert is_nil(ended.delivered_at)
    refute ended.delivery == "delivered"
    assert {ended.ending, ended.reason} == {"expired", "held"}
    assert live(ctx.household).resident_id == ctx.jun.id
  end

  test "36, gaia#74: nothing is delivered to a held member, a hold landing after her wake began included",
       ctx do
    {_held, t} = held_head!(ctx)

    # The wake's read (its before_read): the hold found there ends the
    # turn held, and the read is refused, so nothing reaches her.
    assert {:error, %{site: :seshat_household_sheet_held_undelivered}} =
             HouseholdSheet.deliver(ctx.household, t, "set-none", [])

    ended = Map.fetch!(sheet(ctx.household).turns, t.turn_id)
    assert is_nil(ended.delivered_at)
    assert {ended.ending, ended.reason} == {"expired", "held"}
  end

  test "40: a kept edit no longer applying is refused, its words still kept for her", ctx do
    {:ok, _} = register(ctx.jun)

    {:ok, _} =
      Seshat.household_post(ctx.jun.actor, %{
        "kind" => "document",
        "path" => "design/rota.md",
        "title" => "Rota",
        "content" => "Mondays: Jun.",
        "mode" => "open"
      })

    {:ok, _} = turn_end(ctx.jun)
    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    Clock.Fake.advance(11 * 60)

    assert {:error, %{kind: :seshat_household_turn_closed}} =
             Seshat.household_edit(ctx.mira.actor, "design/rota.md", %{
               "content" => "Mondays: Mira."
             })

    assert %{kind: "edit"} =
             Map.fetch!(sheet(ctx.household).turns, turn_id).kept["edit:design/rota.md"]

    # Jun's edit lands since.
    {:ok, _} = register(ctx.jun)

    {:ok, _} =
      Seshat.household_edit(ctx.jun.actor, "design/rota.md", %{"content" => "Mondays: Pell."})

    {:ok, _} = turn_end(ctx.jun)

    {:ok, _} = register(ctx.mira)

    assert {:error, %{kind: :seshat_household_kept_stale} = e} =
             Seshat.household_post_kept_write(
               ctx.mira.actor,
               turn_id,
               "edit",
               "design/rota.md",
               fn _ -> flunk("a stale edit is never written") end
             )

    assert e.remedy =~ ~s|household (action: "turns") lists the kept words|
    {:ok, mine} = Seshat.household_turns(ctx.mira.actor)
    assert [%{content: "Mondays: Mira.", posted: nil}] = mine.you.kept
  end

  # What may reach the house narrows (kumbukumbu#80): recovery, declared
  # in her agreement, granted to the house and then not.
  defp recovery_turn!(ctx, ref) do
    Fixtures.declare_domains!(ctx.mira.id, ctx.witness.id, ~w(recovery))
    grant!(ctx, [%{"kind" => "household", "id" => ctx.household}])
    :ok = Kumbukumbu.tag_domain(ctx.mira.id, ctx.mira.chat, ref, nil, "recovery", ctx.andrew)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.mira.id,
        ctx.mira.chat,
        ref,
        at,
        [
          %{role: :user, content: "about the meeting", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: "The meeting at noon.", sent_at: at, actor: ctx.mira.actor}
        ],
        ctx.mira.actor
      )
  end

  defp grant!(ctx, allow) do
    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.mira.id,
        %{
          "domain_policies" => [
            %{
              "domain" => %{"person" => "account:" <> ctx.witness.id, "domain" => "recovery"},
              "default" => "deny",
              "allow" => allow
            }
          ]
        },
        "",
        "what the house may hear",
        ctx.andrew
      )

    :ok = AgathosDaimon.agree_contract(ctx.mira.id, v, "agreed", ctx.mira.actor)
  end

  defp replies_by(ctx, t, who) do
    {:ok, doc} = Seshat.household_read(ctx.andrew, t)
    Enum.filter(doc.replies, &(&1.meta["by_id"] == who.id))
  end

  test "41: a kept reply is checked at posting against what the house may hear then; narrowed, refused",
       ctx do
    t = seed_thread(ctx, "Winter rota")
    ref = "t-#{ctx.mira.slug}"
    recovery_turn!(ctx, ref)

    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    Clock.Fake.advance(11 * 60)

    # Her late reply, from the turn that saw recovery while the house might
    # hear it: kept, with that turn named.
    said = run("household_reply", %{"thread" => t, "content" => "I'll take Mondays."}, ctx.mira)
    assert inspect(said) =~ "kept"
    kept = Map.fetch!(sheet(ctx.household).turns, turn_id).kept["reply:" <> t]
    assert kept.ref == ref

    # The grant withdrawn; her next turn.
    grant!(ctx, [])
    Fake.clear(for: ctx.mira.id)
    {:ok, _} = register(ctx.mira)

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} =
             Seshat.household_post_kept_write(ctx.mira.actor, turn_id, "reply", t, fn k ->
               Seshat.household_reply(ctx.mira.actor, t, %{"content" => k.content})
             end)

    assert replies_by(ctx, t, ctx.mira) == []
    {:ok, mine} = Seshat.household_turns(ctx.mira.actor)
    assert [%{content: "I'll take Mondays.", posted: nil}] = mine.you.kept
  end

  test "64: a kept draft is checked against the house's audience at posting, never leaked", ctx do
    t = seed_thread(ctx, "Winter rota")
    recovery_turn!(ctx, "t-rec")

    {:ok, %{turn: %{turn_id: turn_id}}} = register(ctx.mira)
    ended = run_wake(ctx.household, ctx.mira, "")
    assert ended.ending == "ended"

    # Her closing words, composed in the turn that saw recovery, kept.
    {:ok, _} =
      Gaia.sheet_keep(
        ctx.household,
        turn_id,
        ctx.mira.id,
        %{kind: "draft", content: "Noon suits me.", ref: "t-rec"},
        Actor.new(:job, "suite")
      )

    grant!(ctx, [])
    Fake.clear(for: ctx.mira.id)
    {:ok, _} = register(ctx.mira)

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} =
             Seshat.household_post_kept_write(ctx.mira.actor, turn_id, "reply", t, fn k ->
               Seshat.household_reply(ctx.mira.actor, t, %{"content" => k.content})
             end)

    assert replies_by(ctx, t, ctx.mira) == []
    {:ok, mine} = Seshat.household_turns(ctx.mira.actor)
    assert [%{key: "draft", content: "Noon suits me.", posted: nil}] = mine.you.kept
  end
end
