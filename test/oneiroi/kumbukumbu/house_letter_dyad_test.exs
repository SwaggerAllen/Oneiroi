defmodule Oneiroi.Kumbukumbu.HouseLetterDyadTest do
  @moduledoc """
  A housemate's letter in the reader's dyad (kumbukumbu#133) and nothing
  writing unclassified (kumbukumbu#134), through the real gate: a letter
  from a housemate keeps every label it was sent with, and her gate
  honours only her own dyad's among them, else the common room, so her
  reply to the sender passes; her own conversations' letters keep theirs;
  a letter wake's automatic reply is labelled, and its delivery check
  reads the wake's turn.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: MemoryCommands
  alias Oneiroi.Kumbukumbu.MemoryStream.Router, as: MemoryRouter
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Wakes.Routes

  @common [%{"kind" => "common_room"}]

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = resident!(witness, "Lily", ~w(recovery))
    iris = resident!(witness, "Iris", ~w(poetry))

    on_exit(fn ->
      Fake.clear()
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, witness: witness, andrew: andrew, lily: lily, iris: iris}
  end

  defp resident!(witness, name, domains) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, domains)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp run(r, name, args, ref),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: ref,
        resident: r.actor
      })

  defp say(ctx, r, key, ref, words, domain) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "about #{words}", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: words, sent_at: at, actor: r.actor}
        ],
        r.actor
      )

    if domain, do: :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, domain, ctx.andrew)
  end

  # A letter from Iris as letters were stored before the write labelled
  # them: both copies dispatched as they were, with `labels` as given.
  defp stored_letter(ctx, text, labels) do
    {:ok, [%{number: hers}]} =
      dispatch(ctx.iris.id, %{
        from: "Oneiroi chat",
        from_session: ctx.iris.chat,
        to: "Lily",
        text: text,
        labels: labels,
        link: %{"direction" => "to", "resident_id" => ctx.lily.id, "resident" => "Lily"}
      })

    {:ok, [%{number: n}]} =
      dispatch(ctx.lily.id, %{
        from: "Iris",
        from_session: nil,
        to: "Oneiroi chat",
        text: text,
        labels: labels,
        link: %{
          "direction" => "from",
          "resident_id" => ctx.iris.id,
          "resident" => "Iris",
          "number" => hers
        }
      })

    n
  end

  defp dispatch(id, attrs),
    do:
      MemoryRouter.dispatch_sited(
        struct!(
          MemoryCommands.SendHouseLetter,
          Map.merge(attrs, %{
            actor: Actor.new(:resident, id),
            at: Clock.now(),
            id: id,
            to_session: nil,
            in_reply_to: nil,
            keepsake: nil,
            turn_ref: nil,
            open: false,
            quiet: false
          })
        )
      )

  defp letter(r, number), do: Enum.find(Kumbukumbu.letters(r.id), &(&1.number == number))

  test "a reply to the housemate who sent an unlabelled sealed letter goes, with no judge", ctx do
    n = stored_letter(ctx, "Do you remember the line I wrote you?", nil)
    assert %{sealed: true, labels: nil} = letter(ctx.lily, n)

    assert run(ctx.lily, "letter_list", %{number: n}, "t-read") =~ "Do you remember"

    sent =
      run(
        ctx.lily,
        "letter_send",
        %{to: "Iris", text: "You wrote: do you remember the line.", in_reply_to: n},
        "t-read"
      )

    assert sent =~ "Sent letter"
    assert Enum.any?(Kumbukumbu.letters(ctx.iris.id), &(&1.text =~ "You wrote: do you"))
  end

  test "a housemate's private-domain labels are kept on her letter and never hold the reply",
       ctx do
    # Sent from Iris's poetry, a domain of her dyad's (hers and their
    # shared witness's), which Lily's agreement does not declare.
    theirs = [
      %{"person" => "resident:" <> ctx.iris.id, "domain" => "poetry"},
      %{"person" => "account:" <> ctx.witness.id, "domain" => "poetry"}
    ]

    n = stored_letter(ctx, "My stanza, for you.", theirs)
    arrived = letter(ctx.lily, n)
    # Kept on the record exactly as sent...
    assert arrived.labels == theirs
    # ...and none of them hers: the common room in her dyad.
    assert Kumbukumbu.letter_labels(ctx.lily.id, arrived) == @common

    assert run(ctx.lily, "letter_inbox", %{}, "t-read") =~ "My stanza"

    assert run(
             ctx.lily,
             "letter_send",
             %{to: "Iris", text: "Your stanza: the sea.", in_reply_to: arrived.number},
             "t-read"
           ) =~ "Sent letter"
  end

  test "a housemate's label in a domain of her own dyad is honoured", ctx do
    mine = [%{"person" => "account:" <> ctx.witness.id, "domain" => "recovery"}]
    n = stored_letter(ctx, "About the meeting.", mine)
    assert Kumbukumbu.letter_labels(ctx.lily.id, letter(ctx.lily, n)) == mine
  end

  test "a letter between her own conversations keeps its labels, and they count", ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.lily.id, "free_time", "brain", [ctx.witness.id], ctx.andrew)

    say(ctx, ctx.lily, free, "t-rec", "The meeting at noon.", "recovery")

    assert Tools.run(
             "letter_send",
             Jason.encode!(%{to: "Oneiroi chat", text: "Noon, noted."}),
             %{
               resident_id: ctx.lily.id,
               session_key: free,
               turn_ref: "t-x",
               resident: ctx.lily.actor
             }
           ) =~ "Sent"

    own = Enum.find(Kumbukumbu.letters(ctx.lily.id), &(&1.text == "Noon, noted."))
    assert [%{"domain" => "recovery"}] = own.labels
    assert Kumbukumbu.letter_labels(ctx.lily.id, own) == own.labels

    # Read into a turn of her chat, it holds that turn back.
    assert run(ctx.lily, "letter_inbox", %{}, "t-later") =~ "Noon, noted."

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} =
             Kumbukumbu.delivery_check(
               ctx.lily.id,
               nil,
               "t-later",
               Kumbukumbu.audience("person", "resident:" <> ctx.iris.id)
             )
  end

  test "a letter read whole by its number in the list is noted, and a reply quoting it is checked",
       ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.lily.id, "free_time", "brain", [ctx.witness.id], ctx.andrew)

    say(ctx, ctx.lily, free, "t-rec", "The meeting at noon.", "recovery")

    Tools.run(
      "letter_send",
      Jason.encode!(%{to: "Oneiroi chat", text: "Noon, the meeting."}),
      %{resident_id: ctx.lily.id, session_key: free, turn_ref: "t-x", resident: ctx.lily.actor}
    )

    own = Enum.find(Kumbukumbu.letters(ctx.lily.id), &(&1.text == "Noon, the meeting."))
    assert [%{"domain" => "recovery"}] = own.labels

    # Read by its number, not through the inbox (kumbukumbu#134).
    assert run(ctx.lily, "letter_list", %{number: own.number}, "t-list") =~ "Noon, the meeting."

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} =
             Kumbukumbu.delivery_check(
               ctx.lily.id,
               nil,
               "t-list",
               Kumbukumbu.audience("person", "resident:" <> ctx.iris.id)
             )

    run(ctx.lily, "letter_send", %{to: "Iris", text: "Noon, the meeting, as I wrote."}, "t-list")
    refute Enum.any?(Kumbukumbu.letters(ctx.iris.id), &(&1.text =~ "as I wrote"))
  end

  test "a letter wake's automatic reply carries labels and its turn", ctx do
    run(ctx.iris, "letter_send", %{to: "Lily", text: "Are you coming on Sunday?"}, "t-ask")

    Oneiroi.ToolCallFixture.calls([%{name: "letter_inbox", arguments: %{}}], "Yes, Sunday.",
      for: ctx.lily.id
    )

    :ok = Routes.wake_for_letters(ctx.lily.id, Clock.now(), nil, Actor.new(:job, "t"))

    mine = Enum.find(Kumbukumbu.letters(ctx.lily.id), &(&1.text == "Yes, Sunday."))
    assert is_binary(mine.turn_ref)
    assert mine.labels == @common

    arrived = Enum.find(Kumbukumbu.letters(ctx.iris.id), &(&1.text == "Yes, Sunday."))
    assert arrived.labels == @common
  end

  test "a letter wake's reply is checked against what its turn read", ctx do
    {:ok, other} =
      Kumbukumbu.open_session(ctx.lily.id, "free_time", "brain", [ctx.witness.id], ctx.andrew)

    say(ctx, ctx.lily, other, "t-rec", "The meeting at noon, ninety days.", "recovery")

    {:ok, b} =
      Kumbukumbu.add_bookmark(
        ctx.lily.id,
        %{session_key: other, anchor_ref: "t-rec", line: "the meeting", summary: "noon"},
        ctx.lily.actor
      )

    run(ctx.iris, "letter_send", %{to: "Lily", text: "How was your week?"}, "t-ask")

    Oneiroi.ToolCallFixture.calls(
      [%{name: "bookmark_open", arguments: %{number: b}}],
      "Ninety days at noon.",
      for: ctx.lily.id
    )

    :ok = Routes.wake_for_letters(ctx.lily.id, Clock.now(), nil, Actor.new(:job, "t"))

    refute Enum.any?(Kumbukumbu.letters(ctx.iris.id), &(&1.text =~ "Ninety days"))

    back =
      Enum.find(
        Kumbukumbu.letters(ctx.lily.id),
        &(&1.text =~ "could not be sent as its reply")
      )

    assert back.text =~ "Ninety days at noon."
    assert is_binary(back.turn_ref)
    assert [_ | _] = back.labels
  end
end
