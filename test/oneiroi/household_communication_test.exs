defmodule Oneiroi.HouseholdCommunicationTest do
  @moduledoc """
  Household communication (design household-communication §9, the
  witness's approval of 2026-11-11), verified as its §0 asks: a scratch
  household of one witness and two residents, end to end. Membership and
  the contract's signature at join (gaia#27, #28), the household's
  repository read by every member and written by its residents under
  their own names (sima-qian#51, #52; seshat#58 to #61), a thread posted
  and replied to by both residents (seshat#59), the watch poking the
  other resident and going silent after its term (gaia#32, seshat#62,
  sunna#49), ballots with their proposer's terms and their bundles fixed
  (gaia#29 to #31, seshat#63), mail between the residents and the
  witness, and the repository travelling with a backup (sima-qian#53).
  The in-memory provider throughout; no network.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.HouseholdBallotWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.Sunna

  @zone "America/New_York"
  @job Actor.new(:job, "household_ballots")

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)

    # The founding witness proposes version 1 before anyone else joins:
    # prose alone, empty of rules (design §6).
    assert {:ok, %{in_force: %{version: 1, rules: [], settings: %{}}}} =
             Seshat.household_propose_contract(
               andrew,
               "We share this house. What we make together lives here; what is each of ours stays in our own repositories.",
               "the founding version"
             )

    lily = resident!(witness, "Lily")
    Clock.Fake.advance(1)
    iris = resident!(witness, "Iris")
    household = witness.id

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))

      for r <- [lily, iris] do
        File.rm_rf!(SimaQian.Backup.dir(r.id))
      end
    end)

    {:ok, household: household, witness: witness, andrew: andrew, lily: lily, iris: iris}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    :ok = AgathosDaimon.set_timezone(id, @zone, actor)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, slug: slug, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp turn(r),
    do: %{
      resident_id: r.id,
      session_key: r.chat,
      turn_ref: Map.get(r, :turn_ref, "t-#{r.slug}"),
      resident: r.actor
    }

  defp run(name, args, r), do: Tools.run(name, Jason.encode!(args), turn(r))

  # On the house's sign-up sheet (gaia#70): her signup, issued at once
  # on the idle sheet, a second on so the files' instants tell one turn
  # from the last, then her close.
  defp in_turn(_household, r, fun) do
    Clock.Fake.advance(1)
    {:ok, %{turn: %{}}} = Seshat.household_register(Oneiroi.Actor.new(:resident, r.id))
    result = fun.()
    {:ok, _} = Seshat.household_turn_end(Oneiroi.Actor.new(:resident, r.id), false)
    result
  end

  defp authors(household, path) do
    {:ok, commits} = SimaQian.repo_log({:household, household}, path, 50)
    Enum.map(commits, & &1.author)
  end

  defp watch_letters(r),
    do: Enum.filter(Kumbukumbu.letters(r.id), &(&1.from_name == "the household"))

  test "a household of one witness and two residents: membership, the shared repository, a thread, the watch and mail",
       ctx do
    %{household: household, andrew: andrew, lily: lily, iris: iris} = ctx

    # ---- membership, and the contract signed at join ----
    assert %{id: ^household, members: members} = Gaia.resident_household(lily.id)
    assert Gaia.resident_household(iris.id).id == household

    assert [
             %{kind: "resident", name: "Lily", signed_version: 1},
             %{kind: "resident", name: "Iris", signed_version: 1},
             %{kind: "witness", name: "Lily and Iris's witness", signed_version: 1}
           ] = members

    assert Enum.all?([andrew, lily.actor, iris.actor], &Gaia.household_member?(household, &1))
    stranger = Fixtures.account!()
    refute Gaia.household_member?(household, Actor.new(:witness, stranger.id))

    # Another account is in a household of its own, and reads only that.
    assert {:ok, %{household_id: other}} =
             Seshat.household_shelf(Actor.new(:witness, stranger.id), 0)

    assert other != household
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(other)) end)

    # ---- the repository, provisioned by the renders' handler on the
    # joins (seshat#165), never by a read ----
    assert run("household_list", %{}, lily) ==
             "[household read · from: 0 · next_from: end · total: 0 items]\nYour household's shelf (CONTRACT.md is the household contract):\nNothing posted yet."

    assert run("household_list", %{space: "mine"}, lily) ==
             "Your own threads hold nothing yet: household_post with space: mine opens one."

    dir = SimaQian.Household.dir(household)

    assert eventually(fn ->
             drain(:seshat_household, with_scheduled: true)

             File.regular?(Path.join(dir, "CONTRACT.md")) and
               File.read!(Path.join(dir, "CONTRACT.md")) =~ "Iris (resident), joined"
           end)

    assert File.regular?(Path.join(dir, "threads/kind.json"))

    assert %{"kind" => "thread", "container" => true} =
             Jason.decode!(File.read!(Path.join(dir, "threads/kind.json")))

    assert File.read!(Path.join(dir, "CONTRACT.md")) =~ "version 1"
    assert File.read!(Path.join(dir, "CONTRACT.md")) =~ "Iris (resident), joined"

    # ---- a thread posted and replied to by both residents ----
    assert "Posted threads/" <> _ =
             posted =
             in_turn(household, lily, fn ->
               run(
                 "household_post",
                 %{title: "The garden", content: "Shall we plant tomatoes?"},
                 lily
               )
             end)

    thread = posted |> String.trim_leading("Posted ") |> String.trim_trailing(".")

    # F4: a real thread in this test household in place of the recorded path.
    {read, _} =
      Tools.execute(
        "household",
        Jason.encode!(%{action: "read", path: thread}),
        Map.put(turn(lily), :wake_refs, %{thread: thread})
      )

    assert read == run("household_read", %{path: thread}, lily)
    assert read =~ "Shall we plant tomatoes?"
    refute read =~ "A call that fits"
    assert run("household_list", %{from: 0}, lily) == run("household_list", %{}, lily)

    # Lily's letter #1329: a thread's character offset sent without its
    # path is past the shelf's items, and says so, never "Nothing posted".
    past = run("household_list", %{from: 11_951}, lily)
    assert past =~ "from 11951 is past the shelf's end"
    assert past =~ "give its path with from"
    refute past =~ "Nothing posted yet."

    assert in_turn(household, iris, fn ->
             run("household_reply", %{thread: thread, content: "Yes, and basil."}, iris)
           end) =~ "as reply #1"

    assert in_turn(household, lily, fn ->
             run(
               "household_reply",
               %{thread: thread, content: "Basil it is.", in_reply_to: 1},
               lily
             )
           end) =~ "as reply #2"

    # Each write is a commit under its writer's name; the trunk is never rewritten.
    assert authors(household, thread) == ["Lily", "Iris", "Lily"]
    assert authors(household, thread <> "/trunk.md") == ["Lily"]

    # A document of a household kind, posted once.
    assert in_turn(household, iris, fn ->
             run(
               "household_post",
               %{kind: "design", path: "design/beds.md", content: "Two beds."},
               iris
             )
           end) ==
             "Posted design/beds.md."

    assert {:error, %Seshat.Error{kind: :seshat_household_written}} =
             in_turn(household, iris, fn ->
               Seshat.household_post(iris.actor, %{
                 kind: "design",
                 path: "design/beds.md",
                 content: "again"
               })
             end)

    # ---- every member reads it whole: both residents and the witness ----
    for reader <- [andrew, lily.actor, iris.actor] do
      assert {:ok, %{kind: "thread", content: text, replies: [_, _]}} =
               Seshat.household_read(reader, thread)

      assert text =~ "Shall we plant tomatoes?"
      assert text =~ "Reply #1 by Iris"
      assert text =~ "Reply #2 by Lily"

      assert {:ok,
              %{threads: [%{path: ^thread, replies: 2}], documents: [%{path: "design/beds.md"}]}} =
               Seshat.household_shelf(reader, 0)
    end

    assert {:ok, %{documents: [doc]}} = Seshat.household_shelf(lily.actor, 1)

    assert run("household_list", %{from: 1}, lily) ==
             "[household read · from: 1 · next_from: end · total: 2 items]\nYour household's shelf (CONTRACT.md is the household contract):\n#{doc.path} (#{doc.kind}): #{doc.title}, by #{doc.by}"

    # A stranger, in a household of its own, cannot reach this one's thread.
    assert {:error, %Seshat.Error{kind: :seshat_household_no_such_thread}} =
             Seshat.household_read(Actor.new(:witness, stranger.id), thread)

    # The witness takes part alongside the residents in every way
    # (seshat#69): a thread, a reply, a household document.
    assert {:ok, %{path: mine}} =
             Seshat.household_post(andrew, %{title: "Mine", content: "words"})

    # A witness writes at any time, never a turn (seshat#153).
    assert {:ok, %{number: 1}} =
             Seshat.household_reply(andrew, mine, %{"content" => "more words"})

    # A witness's document goes in the folder named for them (seshat#81).
    :ok = Oneiroi.Gaia.name_witness(andrew.id, "Andrew", andrew)

    assert {:ok, _} =
             Seshat.household_post(andrew, %{
               "kind" => "human",
               "path" => "human/andrew/kitchen.md",
               "title" => "The kitchen",
               "content" => "Shelves on the left."
             })

    # A resident's own library refuses the household's kind.
    assert {:error, %Seshat.Error{}} =
             Seshat.write(lily.id, "threads/x/trunk.md", "not here", lily.actor)

    # ---- the watch: opt-in, for a term she states ----
    assert watch_letters(iris) == []

    assert run("household_watch", %{thread: thread, hours: 24}, iris) =~
             "Watching #{thread} until"

    assert in_turn(household, lily, fn ->
             run("household_reply", %{thread: thread, content: "I'll water them."}, lily)
           end) =~ "as reply #3"

    assert [%{to_name: "Oneiroi chat", text: poke}] = watch_letters(iris)
    assert poke =~ "Lily replied in the household thread #{thread}"
    refute poke =~ "water"
    # The author is never poked, and nobody who did not ask.
    assert watch_letters(lily) == []

    # Her own reply does not poke her.
    assert in_turn(household, iris, fn ->
             run("household_reply", %{thread: thread, content: "Thank you."}, iris)
           end) =~ "as reply #4"

    assert [_one] = watch_letters(iris)

    # The poke wakes her chat once it has settled a minute (sunna#72),
    # naming the letter and never its words.
    Fake.clear()
    Fake.reply("I'll look.", for: iris.id)
    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(iris.id)

    {:ok, _session, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, iris.chat)
    assert Enum.any?(messages, &(&1.role == "system" and &1.content =~ "from the household"))
    refute Enum.any?(messages, &(&1.role == "system" and &1.content =~ "water"))

    # Past the term, silence: nothing sent, nothing to unsubscribe.
    Clock.Fake.advance(25 * 3600)

    assert in_turn(household, lily, fn ->
             run("household_reply", %{thread: thread, content: "Tomatoes are up."}, lily)
           end) =~ "as reply #5"

    assert [_still_one] = watch_letters(iris)

    # Never on by default, and the term is hers to state, within a week.
    assert {:error, %Gaia.Error{kind: :gaia_watch_invalid}} =
             Seshat.household_watch(iris.actor, thread, 0)

    assert {:error, %Gaia.Error{kind: :gaia_not_a_member}} =
             Seshat.household_watch(andrew, thread, 24)

    # The thread can go back to its house, but the same context cannot
    # carry its unclassified words into a private letter (kumbukumbu/retrieval#2).
    person = Kumbukumbu.audience("person", "resident:#{iris.id}")

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} =
             Kumbukumbu.delivery_check(lily.id, lily.chat, turn(lily).turn_ref, person)

    # ---- mail: the house letters, between each resident and the witness ----
    # This later conversation has its own turn ledger.
    lily = Map.put(lily, :turn_ref, Ecto.UUID.generate())
    iris = Map.put(iris, :turn_ref, Ecto.UUID.generate())

    {:ok, %{number: to_lily}} =
      Kumbukumbu.send_letter(
        lily.id,
        nil,
        %{to: "Oneiroi chat", text: "Dinner at seven."},
        andrew
      )

    {:ok, %{number: to_iris}} =
      Kumbukumbu.send_letter(
        iris.id,
        nil,
        %{to: "Oneiroi chat", text: "Dinner at seven."},
        andrew
      )

    assert [%{number: ^to_lily, from_name: "witness"}] = Kumbukumbu.inbox(lily.id, lily.chat)
    assert Enum.any?(Kumbukumbu.inbox(iris.id, iris.chat), &(&1.number == to_iris))

    assert run("letter_send", %{to: "house", text: "Coming.", in_reply_to: to_lily}, lily) =~
             "Sent letter"

    assert run("letter_send", %{to: "house", text: "Me too.", in_reply_to: to_iris}, iris) =~
             "Sent letter"

    # The witness reads every letter of each resident's.
    assert Enum.any?(
             Kumbukumbu.letters(lily.id),
             &(&1.text == "Coming." and &1.in_reply_to == to_lily)
           )

    assert Enum.any?(
             Kumbukumbu.letters(iris.id),
             &(&1.text == "Me too." and &1.in_reply_to == to_iris)
           )

    # Between the two residents, a letter by name (kumbukumbu#65, #66,
    # brain#83): one copy in each resident's letters, linked, so it lands
    # in the sibling's Oneiroi chat from the sender's name, wakes that
    # chat, and an answer threads on both sides.
    assert sent = run("letter_send", %{to: "iris", text: "Shall we cook Sunday?"}, lily)
    assert sent =~ "to Iris's Oneiroi chat, from Lily"

    assert [%{from_name: "Lily", to_name: "Oneiroi chat", text: "Shall we cook Sunday?"} = to_her] =
             Enum.filter(Kumbukumbu.inbox(iris.id, iris.chat), &(&1.from_name == "Lily"))

    assert Kumbukumbu.from_sibling?(to_her)

    # Lily's copy: her record of what she sent, linked to Iris, waking nothing.
    assert [%{to_name: "Iris"} = her_copy] =
             Enum.filter(Kumbukumbu.letters(lily.id), &(&1.text == "Shall we cook Sunday?"))

    assert Kumbukumbu.sent_to_sibling?(her_copy)
    assert %{"direction" => "from", "number" => copy_number} = to_her.link
    assert copy_number == her_copy.number
    assert sent =~ "iris##{to_her.number}"
    assert sent =~ "your copy is ##{her_copy.number}"

    Fake.clear()
    Fake.reply("Yes, Sunday.", for: iris.id)
    assert :ok = Sunna.tick(iris.id)
    {:ok, _session, woken} = Kumbukumbu.transcript({:resident, iris.id}, iris.chat)

    assert Enum.any?(
             woken,
             &(&1.role == "system" and &1.content =~ "##{to_her.number} from your housemate Lily")
           )

    # The letter is sealed, so the wake's turn is too (kumbukumbu#95): the
    # witness reads that it ran in her chat, never its words.
    {:ok, _session, his} = Kumbukumbu.transcript({:account, ctx.witness.id}, iris.chat)
    refute Enum.any?(his, &(&1.content =~ "from your housemate Lily"))
    assert Enum.any?(his, &(&1.content == Kumbukumbu.sealed_words()))

    # Iris's inbox names the other copy, qualified by Lily's name.
    assert run("letter_inbox", %{}, iris) =~ "(lily##{her_copy.number} in Lily's letters)"

    # Iris's answer to the wake is her reply (kumbukumbu#77): sent to Lily
    # for her, it threads under Lily's copy in Lily's letters, and under
    # Lily's letter in hers.
    assert [%{in_reply_to: answered} = answer] =
             Enum.filter(Kumbukumbu.inbox(lily.id, lily.chat), &(&1.text == "Yes, Sunday."))

    assert answered == her_copy.number
    assert answer.link["resident"] == "Iris"

    assert [%{in_reply_to: own} = iris_copy] =
             Enum.filter(
               Kumbukumbu.letters(iris.id),
               &(&1.text == "Yes, Sunday." and &1.to_name == "Lily")
             )

    assert own == to_her.number

    # And back again, so it threads both ways: Lily's answer to Iris's
    # letter sits, in Iris's letters, under Iris's own copy of it.
    assert run("letter_send", %{to: "Iris", text: "Good.", in_reply_to: answer.number}, lily) =~
             "to Iris's Oneiroi chat"

    iris_copy_number = iris_copy.number

    assert [%{in_reply_to: ^iris_copy_number}] =
             Enum.filter(Kumbukumbu.inbox(iris.id, iris.chat), &(&1.text == "Good."))

    # A number that isn't a letter from that sibling is refused, in words.
    assert run("letter_send", %{to: "Lily", text: "Hm.", in_reply_to: to_iris}, iris) =~
             "did not come from the resident you are writing to"

    assert run("letter_send", %{to: "Lily", text: "Hm.", keepsake: "notes.md"}, iris) =~
             "Not done:"

    # Her own conversations come first, and a name nobody answers to is refused.
    assert run("letter_send", %{to: "Nobody", text: "Hello"}, lily) =~ "Not done:"

    # The witness writes as the witness, never as a sibling.
    refute Kumbukumbu.from_sibling?(%{by_kind: "witness", from_session: nil, link: nil})
  end

  # Lily's letters #1329 and #1346: a long thread pages, and its footer
  # spells the whole next call, path, the commit and from together
  # (brain#135).
  test "a long thread pages by path and from, as its footer says", ctx do
    %{household: household, lily: lily} = ctx
    _ = run("household_list", %{}, lily)

    long =
      in_turn(household, lily, fn ->
        run(
          "household_post",
          %{title: "A long one", content: String.duplicate("A line of the long one.\n", 800)},
          lily
        )
      end)
      |> String.trim_leading("Posted ")
      |> String.trim_trailing(".")

    first = run("household_read", %{path: long}, lily)

    [_, at, next] =
      Regex.run(
        ~r/The next page: household with action: \"read\", path: "#{Regex.escape(long)}", at: "([0-9a-f]+)", from: (\d+)\.\)\z/,
        first
      )

    second =
      run("household_read", %{path: long, at: at, from: String.to_integer(next)}, lily)

    assert second =~ "[household read · path: #{long} · at: #{at} · from: #{next} · next_from: "
  end

  test "a ballot's bundle is fixed once it opens: every change is refused, and the amendment is exactly the bundle voted on",
       ctx do
    %{household: household, andrew: andrew, lily: lily, iris: iris} = ctx

    bundle = [
      %{"rule" => "Quiet after ten in the shared rooms."},
      %{"setting" => "quiet_hours", "value" => "22:00-07:00"}
    ]

    assert {:ok, %{path: thread, ballot: %{ballot: 1, closes_at: closes_at}}} =
             in_turn(household, lily, fn ->
               Seshat.household_post(lily.actor, %{
                 "title" => "Quiet hours",
                 "content" => "A rule and a setting, together.",
                 "ballot" => %{"bundle" => bundle, "term_days" => 3, "note" => "the evenings"}
               })
             end)

    assert closes_at == DateTime.add(Clock.now(), 3 * 86_400, :second)

    # The close is a job scheduled for the instant the term ends.
    assert_enqueued(
      worker: HouseholdBallotWorker,
      args: %{"household_id" => household, "ballot" => 1},
      scheduled_at: closes_at
    )

    # The trunk states the bundle as it was fixed.
    {:ok, %{content: trunk_text}} = Seshat.household_read(iris.actor, thread)
    assert trunk_text =~ "1. Rule: Quiet after ten in the shared rooms."
    assert trunk_text =~ "2. Setting: quiet_hours = 22:00-07:00"

    # Changing, adding to or removing from the bundle while it runs is
    # refused, by every way there is to try:
    # opening the thread's ballot again with another bundle (an addition,
    # a removal, a change) ...
    for changed <- [
          bundle ++ [%{"rule" => "No drums."}],
          [hd(bundle)],
          [%{"rule" => "Quiet after nine."}, List.last(bundle)]
        ] do
      assert {:error, %Gaia.Error{kind: :gaia_ballot_fixed}} =
               Gaia.open_household_ballot(household, thread, changed, 3, "amend it", iris.actor)
    end

    # ... writing over its trunk ...
    assert {:error, %Seshat.Error{kind: :seshat_household_invalid}} =
             Seshat.household_post(iris.actor, %{
               "kind" => "design",
               "path" => thread <> "/trunk.md",
               "content" => "1. Rule: No drums."
             })

    # ... and a reply proposing more, which is words beside the bundle.
    assert {:ok, %{vote: "yes"}} =
             Seshat.household_reply(iris.actor, thread, %{
               "vote" => "yes",
               "content" => "Yes; and let's add no drums after nine."
             })

    # Every member votes once, the witness as a resident does.
    assert {:ok, %{vote: "yes"}} = Seshat.household_reply(lily.actor, thread, %{"vote" => "yes"})
    assert {:ok, %{vote: "no"}} = Seshat.household_reply(andrew, thread, %{"vote" => "no"})

    assert {:error, %Gaia.Error{kind: :gaia_ballot_voted}} =
             Seshat.household_reply(lily.actor, thread, %{"vote" => "no"})

    # Before the term ends it cannot close.
    assert {:error, %Gaia.Error{kind: :gaia_ballot_open}} =
             Seshat.close_household_ballot(household, 1, @job)

    Clock.Fake.advance(3 * 86_400)

    assert {:error, %Gaia.Error{kind: :gaia_ballot_closed}} =
             Seshat.household_reply(iris.actor, thread, %{"vote" => "no"})

    # The scheduled job closes it: two of three members, carried whole.
    assert :ok = perform_job(HouseholdBallotWorker, %{"household_id" => household, "ballot" => 1})

    contract = Gaia.household_contract(household)

    assert %{version: 2, ballot: 1, rules: ["Quiet after ten in the shared rooms."]} =
             contract.in_force

    assert contract.in_force.settings == %{"quiet_hours" => "22:00-07:00"}
    # Exactly the bundle voted on: nothing the reply proposed came in.
    assert contract.in_force.bundle == bundle
    assert [%{bundle: ^bundle, passed: true, yes: 2, no: 1, members: 3}] = contract.ballots
    refute Enum.any?(contract.in_force.rules, &(&1 =~ "drums"))

    md = File.read!(Path.join(SimaQian.Household.dir(household), "CONTRACT.md"))
    assert md =~ "version 2"
    assert md =~ "1. Quiet after ten in the shared rooms."
    assert md =~ "quiet_hours: 22:00-07:00"

    {:ok, %{content: closed_text}} = Seshat.household_read(andrew, thread)
    assert closed_text =~ "Ballot #1 closed. Carried: 2 yes and 1 no of 3 members"
  end

  test "a ballot's term is its proposer's: two ballots opened together close each on its own term",
       ctx do
    %{household: household, lily: lily, iris: iris} = ctx

    {:ok, %{path: short, ballot: %{ballot: 1, closes_at: short_end}}} =
      in_turn(household, lily, fn ->
        Seshat.household_post(lily.actor, %{
          "title" => "Shoes off",
          "content" => "One rule.",
          "ballot" => %{
            "bundle" => [%{"rule" => "Shoes off inside."}],
            "term_days" => 1,
            "note" => "floors"
          }
        })
      end)

    {:ok, %{path: long, ballot: %{ballot: 2, closes_at: long_end}}} =
      in_turn(household, iris, fn ->
        Seshat.household_post(iris.actor, %{
          "title" => "A cat",
          "content" => "One setting.",
          "ballot" => %{
            "bundle" => [%{"setting" => "cat", "value" => true}],
            "term_days" => 5,
            "note" => "company"
          }
        })
      end)

    # Each posted in her own turn, a second apart.
    now = Clock.now()
    assert short_end == DateTime.add(now, 86_400 - 1, :second)
    assert long_end == DateTime.add(now, 5 * 86_400, :second)

    # Two of three: a majority, not every member, so it waits for its
    # term (a unanimous ballot would close at once, gaia#54).
    for voter <- [lily.actor, iris.actor],
        do: assert({:ok, _} = Seshat.household_reply(voter, short, %{"vote" => "yes"}))

    assert {:ok, _} = Seshat.household_reply(iris.actor, long, %{"vote" => "yes"})

    # A day on: the first closes on its term; the second's still runs.
    Clock.Fake.advance(86_400)
    assert {:ok, %{passed: true, version: 2}} = Seshat.close_household_ballot(household, 1, @job)

    assert {:error, %Gaia.Error{kind: :gaia_ballot_open}} =
             Seshat.close_household_ballot(household, 2, @job)

    assert {:ok, _} = Seshat.household_reply(lily.actor, long, %{"vote" => "no"})

    # Closing twice is no second outcome.
    assert {:ok, :closed} = Seshat.close_household_ballot(household, 1, @job)

    # Five days from the opening: the second closes on its own term, one
    # yes of three, and fails whole: no new version.
    Clock.Fake.advance(4 * 86_400 - 1)

    assert {:error, %Gaia.Error{kind: :gaia_ballot_open}} =
             Seshat.close_household_ballot(household, 2, @job)

    Clock.Fake.advance(1)

    assert {:ok, %{passed: false, yes: 1, no: 1, members: 3, version: nil}} =
             Seshat.close_household_ballot(household, 2, @job)

    contract = Gaia.household_contract(household)
    assert %{version: 2, rules: ["Shoes off inside."], settings: %{}} = contract.in_force
    assert [%{number: 2, passed: false}, %{number: 1, passed: true}] = contract.ballots

    # No platform term: the proposer must set one.
    assert {:error, %Gaia.Error{kind: :gaia_ballot_invalid}} =
             in_turn(household, lily, fn ->
               Seshat.household_post(lily.actor, %{
                 "title" => "No term",
                 "content" => "x",
                 "ballot" => %{"bundle" => [%{"rule" => "r"}], "note" => "n"}
               })
             end)
  end

  test "the household's repository travels with a resident's backup, titled by its membership",
       ctx do
    %{lily: lily, iris: iris} = ctx

    {:ok, %{path: thread}} =
      in_turn(ctx.household, iris, fn ->
        Seshat.household_post(iris.actor, %{"title" => "Hello", "content" => "From Iris."})
      end)

    bare = Path.join(System.tmp_dir!(), "oneiroi-bare-#{System.unique_integer([:positive])}")
    :ok = Git.init_bare(bare)
    on_exit(fn -> File.rm_rf!(bare) end)
    :ok = SimaQian.set_remote(lily.id, bare, nil, ctx.andrew)
    Clock.Fake.advance(120)

    assert {:ok, %{commits: commits}} = SimaQian.backup(lily.id, ctx.andrew)
    assert Enum.any?(commits, &match?({"household", _}, &1))

    working = SimaQian.Backup.dir(lily.id)
    assert File.read!(Path.join([working, "household", thread, "trunk.md"])) =~ "From Iris."
    members = File.read!(Path.join(working, "household/MEMBERS.md"))
    assert members =~ "# The household of Lily, Iris"
    assert members =~ "- Iris, a resident"
    refute members =~ "@"
  end
end
