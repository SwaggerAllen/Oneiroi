defmodule Oneiroi.Seshat.IndexRefusalTest do
  @moduledoc """
  One file whose index rows the store refuses is that file's alone
  (seshat/library#4): the batch's other files and later writes are
  indexed, and the file is named in the run by its path with the store's
  code. Before, its group rolled back and every later run failed on it,
  so her newer files stayed unindexed behind it. The refusal is forced by
  a trigger naming her rows alone; no network.
  """
  # The refusal is a trigger committed outside the sandbox, on tables
  # every test writes; run alone, so none of them waits on its DDL.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo.Migrator
  alias Oneiroi.Seshat

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok,
     id: resident.id,
     actor: actor,
     brain: Actor.new(:resident, resident.id, "fake/model"),
     dir: dir}
  end

  # The store refuses rows for two paths no other test writes: a chunk
  # of the first, and an update to the second's document row once its
  # title is `Rye`. Triggers the migrator's role installs, since the
  # application role may not, before any test's transaction holds a lock
  # on their tables, and drops once the module's tests are done.
  @oats "writing/refused-oats.md"
  @rye "writing/refused-rye.md"
  @triggers [
    {"test_refuse_chunk", "seshat_chunk", "INSERT", "NEW.path = '#{@oats}'"},
    {"test_refuse_document", "seshat_document", "UPDATE",
     "NEW.path = '#{@rye}' AND NEW.title = 'Rye'"}
  ]

  setup_all do
    as_migrator(
      for {name, table, event, condition} <- @triggers do
        [
          """
          CREATE OR REPLACE FUNCTION #{name}() RETURNS trigger AS $$
          BEGIN RAISE EXCEPTION 'refused by the test' USING ERRCODE = 'check_violation'; END
          $$ LANGUAGE plpgsql
          """,
          "DROP TRIGGER IF EXISTS #{name} ON #{table}",
          "CREATE TRIGGER #{name} BEFORE #{event} ON #{table} FOR EACH ROW WHEN (#{condition}) EXECUTE FUNCTION #{name}()"
        ]
      end
      |> List.flatten()
    )

    on_exit(fn ->
      as_migrator(
        Enum.flat_map(@triggers, fn {name, table, _event, _condition} ->
          ["DROP TRIGGER IF EXISTS #{name} ON #{table}", "DROP FUNCTION IF EXISTS #{name}()"]
        end)
      )
    end)
  end

  defp as_migrator(statements) do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Enum.each(statements, &Migrator.query!(&1, []))
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end

  test "a file whose index rows the store refuses is named by path; the batch's others and a later write are indexed",
       ctx do
    id = ctx.id
    File.mkdir_p!(Path.join(ctx.dir, "writing"))

    for w <- ~w(spelt barley refused-oats refused-rye),
        do: File.write!(Path.join(ctx.dir, "writing/#{w}.md"), "# #{w}\n\nAll about #{w}.")

    assert {:ok, %{adopted: [_, _, _, _], indexed: true}} = Seshat.adopt_all(id, ctx.actor)

    assert [%{outcome: "ok", refused: refused, reason: reason} | _] = Seshat.index_runs(id, 10)
    assert refused == %{@oats => "check_violation"}
    assert reason =~ "1 file(s)"
    refute reason =~ "refused-oats"

    docs = Map.new(Seshat.documents(id), &{&1.path, &1})

    for w <- ~w(spelt barley refused-rye),
        do: assert(%DateTime{} = docs["writing/#{w}.md"].indexed_at)

    assert is_nil(docs[@oats].indexed_at)

    assert {:ok, [%{path: "writing/spelt.md"} | _], _} =
             Seshat.search(id, "all about spelt", ctx.brain)

    # A later write is indexed; the refused file is tried again and named again.
    assert {:ok, %{indexed: true}} =
             Seshat.write(id, "writing/later.md", "# Later\n\nAfter.", ctx.brain)

    assert %{indexed_at: %DateTime{}} =
             Enum.find(Seshat.documents(id), &(&1.path == "writing/later.md"))

    assert [%{outcome: "ok", refused: %{@oats => _}} | _] = Seshat.index_runs(id, 10)

    # A metadata-only change the store refuses is that file's alone too.

    File.write!(
      Path.join(ctx.dir, @rye),
      "---\ntitle: Rye\n---\n# refused-rye\n\nAll about refused-rye."
    )

    assert {:ok, %{refused: refused}} = Seshat.index(id, ctx.actor)
    assert Enum.sort(Map.keys(refused)) == [@oats, @rye]
  end
end
