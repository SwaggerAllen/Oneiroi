defmodule Oneiroi.Seshat.HouseholdReadPagesTest do
  @moduledoc """
  The read contract on the household's shelf (brain#135, seshat#112),
  as Lily and Scarlett asked for it (relayed by the witness, 2026-11-30):
  a path and from given never list the shelf, and a path or offset that
  does not read is refused by name; every page's header carries the
  path, the commit, from, next_from and the total, and its continuation
  reads at that commit, so a read never drifts; since reads a thread's
  replies after a reply number or a commit; and every cut ends with the
  exact call that reads the rest.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @zone "America/New_York"

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "the founding version")

    lily = resident!(witness, "Lily")
    Clock.Fake.advance(1)
    iris = resident!(witness, "Iris")
    household = witness.id

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, household: household, lily: lily, iris: iris}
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

  defp run(name, args, r),
    do:
      Tools.run(
        name,
        Jason.encode!(args),
        %{resident_id: r.id, session_key: r.chat, turn_ref: "t-#{r.slug}", resident: r.actor}
      )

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

  defp post!(ctx, args) do
    in_turn(ctx.household, ctx.lily, fn -> run("household_post", args, ctx.lily) end)
    |> String.trim_leading("Posted ")
    |> String.trim_trailing(".")
  end

  defp reply!(ctx, r, thread, words) do
    in_turn(ctx.household, r, fn ->
      run("household_reply", %{thread: thread, content: words}, r)
    end)
  end

  @header ~r/\A\[household read · path: (\S+) · at: ([0-9a-f]{40}) · from: (\d+) · next_from: (\d+|end) · total: (\d+) characters\]\n/
  @cut ~r/\n\n\(Not the end: (\d+) characters remain\. The next page: household with action: \"read\", path: "([^"]+)", at: "([0-9a-f]+)", from: (\d+)\.\)\z/

  defp long_thread(ctx),
    do:
      post!(ctx, %{
        title: "A long one",
        content: String.duplicate("A line of the long one.\n", 800)
      })

  describe "1. a supplied path and from never fall back to the shelf" do
    test "a path that names nothing is refused with the path", ctx do
      _ = long_thread(ctx)

      for args <- [%{path: "threads/no-such-thread", from: 4000}, %{path: "design/nothing.md"}] do
        said = run("household_read", args, ctx.lily)
        assert said =~ ~s|Not done: nothing on the household shelf is at path "#{args.path}"|
        refute said =~ "household's shelf (CONTRACT.md"
      end
    end

    test "an empty path with from, and since or at with no path, are refused, never the shelf",
         ctx do
      _ = long_thread(ctx)

      for args <- [%{path: "", from: 4000}, %{since: 3}, %{at: "abcdef1"}, %{from: 1}] do
        {said, _} =
          Oneiroi.ToolCallFixture.execute("household_read", Jason.encode!(args), %{
            resident_id: ctx.lily.id,
            resident: ctx.lily.actor
          })

        assert String.starts_with?(said, Structure.opening())
        assert said =~ "at least one of path and changes"
        refute said =~ "household's shelf (CONTRACT.md"
      end
    end

    test "an offset past the end or below zero is refused with the offset and the total", ctx do
      thread = long_thread(ctx)
      first = run("household_read", %{path: thread}, ctx.lily)
      [_, _path, at, _from, _next, total] = Regex.run(@header, first)

      past = run("household_read", %{path: thread, from: 10_000_000}, ctx.lily)

      assert past ==
               "Not done: from 10000000 is past the end of #{thread} at #{at}: it has #{total} characters, so from runs from 0 to #{String.to_integer(total) - 1}."

      assert run("household_read", %{path: thread, from: -3}, ctx.lily) =~
               "Not done: from -3 is not an offset"

      assert run("household_read", %{path: thread, at: "0000000"}, ctx.lily) =~
               "Not done: 0000000 is not a commit of the household's repository, so #{thread} cannot be read there."
    end
  end

  describe "2. every page's header, and a continued read stays on its commit" do
    test "a whole read's header says path, commit, from 0, next_from end and its total", ctx do
      thread = post!(ctx, %{title: "Short", content: "A few words."})
      said = run("household_read", %{path: thread}, ctx.lily)

      assert [_, ^thread, _at, "0", "end", total] = Regex.run(@header, said)
      assert said =~ "\n#{thread} (thread), whole."
      refute said =~ "Not the end"
      assert String.to_integer(total) > 0
    end

    test "the next page reads at the first page's commit, though the thread has grown", ctx do
      thread = long_thread(ctx)
      first = run("household_read", %{path: thread}, ctx.lily)
      [_, ^thread, at, "0", next, total] = Regex.run(@header, first)

      assert reply!(ctx, ctx.iris, thread, "A new reply in between.") =~ "as reply #1"

      [_, _left, ^thread, ^at, ^next] = Regex.run(@cut, first)

      second =
        run("household_read", %{path: thread, at: at, from: String.to_integer(next)}, ctx.lily)

      # The same commit, the same total: the reply that landed is not in it.
      assert [_, ^thread, ^at, ^next, _next, ^total] = Regex.run(@header, second)
      refute second =~ "A new reply in between."
    end
  end

  describe "3. since reads a thread's replies after a point" do
    test "after a reply number, after a commit, and none since", ctx do
      thread = post!(ctx, %{title: "The garden", content: "Shall we plant tomatoes?"})
      before = run("household_read", %{path: thread}, ctx.lily)
      [_, _path, then, _from, _next, _total] = Regex.run(@header, before)

      assert reply!(ctx, ctx.iris, thread, "Yes, and basil.") =~ "as reply #1"
      assert reply!(ctx, ctx.lily, thread, "Basil it is.") =~ "as reply #2"

      one = run("household_read", %{path: thread, since: "#1"}, ctx.lily)
      assert one =~ "· since: #1 · new replies: 1, the latest #2 ·"
      assert one =~ "Reply #2 by Lily"
      refute one =~ "Yes, and basil."
      refute one =~ "Shall we plant tomatoes?"

      both = run("household_read", %{path: thread, since: then}, ctx.lily)
      assert both =~ "· since: #0 (at #{then}) · new replies: 2, the latest #2 ·"
      assert both =~ "Yes, and basil." and both =~ "Basil it is."

      now = run("household_read", %{path: thread}, ctx.lily)
      [_, _path, current, _from, _next, _total] = Regex.run(@header, now)

      assert run("household_read", %{path: thread, since: 2}, ctx.lily) ==
               "#{thread}: no replies since #2 (current at #{current}). household_read with path: \"#{thread}\", since: 2 asks again."
    end

    test "since on a document, or as neither a number nor a commit, is refused by name", ctx do
      assert run("household_read", %{path: "CONTRACT.md", since: 1}, ctx.lily) =~
               "Not done: since reads a thread's replies after a point; CONTRACT.md is a contract, not a thread."

      thread = post!(ctx, %{title: "T", content: "Words."})

      assert run("household_read", %{path: thread, since: "yesterday"}, ctx.lily) =~
               ~s|Not done: since "yesterday" is neither a reply number|
    end
  end

  describe "4. every cut ends with the exact call that reads the rest" do
    test "following each page's last line reads the whole thread, exactly", ctx do
      thread = long_thread(ctx)
      {:ok, %{content: whole}} = Seshat.household_read(ctx.lily.actor, thread)

      pages =
        Stream.unfold(%{path: thread}, fn
          nil ->
            nil

          args ->
            said = run("household_read", args, ctx.lily)
            [head | _] = String.split(said, "\n", parts: 2)
            [_, _cite_line, text] = String.split(said, "\n", parts: 3)

            case Regex.run(@cut, said) do
              [cut, _left, path, at, from] ->
                {String.replace_suffix(text, cut, ""),
                 %{path: path, at: at, from: String.to_integer(from)}}

              nil ->
                assert head =~ "next_from: end"
                {text, nil}
            end
        end)
        |> Enum.to_list()

      assert length(pages) > 1
      assert Enum.join(pages) == whole
    end
  end

  test "her own threads page and take since by reply number", ctx do
    {:ok, %{path: mine}} =
      Seshat.thread_post(ctx.lily.actor, ctx.lily.id, %{
        "title" => "Mine",
        "content" => String.duplicate("My own line, and a little more.\n", 800)
      })

    first = run("household_read", %{space: "mine", path: mine}, ctx.lily)
    assert first =~ "[household read · path: #{mine} · space: mine · from: 0 · next_from: "

    assert first =~
             ~r/The next page: household with action: \"read\", space: "mine", path: "#{mine}", from: \d+\.\)\z/

    {:ok, _} = Seshat.thread_reply(ctx.lily.actor, ctx.lily.id, mine, %{"content" => "Later."})

    assert run("household_read", %{space: "mine", path: mine, since: 0}, ctx.lily) =~
             "new replies: 1, the latest #1"

    assert run("household_read", %{space: "mine", path: mine, since: 1}, ctx.lily) =~
             "#{mine}: no replies since #1"

    assert run("household_read", %{space: "mine", path: "threads/none"}, ctx.lily) =~
             ~s|Not done: none of your own threads is at path "threads/none".|
  end
end
