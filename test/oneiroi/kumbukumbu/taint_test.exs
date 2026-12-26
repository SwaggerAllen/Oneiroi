defmodule Oneiroi.Kumbukumbu.TaintTest do
  @moduledoc """
  Taint through derived material (kumbukumbu#84; Lily's letters #1519,
  #1524): what her turn writes keeps the labels of the context that
  wrote it, never its words, and reading it brings them into the reading
  turn's ledger. What kept none (written before) is unclassified, never
  inferred; a letter of the witness or the platform is the common room.
  """
  # Sync: failed once in a full async run (a file read came back unclassified-as-allowed); not yet explained.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(recovery garden))
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(id)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    ctx = %{
      id: id,
      key: key,
      andrew: andrew,
      lily: Actor.new(:resident, id),
      recovery: %{"person" => "account:" <> witness.id, "domain" => "recovery"},
      house: Kumbukumbu.audience("household", Gaia.household_of(andrew))
    }

    say(ctx, "t-1", "The meeting at noon, ninety days.", "recovery")
    {:ok, ctx}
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

  defp run(ctx, name, args, ref),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: ref,
        resident: ctx.lily
      })

  # What the reading turn alone holds: no window of its own, only what
  # it read, against the house.
  defp reading_turn(ctx, ref), do: Kumbukumbu.delivery_check(ctx.id, nil, ref, ctx.house)

  test "a journal row keeps its turn's labels; reading it brings them into the reading turn",
       ctx do
    assert run(ctx, "journal_add", %{kind: "note", text: "A long walk."}, "t-write") =~ "Added"

    %{entries: [entry]} = Seshat.journal_day(ctx.id, Oneiroi.Sunna.today(ctx.id).day)
    assert entry.turn_ref == "t-write"
    assert ctx.recovery in entry.labels
    refute inspect(entry.labels) =~ "ninety"

    assert {:ok, _} = reading_turn(ctx, "t-read")
    run(ctx, "journal_read", %{day: entry.day}, "t-read")

    assert {:error, %{details: d}} = reading_turn(ctx, "t-read")
    assert "recovery" in d[:conflicts]
  end

  test "her letter keeps her turn's labels; the witness's is the common room", ctx do
    assert run(ctx, "letter_send", %{to: "house", text: "Noted for later."}, "t-write") =~ "Sent"
    {:ok, _} = Kumbukumbu.send_letter(ctx.id, nil, %{to: "house", text: "From him."}, ctx.andrew)

    [hers, his] = Enum.sort_by(Kumbukumbu.letters(ctx.id), & &1.number)
    assert hers.turn_ref == "t-write"
    assert ctx.recovery in hers.labels
    assert his.labels == [%{"kind" => "common_room"}]
  end

  test "a file read brings in the context that wrote it; one written before is unclassified",
       ctx do
    run(ctx, "document_write", %{path: "design/walk.md", content: "A long walk.\n"}, "t-write")
    run(ctx, "library_read", %{path: "design/walk.md"}, "t-read")
    assert {:error, %{details: d}} = reading_turn(ctx, "t-read")
    assert "recovery" in d[:conflicts]

    {:ok, _} = Seshat.write(ctx.id, "design/old.md", "Old words.\n", ctx.lily)
    run(ctx, "library_read", %{path: "design/old.md"}, "t-old")
    assert {:error, %{details: d}} = reading_turn(ctx, "t-old")
    assert "unclassified" in d[:conflicts]
  end

  defp researcher_default(value) do
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:kumbukumbu, :researcher_default}, value))
  end

  defp ask(ctx, ref),
    do: run(ctx, "research_ask", %{question: "When do the meetings run over the holidays?"}, ref)

  test "the researcher is an audience: by default a recovery turn asks freely, and its answers keep the asking ledger",
       ctx do
    Oneiroi.Xenia.set_reader_sites(ctx.id, [], ["https://example.org"], ctx.andrew)

    assert ask(ctx, "t-ask") =~ "Asked as research #1"
    ledger = Seshat.research(ctx.id, 1).ledger
    assert Enum.any?(ledger, &(&1["labels"] == [ctx.recovery]))
  end

  test "the researcher's default flipped to deny: a recovery turn's question is refused, the domain named",
       ctx do
    Oneiroi.Xenia.set_reader_sites(ctx.id, [], ["https://example.org"], ctx.andrew)
    researcher_default("deny")

    said = ask(ctx, "t-ask")
    assert said =~ "withheld by policy"
    assert said =~ "researcher:reader"
    assert said =~ "recovery"
    assert Seshat.research(ctx.id, 1) == nil
  end

  test "a domain's own policy decides first: recovery denied to the researcher", ctx do
    Oneiroi.Xenia.set_reader_sites(ctx.id, [], ["https://example.org"], ctx.andrew)

    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{
          "domain_policies" => [
            %{
              "domain" => ctx.recovery,
              "default" => "deny",
              "deny" => [%{"kind" => "researcher", "id" => "*"}]
            }
          ]
        },
        "",
        "not even the researcher",
        ctx.andrew
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, v, "agreed", ctx.lily)
    assert ask(ctx, "t-ask") =~ "withheld by policy"
  end

  test "a portrait is read claim by claim: each by what it cites; a house-bound turn reads it whole, and only a composition for the house withholds the recovery claim",
       ctx do
    # Two turns with refs of the real shape, one in recovery, one in the common room.
    say(ctx, "abcdefghijklmnop", "The meeting at noon.", "recovery")
    say(ctx, "ABCDEFGHIJKLMNOP", "The garden at noon.", nil)

    {:ok, "portraits"} = Seshat.define_kind(ctx.id, %{"kind" => "portraits"}, nil, ctx.andrew)

    {:ok, _} =
      Seshat.write(
        ctx.id,
        "portraits/ray.md",
        "# Ray\n\n- **At the meeting.** He spoke first. (turn abcdefghijklmnop.)\n\n- **In the garden.** He brought seeds. (turn ABCDEFGHIJKLMNOP.)\n",
        ctx.lily
      )

    # Her own read: the recovery claim's label joins the turn.
    assert run(ctx, "library_read", %{path: "portraits/ray.md"}, "t-read") =~ "He spoke first."
    assert {:error, %{details: d}} = reading_turn(ctx, "t-read")
    assert d[:conflicts] == ["recovery"]

    # An ordinary turn whose answer goes to the house reads every claim
    # (kumbukumbu/audience#11): the recovery claim joins its ledger, and
    # its words to the house are decided when they are written.
    whole =
      Tools.run("library_read", Jason.encode!(%{path: "portraits/ray.md"}), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: "t-wake",
        resident: ctx.lily,
        audience: ctx.house
      })

    assert whole =~ "He spoke first."
    refute whole =~ "withheld"
    assert {:error, %{details: d}} = reading_turn(ctx, "t-wake")
    assert d[:conflicts] == ["recovery"]

    # A composition made for the house on purpose (kumbukumbu/audience#10):
    # that claim withheld and cited in place.
    said =
      Tools.run("library_read", Jason.encode!(%{path: "portraits/ray.md"}), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: "t-house",
        resident: ctx.lily,
        audience: ctx.house,
        composed_for: ctx.house
      })

    refute said =~ "He spoke first."
    assert said =~ "He brought seeds."
    assert said =~ "(withheld: portraits/ray.md#2, in conflict with this audience: recovery)"
    assert {:ok, _} = reading_turn(ctx, "t-house")
    {[projected], _} = NounBook.read(ctx.id, ctx.house, :outside)
    refute Jason.encode!(projected) =~ "withheld"
    refute Jason.encode!(projected) =~ "He spoke first"
    assert Jason.encode!(projected) =~ "He brought seeds"
  end
end
