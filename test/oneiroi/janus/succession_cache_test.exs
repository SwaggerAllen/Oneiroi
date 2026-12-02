defmodule Oneiroi.Janus.SuccessionCacheTest do
  @moduledoc """
  The succession fixture's stage cache (`Oneiroi.Fixtures.Succession.Cache`):
  a restore leaves exactly what the walk wrote, ids aside, in every
  table, the event store and her repositories; a test that is not
  pristine walks live.
  """
  use Oneiroi.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Fixtures.Succession.Cache
  alias Oneiroi.Janus

  # A real walk to its farewell (the fork, the copy, both consents), a
  # dry run screened, and a solo house with its pool finished.
  @cases [
    {:farewell, []},
    {:screened, [dry_run: true, models: ~w(fake/model fake/dear)]},
    {:pooled, [solo: true, finish_pool: true]}
  ]

  # Each walked once, in a sandbox of its own that is rolled back, so
  # every test below restores.
  setup_all do
    for {stage, opts} <- @cases do
      owner = Sandbox.start_owner!(Oneiroi.Repo, shared: true)
      Succession.at(stage, opts)
      Sandbox.stop_owner(owner)
    end

    :ok
  end

  for {stage, opts} <- @cases do
    test "#{stage} #{inspect(opts)}: restored under fresh ids, the walk's state exactly" do
      ctx = Succession.at(unquote(stage), unquote(opts))
      assert Process.get({Cache, :restored})
      assert :ok = Cache.verify!(ctx)
    end
  end

  test "the cache walks the fixture's own stages, in its order" do
    assert Cache.stages() == Succession.stages()
  end

  test "a restore takes fresh ids and goes on through the real commands" do
    a = Succession.at(:farewell)
    assert %{state: "farewell"} = Janus.succession(a.id)
    :ok = Janus.final_answer(a.id, true, "Go ahead.", a.lily.actor)
    assert %{state: "rolling"} = Janus.succession(a.id)
  end

  test "a test that already wrote a row walks live, never from the cache" do
    Fixtures.account!()
    Process.delete({Cache, :restored})
    ctx = Succession.at(:pooled, solo: true, finish_pool: true)
    refute Process.get({Cache, :restored})
    assert %{state: "forked"} = Janus.succession(ctx.id)
  end
end
