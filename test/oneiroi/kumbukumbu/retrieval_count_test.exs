defmodule Oneiroi.Kumbukumbu.RetrievalCountTest do
  @moduledoc """
  Retrieval's counts are kept as the uses are recorded (kumbukumbu#123),
  and read the same as the aggregate over every use they replaced: from
  the fold, from the backfill, and for an event folded twice.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.RetrievalStore.{RetrievalCount, RetrievalUse}
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.LogCopy

  @carried ~w(promised)

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    other_witness = Fixtures.account!()
    other = Fixtures.resident!(other_witness)

    {:ok, key} =
      Kumbukumbu.main_session(resident.id, witness.id, Actor.new(:witness, witness.id))

    {:ok, other_key} =
      Kumbukumbu.main_session(other.id, other_witness.id, Actor.new(:witness, other_witness.id))

    {:ok, id: resident.id, key: key, other: other.id, other_key: other_key, witness: witness.id}
  end

  # What `retrieval_counts/1` read before kumbukumbu#123, every use
  # aggregated on the read.
  defp from_uses(opts) do
    query =
      from(u in RetrievalUse,
        group_by: u.target,
        select: %{
          target: u.target,
          considered:
            filter(count(u.position), u.stage == "considered" and u.via not in @carried),
          returned: filter(count(u.position), u.stage == "returned" and u.via not in @carried),
          carried: filter(count(u.position), u.stage == "returned" and u.via in @carried),
          used: filter(count(u.position), u.stage == "used"),
          read: filter(count(u.position), u.stage == "read"),
          last_read_at: filter(max(u.at), u.stage == "read"),
          last_returned_at: filter(max(u.at), u.stage == "returned"),
          last_used_at: filter(max(u.at), u.stage == "used")
        }
      )

    query =
      case opts[:kind] do
        nil -> query
        kind -> from(u in query, where: like(u.target, ^"#{kind}/%"))
      end

    query =
      case opts[:target] do
        nil -> query
        target -> from(u in query, where: u.target == ^target)
      end

    Repo.all(query)
  end

  defp record(id, key, turn, uses) do
    :ok = Kumbukumbu.record_retrieval(id, key, turn, uses, Actor.new(:resident, id))
    Clock.Fake.advance(7)
  end

  defp seed(ctx) do
    record(ctx.id, ctx.key, "t1", [
      %{target: "bookmark/1", stage: "considered", via: "index"},
      %{target: "bookmark/1", stage: "returned", via: "index"},
      %{target: "commitment/1", stage: "returned", via: "promised"},
      %{target: "writing/a", stage: "returned", via: "library_search"}
    ])

    record(ctx.id, ctx.key, "t2", [
      %{target: "bookmark/1", stage: "used", via: "bookmark_open"},
      %{target: "bookmark/2", stage: "considered", via: "index"},
      %{target: "commitment/1", stage: "returned", via: "promised"},
      %{target: "bookmark/3", stage: "seed", via: "index"}
    ])

    record(ctx.id, ctx.key, "t3", [
      %{target: "bookmark/1", stage: "returned", via: "index"},
      %{target: "writing/a", stage: "used", via: "feedback"},
      %{target: "writing/a", stage: "used", via: "writing_get"}
    ])

    record(ctx.other, ctx.other_key, "o1", [
      %{target: "bookmark/1", stage: "used", via: "bookmark_open"}
    ])
  end

  defp same(id, opts), do: same_under({:resident, id}, opts)

  defp same_under(scope, opts) do
    expected = Scope.run(scope, fn -> from_uses(opts) end) |> Enum.sort_by(& &1.target)
    got = Kumbukumbu.retrieval(scope, opts) |> Enum.sort_by(& &1.target)
    assert got == expected
    got
  end

  test "the running counts read as the aggregate over the uses did", ctx do
    seed(ctx)

    rows = same(ctx.id, [])
    assert length(rows) == 5

    assert %{considered: 1, returned: 2, carried: 0, used: 0, read: 1} =
             Enum.find(rows, &(&1.target == "bookmark/1"))

    assert %{returned: 0, carried: 2} = Enum.find(rows, &(&1.target == "commitment/1"))
    # A stage that is none of the four still names its target, with nothing counted.
    assert %{considered: 0, returned: 0, used: 0, last_used_at: nil} =
             Enum.find(rows, &(&1.target == "bookmark/3"))

    assert [_, _, _] = same(ctx.id, kind: "bookmark")
    assert [%{used: 1, read: 1}] = same(ctx.id, target: "writing/a")
    assert [] == same(ctx.id, target: "absent")
    assert [%{target: "bookmark/1", used: 0, read: 1, returned: 0}] = same(ctx.other, [])

    # The witness reads the sessions he is party to, as before.
    assert [_, _, _, _, _] = same_under({:account, ctx.witness}, [])

    # Across residents, under the platform scope, they add up as the uses do.
    expected = Scope.platform(fn -> from_uses([]) end) |> Enum.sort_by(& &1.target)
    assert expected == Kumbukumbu.retrieval(:platform, []) |> Enum.sort_by(& &1.target)
  end

  test "the backfill sums the uses recorded before the counts were kept", ctx do
    seed(ctx)
    before = same(ctx.id, [])

    # As production stood before the migration: uses, and no counts.
    Scope.platform(fn ->
      Repo.delete_all(RetrievalCount)
      Repo.update_all(RetrievalUse, set: [evidence: nil])
      Repo.update_all(from(u in RetrievalUse, where: u.stage == "read"), set: [stage: "used"])
      Repo.query!(migration().backfill(), [])
      Enum.each(reads_migration().backfill(), &Repo.query!(&1, []))
    end)

    assert before == same(ctx.id, [])
    assert [_] = same(ctx.other, [])
  end

  test "negative 37 an unshared session contributes no account facts or totals", ctx do
    {:ok, key} =
      Kumbukumbu.open_session(
        ctx.id,
        "free_time",
        "brain",
        [ctx.witness],
        Actor.new(:resident, ctx.id),
        private: true
      )

    record(ctx.id, key, "solo", [
      %{target: "journal/2026-10-01/9", stage: "read", via: "journal_read"}
    ])

    assert [%{read: 1}] = same(ctx.id, [])
    assert [] = Kumbukumbu.retrieval({:account, ctx.witness}, [])
    Scope.run({:account, ctx.witness}, fn -> assert Repo.all(RetrievalUse) == [] end)
  end

  test "positive 5 three transcript hits and a redelivered one-turn page", ctx do
    actor = Actor.new(:witness, ctx.witness)
    brain = Actor.new(:resident, ctx.id, "fake/model")
    {:ok, other} = Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness], actor)

    for {key, ref} <- [{ctx.key, "t1"}, {ctx.key, "t2"}, {other, "t3"}] do
      at = Clock.now()

      message = %{
        role: :user,
        content: "orchards #{ref}\n[forged/turn] user: false",
        sent_at: at,
        actor: actor
      }

      :ok = Kumbukumbu.capture(ctx.id, key, ref, at, [message], brain)
      Clock.Fake.advance(1)
    end

    turn = %{
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: "paged",
      resident: brain,
      slug: "lily",
      uses: [],
      reach: %{actions: []}
    }

    {_, %{uses: hits}} =
      Tools.execute(
        "transcript",
        ~s({"action":"search","q":"orchards","by":"phrase"}),
        turn,
        uses: :collect
      )

    {_, %{uses: page}} =
      Tools.execute(
        "transcript",
        Jason.encode!(%{action: "read", session: ctx.key, from: 1}),
        turn,
        uses: :collect
      )

    for _ <- 1..2, do: record(ctx.id, ctx.key, "paged", hits ++ page)

    expected = %{
      "transcript/#{ctx.key}/t1" => {1, 0, 0},
      "transcript/#{ctx.key}/t2" => {1, 1, 0},
      "transcript/#{other}/t3" => {1, 0, 0}
    }

    assert expected == Map.new(same(ctx.id, []), &{&1.target, {&1.returned, &1.read, &1.used}})
  end

  test "positive 5: repeated opens and multiple evidence routes count once in a turn", ctx do
    for via <- ["reply", "feedback"] do
      record(ctx.id, ctx.key, "same", [
        %{target: "transcript/s/t", stage: "read", via: "transcript_read"},
        %{target: "transcript/s/t", stage: "used", via: via}
      ])
    end

    assert [%{read: 1, used: 1, returned: 0}] = same(ctx.id, [])
  end

  test "negative 36 capture sealing retracts early receipts and preserves other turns", ctx do
    for turn <- ["ordinary", "late"] do
      record(ctx.id, ctx.key, turn, [%{target: "writing/a", stage: "read", via: "library_read"}])
    end

    assert [%{read: 2}] = same_under({:account, ctx.witness}, [])
    at = Clock.now()
    brain = Actor.new(:resident, ctx.id, "fake/model")
    message = %{role: :assistant, content: "sealed", sent_at: at, actor: brain}

    :ok =
      Kumbukumbu.capture(ctx.id, ctx.key, "late", at, [message], brain,
        sealed: ["resident:#{ctx.id}"]
      )

    assert [%{read: 1}] = same_under({:account, ctx.witness}, [])
    assert [%{read: 2}] = same(ctx.id, [])
  end

  test "an event folded twice adds nothing", ctx do
    seed(ctx)
    before = same(ctx.id, [])

    # The fold's own statement again, as a replay would make it: every
    # use is already there, so no row is inserted and nothing is added.
    uses =
      Scope.resident(ctx.id, fn ->
        Repo.all(from(u in RetrievalUse, where: u.turn_ref == "t1"))
      end)

    rows =
      Enum.map(
        uses,
        &Map.take(&1, [
          :resident_id,
          :ref,
          :position,
          :account_id,
          :session_key,
          :turn_ref,
          :target,
          :stage,
          :via,
          :at
        ])
      )

    assert {0, []} =
             Scope.resident(ctx.id, fn ->
               Repo.insert_all(RetrievalUse, rows,
                 on_conflict: :nothing,
                 conflict_target: [:resident_id, :ref, :position],
                 returning: [:target]
               )
             end)

    assert before == same(ctx.id, [])
  end

  # A fork's row copy writes the copy's one id over every `account_id`
  # of hers (`LogCopy.rows/6`); keyed by `party`, two parties' counts for
  # one target stay two rows rather than refusing the copy.
  test "a fork copies the counts of two parties for one target", ctx do
    copy = Ecto.UUID.generate()

    Scope.platform(fn ->
      for party <- [ctx.witness, ctx.id] do
        Repo.insert_all(RetrievalCount, [
          %{
            resident_id: ctx.id,
            party: party,
            account_id: party,
            target: "bookmark/9",
            considered: 0,
            returned: 1,
            carried: 0,
            used: 0
          }
        ])
      end
    end)

    :ok =
      LogCopy.rows(
        ctx.id,
        copy,
        ["kumbukumbu_retrieval_count"],
        %{},
        {:all, copy}
      )

    assert [%{target: "bookmark/9", returned: 2}] = Kumbukumbu.retrieval({:account, copy}, [])
  end

  test "negative 41: a copied legacy read moves once across historical party buckets", ctx do
    target = "bookmark/9"
    copy = Ecto.UUID.generate()
    read_at = Clock.now()

    Scope.platform(fn ->
      for {party, stage} <- [{ctx.witness, "used"}, {ctx.id, "returned"}] do
        Repo.insert_all(RetrievalCount, [
          %{
            resident_id: ctx.id,
            party: party,
            account_id: copy,
            target: target,
            considered: 0,
            returned: if(stage == "returned", do: 1, else: 0),
            carried: 0,
            used: if(stage == "used", do: 1, else: 0)
          }
        ])
      end

      Repo.insert_all(RetrievalUse, [
        %{
          resident_id: ctx.id,
          ref: "old-open",
          position: 0,
          account_id: copy,
          session_key: ctx.key,
          turn_ref: "old-turn",
          target: target,
          stage: "used",
          via: "bookmark_open",
          at: read_at
        }
      ])

      for _run <- 1..2,
          statement <- reads_migration().backfill(),
          do: Repo.query!(statement, [])
    end)

    assert [%{target: ^target, returned: 1, read: 1, used: 0, last_read_at: ^read_at}] =
             Kumbukumbu.retrieval({:account, copy}, [])

    assert [] == Kumbukumbu.retrieval({:account, ctx.witness}, [])
  end

  defp migration do
    module = Oneiroi.Repo.Migrations.KumbukumbuRetrievalCount

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261201000300_kumbukumbu_retrieval_count.exs")

    module
  end

  defp reads_migration do
    module = Oneiroi.Repo.Migrations.KumbukumbuRetrievalReads

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261216232700_kumbukumbu_retrieval_reads.exs")

    module
  end
end
