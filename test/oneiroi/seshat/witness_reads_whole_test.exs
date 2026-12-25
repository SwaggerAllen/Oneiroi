defmodule Oneiroi.Seshat.WitnessReadsWholeTest do
  @moduledoc """
  seshat#170: reading a house is all or nothing. A witness reads a thread
  and a document none of his residents or he wrote exactly as a resident
  does: a path read, a pinned read, a read since a point, and the
  thread's reacts; he reacts on it as before. Reading alone: in a house
  whose ballot bars witnesses from posting (seshat#69), he still reads
  it whole and is still refused a post. The local repositories; no
  network.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.SimaQian

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @thread "threads/2026-12-01-heron"
  @doc_path "design/heron.md"

  # A house with its founding bundle, Lily his resident, and a thread and
  # a document by someone none of them is: no poster he witnesses.
  defp house!(bundle) do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", bundle)

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, lily} = AgathosDaimon.create("Lily", slug, account.id, andrew)
    Fixtures.agreed!(lily, account.id)
    h = Gaia.household_of(andrew)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(account.id)) end)
    w = Workspace.house(h, [], nil, %{})
    stranger = Ecto.UUID.generate()
    at = Words.iso(Clock.now())

    page = fn title, body ->
      "---\ntitle: #{title}\nby: Wren\nby_id: #{stranger}\nposted_at: #{at}\n---\n\n#{body}\n"
    end

    {:ok, _} =
      Files.locked(
        w,
        &Files.commit(
          &1,
          [
            {:create, @thread <> "/trunk.md", page.("Heron", "Heron at the weir.")},
            {:create, @doc_path, page.("The heron", "A heron, standing.")}
          ],
          "a stranger's",
          @platform
        )
      )

    %{andrew: andrew, lily: Actor.new(:resident, lily)}
  end

  describe "a witness reads what none of his wrote (seshat#170)" do
    setup do: house!([])

    test "a path read, a document, a pinned read and a read since a point", ctx do
      assert {:ok, %{kind: "thread", trunk: %{body: body}, commit: first}} =
               Seshat.household_read(ctx.andrew, @thread)

      assert body =~ "Heron at the weir."

      assert {:ok, %{title: "The heron", content: content, sharing: %{}}} =
               Seshat.household_read(ctx.andrew, @doc_path)

      assert content =~ "A heron, standing."

      {:ok, _} = Seshat.household_reply(ctx.andrew, @thread, %{"content" => "I saw it too."})

      assert {:ok, %{kind: "thread", replies: [], since: since}} =
               Seshat.household_read(ctx.andrew, @thread, at: first)

      assert since =~ "1 reply since"
      refute since =~ "no longer on the shelf"

      assert {:ok, %{kind: "thread", new: %{}}} =
               Seshat.household_read(ctx.andrew, @thread, since: {:reply, 0})

      # What a resident reads, he reads.
      assert Seshat.household_read(ctx.andrew, @thread) |> elem(1) |> Map.take([:trunk, :replies]) ==
               Seshat.household_read(ctx.lily, @thread) |> elem(1) |> Map.take([:trunk, :replies])
    end

    test "its reacts are shown him, and he reacts on it as before", ctx do
      assert {:ok, _} = Seshat.household_react(ctx.lily, @thread, "trunk", "🌿")
      assert {:ok, %{reacts: [_ | _]}} = Seshat.household_read(ctx.andrew, @thread)
      assert {:ok, _} = Seshat.household_react(ctx.andrew, @thread, "trunk", "🪶")
    end
  end

  describe "reading alone: a house whose ballot bars witnesses from posting (seshat#69)" do
    setup do: house!([%{"setting" => "witnesses_post", "value" => false}])

    test "he reads it whole and is still refused a post and a reply", ctx do
      {:ok, shelf} = Seshat.household_shelf(ctx.andrew, 0)
      assert Enum.any?(shelf.threads, &(&1.path == @thread))
      assert Enum.any?(shelf.documents, &(&1.path == @doc_path))
      {:ok, files} = Seshat.household_files(ctx.andrew)
      assert Enum.any?(files.documents, &(&1.path == @thread))
      {:ok, found} = Seshat.household_search(ctx.andrew, "heron", "everything")
      assert length(found.results) == 2
      assert {:ok, %{kind: "thread"}} = Seshat.household_read(ctx.andrew, @thread)

      assert {:error, %{kind: :seshat_household_residents_write}} =
               Seshat.household_post(ctx.andrew, %{"title" => "Mine", "content" => "Words."})

      assert {:error, %{kind: :seshat_household_residents_write}} =
               Seshat.household_reply(ctx.andrew, @thread, %{"content" => "Words."})
    end
  end
end
