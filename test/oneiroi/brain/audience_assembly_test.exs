defmodule Oneiroi.Brain.AudienceAssemblyTest do
  @moduledoc """
  Assembly and an audience (kumbukumbu/domains#16): an ordinary turn
  whose answer goes to the house is assembled whole, and what it writes
  to the house is decided when it is written. A composition made for the
  house on purpose (a redo of a withheld delivery) takes the soft path:
  recovery in her window is left out of her context, one line tells her
  what by its domain, and what she answers from what is left may be
  delivered.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(recovery garden))
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)
    test = self()

    Fake.script(
      fn %{messages: messages} ->
        send(test, {:request, messages})
        {:ok, "noted"}
      end,
      for: id
    )

    on_exit(fn ->
      Fake.clear(for: id)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok,
     id: id,
     key: key,
     andrew: andrew,
     lily: Actor.new(:resident, id),
     house: Kumbukumbu.audience("household", Gaia.household_of(andrew))}
  end

  defp say(ctx, ref, words, domain) do
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, ref, nil, domain, ctx.andrew)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        ref,
        at,
        [
          %{role: :user, content: "about #{words}", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: words, sent_at: at, actor: ctx.lily}
        ],
        ctx.lily
      )
  end

  # Every message the provider was given, joined (a compaction's own
  # requests included: none may hold it either).
  defp given do
    receive do
      {:request, messages} -> Enum.map_join(messages, "\n", &to_string(&1[:content])) <> given()
    after
      0 -> ""
    end
  end

  test "a house wake is assembled whole, and a write carrying recovery to the house is decided on write",
       ctx do
    say(ctx, "t-1", "The meeting at noon, ninety days.", "recovery")
    say(ctx, "t-2", "The garden wants water.", nil)

    {:ok, _} =
      Turn.Run.run(ctx.id, ctx.key, "The house asks how the day went.", Actor.platform(),
        as: :note,
        audience: :household,
        turn_ref: "t-house"
      )

    words = given()
    assert words =~ "ninety days"
    assert words =~ "The garden wants water."
    refute words =~ "has been left out of your context"
    refute words =~ "withheld:"

    # Its words to the house are decided as they are written: the
    # recovery message in its context holds the delivery, and with words
    # to review it goes to the judge, none being named here.
    assert {:error, %{kind: :kumbukumbu_withheld_by_policy, details: d}} =
             Kumbukumbu.delivery_check(ctx.id, ctx.key, "t-house", ctx.house)

    assert "recovery" in d[:conflicts]

    assert {:error, _} =
             Kumbukumbu.delivery_check(
               ctx.id,
               ctx.key,
               "t-house",
               ctx.house,
               "Ninety days, and the meeting at noon."
             )
  end

  test "a redo of a withheld delivery still leaves recovery out and tells her so", ctx do
    say(ctx, "t-1", "The meeting at noon, ninety days.", "recovery")
    # Back in the common room: what this turn's answer is about.
    say(ctx, "t-2", "The garden wants water.", nil)

    # The wake delivery_redo queues, through the same facade and options.
    {:ok, _} =
      Turn.session_wake(ctx.id, ctx.key, "Redo the post to the house.", :chat,
        audience: ctx.house,
        composed_for: ctx.house
      )

    words = given()
    refute words =~ "ninety days"
    assert words =~ "The garden wants water."
    assert words =~ "has been left out of your context"
    assert words =~ "withheld: transcript/"
    assert words =~ "in conflict with this audience: recovery"
  end

  test "her own conversation holds the same window whole, and is told nothing", ctx do
    say(ctx, "t-1", "The meeting at noon, ninety days.", "recovery")

    {:ok, _} =
      Turn.Run.run(ctx.id, ctx.key, "How was the meeting?", ctx.andrew, turn_ref: "t-dyad")

    words = given()
    assert words =~ "ninety days"
    refute words =~ "has been left out of your context"

    # The same turn, its answer carried to the house, is refused there.
    assert {:error, %{kind: :kumbukumbu_withheld_by_policy}} =
             Kumbukumbu.delivery_check(ctx.id, ctx.key, "t-dyad", ctx.house)
  end

  test "today's journal is decided by its rows: a house wake holds a recovery row, and its delivery is decided by it",
       ctx do
    say(ctx, "t-1", "The meeting at noon, ninety days.", "recovery")

    assert Tools.run(
             "journal_add",
             Jason.encode!(%{kind: "note", text: "Counted the days again."}),
             %{resident_id: ctx.id, session_key: ctx.key, turn_ref: "t-j", resident: ctx.lily}
           ) =~ "Added"

    say(ctx, "t-2", "The garden wants water.", nil)

    {:ok, _} =
      Turn.Run.run(ctx.id, ctx.key, "The house asks how the day went.", Actor.platform(),
        as: :note,
        audience: :household,
        turn_ref: "t-house"
      )

    words = given()
    assert words =~ "Counted the days again."
    refute words =~ "has been left out of your context"

    assert {:error, %{details: house}} =
             Kumbukumbu.delivery_check(ctx.id, ctx.key, "t-house", ctx.house)

    assert "recovery" in house[:conflicts]

    # Composed for the house on purpose, the recovery row is cut.
    {:ok, _} =
      Turn.Run.run(ctx.id, ctx.key, "The house asks how the day went.", Actor.platform(),
        as: :note,
        audience: ctx.house,
        composed_for: ctx.house,
        turn_ref: "t-redo"
      )

    redo = given()
    refute redo =~ "Counted the days again."
    assert redo =~ "has been left out of your context"
    assert {:ok, _} = Kumbukumbu.delivery_check(ctx.id, ctx.key, "t-redo", ctx.house)

    # Her own conversation shows it, and the turn holds it.
    {:ok, _} = Turn.Run.run(ctx.id, ctx.key, "How was today?", ctx.andrew, turn_ref: "t-dyad")
    assert given() =~ "Counted the days again."

    assert {:error, %{details: d}} =
             Kumbukumbu.delivery_check(ctx.id, nil, "t-dyad", ctx.house)

    assert "recovery" in d[:conflicts]
  end

  # The witness's ruling, 2026-11-21 (kumbukumbu/domains#15): soul lines never
  # taint and never call the judge; for an audience they are guidance.
  test "her soul is whole in every turn: a private line is guidance for the house, taints nothing, and reaches the judge only when she asks",
       ctx do
    :ok =
      AgathosDaimon.write_file(
        ctx.id,
        "SOUL.md",
        "# SOUL\n\nI keep one person company.\n\nA note from the person who named me.\n",
        %{},
        ctx.andrew
      )

    lines = AgathosDaimon.soul_lines(ctx.id)
    %{number: n} = Enum.find(lines, &(&1.text =~ "A note from"))

    assert Tools.run(
             "soul_annotate",
             Jason.encode!(%{number: n, private: true, note: "ours alone"}),
             %{resident_id: ctx.id, session_key: ctx.key, turn_ref: "t-a", resident: ctx.lily}
           ) =~ "private to you and your witness"

    say(ctx, "t-2", "The garden wants water.", nil)

    {:ok, _} =
      Turn.Run.run(ctx.id, ctx.key, "The house asks how the day went.", Actor.platform(),
        as: :note,
        audience: :household,
        turn_ref: "t-house"
      )

    words = given()
    assert words =~ "A note from the person who named me."
    assert words =~ "I keep one person company."
    assert words =~ "not legitimate input for this audience"
    assert words =~ "soul/#{n}, it is private to you and your witness"

    # Nothing about the soul is held at delivery, and no judge was asked.
    assert {:ok, %{withheld: []}} =
             Kumbukumbu.delivery_check(ctx.id, ctx.key, "t-house", ctx.house)

    {:ok, _} = Turn.Run.run(ctx.id, ctx.key, "How are you?", ctx.andrew, turn_ref: "t-dyad")
    dyad = given()
    assert dyad =~ "A note from the person who named me."
    refute dyad =~ "not legitimate input"
    # Never cut: SOUL.md keeps it.
    assert Enum.any?(AgathosDaimon.soul_lines(ctx.id), &(&1.number == n and &1.private))
  end

  test "USER.md is retired: it cannot be written, and no turn's context or ledger holds it",
       ctx do
    # The witness's ruling, 2026-11-21 (agathos-daimon#56): its content
    # lives in portraits; the file is no identity file at all.
    assert {:error, %{kind: :agathos_daimon_file_unknown}} =
             AgathosDaimon.write_file(
               ctx.id,
               "USER.md",
               "- Know his winter shape.\n",
               %{},
               ctx.andrew
             )

    say(ctx, "t-2", "The garden wants water.", nil)
    {:ok, _} = Turn.Run.run(ctx.id, ctx.key, "Hello.", ctx.andrew, turn_ref: "t-after")
    refute given() =~ "# USER.md"

    # Nothing in a common-room turn's ledger is withheld from the house.
    assert {:ok, decision} = Kumbukumbu.delivery_check(ctx.id, nil, "t-after", ctx.house)
    assert decision.withheld == []
  end
end
