defmodule Oneiroi.Seshat.WitnessParticipationTest do
  @moduledoc "Witness participation at the charter and shelf boundaries (gaia#79, seshat#172)."
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Gaia.HouseSettings
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.HouseholdSheet
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Turns.Mentions
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos.Local
  alias Oneiroi.Sunna

  @off [witnesses_read: false, witnesses_post: false, witnesses_vote: false]
  @on [witnesses_read: true, witnesses_post: true, witnesses_vote: true]
  @read_off :seshat_household_witness_reads_off
  @write_off :seshat_household_residents_write
  @vote_off :seshat_household_witness_votes_off
  @post %{"title" => "Birds", "content" => "A heron."}

  defp bundle(settings),
    do: for({k, v} <- settings, do: %{"setting" => Atom.to_string(k), "value" => v})

  defp found(settings \\ []) do
    h = Fixtures.account!().id
    w = Actor.new(:witness, h)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)
    {:ok, _} = Seshat.household_propose_contract(w, "Our house.", "Founding", bundle(settings))
    {h, w}
  end

  defp join(w, name) do
    slug = String.downcase(name) <> "-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create(name, slug, w.id, w)
    Fixtures.agreed!(id, w.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(id)) end)
    Actor.new(:resident, id)
  end

  defp leave(w, residents) do
    for r <- residents do
      {:ok, [_]} =
        HouseholdRouter.dispatch(%Commands.LeaveHouseholdResident{
          actor: w,
          at: Clock.now(),
          id: w.id,
          resident_id: r.id,
          note: "Leaving"
        })
    end
  end

  defp open(w, settings) do
    attrs =
      Map.put(@post, "ballot", %{
        "bundle" => bundle(settings),
        "term_days" => 1,
        "note" => "Opening"
      })

    {:ok, %{path: thread, ballot: %{ballot: number}}} = Seshat.household_post(w, attrs)
    {thread, number}
  end

  defp vote(actor, thread, word \\ "yes"),
    do: Seshat.household_reply(actor, thread, %{"vote" => word})

  defp carry(w, settings, voters) do
    {thread, n} = open(w, settings)
    for voter <- voters, do: assert({:ok, _} = vote(voter, thread))
    record = Gaia.household_ballot_for_thread(w.id, thread)
    assert record.passed and record.number == n
    record
  end

  defp closed(result) do
    assert {:error, %{kind: @read_off, meaning: meaning}} = result
    assert meaning =~ "witnesses_read"
    assert meaning =~ "seshat#69"
  end

  test "1–4: default participation, vote exclusion, unanimity and timed majority" do
    {h, w} = found()
    a = join(w, "Ash")
    b = join(w, "Bee")
    assert Map.take(Gaia.household_shape(h), Keyword.keys(@on)) == Map.new(@on)

    for {key, _} <- @on do
      assert %{default: true, type: "boolean"} =
               Enum.find(HouseSettings.catalog(), &(&1.key == Atom.to_string(key)))

      refute HouseSettings.setting_ok?(Atom.to_string(key), "false")
    end

    {:ok, %{path: t}} = Seshat.household_post(w, @post)
    assert {:ok, _} = Seshat.household_reply(w, t, %{"content" => "A nest."})
    assert {:ok, _} = Seshat.household_read(w, t)
    {earlier, _} = open(w, post_quota: 27)
    {:ok, _} = vote(a, earlier)
    assert {:ok, _} = Seshat.household_react(w, earlier, 1, "🌿")
    {:ok, _} = vote(w, earlier, "no")
    first = carry(w, [witnesses_vote: false], [w, a, b])
    assert first.members == 3
    {:ok, _} = vote(b, earlier)

    assert %{members: 2, yes: 2, no: 0, votes: [_, _, _], passed: true} =
             Gaia.household_ballot_for_thread(h, earlier)

    assert {:ok, _} = Seshat.household_react(w, first.thread, 2, "🌿")
    {t, n} = open(w, post_quota: 30)
    assert {:error, %{kind: @vote_off}} = vote(w, t)

    assert {:error, %{kind: :gaia_witnesses_vote_off}} =
             Gaia.vote_household_ballot(h, n, "yes", w)

    assert {:ok, _} = Seshat.household_read(w, t)
    for r <- [a, b], do: assert({:ok, _} = vote(r, t))

    assert %{yes: 2, members: 2, passed: true, outcome: note} =
             Gaia.household_ballot_for_thread(h, t)

    assert note =~ "unanimously"
    assert note =~ "Witnesses were not in the electorate"
    {t, n} = open(w, post_quota: 31)
    {:ok, _} = vote(a, t)
    {:ok, _} = vote(b, t, "no")
    Clock.Fake.advance(86_401)

    assert {:ok, %{yes: 1, no: 1, members: 2, passed: false}} =
             Gaia.close_household_ballot(h, n, Actor.platform())
  end

  test "founding may leave nothing, but a ballot must change something" do
    {h, w} = found(@on)
    assert Gaia.household_contract(h).in_force.settings == %{}

    assert {:error, %{kind: :gaia_ballot_no_changes, meaning: meaning}} =
             Gaia.open_household_ballot(h, "same", bundle(witnesses_post: true), 1, "Same", w)

    assert meaning =~ "nothing in the bundle changes anything"
    rule = %{"rule" => "Be kind."}
    items = [rule | bundle(witnesses_post: true, turn_minutes: 30)]
    assert {:ok, %{bundle: fixed}} = Gaia.open_household_ballot(h, "mixed", items, 1, "Mixed", w)
    assert fixed == [rule | bundle(turn_minutes: 30)]
  end

  test "read off adds only voting when posting is already off, even without residents" do
    {_h, w} = found(witnesses_post: false)
    {thread, _} = open(w, witnesses_read: false)
    assert {:ok, %{ballot: %{bundle: fixed}}} = Seshat.household_read(w, thread)
    assert fixed == bundle(witnesses_read: false, witnesses_vote: false)
  end

  test "a read-off carry closes an inconsistent ballot and keeps its witness vote" do
    {h, w} = found(witnesses_post: false)
    {thread, n} = open(w, witnesses_post: true)
    {other, m} = open(w, witnesses_read: false)
    a = join(w, "Ash")
    {:ok, _} = vote(w, thread)
    {:ok, _} = vote(w, other)
    assert :ok = Gaia.vote_household_ballot(h, m, "yes", a)

    assert {:ok,
            [
              %Events.HouseholdBallotClosed{ballot: ^m, passed: true},
              %Events.HouseholdContractAmended{ballot: ^m},
              %Events.HouseholdBallotClosed{ballot: ^n, passed: false}
            ]} =
             HouseholdRouter.dispatch(%Commands.CloseHouseholdBallot{
               actor: Actor.platform(),
               at: Clock.now(),
               id: h,
               ballot: m
             })

    assert %{
             passed: false,
             yes: 0,
             no: 0,
             members: 1,
             votes: [%{member_id: ^h, vote: "yes"}],
             bundle: fixed,
             outcome: note
           } = Gaia.household_ballot_for_thread(h, thread)

    assert fixed == bundle(witnesses_post: true)
    assert note =~ "ballot ##{m}"
    assert note =~ "no longer consistent with witnesses_read"
    assert note =~ "Witnesses were not in the electorate"
    assert {:error, %{kind: :gaia_ballot_closed}} = Gaia.vote_household_ballot(h, n, "yes", a)
    assert {:ok, :closed} = Gaia.close_household_ballot(h, n, Actor.platform())
    assert Gaia.household_contract(h).in_force.version == 2
  end

  test "a carry closes every ballot with a stale item and leaves unrelated ballots open" do
    {h, w} = found()
    {same, _} = open(w, turn_minutes: 30)
    {mixed, _} = open(w, turn_minutes: 30, post_quota: 40)
    {other, _} = open(w, digest_hours: 48)
    carried = carry(w, [turn_minutes: 30], [w])

    for thread <- [same, mixed] do
      assert %{passed: false, yes: 0, no: 0, members: 1, outcome: note} =
               Gaia.household_ballot_for_thread(h, thread)

      assert note =~ "ballot ##{carried.number}"
      assert note =~ "turn_minutes no longer changes anything"
    end

    assert is_nil(Gaia.household_ballot_for_thread(h, other).closed_at)
    assert {:ok, _} = vote(w, other)
    assert Gaia.household_ballot_for_thread(h, other).passed
  end

  test "the same post bundle carries while read stays on" do
    {h, w} = found(witnesses_post: false)
    carry(w, [witnesses_post: true], [w])

    assert %{version: 2, settings: %{"witnesses_post" => true}} =
             Gaia.household_contract(h).in_force
  end

  test "5–7, 16–18, 21: only the charter stays open to the witness" do
    {h, w} = found()
    a = join(w, "Ash")
    b = join(w, "Bee")
    slug = "house-#{System.unique_integer([:positive])}"
    :ok = Gaia.name_household(h, slug, w)
    :ok = Gaia.name_witness(h, "Andrew", w)
    doc = %{"kind" => "human", "path" => "human/andrew/hello.md", "content" => "Hello, house."}
    {:ok, _} = Seshat.household_post(w, doc)
    {thread, n} = open(w, witnesses_read: false)
    fixed = bundle(@off)
    assert {:ok, %{ballot: %{bundle: ^fixed}, commit: pin}} = Seshat.household_read(w, thread)
    {:ok, _} = Seshat.household_reply(w, thread, %{"content" => "discussion only"})
    for voter <- [w, a, b], do: assert({:ok, _} = vote(voter, thread))

    assert {:ok,
            %{
              in_force: %{version: 2, settings: settings, prose: "Our house.", rules: []},
              versions: [_, _],
              ballots: [record]
            } = contract} = Seshat.household_contract(w)

    assert settings == Map.new(@off, fn {k, v} -> {Atom.to_string(k), v} end)

    assert %{
             number: ^n,
             thread: ^thread,
             bundle: ^fixed,
             term_days: 1,
             note: "Opening",
             passed: true,
             yes: 3,
             no: 0,
             members: 3,
             votes: [_, _, _]
           } = record

    assert record.opened_by && record.closes_at && record.outcome =~ "Carried"
    refute inspect(contract) =~ "discussion only"
    assert {:ok, %{contract: ^contract, notice: notice} = shelf} = Seshat.household_shelf(w, 0)
    assert map_size(shelf) == 2
    assert notice =~ "Threads and documents are closed by witnesses_read"
    assert {:ok, %{content: text, commit: sha}} = Seshat.household_read(w, "CONTRACT.md")

    assert {:ok, %{content: ^text}} =
             Seshat.household_read_cited(w, %{house: slug, path: "CONTRACT.md", at: sha})

    assert {:ok, signed} = Seshat.household_sign_contract(w)
    assert Enum.find(signed.members, &(&1.id == h)).signed_version == 2
    assert {:ok, %{content: after_sign}} = Seshat.household_read(w, "CONTRACT.md")
    assert after_sign =~ "signed at version 2"

    assert {:ok, %{content: ^text}} =
             Seshat.follow(w, "house/#{slug}:doc/CONTRACT.md@#{sha}", pinned: true)

    target = String.replace_prefix(thread, "threads/", "thread/")

    for path <- [target, target <> "/1", "doc/absent.md"] do
      assert {:unresolved, %{reason: :witnesses_read_off}} =
               Seshat.follow(w, "house/#{slug}:#{path}", [])
    end

    closed(Seshat.household_participation(w))
    closed(Seshat.household_shelf(w, 1))
    closed(Seshat.household_files(w))
    closed(Seshat.household_read(w, thread))
    closed(Seshat.household_read(w, thread, at: pin))
    closed(Seshat.household_read(w, thread, since: {:reply, 0}))
    closed(Seshat.household_read(w, "SHEET.md"))
    closed(Seshat.household_read(w, "shared/ash/example.md"))
    closed(Seshat.household_read_cited(w, %{house: slug, path: thread, at: pin}))
    closed(Seshat.household_react_recent(w))
    closed(Seshat.household_work_threads(w))
    closed(Seshat.household_doc_threads(w, "design/test.md"))
    closed(Seshat.household_turns(w))
    closed(Seshat.household_read(w, doc["path"]))
    closed(Seshat.household_working(w))
    closed(Seshat.household_pushes(w))
    closed(Seshat.household_unreads(w))
    closed(Seshat.household_mark_seen(w, thread, Clock.now()))
    closed(Seshat.household_unread(w))
    closed(Seshat.household_work_unread(w))
    closed(Seshat.household_activity(w))
    closed(Seshat.house_checkins(w))
    closed(Seshat.household_post(w, @post))

    closed(
      Seshat.household_post(
        w,
        Map.put(@post, "ballot", %{"bundle" => bundle(@on), "term_days" => 1})
      )
    )

    closed(Seshat.household_reply(w, thread, %{"content" => "A note"}))
    closed(Seshat.household_react(w, thread, 3, "🌿"))
    closed(vote(w, thread))
    :ok = HouseholdSheet.render(h)

    for scope <- ~w(everything threads records charter) do
      closed(Seshat.household_search(w, "house", scope))
      assert {:ok, _} = Seshat.household_search(a, "house", scope)
    end

    assert {:ok, %{threads: [_ | _], documents: [_ | _]}} = Seshat.household_shelf(a, 0)
    assert {:ok, _} = Seshat.household_read(a, thread)
    assert {:ok, _} = Seshat.household_read(a, "SHEET.md")
    assert {:ok, _} = Seshat.household_turns(a)
    assert {:ok, _} = Seshat.household_contract(a)
    assert {:ok, _} = Seshat.household_sign_contract(a)
  end

  test "8–10: restoring read alone, all three, and independent write" do
    {h, w} = found(witnesses_read: false)
    a = join(w, "Ash")

    for k <- [:witnesses_post, :witnesses_vote] do
      assert {:error, %{kind: :gaia_witnesses_read_required}} =
               Gaia.open_household_ballot(h, "bad", bundle([{k, true}]), 1, "Bad", a)
    end

    t = resident_ballot(h, a, witnesses_read: true)
    assert {:ok, _} = Seshat.household_read(w, t)
    assert {:error, %{kind: @write_off}} = Seshat.household_post(w, @post)
    {:ok, _} = Seshat.household_register(a)
    {t, _} = open(a, @on)
    assert {:error, %{kind: @vote_off}} = vote(w, t)
    {:ok, _} = vote(a, t)
    {:ok, _} = Seshat.household_turn_end(a, false)
    assert {:ok, _} = Seshat.household_read(w, t)
    assert {:ok, _} = Seshat.household_react(w, t, "trunk", "🌿")
    record = carry(w, [witnesses_post: false], [w, a])
    t = record.thread
    assert {:ok, _} = Seshat.household_read(w, t)
    assert {:error, %{kind: @write_off}} = Seshat.household_post(w, @post)
    assert {:error, %{kind: @write_off}} = Seshat.household_reply(w, t, %{"content" => "No"})
    assert {:error, %{kind: @write_off}} = Seshat.household_react(w, t, 2, "🌿")
    {:ok, _} = Seshat.household_register(a)
    {t, _} = open(a, @on)
    assert {:ok, _} = vote(w, t)
  end

  defp resident_ballot(h, a, settings) do
    {:ok, _} = Seshat.household_register(a)
    {t, _} = open(a, settings)
    assert {:ok, _} = vote(a, t)
    {:ok, _} = Seshat.household_turn_end(a, false)
    assert Gaia.household_ballot_for_thread(h, t).passed
    t
  end

  test "11: witness alone can govern until a resident joins" do
    {h, w} = found()
    record = carry(w, [witnesses_read: false], [w])
    assert record.bundle == bundle(@off)
    assert record.outcome =~ "bind nobody until a resident joins"
    assert {:ok, _} = Seshat.household_read(w, record.thread)
    {t, _} = open(w, post_quota: 33)
    assert {:ok, _} = vote(w, t)
    join(w, "Ash")
    closed(Seshat.household_read(w, t))
    closed(Seshat.household_post(w, @post))
    closed(vote(w, t))
    refute Gaia.household_shape(h).witnesses_vote
  end

  test "12: departures change the electorate before close" do
    {h, w} = found()
    residents = [join(w, "Ash"), join(w, "Bee")]
    {t, n} = open(w, witnesses_vote: false)
    {:ok, _} = vote(w, t)
    leave(w, residents)

    assert {:ok, %{passed: true, yes: 1, members: 1, outcome: note}} =
             Gaia.close_household_ballot(h, n, Actor.platform())

    assert note =~ "bind nobody until a resident joins"
  end

  test "13, 21: the same witness on a succession roster" do
    {h, w} = found(witnesses_read: false)
    a = join(w, "Ash")
    closed(Seshat.household_post(w, @post))

    {:ok, id} =
      Gaia.open_workspace(
        %{kind: "succession", household_id: h, resident_id: a.id, episode: 1, dry_run: true},
        "Open",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:witness, h}, "Judge", Actor.platform())
    on_exit(fn -> File.rm_rf!(Local.dir({:workspace, id})) end)
    opts = [space: {:succession, id}]
    assert {:ok, %{path: t}} = Seshat.household_post(w, @post, opts)
    assert {:ok, _} = Seshat.household_reply(w, t, %{"content" => "More."}, opts)
    assert {:ok, _} = Seshat.household_read(w, t, opts)
    assert {:ok, %{results: [_ | _]}} = Seshat.household_search(w, "heron", "everything", opts)
  end

  test "malformed settings are refused by name before a bundle is fixed" do
    {h, w} = found()

    assert {:error, %{kind: :gaia_house_settings_invalid, details: [setting: "witnesses_vote"]}} =
             Gaia.open_household_ballot(h, "bad", bundle(witnesses_vote: "false"), 1, "Bad", w)

    assert {:error, %{kind: :gaia_ballot_setting_repeated, details: [setting: "witnesses_read"]}} =
             Gaia.open_household_ballot(
               h,
               "bad",
               bundle(witnesses_read: false, witnesses_read: true),
               1,
               "Bad",
               w
             )
  end

  test "14: conflicting founding bundle" do
    w = Actor.new(:witness, Fixtures.account!().id)

    assert {:error, %{kind: :gaia_witnesses_read_required}} =
             Seshat.household_propose_contract(
               w,
               "Our house.",
               "Founding",
               bundle(witnesses_read: false, witnesses_post: true)
             )
  end

  test "15: apply the historical bundle exactly as recorded" do
    bad = bundle(witnesses_read: false, witnesses_vote: true)
    stored = %{"witnesses_read" => false, "witnesses_vote" => true}

    events = [
      %Events.HouseholdFounded{
        actor: Actor.platform(),
        at: Clock.now(),
        id: "h",
        account_id: "w"
      },
      %Events.HouseholdContractProposed{
        actor: Actor.platform(),
        at: Clock.now(),
        version: 1,
        prose: "Hello"
      },
      %Events.HouseholdBallotOpened{
        actor: Actor.platform(),
        at: Clock.now(),
        ballot: 1,
        thread: "old",
        bundle: bad
      },
      %Events.HouseholdBallotClosed{
        actor: Actor.platform(),
        at: Clock.now(),
        ballot: 1,
        passed: true
      },
      %Events.HouseholdContractAmended{
        actor: Actor.platform(),
        at: Clock.now(),
        version: 2,
        settings: stored,
        bundle: bad
      }
    ]

    h = Enum.reduce(events, %Household{}, &Household.apply(&2, &1))
    assert h.ballots[1].bundle == bad
    assert h.contract.settings == stored
    refute HouseSettings.shape(stored).witnesses_vote
  end

  test "19, 20: recovery after the last residents leave" do
    for setting <- [:witnesses_vote, :witnesses_read] do
      {h, w} = found()
      residents = [join(w, "Ash"), join(w, "Bee")]
      {pending, _} = open(w, post_quota: 32)
      carry(w, [{setting, false}], [w | residents])
      leave(w, residents)
      assert {:ok, %{threads: [_ | _]}} = Seshat.household_shelf(w, 0)
      assert {:ok, _} = vote(w, pending)
      change = if setting == :witnesses_vote, do: [witnesses_vote: true], else: @on
      assert %{members: 1, yes: 1, passed: true} = carry(w, change, [w])
      assert Gaia.household_contract(h).in_force.settings[Atom.to_string(setting)]
      c = join(w, "Cora")
      assert {:ok, _} = Seshat.household_read(w, pending)
      carry(w, [post_quota: 35], [c, w])
    end
  end

  def notified(_event, _measurements, _meta, owner) do
    if self() == owner, do: send(owner, :push)
  end

  test "6: no round or mention push, including failed wakes, until reading resumes" do
    {h, w} = found(witnesses_read: false)
    a = join(w, "Ash")
    :ok = Gaia.name_witness(h, "Andrew", w)
    id = make_ref()

    :ok =
      :telemetry.attach(id, [:oneiroi, :gaia, :notify, :start], &__MODULE__.notified/4, self())

    on_exit(fn -> :telemetry.detach(id) end)

    pushes = fn ->
      events = [
        %Events.RoundStarted{actor: a, at: Clock.now(), round: 2},
        %Events.RoundsStopped{actor: a, at: Clock.now()},
        %Events.RoundsResidentSuspended{actor: a, at: Clock.now()}
      ]

      :ok = HouseholdRounds.wake_issued(h, events)
      posted = %{path: "threads/house", title: "Hello"}
      Mentions.mentioned({:ok, posted}, h, a, %{"content" => "@Andrew"}, nil)
    end

    pushes.()
    refute_received :push
    resident_ballot(h, a, @on)
    pushes.()
    for _ <- 1..4, do: assert_received(:push)
  end

  test "U8: review take and decision require shelf access, the task stays visible" do
    {h, w} = found(witnesses_read: false)
    a = join(w, "Ash")
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "Project"}, a)

    layer = [
      %{
        name: "Read",
        type: "review",
        assignee: "witness:#{h}",
        artifact: "house/ash:doc/shared/ash/design/test.md@abc1234"
      }
    ]

    {:ok, n} =
      Sunna.queue_open_task(
        h,
        %{project: "p", slug: "read", title: "Read", outcome: "Read it", layers: [layer]},
        a
      )

    assert Sunna.queue_task(h, n)
    closed(Brain.queue_take(h, n, "#{n}.1", w))
    closed(Brain.queue_decide(h, n, "#{n}.1", %{outcome: "approved", note: "Done"}, w))
  end
end
