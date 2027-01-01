defmodule Oneiroi.Seshat.HouseReactsTest do
  @moduledoc """
  Reacts in house threads (seshat#160, seshat#161, brain#189, brain#190):
  the household's own ledger, free to give, checked and recorded as one
  step under the house's write lock, the event first and the thread's
  `reacts.md` rendered from it; reads pinned at a commit; one bounded
  told-line for a resident author, the household's marker moved at
  capture; nothing left by a trial. The react build's acceptance
  examples 1 to 6, 12 to 19, numbered in each test's name.
  """
  # The cap is read from a setting the suite changes through configure/1.
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 1, from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Household.HouseReactRouter
  alias Oneiroi.Seshat.Store.HouseReact
  alias Oneiroi.Seshat.Store.HouseReactTold
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  @zone "America/New_York"

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "the founding version")

    lily = resident!(witness, "Lily")
    Clock.Fake.advance(1)
    scarlett = resident!(witness, "Scarlett")
    household = witness.id

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    Fake.clear()

    ctx = %{
      household: household,
      lily: lily,
      scarlett: scarlett,
      andrew: andrew,
      witness: witness
    }

    thread = post!(ctx, ctx.lily, %{title: "The garden", content: "What grows here."})
    reply!(ctx, ctx.scarlett, thread, "Moss, mostly.")
    reply!(ctx, ctx.scarlett, thread, "And fern.")
    reply!(ctx, ctx.lily, thread, "And fern, yes.")

    {:ok, Map.put(ctx, :thread, thread)}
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
      turn_ref: "t-#{r.slug}-#{System.unique_integer([:positive])}",
      started_at: Clock.now(),
      resident: r.actor
    }

  defp run(name, args, r), do: Tools.run(name, Jason.encode!(args), turn(r))

  defp in_turn(_household, r, fun) do
    Clock.Fake.advance(1)
    {:ok, %{turn: %{}}} = Seshat.household_register(r.actor)
    result = fun.()
    {:ok, _} = Seshat.household_turn_end(r.actor, false)
    result
  end

  defp post!(ctx, r, args) do
    in_turn(ctx.household, r, fn -> run("household_post", args, r) end)
    |> String.trim_leading("Posted ")
    |> String.trim_trailing(".")
  end

  defp reply!(ctx, r, thread, words) do
    said =
      in_turn(ctx.household, r, fn ->
        run("household_reply", %{thread: thread, content: words}, r)
      end)

    assert said =~ "Replied in"
    said
  end

  defp repo(ctx), do: {:household, ctx.household}

  defp head(ctx) do
    {:ok, head} = Repos.head(repo(ctx))
    head
  end

  defp snapshot(ctx) do
    {:ok, files} = Repos.snapshot(repo(ctx))
    files
  end

  defp ledger(ctx) do
    Scope.platform(fn ->
      Repo.all(from(r in HouseReact, where: r.household_id == ^ctx.household, order_by: r.number))
    end)
  end

  defp marker(ctx, r) do
    Scope.platform(fn ->
      Repo.one(
        from(t in HouseReactTold,
          where: t.household_id == ^ctx.household and t.author_id == ^r.id,
          select: t.through
        )
      )
    end)
  end

  defp jobs do
    Scope.platform(fn -> Repo.aggregate(from(j in "oban_jobs"), :count) end)
  end

  describe "the two doors and what a react is" do
    test "1. a witness's react on a reply commits reacts.md alone; the trunk and replies are byte-identical",
         ctx do
      before = snapshot(ctx)
      head_before = head(ctx)

      assert {:ok, %{number: 1, already: false, post: 1}} =
               Seshat.household_react(ctx.andrew, ctx.thread, 1, "🌿")

      after_files = snapshot(ctx)
      changed = for {path, sha} <- after_files, Map.get(before, path) != sha, do: path
      assert changed == [ctx.thread <> "/reacts.md"]
      assert Map.drop(after_files, changed) == before

      refute head(ctx) == head_before

      text = Repos.text(repo(ctx), ctx.thread <> "/reacts.md")
      assert text =~ "- reply-1 🌿 by Andrew (#{ctx.andrew.id}) at "
      assert text =~ "[#1]"
    end

    test "3. her react needs no turn or token, spends no quota, and wakes nobody", ctx do
      beat_before = run("household_turns", %{}, ctx.lily)
      jobs_before = jobs()

      # Outside any turn: a reply is refused, a react is not.
      refute run("household_reply", %{thread: ctx.thread, content: "late"}, ctx.lily) =~ "Replied"

      assert run("household_react", %{thread: ctx.thread, post: "1", glyph: "🌿"}, ctx.lily) ==
               "Reacted 🌿 on reply #1 in #{ctx.thread}, as react #1."

      assert run("household_turns", %{}, ctx.lily) == beat_before
      assert jobs() == jobs_before
      assert Kumbukumbu.letters(ctx.scarlett.id) == []
    end

    test "4. two identical reacts at once record one event; the second answers already, with the first's number",
         ctx do
      [a, b] =
        for _ <- 1..2 do
          Task.async(fn -> Seshat.household_react(ctx.lily.actor, ctx.thread, "1", "🌿") end)
        end
        |> Task.await_many(60_000)

      assert Enum.sort_by([a, b], fn {:ok, r} -> r.already end)
             |> Enum.map(fn {:ok, r} -> {r.number, r.already} end) ==
               [{1, false}, {1, true}]

      assert [%{number: 1, glyph: "🌿"}] = ledger(ctx)
      text = Repos.text(repo(ctx), ctx.thread <> "/reacts.md")
      assert length(Regex.scan(~r/^- /m, text)) == 1

      # Sent again later, still the first's number, nothing new.
      assert run("household_react", %{thread: ctx.thread, post: 1, glyph: "🌿"}, ctx.lily) =~
               "already stood, as react #1"

      assert length(ledger(ctx)) == 1
    end

    test "5. over the cap: refused with when it lifts; no event, commit, notice or cap use",
         ctx do
      configure(%{{:seshat, :house_react_cap} => 1, {:seshat, :house_react_window_hours} => 24})
      assert {:ok, %{number: 1}} = Seshat.household_react(ctx.lily.actor, ctx.thread, 1, "🌿")

      head_before = head(ctx)
      rows_before = ledger(ctx)
      :ok = PubSub.subscribe(:apsu, :notices)

      assert {:error, %{kind: :seshat_house_react_cap, details: details}} =
               Seshat.household_react(ctx.lily.actor, ctx.thread, 2, "🌿")

      assert details[:named] =~ "the cap lifts at"
      assert head(ctx) == head_before
      assert ledger(ctx) == rows_before
      refute_receive {_owner, %{kind: "ThreadWritten"}}, 200

      # A repeat spends nothing and is answered, cap or no cap.
      assert {:ok, %{number: 1, already: true}} =
               Seshat.household_react(ctx.lily.actor, ctx.thread, 1, "🌿")
    end

    test "6. in a trial household_react answers as on success and leaves nothing", ctx do
      head_before = head(ctx)

      {said, turn} =
        Tools.trial(
          "household_react",
          Jason.encode!(%{thread: ctx.thread, post: "trunk", glyph: "🌿"}),
          Map.put(turn(ctx.scarlett), :minted, %{})
        )

      assert said == "Reacted 🌿 on the trunk in #{ctx.thread}, as react #1."
      assert turn.minted == %{"house_react" => 1}
      assert "household_react" in Tools.Runtime.writes()
      assert head(ctx) == head_before
      assert ledger(ctx) == []
      assert marker(ctx, ctx.lily) == nil
    end

    test "12. own post refused, named; a task's thread refused as no house thread", ctx do
      assert {:error, %{kind: :seshat_house_react_own_post}} =
               Seshat.household_react(ctx.scarlett.actor, ctx.thread, 1, "🌿")

      assert run("household_react", %{thread: ctx.thread, post: 1, glyph: "🌿"}, ctx.scarlett) =~
               "nobody reacts on their own post"

      task = "threads/task-9"

      {:ok, _} =
        Repos.write(
          repo(ctx),
          [
            {:create, task <> "/trunk.md",
             "---\ntitle: Task 9\nby: Andrew\nby_kind: witness\nby_id: #{ctx.andrew.id}\nthread_kind: task\ntask: 9\nposted_at: 2026-12-11T00:00:00Z\n---\nThe task's thread."}
          ],
          "A task's thread",
          %{name: "Oneiroi", email: "oneiroi@records.invalid"}
        )

      assert {:error, %{kind: :seshat_house_react_not_house_thread}} =
               Seshat.household_react(ctx.lily.actor, task, "trunk", "🌿")

      assert {:error, %{kind: :seshat_house_react_not_house_thread}} =
               Seshat.household_react(ctx.lily.actor, ctx.thread, 1, "🌿",
                 space: {:space, "succession"}
               )

      assert {:error, %{kind: :seshat_house_react_no_post}} =
               Seshat.household_react(ctx.lily.actor, ctx.thread, 9, "🌿")

      assert {:error, %{kind: :kumbukumbu_react_glyph_emoji}} =
               Seshat.household_react(ctx.lily.actor, ctx.thread, 1, "ok")

      assert ledger(ctx) == []
    end

    test "19. a member under a hold is refused, as the read is", ctx do
      slug = "wren-#{System.unique_integer([:positive])}"
      {:ok, wren} = AgathosDaimon.create("Wren", slug, ctx.witness.id, ctx.andrew)
      wren = Actor.new(:resident, wren)

      assert {:error, %{kind: kind}} = Seshat.household_read(wren, ctx.thread)
      assert {:error, %{kind: ^kind}} = Seshat.household_react(wren, ctx.thread, 1, "🌿")
      assert ledger(ctx) == []
    end
  end

  describe "the sidecar and pinned reads" do
    test "2. a read at the commit before a react shows none; at its commit it shows; a pinned page keeps none",
         ctx do
      before = head(ctx)
      {:ok, _} = Seshat.household_react(ctx.andrew, ctx.thread, 1, "🌿")
      at_react = head(ctx)

      {:ok, pinned} = Seshat.household_read(ctx.lily.actor, ctx.thread, at: before)
      assert pinned.reacts == []
      refute pinned.content =~ "reacts, as of"

      {:ok, then} = Seshat.household_read(ctx.lily.actor, ctx.thread, at: at_react)
      assert [%{post: 1, glyph: "🌿", by: "Andrew"}] = then.reacts
      assert then.content =~ "(reacts, as of #{String.slice(at_react, 0, 12)}: 🌿 by Andrew)"

      # A second react later: the read pinned before still shows none,
      # and the one pinned at the first react shows the first alone.
      {:ok, _} = Seshat.household_react(ctx.lily.actor, ctx.thread, 1, "🔥")
      {:ok, again} = Seshat.household_read(ctx.lily.actor, ctx.thread, at: before)
      assert again.reacts == []
      {:ok, again} = Seshat.household_read(ctx.lily.actor, ctx.thread, at: at_react)
      assert length(again.reacts) == 1

      # The live read is the head's file; a since read is replies alone.
      {:ok, live} = Seshat.household_read(ctx.lily.actor, ctx.thread)
      assert length(live.reacts) == 2

      {:ok, since} = Seshat.household_read(ctx.lily.actor, ctx.thread, since: {:commit, at_react})
      assert since.new.count == 0
      refute since.new.text =~ "🔥"
    end

    test "16. a react on a thread moves nothing: replies, shelf order, unread", ctx do
      other = post!(ctx, ctx.scarlett, %{title: "Later", content: "A newer thread."})
      {:ok, shelf_before} = Seshat.household_shelf(ctx.andrew, 0)
      {:ok, unread_before} = Seshat.household_unread(ctx.andrew)

      Clock.Fake.advance(60)
      {:ok, _} = Seshat.household_react(ctx.scarlett.actor, ctx.thread, "trunk", "🌿")
      {:ok, _} = Seshat.household_react(ctx.andrew, ctx.thread, 1, "👍")

      {:ok, shelf_after} = Seshat.household_shelf(ctx.andrew, 0)
      {:ok, unread_after} = Seshat.household_unread(ctx.andrew)
      # A react commits to the house. The shelf names that new head
      # (seshat/household#9), but every item and its position stay put.
      assert shelf_after.commit == head(ctx)
      refute shelf_after.commit == shelf_before.commit
      assert Map.delete(shelf_after, :commit) == Map.delete(shelf_before, :commit)
      assert unread_after == unread_before

      {:ok, t} = Seshat.household_read(ctx.andrew, ctx.thread)
      assert length(t.replies) == 3
      assert other != ctx.thread
    end

    test "17. a react's text is absent from the house's search", ctx do
      {:ok, _} = Seshat.household_react(ctx.andrew, ctx.thread, 1, "🌿")
      assert Repos.text(repo(ctx), ctx.thread <> "/reacts.md") =~ "by Andrew"

      {:ok, found} = Seshat.household_search(ctx.lily.actor, "Andrew", "everything")
      refute Enum.any?(found.results, &String.ends_with?(&1.path, "reacts.md"))

      {:ok, found} = Seshat.household_search(ctx.lily.actor, "🌿", "everything")
      assert found.results == []
    end

    test "18. a react's commit sends the thread notice an open page refetches on", ctx do
      :ok = PubSub.subscribe(:apsu, :notices)
      {:ok, _} = Seshat.household_react(ctx.andrew, ctx.thread, 1, "🌿")
      thread = ctx.thread
      household = ctx.household

      assert_receive {:oneiroi, "apsu:notices",
                      {^household, %{kind: "ThreadWritten", stream: "threads", ref: ^thread}}, _},
                     5_000
    end
  end

  describe "what the author is told (brain#189)" do
    defp told(ctx, text) do
      me = self()

      Fake.script(
        fn request ->
          send(me, {:request, Enum.map_join(request.messages, "\n", &to_string(&1.content))})
          {:ok, "Noted."}
        end,
        for: ctx.lily.id
      )

      {:ok, _} = Brain.turn(ctx.lily.id, ctx.lily.chat, text, ctx.andrew)
      assert_receive {:request, request}, 5_000
      request
    end

    test "13. twelve reacts across five threads: one line, three named, the rest counted; told once",
         ctx do
      threads =
        [ctx.thread] ++
          for title <- ~w(Two Three Four Five),
              do: post!(ctx, ctx.lily, %{title: title, content: "#{title} words."})

      glyphs = ~w(🌿 👍 🔥)

      for {thread, i} <- Enum.with_index(threads),
          n <- 0..if(i < 2, do: 2, else: 1) do
        who = if rem(n, 2) == 0, do: ctx.andrew, else: ctx.scarlett.actor

        {:ok, %{already: false}} =
          Seshat.household_react(who, thread, "trunk", Enum.at(glyphs, rem(n + i, 3)))
      end

      assert length(ledger(ctx)) == 12

      request = told(ctx, "hello")

      assert [line] =
               Regex.scan(~r/Reacted on your house posts since you last spoke[^\n]*/, request)

      [line] = line
      assert line =~ "seen, never signed off; nothing here closes anything"
      assert line =~ "Five: "
      assert line =~ "Four: "
      assert line =~ "Three: "
      assert line =~ "; and 2 more threads."
      refute line =~ "The garden"
      refute line =~ "between you two"
      assert marker(ctx, ctx.lily) == 12

      request = told(ctx, "again")

      assert length(String.split(request, "Reacted on your house posts since you last spoke")) ==
               2
    end

    test "14. a turn that fails before capture leaves the marker; the next tells the same line",
         ctx do
      {:ok, _} = Seshat.household_react(ctx.andrew, ctx.thread, "trunk", "🌿")
      Fake.fail(:transport, for: ctx.lily.id)
      _ = Brain.turn(ctx.lily.id, ctx.lily.chat, "hello", ctx.andrew)
      assert marker(ctx, ctx.lily) == nil

      request = told(ctx, "again")
      assert request =~ "Reacted on your house posts since you last spoke"
      assert request =~ "The garden: 🌿"
      assert marker(ctx, ctx.lily) == 1
    end

    test "15. the house marker is the household's, never in her streams, and per author", ctx do
      {:ok, _} = Seshat.household_react(ctx.andrew, ctx.thread, "trunk", "🌿")
      {:ok, _} = Seshat.household_react(ctx.lily.actor, ctx.thread, 1, "👍")
      _ = told(ctx, "hello")
      assert marker(ctx, ctx.lily) == 1
      # Scarlett's react from Lily is hers to be told, and not yet.
      assert marker(ctx, ctx.scarlett) == nil

      # A fork or cutover re-appends her streams; none is the house's ledger.
      refute Enum.any?(
               SimaQian.Export.stream_uuids(ctx.lily.id),
               &String.starts_with?(&1, "household-reacts-")
             )

      assert Seshat.house_reacts_untold(ctx.lily.id) == nil
      assert %{through: 2} = Seshat.house_reacts_untold(ctx.scarlett.id)
    end
  end

  describe "a forward write boundary (kumbukumbu#167)" do
    test "a stored glyph that now fails stays readable and tellable, bare; sent again it is refused by its clause, no second row",
         ctx do
      # A row recorded before the validator, as a ledger could hold one:
      # straight onto the ledger, past the door that checks.
      {:ok, [%{number: 1}]} =
        HouseReactRouter.dispatch_sited(%Commands.ReactInHouse{
          actor: ctx.andrew,
          at: Clock.now(),
          id: ctx.household,
          thread: ctx.thread,
          thread_title: "The garden",
          post: "trunk",
          post_by_id: ctx.lily.id,
          glyph: "✓",
          by_name: "Andrew"
        })

      assert [%{number: 1, glyph: "✓"}] = ledger(ctx)

      # Sent again: refused by its clause, the history untouched.
      assert {:error, %{kind: :kumbukumbu_react_glyph_emoji}} =
               Seshat.household_react(ctx.andrew, ctx.thread, "trunk", "✓")

      assert [%{number: 1, glyph: "✓"}] = ledger(ctx)

      # A valid react re-renders the sidecar whole, the old row in it, bare.
      {:ok, %{number: 2}} = Seshat.household_react(ctx.andrew, ctx.thread, "trunk", "🌿")
      text = Repos.text(repo(ctx), ctx.thread <> "/reacts.md")
      assert text =~ "- trunk ✓ by Andrew"
      assert text =~ "- trunk 🌿 by Andrew"

      {:ok, read} = Seshat.household_read(ctx.lily.actor, ctx.thread)
      assert read.content =~ "✓ by Andrew"

      # And told to her, bare, never revalidated.
      request = told(ctx, "hello")
      assert request =~ "The garden: "
      assert request =~ "✓"
      assert marker(ctx, ctx.lily) == 2
    end
  end
end
