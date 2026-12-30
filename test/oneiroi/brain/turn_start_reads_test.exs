defmodule Oneiroi.Brain.TurnStartReadsTest do
  @moduledoc """
  What a coder's turn-start reads (kumbukumbu/retrieval#7, sima-qian#93):
  never every bookmark, the pins, the ranked index, the madeleine and its
  refresh, the citations and the habits each reading what they need;
  each anchor turn's domain off one of its messages;
  the vector indexes compared and probed without loading an embedding;
  every budget's spend in one read. In production on 2026-12-18 the hook
  took 20 to 23 seconds and timed out its client, 760 to 870 statements
  a turn, the bookmarks and their domains read three times over and each
  read reaching every message of every anchor turn.
  """
  # Sync: the probe counts the node's statements from this process, and
  # the turn folds on the test's connection.
  use Oneiroi.DataCase, async: false

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model

  # Measured at 454 with kumbukumbu#198 on this seed, and at 474 with
  # the citation walk (kumbukumbu#181) added: its readable-bookmark,
  # domain and audience reads, a fixed set per turn that takes the
  # turn's bookmark read. At 492 with the repository's reads (the noun
  # book, the documents' words, the pins) and each paragraph's scans
  # kept out of the recall's ranking transaction: three more
  # transactions' begin, scope and commit, against 483. At 504 with the
  # house's part of recall (seshat/household#4): one membership and contract read
  # in a transaction of its own, the house's units then loaded from its
  # repository outside it, against 497. The bound leaves room for a read
  # or two, not for a read per bookmark. With no bookmark read whole
  # (kumbukumbu/retrieval#7) the pins, the madeleine's nearest and the
  # shown bookmarks' citations each read their own few, in place of the
  # three whole reads. With the house's units and her noun entries read
  # by what the evidence names (seshat/household#5, seshat/library#2),
  # their rows in place of the repository's whole reads. At 551 (575 with
  # a cold face) with the splat (kumbukumbu/retrieval#11, #14): one
  # admission read per hop it takes, each record read once a run, in one
  # transaction a hop, in place of the citation walk's fixed set. At 599
  # with a cold face once the graph reaches every admitted kind
  # (kumbukumbu/traversal#5): each hop's authored links and learned
  # connections between kinds, and the nouns citing a record read by
  # what their entries cite, a fixed few a hop. At 630 with a cold face
  # once the first branch follows citations both ways
  # (kumbukumbu/edges#2): each hop's inward links read beside its
  # outward ones, a fixed few more a hop. At 654 with a cold face once
  # every bounded read runs in a savepoint of its own (apsu#83), so a
  # read cancelled outside its statements' own leaves the turn's
  # transaction usable: its savepoint and its release, two a bounded
  # read. At 662 with a cold face (654 without the event nouns) with
  # event memory's come-round notice (kumbukumbu/memory#20): her event
  # nouns found by their recorded entries and read by name, eight
  # statements a turn.
  @budget 668

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, main} = Kumbukumbu.main_session(id, witness.id, actor)
    Model.clear()
    on_exit(fn -> Model.clear(for: id) end)
    Model.reply("I hear you.", for: id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, main, "hello from the garden", actor)

    for n <- 1..30 do
      attrs = %{
        session_key: main,
        anchor_ref: ref,
        line: "bookmark #{n} " <> String.duplicate("heron ", 12)
      }

      {:ok, ^n} = Kumbukumbu.add_bookmark(id, attrs, Actor.new(:resident, id, "fake/model"))
      if rem(n, 10) == 0, do: :ok = Kumbukumbu.pin_bookmark(id, n, brain)
    end

    {:ok, key} =
      Kumbukumbu.open_adapter(id, "coder-claude", [witness.id], brain,
        runtime: "claude-code",
        label: "lily-code"
      )

    # The first turn embeds the bookmarks; the one measured embeds nothing new.
    {:ok, _turn} = Oneiroi.Brain.adapter_turn(id, key, "the heron", brain, runtime: "claude-code")
    {:ok, id: id, brain: brain, key: key}
  end

  defp turn(ctx),
    do:
      Oneiroi.Brain.adapter_turn(ctx.id, ctx.key, "the heron by the water", ctx.brain,
        runtime: "claude-code"
      )

  test "the turn never reads every bookmark, and reads each anchor's domain off one message",
       ctx do
    {{:ok, turn}, statements} = statements(fn -> turn(ctx) end)

    assert turn.text =~ "# Pinned"

    # Once for each part that reads bookmarks for their domains (the pins
    # and the madeleine's nearest), and once for each section whose pieces
    # label the lines it shows: the pins, the index, the exploration and
    # the madeleine; and once for each hop the splat's admission takes
    # (kumbukumbu/retrieval#14), two on this seed, each record once.
    domain_reads = Enum.filter(statements, &(&1 =~ "FROM unnest" and &1 =~ "kumbukumbu_message"))
    assert length(domain_reads) <= 8, "the bookmarks' domains read #{length(domain_reads)} times"

    refute Enum.any?(statements, &(&1 =~ "DISTINCT ON" and &1 =~ "kumbukumbu_message")),
           "an anchor turn's every message was read for its domain"

    whole =
      Enum.filter(
        statements,
        &(&1 =~ ~r/FROM "kumbukumbu_bookmark" AS k0 (WHERE \S+ = \S+ )?ORDER BY k0."number" DESC/)
      )

    # None (kumbukumbu/retrieval#7): three before it, the turn's own, the
    # madeleine's refresh of what to embed and the habits' read of the
    # pins, and six before the turn read them once (kumbukumbu#198).
    assert whole == [], "every bookmark read #{length(whole)} times"
  end

  test "the vector indexes are compared and probed without loading their embeddings, and the budgets are one read",
       ctx do
    {{:ok, _turn}, statements} = statements(fn -> turn(ctx) end)

    refute Enum.any?(
             statements,
             &(&1 =~ ~r/"embedding".* FROM "(kumbukumbu|ethos)_vector" AS [ek]0 ORDER BY/)
           ),
           "a whole vector index was loaded with its embeddings"

    spent = Enum.filter(statements, &(&1 =~ "nisaba_usage" and &1 =~ "sum("))
    assert length(spent) <= 1, "the budgets' spend read #{length(spent)} times"
  end

  test "the turn stays under its statement budget with a cold bookmark face", ctx do
    configure(%{{:kumbukumbu, :report_face_similarity} => 0.9})

    args = %{
      kind: "not_found",
      reason: "found_later",
      what: "the heron by the water",
      looked_named: ["the river"],
      found: "bookmark/1",
      account: "I missed a bird."
    }

    t = %{session_key: ctx.key, turn_ref: "file"}
    actor = Actor.new(:resident, ctx.id, "fake/model")
    {:ok, %{preview: p}} = Oneiroi.Seshat.memory_report(ctx.id, args, actor, t)
    {:ok, _} = Oneiroi.Seshat.memory_report(ctx.id, Map.put(args, :confirm, p.confirm), actor, t)
    assert_statements(@budget, fn -> {:ok, _turn} = turn(ctx) end)
    assert [%{face_vector: [_ | _]}] = Oneiroi.Seshat.memory_filings(ctx.id)
  end

  test "the turn stays under its statement budget", ctx do
    assert_statements(@budget, fn -> {:ok, _turn} = turn(ctx) end)
  end
end
