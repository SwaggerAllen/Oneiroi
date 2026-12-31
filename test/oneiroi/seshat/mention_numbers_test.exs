defmodule Oneiroi.Seshat.MentionNumbersTest do
  @moduledoc """
  Reading a post's mentions never fails once the post is saved
  (seshat/turns#4): only the digits 0 to 9 make an `@T` number, a number
  no task could have is no such task, and `@T<n>-` with nothing usable
  after the hyphen names nobody, never the bare `@T<n>`. Through the
  house's own post and reply, the paths the composer writes by; screen:
  next-house's mention example 31. The in-memory provider; no network.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Work.TaskTurnWorker

  # ARABIC-INDIC DIGIT THREE, a digit of another script.
  @three <<0x0663::utf8>>

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, _chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, m: "resident:#{id}"}
    end

    lily = resident.("Lily")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    h = Gaia.household_of(andrew)
    :ok = Oneiroi.Sunna.queue_open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "done",
          layers: [[%{type: "draft", assignee: lily.m}]]
        },
        andrew
      )

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(lily.id))
    end)

    {:ok, andrew: andrew, lily: lily, n: n}
  end

  defp threads(ctx) do
    {:ok, shelf} = Seshat.household_shelf(ctx.andrew, 0)
    shelf.threads
  end

  defp new_thread(ctx, words) do
    before = length(threads(ctx))
    {:ok, posted} = Seshat.household_post(ctx.andrew, %{"title" => "Numbers", "content" => words})
    assert length(threads(ctx)) == before + 1
    posted
  end

  defp turns, do: all_enqueued(worker: TaskTurnWorker)

  describe "an @T number (seshat/turns#4)" do
    test "(31) a digit of another script is no number: the post lands once, plain text", ctx do
      for words <- ["see @T#{@three} now", "see @T#{ctx.n}#{@three} now", "@T#{@three}"] do
        posted = new_thread(ctx, words)
        assert Map.get(posted, :note) == nil, words
      end

      assert turns() == []
    end

    test "(31) a number no task could have: the post lands once, and there is no such task",
         ctx do
      big = "99999999999999999999"
      posted = new_thread(ctx, "and @T#{big}?")
      assert posted.note =~ "There is no task ##{big}"
      assert turns() == []
    end

    test "a number too large for a task, in a reply too, answers as no such task", ctx do
      %{path: thread} = new_thread(ctx, "first")

      {:ok, reply} =
        Seshat.household_reply(ctx.andrew, thread, %{"content" => "@T2147483648-#{ctx.lily.slug}"})

      assert reply.note =~ "There is no task #2147483648"
      assert turns() == []
    end
  end

  describe "@T<n>- with nothing usable after the hyphen" do
    test "names nobody and never the bare @T<n>: the post lands once, the writer told", ctx do
      for words <- ["@T#{ctx.n}-", "@T#{ctx.n}- ok", "@T#{ctx.n}-!", "(@T#{ctx.n}-)"] do
        posted = new_thread(ctx, words)
        assert posted.note =~ "@T#{ctx.n}-", words
        assert posted.note =~ "woke nobody", words
      end

      assert turns() == []
    end
  end
end
