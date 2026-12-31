defmodule Oneiroi.Seshat.LandedTest do
  @moduledoc """
  A file that landed settles what it answers (seshat/sources#2,
  xenia#32): the server's side of task 288's tests 5, 6, 12, 37 and 38,
  numbered as in the design (house/strut:doc/shared/lily/design/reader-answer-retries.md@d84dfc1,
  section 4). The index's raise after the commit is the fake embedding's
  spy raising; a write that fails before its file is written is one
  past the library's bound. No network.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Sources.Digests
  alias Oneiroi.SimaQian
  alias Oneiroi.Xenia

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    him = Actor.new(:witness, witness.id)
    her = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", him)
    {:ok, dir} = SimaQian.repository_dir(resident.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, him)

    on_exit(fn ->
      Fake.clear(for: resident.id)
      File.rm_rf!(dir)
    end)

    {:ok, id: resident.id, him: him, her: her, key: key, hands: Actor.new(:hands, "reader")}
  end

  @found %{
    summary: "A quiet week.",
    items: [%{source: "SURA", title: "Against SURA", link: "https://example.org/a", notes: "n"}]
  }

  # The index raises once its file is committed: every embedding call,
  # or only the first `times` of them.
  defp index_raises(times \\ :always) do
    Process.put({__MODULE__, :raises}, times)

    Process.put({Fake, :observe_embedding}, fn _model, _texts ->
      case Process.get({__MODULE__, :raises}) do
        0 ->
          :ok

        :always ->
          raise DBConnection.ConnectionError, "tcp recv: closed"

        n ->
          Process.put({__MODULE__, :raises}, n - 1)
          raise DBConnection.ConnectionError, "tcp recv: closed"
      end
    end)
  end

  defp text(ctx, path), do: SimaQian.repo_text({:resident, ctx.id}, path)

  defp letters(ctx, words),
    do: Enum.filter(Kumbukumbu.inbox(ctx.id, ctx.key), &(&1.text =~ words))

  describe "test 5: the file lands, then the index raises" do
    test "a digest is answered, and one letter says so", ctx do
      {:ok, 1, :asked} = Seshat.ask_digest(ctx.id, ctx.key, ctx.her)
      index_raises()

      assert {:ok, path} = Seshat.answer_digest(ctx.id, 1, @found, ctx.hands)
      assert [%{status: "answered", path: ^path}] = Seshat.digests(ctx.id, [])
      content = text(ctx, path)
      assert content =~ "Against SURA"
      assert [_one] = letters(ctx, "digest #1")
    end

    test "a research question: the raise on its first note, every note and task.md land", ctx do
      {:ok, 1} = Seshat.ask_research(ctx.id, ctx.key, "herons?", [], ctx.her)
      index_raises(1)

      found = %{
        summary: "Herons nest early.",
        sources: [
          %{url: "https://example.org/one", title: "One", notes: "first"},
          %{url: "https://example.org/two", title: "Two", notes: "second"}
        ]
      }

      assert {:ok, dir} = Seshat.answer_research(ctx.id, 1, found, ctx.hands)
      assert %{status: "answered"} = Seshat.research(ctx.id, 1)
      one = text(ctx, dir <> "/1-one.md")
      assert one =~ "first"
      two = text(ctx, dir <> "/2-two.md")
      assert two =~ "second"
      task = text(ctx, dir <> "/task.md")
      assert task =~ "Herons nest early."
      assert [_one] = letters(ctx, "research #1")
    end

    test "a route's reading is landed", ctx do
      {:ok, "field-notes"} =
        Seshat.define_kind(ctx.id, %{"kind" => "field-notes"}, nil, ctx.her)

      {:ok, "marsh"} =
        Xenia.define_route(
          ctx.id,
          %{
            "key" => "marsh",
            "prompt" => "Herons.",
            "profile" => "research",
            "kind" => "field-notes"
          },
          "for the herons",
          ctx.her
        )

      {:ok, 1} = Xenia.ask_route(ctx.id, "marsh", "this week", ctx.her)
      index_raises()

      assert {:ok, _} = Xenia.land_route(ctx.id, 1, "Herons", "Two herons.", ctx.hands)
      assert [%{state: "landed", path: path}] = Xenia.route_runs(ctx.id)
      content = text(ctx, path)
      assert content =~ "Two herons."
    end
  end

  describe "test 6: the write fails and the file is not there" do
    test "a digest's request fails and its number stays open", ctx do
      {:ok, 1, :asked} = Seshat.ask_digest(ctx.id, ctx.key, ctx.her)
      configure(%{{:seshat, :document_bytes} => 64})

      assert {:error, _} = Seshat.answer_digest(ctx.id, 1, @found, ctx.hands)
      assert [%{status: "open"}] = Seshat.digests(ctx.id, [])
      assert letters(ctx, "digest #1") == []
    end

    test "a research question's request fails and its number stays open", ctx do
      {:ok, 1} = Seshat.ask_research(ctx.id, ctx.key, "herons?", [], ctx.her)
      configure(%{{:seshat, :document_bytes} => 64})

      found = %{
        summary: "s",
        sources: [
          %{url: "https://example.org/one", title: "One", notes: String.duplicate("n", 200)}
        ]
      }

      assert {:error, _} = Seshat.answer_research(ctx.id, 1, found, ctx.hands)
      assert %{status: "open"} = Seshat.research(ctx.id, 1)
    end
  end

  test "test 38: other words at the digest's path and a failed write: the request fails, the number open",
       ctx do
    {:ok, 1, :asked} = Seshat.ask_digest(ctx.id, ctx.key, ctx.her)
    path = Digests.path({1, "2026-10-26"})

    {:ok, _} =
      SimaQian.repo_write(
        {:resident, ctx.id},
        [{:put, path, "# Digest #1\n\nOther words.\n", :any}],
        "other words",
        SimaQian.repo_author(ctx.him)
      )

    configure(%{{:seshat, :document_bytes} => 64})
    assert {:error, _} = Seshat.answer_digest(ctx.id, 1, @found, ctx.hands)
    assert [%{status: "open"}] = Seshat.digests(ctx.id, [])
    assert text(ctx, path) == "# Digest #1\n\nOther words.\n"
  end

  describe "test 12 and test 37: compiled_at" do
    test "the same answer sent on two sides of midnight writes one file", ctx do
      Clock.Fake.put(~U[2026-10-26 23:50:00.000000Z])
      {:ok, 1, :asked} = Seshat.ask_digest(ctx.id, ctx.key, ctx.her)
      found = Map.put(@found, :compiled_at, "2026-10-26T23:59:30Z")

      # Its first send lands, and Oneiroi records it after midnight.
      Clock.Fake.put(~U[2026-10-27 00:00:30.000000Z])

      assert {:ok, "feeds/digests/1-2026-10-26.md" = path} =
               Seshat.answer_digest(ctx.id, 1, found, ctx.hands)

      after_midnight = text(ctx, path)
      assert after_midnight =~ "23:59"
      assert {:ok, files} = SimaQian.repo_snapshot({:resident, ctx.id})

      assert files |> Map.keys() |> Enum.filter(&String.starts_with?(&1, "feeds/digests/")) == [
               path
             ]
    end

    test "with none, or one an hour ahead or before the asking, the server's clock; a minute ahead as given" do
      now = ~U[2026-10-26 12:00:00.000000Z]
      Clock.Fake.put(now)
      row = %{asked_at: ~U[2026-10-26 11:00:00.000000Z]}

      assert Digests.compiled_at(%{}, row) == now
      assert Digests.compiled_at(%{compiled_at: "not a time"}, row) == now
      assert Digests.compiled_at(%{compiled_at: "2026-10-26T13:00:00Z"}, row) == now
      assert Digests.compiled_at(%{compiled_at: "2026-10-26T10:59:00Z"}, row) == now

      assert Digests.compiled_at(%{compiled_at: "2026-10-26T12:01:00Z"}, row) ==
               ~U[2026-10-26 12:01:00Z]

      assert Digests.compiled_at(%{"compiled_at" => "2026-10-26T11:30:00Z"}, row) ==
               ~U[2026-10-26 11:30:00Z]
    end

    test "an answer an hour ahead is dated by the server", ctx do
      Clock.Fake.put(~U[2026-10-26 23:30:00.000000Z])
      {:ok, 1, :asked} = Seshat.ask_digest(ctx.id, ctx.key, ctx.her)
      found = Map.put(@found, :compiled_at, "2026-10-27T00:30:00Z")

      assert {:ok, "feeds/digests/1-2026-10-26.md"} =
               Seshat.answer_digest(ctx.id, 1, found, ctx.hands)
    end
  end
end
