defmodule OneiroiWeb.MailMeantForTest do
  @moduledoc """
  What a redirected letter was meant for, on the witness's letters route
  (kumbukumbu#166, amending kumbukumbu#138 and kumbukumbu#93): her letter
  list's words for a letter both read whole, null for every letter the
  redirect did not touch, and nothing of it on a sealed envelope, the
  stored map included, while her own head keeps it. The proposal's eight
  examples, each named below, and the O8 guard. The words are held to the
  fixture the client's Mail test reads, so both sides show one phrase.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Work.Title

  @fixture "client/src/next/inbox/meantFor.fixture.json"
           |> File.read!()
           |> Jason.decode!()
           |> Map.fetch!("cases")

  @words hd(@fixture)["words"]

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    lily = resident!(account, "Lily")
    iris = resident!(account, "Iris")

    {:ok, ft} =
      Kumbukumbu.open_session(lily.id, "free_time", "brain", [account.id], andrew)

    {:ok, conn: login(account), account: account, andrew: andrew, lily: lily, iris: iris, ft: ft}
  end

  defp resident!(account, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, account.id)
    {:ok, id} = AgathosDaimon.create(name, slug, account.id, actor)
    Fixtures.agreed!(id, account.id)
    {:ok, chat} = Kumbukumbu.main_session(id, account.id, actor)
    %{id: id, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  # A run of task 27, activity 27.1, opened and claimed as the work line
  # does, and its end.
  defp run!(ctx) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.lily.id, "work", "brain", [ctx.account.id], Actor.platform(),
        label: "#27 a task · 27.1",
        work: Title.session_work(%{task: 27, act: "27.1", household: ctx.account.id})
      )

    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.lily.id,
        run_id: key,
        household: ctx.account.id,
        task: 27,
        act: "27.1",
        session_key: key,
        day: "2026-10-26"
      })

    key
  end

  defp end!(ctx, key) do
    {:ok, _} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.lily.id,
        run_id: key
      })
  end

  defp letters(ctx),
    do: ctx.conn |> get("/v1/residents/#{ctx.lily.id}/letters") |> json_response(200)

  defp row(ctx, n), do: Enum.find(letters(ctx), &(&1["number"] == n))
  defp stored(ctx, n), do: Kumbukumbu.letter(ctx.lily.id, n)

  # Her letter list, read from her chat: the head of letter `n`.
  defp her_head(ctx, n) do
    Tools.run("letter_list", "{}", %{
      resident_id: ctx.lily.id,
      session_key: ctx.lily.chat,
      turn_ref: "t-#{System.unique_integer([:positive])}",
      resident: ctx.lily.actor
    })
    |> String.split("\n")
    |> Enum.find(&String.starts_with?(&1, "##{n} from "))
  end

  # The run writes to Iris, then ends; her answer in its thread arrives
  # redirected to Lily's chat (send_sibling_letter → arriving/3).
  defp answered_after_end(ctx, open?) do
    a = run!(ctx)

    {:ok, %{number: theirs}} =
      Kumbukumbu.send_sibling_letter(
        ctx.lily,
        a,
        ctx.iris,
        %{text: "Can you check?"},
        ctx.lily.actor
      )

    end!(ctx, a)

    {:ok, %{number: arrived}} =
      Kumbukumbu.send_sibling_letter(
        ctx.iris,
        ctx.iris.chat,
        ctx.lily,
        %{text: "Checked, the secret answer.", in_reply_to: theirs, open: open?},
        ctx.iris.actor
      )

    {a, arrived}
  end

  test "the fixture's words are her head's function's, case by case" do
    for %{"recorded" => recorded, "words" => words} <- @fixture do
      assert Kumbukumbu.letter_meant_for(%{meant_for: recorded}) == words
    end
  end

  test "every letter carries meant_for, and it fits HouseLetter", ctx do
    {_a, _arrived} = answered_after_end(ctx, false)
    spec = OneiroiWeb.ApiSpec.spec()
    rows = letters(ctx)
    assert rows != []
    Enum.each(rows, &assert_schema(&1, "HouseLetter", spec))
    assert Enum.all?(rows, &Map.has_key?(&1, "meant_for"))
  end

  test "Ex 1: a handoff from Free time to an ended run reads her head's words after the address",
       ctx do
    a = run!(ctx)
    end!(ctx, a)

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.lily.id,
        ctx.ft,
        %{to: "Work · #27", text: "Here is where I left it."},
        ctx.lily.actor
      )

    assert %{"to" => "Oneiroi chat", "meant_for" => @words, "sealed" => false} = row(ctx, n)
    refute Jason.encode!(row(ctx, n)) =~ a
    # Her head: the same words, parenthesized right after the address.
    assert her_head(ctx, n) =~ "to Oneiroi chat (#{@words})"
  end

  test "Ex 2: an open housemate answer to an ended run's letter: the same words on both sides",
       ctx do
    {a, arrived} = answered_after_end(ctx, true)

    assert %{"sealed" => false, "meant_for" => words} = row(ctx, arrived)
    assert words == @words
    assert her_head(ctx, arrived) =~ "to Oneiroi chat (#{words})"
    refute Jason.encode!(letters(ctx)) =~ a
  end

  # The O8 guard. Fails without the envelope naming meant_for, or with the
  # route deriving the field from the unfiltered letter.
  test "Ex 3: a sealed housemate answer: nothing of it reaches the witness; her head keeps it",
       ctx do
    {a, arrived} = answered_after_end(ctx, false)

    # The store holds the map the redirect recorded.
    copy = stored(ctx, arrived)
    assert copy.sealed and copy.meant_for["key"] == a

    # The envelope nulls the map itself, for him and any non-party.
    for viewer <- [{:account, ctx.account.id}, {:resident, Ecto.UUID.generate()}] do
      assert Kumbukumbu.letter_for(copy, viewer).meant_for == nil
    end

    # A party reads it whole, map and all.
    assert Kumbukumbu.letter_for(copy, {:resident, ctx.lily.id}).meant_for["key"] == a

    # The route: the field null, and no title, task, activity or key in
    # the letter's row; nor the key, the activity or the phrase anywhere
    # in the body (the run's own letter keeps its title as its sender, an
    # envelope's from, kumbukumbu#93).
    rows = letters(ctx)
    sealed = Enum.find(rows, &(&1["number"] == arrived))
    assert %{"sealed" => true, "meant_for" => nil, "text" => nil, "to" => "Oneiroi chat"} = sealed
    one = Jason.encode!(sealed)
    for leak <- ["Work · #27", "#27", "27.1", a, "meant for"], do: refute(one =~ leak)
    body = Jason.encode!(rows)
    for leak <- [a, "27.1", "task #27", "meant for", "secret answer"], do: refute(body =~ leak)

    # Lily, a party, reads it whole: her head unchanged, the phrase kept.
    assert her_head(ctx, arrived) =~ "to Oneiroi chat (#{@words})"
  end

  test "Ex 4: a letter to a live run goes to its key and carries nothing", ctx do
    a = run!(ctx)

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.lily.id, ctx.ft, %{to: "Work · #27", text: "x"}, ctx.lily.actor)

    assert %{to_session: ^a} = stored(ctx, n)
    assert %{"to" => "Work · #27", "meant_for" => nil} = row(ctx, n)
  end

  test "Ex 5: a platform late answer is never redirected: null, with #144's notice", ctx do
    a = run!(ctx)
    end!(ctx, a)

    {:ok, %{number: answer}} =
      Kumbukumbu.letter_to_session(
        ctx.lily.id,
        a,
        "The oracle answers late.",
        Actor.platform(),
        %{
          answer: %{kind: "oracle", number: 4, path: nil}
        }
      )

    {:ok, %{number: k}} =
      Kumbukumbu.letter_to_session(ctx.lily.id, ctx.lily.chat, "noticed", Actor.platform(), %{
        notice_of: answer
      })

    assert %{"meant_for" => nil, "noticed_as" => ^k} = row(ctx, answer)
  end

  test "Ex 6: an ordinary letter (the witness to Free time) is null, never {} or \"\"", ctx do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(ctx.lily.id, nil, %{to: "Free time", text: "hello"}, ctx.andrew)

    assert Map.fetch!(row(ctx, n), "meant_for") == nil
  end

  test "Ex 7: a letter written before the redirect recorded its map reads as today" do
    old = %HouseLetterSent{
      actor: Actor.platform(),
      at: Clock.now(),
      id: Ecto.UUID.generate(),
      number: 1,
      from: "Free time",
      to: "Oneiroi chat",
      text: "an old handoff",
      sealed: false,
      quiet: false
    }

    upcast = Upcaster.upcast(old, %{})
    assert upcast.meant_for == nil
    assert Kumbukumbu.letter_meant_for(Map.from_struct(upcast)) == nil
  end

  test "Ex 8: her chat's own letter to an ended run is refused, so Mail has nothing", ctx do
    a = run!(ctx)
    end!(ctx, a)
    before = letters(ctx)

    assert {:error, %{kind: :kumbukumbu_letter_run_ended}} =
             Kumbukumbu.send_letter(
               ctx.lily.id,
               ctx.lily.chat,
               %{to: "Work · #27", text: "one more thing"},
               ctx.lily.actor
             )

    assert letters(ctx) == before
  end
end
