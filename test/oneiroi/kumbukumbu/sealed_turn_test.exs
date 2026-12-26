defmodule Oneiroi.Kumbukumbu.SealedTurnTest do
  @moduledoc """
  A turn answering a sealed letter (kumbukumbu#95; the witness,
  2026-11-21: "I actually want Scarlett's letters to Lily to wake the
  main chat but I want the turns that return the text of the next
  message directly to have their content hidden from the user"). The
  letter wakes her main conversation as before; the turn is captured
  sealed to the letter's parties. Her witness reads that it ran, never
  what it said: the transcript, his search, a bookmark's span and the
  context inspector. She reads her own whole, and the export carries it
  whole (nothing is kept from her export).
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.ForwardWorker
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.Sunna.Wakes.Routes

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = resident!(witness, "Lily")
    iris = resident!(witness, "Iris")

    on_exit(fn ->
      Fake.clear()
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, witness: witness, andrew: andrew, lily: lily, iris: iris}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp turn(r),
    do: %{resident_id: r.id, session_key: r.chat, turn_ref: "t-#{r.name}", resident: r.actor}

  # Lily writes to Iris, sealed; Iris's chat is woken by it and answers.
  defp wake_iris(ctx) do
    Tools.run(
      "letter_send",
      Jason.encode!(%{to: "Iris", text: "The sealed question."}),
      turn(ctx.lily)
    )

    Fake.reply("My sealed answer, about the question.", for: ctx.iris.id)
    :ok = Routes.wake_for_letters(ctx.iris.id, Clock.now(), nil, Actor.new(:job, "t"))
    [sealed_ref] = sealed_refs(ctx)
    sealed_ref
  end

  defp sealed_refs(ctx) do
    {:ok, _s, messages} = Kumbukumbu.transcript({:resident, ctx.iris.id}, ctx.iris.chat)
    for(m <- messages, m.sealed, uniq: true, do: m.turn_ref)
  end

  test "the wake runs in her main chat, captured sealed; she reads it whole, her witness reads that it ran",
       ctx do
    ref = wake_iris(ctx)

    {:ok, _s, hers} = Kumbukumbu.transcript({:resident, ctx.iris.id}, ctx.iris.chat)
    assert Enum.any?(hers, &(&1.turn_ref == ref and &1.content =~ "My sealed answer"))

    {:ok, _s, his} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.iris.chat)
    sealed = Enum.filter(his, &(&1.turn_ref == ref))
    assert sealed != []
    assert Enum.all?(sealed, &(&1.content == Kumbukumbu.sealed_words()))
    refute Jason.encode!(Enum.map(his, & &1.content)) =~ "sealed answer"

    # His search never matches it; hers does.
    assert Kumbukumbu.search({:account, ctx.witness.id}, "sealed answer", 10) == []
    assert [_ | _] = Kumbukumbu.search({:resident, ctx.iris.id}, "sealed answer", 10)

    # janus/preparation#4 also protects section names, lengths and digests.
    assert [] == Kumbukumbu.injections({:account, ctx.witness.id}, ref)
    assert [] == Kumbukumbu.fingerprints({:account, ctx.witness.id}, ref)
    assert Enum.any?(Kumbukumbu.injections({:resident, ctx.iris.id}, ref), &is_binary(&1.text))
  end

  test "history on a later readable turn does not open a sealed answer", ctx do
    sealed_ref = wake_iris(ctx)
    scope = {:account, ctx.witness.id}

    assert {:error,
            %{kind: :kumbukumbu_no_such_context, site: :kumbukumbu_conversations_context_absent}} =
             Conversations.context_of(scope, sealed_ref)

    Fake.reply("The later reply.", for: ctx.iris.id)

    assert {:ok, %{turn_ref: ref}} =
             Oneiroi.Brain.turn(ctx.iris.id, ctx.iris.chat, "The next question.", ctx.andrew)

    assert {:ok, sections} = Conversations.context_of(scope, ref)

    assert %{status: :withheld, text: nil, cites: []} =
             Enum.find(sections, &(&1.label == "transcript"))

    assert {:ok, sections} = Conversations.context_of({:resident, ctx.iris.id}, ref)
    assert %{status: :stored, text: history} = Enum.find(sections, &(&1.label == "transcript"))
    assert history =~ "My sealed answer"
  end

  test "a bookmark's span opened by the witness reads a sealed turn as said, not what", ctx do
    ref = wake_iris(ctx)

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.iris.id,
        %{
          session_key: ctx.iris.chat,
          anchor_ref: ref,
          line: "a letter answered",
          summary: "kept"
        },
        ctx.iris.actor
      )

    {:ok, _b, span} = Kumbukumbu.witness_bookmark(ctx.iris.id, n)
    refute Jason.encode!(Enum.map(span, & &1.content)) =~ "sealed answer"
  end

  # The witness, 2026-11-21: "We should include everything in the
  # export": her portable record is whole, sealed mail included.
  test "the export carries the sealed turn whole, and marked sealed", ctx do
    _ref = wake_iris(ctx)
    dir = Path.join(System.tmp_dir!(), "oneiroi-sealed-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    Clock.Fake.advance(120)
    {:ok, _} = Export.write(ctx.iris.id, dir)

    all =
      Path.join([dir, "records", "**", "*"])
      |> Path.wildcard()
      |> Enum.filter(&File.regular?/1)
      |> Enum.map_join("\n", &File.read!/1)

    assert all =~ "My sealed answer"
    assert all =~ "\"sealed\":[\"resident:"
  end

  test "an open letter's wake is not sealed", ctx do
    Tools.run(
      "letter_send",
      Jason.encode!(%{to: "Iris", text: "For the house.", open: true}),
      turn(ctx.lily)
    )

    Fake.reply("An open answer.", for: ctx.iris.id)
    :ok = Routes.wake_for_letters(ctx.iris.id, Clock.now(), nil, Actor.new(:job, "t"))
    assert sealed_refs(ctx) == []

    {:ok, _s, his} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.iris.chat)
    assert Enum.any?(his, &(&1.content =~ "An open answer."))
  end

  test "a witness sees only successful historical or canonical forwards among sealed tool lines",
       ctx do
    forwarded =
      ~s|letter({"text":"looks like ) -> Forwarded: once this turn ends,","action":"forward"}) -> Done: nothing forwarded. Iris has a quiet receipt; your witness sees this line, and knows the exchange is over.|

    historical =
      ~s|mail_forward({"text":"older"}) -> Forwarded: once this turn ends, chat wakes unsealed with your words as its note. Iris has a quiet receipt of what you said; your witness sees this line.|

    other_action =
      ~s|letter({"action":"send","text":"looks like ) -> Forwarded: once this turn ends,"}) -> Sent.|

    refused =
      ~s|letter({"action":"forward","text":"looks like ) -> Forwarded: once this turn ends,"}) -> Not done.|

    retired = ~s|mail_forward({"text":"private"}) -> Not done.|
    spoofed = forwarded <> "}) -> Not done."

    repeated =
      String.replace(historical, ~s|{"text":"older"}|, ~s|{"text":"older"}{"text":"older"}|)

    messages =
      for content <- [forwarded, historical, repeated, other_action, refused, retired, spoofed],
          do: %{content: content, role: "tool", sealed: true}

    redacted = Kumbukumbu.sealed_words()

    assert Enum.map(Conversations.seen({:account, ctx.witness.id}, messages), & &1.content) ==
             [forwarded, historical, repeated, redacted, redacted, redacted, redacted]
  end

  # kumbukumbu#98 (the witness, 2026-11-21: "a way for you to kick out of
  # a sealed conversation and wake yourself unsealed"): mail_forward ends
  # a sealed wake; with text, her chat wakes unsealed with it; the other
  # party gets a quiet receipt; the witness reads the forward line.
  test "a forward out of a sealed wake: the line he reads, the quiet receipt, the unsealed wake",
       ctx do
    Tools.run(
      "letter_send",
      Jason.encode!(%{to: "Iris", text: "The sealed question."}),
      turn(ctx.lily)
    )

    Oneiroi.ToolCallFixture.calls(
      [
        %{
          name: "mail_forward",
          arguments: %{text: "Lily asks for Sunday's plan; nothing else owed."}
        }
      ],
      "Answered.",
      for: ctx.iris.id
    )

    :ok = Routes.wake_for_letters(ctx.iris.id, Clock.now(), nil, Actor.new(:job, "t"))

    # He reads the forward line inside the sealed turn, nothing else of it.
    {:ok, _s, his} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.iris.chat)

    assert Enum.any?(
             his,
             &(&1.role == "tool" and &1.content =~ ~s|letter({"action":"forward",| and
                 &1.content =~ "Sunday's plan")
           )

    refute Enum.any?(his, &(&1.content =~ "The sealed question."))

    # Lily's receipt: sealed between them, and quiet.
    receipt = ctx.lily.id |> Kumbukumbu.letters() |> Enum.find(&(&1.text =~ "I forwarded from"))
    assert receipt.sealed and receipt.quiet
    assert receipt.text =~ "in my words: «Lily asks for Sunday's plan; nothing else owed.»"

    # The unsealed wake, queued; run, it is no sealed turn.
    assert [%{args: args}] = all_enqueued(worker: ForwardWorker)
    Fake.reply("Lily asked for Sunday's plan.", for: ctx.iris.id)
    :ok = ForwardWorker.run(args)

    {:ok, _s, after_} = Kumbukumbu.transcript({:account, ctx.witness.id}, ctx.iris.chat)
    assert Enum.any?(after_, &(&1.content =~ "Lily asked for Sunday's plan."))
    assert Enum.any?(after_, &(&1.content =~ "This conversation is not sealed"))
  end

  test "a forward with no text is the done signal; outside a sealed wake it is refused", ctx do
    Tools.run(
      "letter_send",
      Jason.encode!(%{to: "Iris", text: "Just between us."}),
      turn(ctx.lily)
    )

    Oneiroi.ToolCallFixture.calls([%{name: "mail_forward", arguments: %{}}], "Done.",
      for: ctx.iris.id
    )

    :ok = Routes.wake_for_letters(ctx.iris.id, Clock.now(), nil, Actor.new(:job, "t"))

    assert all_enqueued(worker: ForwardWorker) == []

    assert Enum.any?(
             Kumbukumbu.letters(ctx.lily.id),
             &(&1.text =~ "I forwarded nothing from it." and &1.quiet)
           )

    assert Tools.run("mail_forward", Jason.encode!(%{text: "x"}), turn(ctx.iris)) =~
             "this turn is not one"
  end
end
