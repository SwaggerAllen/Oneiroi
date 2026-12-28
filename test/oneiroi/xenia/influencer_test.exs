defmodule Oneiroi.Xenia.InfluencerTest do
  @moduledoc """
  The influencer plugin (xenia#26 to #31, brain/bookmarks#3), its
  examples of sunna/queue#41 at the ledger and the plugin's callbacks:
  the preconditions, the pass's opening finding its own day, at most once
  delivery, the per-interaction review and its delivery set, the dropped
  review, and the settlement before a drop. The queue's own side (the
  run order, skips in one act, the gate act) is the queue parts'.
  """
  # Sync: the Substack fake and the fake clock are one for the whole node.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Rules.Plugins
  alias Oneiroi.Xenia
  alias Oneiroi.Xenia.Commands
  alias Oneiroi.Xenia.Influencer
  alias Oneiroi.Xenia.Presence
  alias Oneiroi.Xenia.PresenceRouter
  alias Oneiroi.Xenia.Substack.Fake

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    now = Clock.now()
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(&Fake.clear/0)
    on_exit(fn -> Clock.Fake.put(now) end)

    {:ok,
     id: resident.id,
     household: Ecto.UUID.generate(),
     witness: Actor.new(:witness, witness.id),
     her: Actor.new(:resident, resident.id, "fake/model"),
     hands: Actor.new(:hands, "reader")}
  end

  # ---- helpers ----

  defp on!(c, accounts \\ ~w(a b c d e f)) do
    Fake.put_profile(42, for(k <- accounts, do: account(k)))
    :ok = Xenia.set_presence(c.id, true, "allenstrut", c.witness)
    {:ok, _} = Xenia.refresh_follows(c.id, c.witness)
  end

  defp account(key),
    do: %{
      key: key,
      name: String.upcase(key),
      host: "https://#{key}.substack.com",
      publication_id: 1,
      author_id: 1
    }

  # A pass drawn for a task with chosen items (one per account) and cap,
  # so the examples read without the draw's randomness.
  defp drawn!(c, task, day, accounts, cap) do
    reads =
      for {k, n} <- Enum.with_index(accounts, 1),
          do: %{
            key: "p-#{task}#{n}",
            kind: "post",
            account: k,
            title: "Post #{n}",
            url: "https://#{k}.substack.com/p/p-#{task}#{n}",
            at: DateTime.to_iso8601(Clock.now()),
            likes: n,
            comments: 0,
            restacks: 0,
            score: n,
            cut: "ranked",
            excerpt: "About #{n}."
          }

    {:ok, _} =
      PresenceRouter.dispatch_sited(%Commands.DrawPass{
        actor: Actor.platform(),
        at: Clock.now(),
        id: c.id,
        day: day,
        accounts: accounts,
        pool: length(reads),
        ranked: length(reads),
        serendipity: 0,
        cap: cap,
        reads: reads,
        task: task,
        household: c.household
      })

    Presence.pass_of_task(c.id, task)
  end

  # Reads and stages a like for each of the pass's first n items.
  defp staged!(c, pass, n) do
    for r <- Enum.take(Presence.with_reads(c.id, pass).reads |> Enum.sort_by(& &1.item), n) do
      {:ok, _} = Xenia.presence_read(c.id, pass.number, r.item, c.her)

      {:ok, number} =
        Xenia.stage_interaction(c.id, %{pass: pass.number, item: r.item, kind: "like"}, c.her)

      number
    end
  end

  defp finish!(c, pass), do: {:ok, _} = Presence.finish_pass(c.id, pass.number, pass.task)

  defp ctx(c, task, key, pass \\ nil, extra \\ %{}) do
    state =
      if pass,
        do: %{Influencer.task_state_file(task) => %{frontmatter: %{"day" => "", "pass" => pass}}},
        else: %{}

    Map.merge(
      %{
        household_id: c.household,
        task: %{number: task, title: "Influencer day", timing: nil, owner: "witness:x"},
        act: %{id: "#{task}.#{step(key)}", plugin: key <> "@1", holder: nil, settings: %{}},
        run: nil,
        resident_id: c.id,
        state: state,
        slots: %{}
      },
      extra
    )
  end

  defp step("influencer.pass"), do: 1
  defp step("influencer.review"), do: 2
  defp step("influencer.deliver"), do: 3

  defp state(c, n), do: Presence.pass_interactions(c.id, n) |> Map.new(&{&1.number, &1})

  defp interaction(c, n),
    do: Enum.find(Presence.pass_interactions(c.id, pass_of(c, n)), &(&1.number == n))

  defp pass_of(c, n) do
    Enum.find_value(Xenia.presence_interactions(c.id, nil), fn %{interaction: i} ->
      if i.number == n, do: i.pass
    end)
  end

  defp due_numbers(c, task \\ nil), do: Enum.map(Xenia.presence_due(c.id, task), & &1.number)

  defp open_delivery!(c, pass, gated) do
    {:ok, _} =
      Presence.open_step(c.id, pass.number, pass.task, "deliver", "#{pass.task}.3", gated)
  end

  defp release!(_c), do: Clock.Fake.put(DateTime.add(Clock.now(), 360 * 60 + 1))

  defp claim(c, n, token \\ nil), do: Xenia.claim_interaction(c.id, n, token || "t#{n}", c.hands)

  defp sent(c, n, token \\ nil),
    do: Xenia.interaction_sent(c.id, n, nil, token || "t#{n}", c.hands)

  defp approve(c, n), do: Xenia.decide_interaction(c.id, n, "approve", nil, c.witness)

  # ---- the manifests ----

  test "influencer's manifests: three keys, the pass's opening and state files, the gated delivery, the reopen refusals" do
    pass = Plugins.manifest("influencer.pass")
    review = Plugins.manifest("influencer.review@1")
    deliver = Plugins.manifest("influencer.deliver")

    assert %{plugin: "influencer", holders: [:resident], opening: true, run_folder: true} = pass
    assert pass.guidance == "presence_pass"
    assert pass.run.owes_finish == false and pass.run.turn_bound == 4
    assert {:refused, "a done influencer.pass is not reopened" <> _} = pass.returns.reopen
    assert {:refused, "a done influencer.review is not reopened" <> _} = review.returns.reopen

    # Under the plugin's root, work/influencer/ (sunna/queue#39).
    assert Enum.map(pass.state_files, &{&1.scope, &1.name}) == [
             {:root, "state.md"},
             {:task, "state.md"}
           ]

    assert review.holders == [:witness] and review.nothing_to_do and
             review.close == :ledger_record

    assert Plugins.external_action(%{plugin: "influencer.deliver@1"}) == %{
             destination: "substack",
             action: "send"
           }

    assert Plugins.gated?(%{plugin: "influencer.deliver@1"})
    refute Plugins.gated?(%{plugin: "influencer.review@1"})
    assert deliver.holders == [:witness] and deliver.settlement
    assert Enum.all?([pass, review, deliver], &(&1.impl == Influencer))
  end

  test "A32: the review's drop sheet says the endorsement consequence and that each interaction still needs his approval" do
    words = Plugins.manifest("influencer.review").drop_words
    assert words =~ "not his approval"
    assert words =~ "only once he has approved it himself, one by one"
    assert words =~ "Sending without his approval of each is not offered"
  end

  # ---- preconditions (xenia#26) ----

  test "A10: before his attestations influencer lists conditional with both named, and enabling it is refused naming the missing one",
       c do
    on!(c)
    pre = Influencer.preconditions_for(c.id)

    assert [
             %{key: "subscription", met: false},
             %{key: "mask", met: false},
             %{key: "follows", met: true}
           ] = pre

    assert {:error, %{kind: :xenia_presence_unmet, details: details}} = Influencer.ready(c.id)
    assert details[:missing] =~ "subscribed to the community list"
    assert details[:missing] =~ "mask is filled in"

    assert {:error, %{kind: :xenia_not_allowed}} =
             Xenia.attest_presence(c.id, "mask", "masked the Haven-era follows", c.her)

    :ok = Xenia.attest_presence(c.id, "subscription", "subscribed to the list", c.witness)
    assert {:error, %{details: details}} = Influencer.ready(c.id)
    refute details[:missing] =~ "subscribed"
    assert details[:missing] =~ "mask"

    :ok = Xenia.attest_presence(c.id, "mask", "the mask is filled in", c.witness)
    assert Influencer.ready(c.id) == :ok
    assert Enum.all?(Influencer.preconditions_for(c.id), & &1.met)
  end

  test "A20: from her run, turning presence on or changing the mask is refused by the ledger's party check",
       c do
    on!(c)

    assert {:error, %{kind: :xenia_not_allowed}} =
             Xenia.set_presence(c.id, true, "allenstrut", c.her)

    assert {:error, %{kind: :xenia_not_allowed}} = Xenia.exclude_account(c.id, "a", "no", c.her)
    assert {:error, %{kind: :xenia_not_allowed}} = Xenia.include_account(c.id, "a", "no", c.her)
    assert {:error, %{kind: :xenia_not_allowed}} = Xenia.attest_presence(c.id, "mask", "x", c.her)
    # Nor does a pass's own context name a path to them: its reads are its guidance's.
    assert {:error, _} = Influencer.reads("switch", ctx(c, 1, "influencer.pass"))
  end

  # ---- the review and the delivery set (xenia#28) ----

  test "A11: one approved, one revised, one passed: only the approved one sends, 5 minutes to 6 hours after approval; the revision goes to her",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b c), 3)
    [one, two, three] = staged!(c, pass, 3)
    finish!(c, pass)

    approved_at = Clock.now()
    :ok = approve(c, one)
    :ok = Xenia.decide_interaction(c.id, two, "revise", "Say what landed.", c.witness)
    :ok = Xenia.decide_interaction(c.id, three, "pass", nil, c.witness)

    release = interaction(c, one).release_at
    wait = DateTime.diff(release, approved_at)
    assert wait >= 300 and wait <= 360 * 60

    # The revision wakes the pass's resident; the pass itself stays done.
    assert_enqueued(worker: Oneiroi.Xenia.Influencer.Wake, args: %{"number" => two})
    assert Presence.pass(c.id, pass.number).done_at
    assert is_nil(Presence.pass(c.id, pass.number).closed_at)

    {:ok, four} =
      Xenia.stage_interaction(
        c.id,
        %{pass: pass.number, kind: "comment", text: "The forest.", supersedes: two},
        c.her
      )

    :ok = Xenia.decide_interaction(c.id, four, "pass", nil, c.witness)
    assert %{closed_by: "decisions"} = Presence.pass(c.id, pass.number)
    assert interaction(c, one).in_set and not interaction(c, four).in_set

    open_delivery!(c, pass, true)
    release!(c)
    assert due_numbers(c) == [one]
    :ok = claim(c, one)
    :ok = sent(c, one)
    assert due_numbers(c) == []
    assert Influencer.delivery(c.id, pass.number) == {:done, "1 sent"}
  end

  test "A12: a pass that staged nothing leaves the delivery and the review nothing to do, naming the pass; neither reads approved",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a), 1)
    finish!(c, pass)

    for key <- ~w(influencer.deliver influencer.review) do
      assert {:yes, words} = Influencer.nothing_to_do(ctx(c, 1, key, pass.number))
      assert words =~ "Pass #{pass.number} staged nothing"
    end

    refute Presence.pass(c.id, pass.number).review_act
  end

  test "A26: his hand approval is refused naming what is undecided; the review closes on his decisions with the set approved then",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b c), 3)
    [n12, n13, n14] = staged!(c, pass, 3)
    finish!(c, pass)
    :ok = approve(c, n12)
    :ok = Xenia.decide_interaction(c.id, n14, "revise", "Shorter.", c.witness)

    review = ctx(c, 1, "influencer.review", pass.number)
    assert {:error, words} = Influencer.review_check(review, "approved")
    assert words =~ "##{n13} staged"
    assert words =~ "##{n14} with a revision wanted"
    assert words =~ "Close the day"
    assert Influencer.review_check(review, "changes") == :ok

    {:ok, n16} =
      Xenia.stage_interaction(c.id, %{pass: pass.number, kind: "like", supersedes: n14}, c.her)

    :ok = approve(c, n13)
    assert is_nil(Presence.pass(c.id, pass.number).closed_at)
    :ok = approve(c, n16)

    assert %{closed_by: "decisions"} = Presence.pass(c.id, pass.number)
    in_set = for i <- Presence.pass_interactions(c.id, pass.number), i.in_set, do: i.number
    assert in_set == [n12, n13, n16]
    assert Influencer.review_check(review, "approved") == :ok
  end

  test "A27: Close the day; the rest don't go passes what is undecided as closed undecided, and only the approved one sends",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b c), 3)
    [n12, n13, n14] = staged!(c, pass, 3)
    finish!(c, pass)
    :ok = approve(c, n12)
    :ok = Xenia.decide_interaction(c.id, n14, "revise", "Shorter.", c.witness)

    assert {:error, %{kind: :xenia_not_allowed}} =
             Xenia.close_presence_day(c.id, pass.number, c.her)

    :ok = Xenia.close_presence_day(c.id, pass.number, c.witness)

    s = state(c, pass.number)
    assert %{state: "passed", reason: "closed undecided"} = s[n13]
    assert %{state: "passed", reason: "closed undecided"} = s[n14]
    assert %{closed_by: "close_day"} = Presence.pass(c.id, pass.number)
    assert for(i <- Map.values(s), i.in_set, do: i.number) == [n12]

    open_delivery!(c, pass, true)
    release!(c)
    assert due_numbers(c) == [n12]
  end

  test "A28: an approval's release time stands, but nothing is claimed before its delivery opens; then the oldest release goes first",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [first, second] = staged!(c, pass, 2)
    finish!(c, pass)
    :ok = approve(c, first)
    Clock.Fake.put(DateTime.add(Clock.now(), 6 * 3600))
    :ok = approve(c, second)
    release!(c)

    assert {:error, %{kind: :xenia_presence_delivery_closed}} = claim(c, first)
    assert due_numbers(c) == []

    open_delivery!(c, pass, true)
    assert due_numbers(c) == [first, second]
  end

  test "A29: everything passed closes the review with an empty set, and the delivery finishes with nothing to send; neither is skipped",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    numbers = staged!(c, pass, 2)
    finish!(c, pass)
    for n <- numbers, do: :ok = Xenia.decide_interaction(c.id, n, "pass", nil, c.witness)

    assert Influencer.nothing_to_do(ctx(c, 1, "influencer.review", pass.number)) == :no
    assert Influencer.nothing_to_do(ctx(c, 1, "influencer.deliver", pass.number)) == :no
    assert {:ok, %{}} = Influencer.opening(ctx(c, 1, "influencer.review", pass.number))

    assert {:finish, "nothing to send"} =
             Influencer.opening(
               ctx(c, 1, "influencer.deliver", pass.number, %{task: %{number: 1, acts: []}})
             )
  end

  # ---- at most once (xenia#27) ----

  defp approved_and_open!(c, n_items, gated \\ true) do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", Enum.take(~w(a b c d e f), n_items), n_items)
    numbers = staged!(c, pass, n_items)
    finish!(c, pass)
    for n <- numbers, do: :ok = approve(c, n)
    open_delivery!(c, pass, gated)
    release!(c)
    {pass, numbers}
  end

  test "A22: a claim posted and never settled goes uncertain, never due again; the witness settles it and the delivery can close",
       c do
    {pass, [n12]} = approved_and_open!(c, 1)
    :ok = claim(c, n12)
    assert interaction(c, n12).state == "sending"
    assert due_numbers(c) == []

    Clock.Fake.put(DateTime.add(Clock.now(), 31 * 60))
    assert due_numbers(c) == []
    assert interaction(c, n12).state == "uncertain"
    assert Influencer.delivery(c.id, pass.number) == :open

    # The reader cannot settle it now; he does, after checking Substack.
    assert {:error, %{kind: :xenia_presence_not_approved}} = sent(c, n12)
    :ok = Xenia.interaction_sent(c.id, n12, "https://a.substack.com/p/x", nil, c.witness)
    assert interaction(c, n12).state == "sent"
    assert Influencer.delivery(c.id, pass.number) == {:done, "1 sent"}
  end

  test "A23: two readers both see it due; one claim succeeds and the other is refused, so it posts once",
       c do
    {_pass, [n12]} = approved_and_open!(c, 1)
    assert due_numbers(c) == [n12]
    :ok = claim(c, n12, "reader-one")
    assert {:error, %{kind: :xenia_presence_claimed}} = claim(c, n12, "reader-two")
    assert {:error, %{kind: :xenia_presence_token}} = sent(c, n12, "reader-two")
    :ok = sent(c, n12, "reader-one")
  end

  test "A24: a failure that reached nothing is his to retry, and sends once; one that may have reached Substack is refused a retry",
       c do
    {_pass, [n13, n14]} = approved_and_open!(c, 2)
    :ok = claim(c, n13)
    :ok = claim(c, n14)

    assert {:error, %{kind: :xenia_presence_invalid}} =
             Xenia.interaction_failed(c.id, n13, "refused", "maybe", "t#{n13}", c.hands)

    :ok = Xenia.interaction_failed(c.id, n13, "Substack answered 400", "no", "t#{n13}", c.hands)
    :ok = Xenia.interaction_failed(c.id, n14, "the browser closed", "unknown", "t#{n14}", c.hands)

    assert {:error, %{kind: :xenia_not_allowed}} =
             Xenia.retry_interaction(c.id, n13, nil, c.hands)

    assert {:error, %{kind: :xenia_presence_retry_unknown}} =
             Xenia.retry_interaction(c.id, n14, nil, c.witness)

    :ok = Xenia.retry_interaction(c.id, n13, "try again", c.witness)
    assert interaction(c, n13).state == "approved"
    release!(c)
    assert due_numbers(c) == [n13]
    :ok = claim(c, n13, "again")
    :ok = sent(c, n13, "again")
    assert {:error, %{kind: :xenia_presence_not_approved}} = claim(c, n13, "third")
  end

  test "A25: a delivery run again after two were sent finds them sent and sends nothing", c do
    {pass, [n12, n15]} = approved_and_open!(c, 2)
    for n <- [n12, n15], do: :ok = claim(c, n) && sent(c, n)

    assert due_numbers(c) == []

    assert {:finish, "2 sent"} =
             Influencer.opening(
               ctx(c, 1, "influencer.deliver", pass.number, %{task: %{number: 1, acts: []}})
             )

    assert {:error, %{kind: :xenia_presence_not_approved}} = claim(c, n12, "rerun")
  end

  test "A33: Monday's approval is in Monday's set only; Tuesday's task never claims it nor lists it",
       c do
    {monday, [n]} = approved_and_open!(c, 1)
    assert monday.task == 1
    assert due_numbers(c, 2) == []

    assert {:error, %{kind: :xenia_presence_other_task, details: d}} =
             Presence.claim(c.id, n, "t", c.hands, 2)

    assert d[:drawn_for] == 1 and d[:task] == 2
    assert due_numbers(c, 1) == [n]
  end

  # ---- the dropped review (xenia#29) ----

  test "A34: with the review dropped, what is staged or wanted is never claimed until he approves it",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [n20, n21] = staged!(c, pass, 2)
    :ok = Xenia.decide_interaction(c.id, n21, "revise", "Shorter.", c.witness)
    open_delivery!(c, pass, false)
    release!(c)

    assert {:error, %{kind: :xenia_presence_not_approved}} = claim(c, n20)
    assert {:error, %{kind: :xenia_presence_not_approved}} = claim(c, n21)
    assert due_numbers(c) == []

    :ok = approve(c, n20)
    release!(c)
    assert due_numbers(c) == [n20]
  end

  test "A67: dropped review: an approval sends at its own time while another is staged; the delivery finishes only once he decides it",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [n30, n31] = staged!(c, pass, 2)
    finish!(c, pass)
    open_delivery!(c, pass, false)
    :ok = approve(c, n30)
    release!(c)
    :ok = claim(c, n30)
    :ok = sent(c, n30)

    assert {:error, %{kind: :xenia_presence_not_approved}} = claim(c, n31)
    assert Influencer.delivery(c.id, pass.number) == :open

    :ok = Xenia.decide_interaction(c.id, n31, "pass", nil, c.witness)
    assert %{closed_by: "decisions"} = Presence.pass(c.id, pass.number)
    assert Influencer.delivery(c.id, pass.number) == {:done, "1 sent"}

    assert for(i <- Presence.pass_interactions(c.id, pass.number), i.in_set, do: i.number) == [
             n30
           ]
  end

  test "A67: dropped review, the next day's claim first: the staged one ends undecided, the sent one stays sent",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [n30, n31] = staged!(c, pass, 2)
    finish!(c, pass)
    open_delivery!(c, pass, false)
    :ok = approve(c, n30)
    release!(c)
    :ok = claim(c, n30)
    :ok = sent(c, n30)

    :ok = Influencer.settle(ctx(c, 1, "influencer.deliver", pass.number))
    assert %{state: "passed", reason: "task ended, undecided"} = interaction(c, n31)
    assert interaction(c, n30).state == "sent"
  end

  test "A68: a revision on the deliver step wakes her; the delivery stays open until he decides it; Close the day first refuses it",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [_n30, n31] = staged!(c, pass, 2)
    finish!(c, pass)
    open_delivery!(c, pass, false)
    :ok = Xenia.decide_interaction(c.id, n31, "revise", "Warmer.", c.witness)
    assert_enqueued(worker: Oneiroi.Xenia.Influencer.Wake, args: %{"number" => n31})

    {:ok, n32} =
      Xenia.stage_interaction(c.id, %{pass: pass.number, kind: "like", supersedes: n31}, c.her)

    assert interaction(c, n32).state == "staged"
    assert Influencer.delivery(c.id, pass.number) == :open
  end

  test "A68: had he closed the day first, the revision wanted is passed closed undecided and the new version is refused",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [_n30, n31] = staged!(c, pass, 2)
    finish!(c, pass)
    open_delivery!(c, pass, false)
    :ok = Xenia.decide_interaction(c.id, n31, "revise", "Warmer.", c.witness)
    :ok = Xenia.close_presence_day(c.id, pass.number, c.witness)
    assert %{state: "passed", reason: "closed undecided"} = interaction(c, n31)

    assert {:error, %{kind: :xenia_not_supersedable}} =
             Xenia.stage_interaction(
               c.id,
               %{pass: pass.number, kind: "like", supersedes: n31},
               c.her
             )
  end

  # ---- the settlement (xenia#31) ----

  test "A37: Monday's day settled before Tuesday's opens: staged ends undecided, approved and unclaimed not sent, neither ever due",
       c do
    on!(c)
    monday = drawn!(c, 1, "2026-12-01", ~w(a b), 2)
    [n20, n21] = staged!(c, monday, 2)
    finish!(c, monday)
    :ok = approve(c, n21)

    :ok = Influencer.settle(ctx(c, 1, "influencer.pass", monday.number))
    :ok = Influencer.settle(ctx(c, 1, "influencer.pass", monday.number))
    assert %{state: "passed", reason: "task ended, undecided"} = interaction(c, n20)
    assert %{state: "not_sent", reason: "task ended, not sent"} = interaction(c, n21)
    open_delivery_after = Presence.open_step(c.id, monday.number, 1, "deliver", "1.3", false)
    assert {:ok, _} = open_delivery_after
    release!(c)
    assert due_numbers(c) == []

    tuesday = drawn!(c, 2, "2026-12-02", ~w(c), 1)
    assert tuesday.task == 2
  end

  test "A38: one sending at the settlement stays sending, then uncertain, for his settlement on the dropped task",
       c do
    {pass, [n22]} = approved_and_open!(c, 1)
    :ok = claim(c, n22)
    :ok = Influencer.settle(ctx(c, 1, "influencer.deliver", pass.number))
    assert interaction(c, n22).state == "sending"
    Clock.Fake.put(DateTime.add(Clock.now(), 31 * 60))
    _ = Xenia.presence_due(c.id)
    assert interaction(c, n22).state == "uncertain"
    :ok = Xenia.interaction_failed(c.id, n22, "not on Substack", nil, nil, c.witness)
    assert %{state: "failed", posted: "no"} = interaction(c, n22)
  end

  test "A52: the day dropped while a turn still runs: settled by the platform, and that turn's stage is refused",
       c do
    on!(c)
    pass = drawn!(c, 1, "2026-12-01", ~w(a b c), 3)
    [n20, n21] = staged!(c, pass, 2)
    :ok = approve(c, n21)

    :ok = Influencer.settle(ctx(c, 1, "influencer.pass", pass.number))
    assert %{state: "passed", reason: "task ended, undecided"} = interaction(c, n20)
    assert %{state: "not_sent"} = interaction(c, n21)

    [third] = Presence.with_reads(c.id, pass).reads |> Enum.sort_by(& &1.item) |> Enum.drop(2)
    {:ok, _} = Xenia.presence_read(c.id, pass.number, third.item, c.her)

    assert {:error, %{kind: :xenia_presence_pass_closed}} =
             Xenia.stage_interaction(
               c.id,
               %{pass: pass.number, item: third.item, kind: "like"},
               c.her
             )
  end

  test "item (b): a night pass from before the plugin settles once, by the platform: nothing carries over",
       c do
    on!(c)
    legacy = drawn!(c, nil, "2026-11-30", ~w(a b), 2) || Presence.pass_on(c.id, "2026-11-30")
    [n1, n2] = staged!(c, legacy, 2)
    :ok = approve(c, n2)

    # The first task's opening settles it before drawing.
    Clock.Fake.put(~U[2026-12-01 10:00:00.000000Z])
    Fake.put_items("c", [])
    _ = Influencer.opening(ctx(c, 1, "influencer.pass"))
    assert %{state: "passed", reason: "task ended, undecided"} = interaction(c, n1)
    assert %{state: "not_sent"} = interaction(c, n2)
    assert Presence.pass(c.id, legacy.number).settled_at
  end

  # ---- the opening (xenia#30) ----

  defp items!(accounts, prefix \\ "p-9") do
    for {k, n} <- Enum.with_index(accounts, 1) do
      Fake.put_items(k, [
        %{
          key: "#{prefix}#{n}",
          kind: "post",
          account: k,
          title: "T#{n}",
          url: "https://#{k}.substack.com/p/#{prefix}#{n}",
          at: DateTime.add(Clock.now(), -3600),
          likes: n,
          comments: 0,
          restacks: 0,
          excerpt: "x"
        }
      ])
    end
  end

  test "A50: presence off: the pass finishes empty saying so, no pass drawn, no turn; its review and delivery have nothing to do",
       c do
    on!(c)
    :ok = Xenia.set_presence(c.id, false, "allenstrut", c.witness)

    assert {:finish, "Presence is off: no pass drawn, and no turn."} =
             Influencer.opening(ctx(c, 1, "influencer.pass"))

    assert is_nil(Presence.pass_of_task(c.id, 1))
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 1, "influencer.review"))
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 1, "influencer.deliver"))
  end

  test "A49: a failed turn's retry resumes the pass already drawn: its reads and its stage stand, nothing drawn again",
       c do
    Clock.Fake.put(~U[2026-12-01 10:00:00.000000Z])
    on!(c)
    items!(~w(a b c d e f))
    assert {:ok, %{day: "2026-12-01", pass: n}} = Influencer.opening(ctx(c, 1, "influencer.pass"))
    pass = Presence.pass(c.id, n)
    [staged] = staged!(c, pass, 1)

    assert {:ok, %{day: "2026-12-01", pass: ^n}} =
             Influencer.opening(ctx(c, 1, "influencer.pass"))

    assert [%{number: ^staged}] = Presence.pass_interactions(c.id, n)
    assert Presence.with_reads(c.id, pass).reads |> Enum.count(& &1.read_at) == 1
    assert length(Xenia.presence_passes(c.id, 10)) == 1
  end

  test "A59: a second task the same day finishes empty naming the pass already drawn; its own steps have nothing to do",
       c do
    Clock.Fake.put(~U[2026-12-01 10:00:00.000000Z])
    on!(c)
    items!(~w(a b c d e f))
    {:ok, %{pass: n}} = Influencer.opening(ctx(c, 1, "influencer.pass"))

    Clock.Fake.put(~U[2026-12-01 14:00:00.000000Z])
    assert {:finish, words} = Influencer.opening(ctx(c, 2, "influencer.pass"))
    assert words =~ "Pass #{n} was drawn today (2026-12-01) for task #1"
    assert is_nil(Presence.pass_of_task(c.id, 2))
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 2, "influencer.deliver"))
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 2, "influencer.review"))
  end

  test "A63: the pass's day is the day it draws: Saturday's draw, resumed on Sunday; all runs cut before the draw, Sunday draws Sunday's",
       c do
    on!(c)
    Clock.Fake.put(~U[2026-12-05 09:00:00.000000Z])
    items!(~w(a b c d e f))
    assert {:ok, %{day: "2026-12-05", pass: n}} = Influencer.opening(ctx(c, 7, "influencer.pass"))
    Clock.Fake.put(~U[2026-12-06 09:00:00.000000Z])

    assert {:ok, %{day: "2026-12-05", pass: ^n}} =
             Influencer.opening(ctx(c, 7, "influencer.pass"))

    # Another task whose runs never drew draws on the day of the run that
    # draws: every account has something new, whichever the draw samples.
    items!(~w(a b c d e f), "p-8")
    assert {:ok, %{day: "2026-12-06"}} = Influencer.opening(ctx(c, 8, "influencer.pass"))
  end

  test "A74: a run that draws at 00:04 takes Wednesday; the 23:55 task that draws before midnight finds Wednesday drawn",
       c do
    on!(c)
    Clock.Fake.put(~U[2026-12-02 00:04:00.000000Z])
    items!(~w(a b c d e f))
    assert {:ok, %{day: "2026-12-02"}} = Influencer.opening(ctx(c, 10, "influencer.pass"))
    Clock.Fake.put(~U[2026-12-02 23:56:00.000000Z])
    assert {:finish, words} = Influencer.opening(ctx(c, 11, "influencer.pass"))
    assert words =~ "drawn today (2026-12-02) for task #10"
  end

  test "A69: an empty draw finishes the pass empty, and the delivery and influencer.review have nothing to do; another review is no influencer step",
       c do
    Clock.Fake.put(~U[2026-12-01 10:00:00.000000Z])
    on!(c)
    # Nothing new to read: the draw is recorded, nothing staged.
    assert {:finish, words} = Influencer.opening(ctx(c, 1, "influencer.pass"))
    assert words =~ "held nothing new to read"
    n = Presence.pass_of_task(c.id, 1).number
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 1, "influencer.deliver", n))
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 1, "influencer.review", n))

    other = ctx(c, 1, "influencer.review", n, %{act: %{id: "1.4", plugin: "queue.review@1"}})
    assert Influencer.nothing_to_do(other) == :no
  end

  test "A70: a pass skipped by hand leaves no state file: the delivery and the review have nothing to do",
       c do
    on!(c)
    assert {:yes, words} = Influencer.nothing_to_do(ctx(c, 1, "influencer.deliver"))
    assert words =~ "names no pass"
    assert {:yes, _} = Influencer.nothing_to_do(ctx(c, 1, "influencer.review"))
  end

  test "A73: a state file made to name another task's pass: its steps are refused naming both tasks, and nothing goes through it",
       c do
    on!(c)
    p612 = drawn!(c, 612, "2026-12-01", ~w(a), 1)
    [n] = staged!(c, p612, 1)
    finish!(c, p612)
    :ok = approve(c, n)

    assert {:error, words} = Influencer.opening(ctx(c, 613, "influencer.review", p612.number))
    assert words =~ "another task"
    assert {:error, _} = Influencer.opening(ctx(c, 613, "influencer.deliver", p612.number))

    assert {:error, %{kind: :xenia_presence_other_task, details: d}} =
             Presence.open_step(c.id, p612.number, 613, "deliver", "613.3", true)

    assert d[:drawn_for] == 612 and d[:task] == 613

    assert {:error, %{kind: :xenia_presence_other_task}} =
             Presence.claim(c.id, n, "t", c.hands, 613)

    assert is_nil(Presence.pass(c.id, p612.number).deliver_act)
  end

  test "A76: overlapping tasks: a revision of #612's joins #612's pass, which its state file names, not the latest",
       c do
    on!(c)
    p612 = drawn!(c, 612, "2026-12-01", ~w(a), 1)
    [n14] = staged!(c, p612, 1)
    finish!(c, p612)
    :ok = Xenia.decide_interaction(c.id, n14, "revise", "Shorter.", c.witness)
    p613 = drawn!(c, 613, "2026-12-02", ~w(b), 1)

    assert {:error, %{kind: :xenia_presence_other_pass}} =
             Xenia.stage_interaction(
               c.id,
               %{pass: p613.number, kind: "like", supersedes: n14},
               c.her
             )

    {:ok, n16} =
      Xenia.stage_interaction(c.id, %{pass: p612.number, kind: "like", supersedes: n14}, c.her)

    assert interaction(c, n16).pass == p612.number
  end

  # ---- the guidance (brain/bookmarks#3) ----

  test "brain/bookmarks#3: the pass's guidance reads its own pass; the tools name their pass and refuse another task's",
       c do
    on!(c)
    pass = drawn!(c, 5, "2026-12-01", ~w(a b), 2)
    pctx = ctx(c, 5, "influencer.pass", pass.number)
    {:ok, items} = Influencer.reads("items", pctx)
    assert items =~ "\"Post 1\" from a"
    assert {:ok, "2"} = Influencer.reads("cap", pctx)
    assert {:ok, "(none)"} = Influencer.reads("revisions", pctx)

    [r | _] = Presence.with_reads(c.id, pass).reads

    assert {:error, %{kind: :xenia_presence_not_drawn}} =
             Xenia.stage_interaction(c.id, %{item: r.item, kind: "like"}, c.her)

    assert {:error, %{kind: :xenia_presence_other_task}} =
             Presence.read(c.id, pass.number, r.item, c.her, 6)

    {:ok, _} = Xenia.presence_read(c.id, pass.number, r.item, c.her)

    assert {:error, %{kind: :xenia_presence_other_task}} =
             Xenia.stage_interaction(
               c.id,
               %{pass: pass.number, task: 6, item: r.item, kind: "like"},
               c.her
             )

    assert {:ok, _} =
             Xenia.stage_interaction(
               c.id,
               %{pass: pass.number, item: r.item, kind: "like"},
               c.her
             )

    {:ok, note} = Influencer.finish_note(ctx(c, 5, "influencer.pass", pass.number))
    assert note =~ "pass #{pass.number} (2026-12-01) staged 1"
  end
end
