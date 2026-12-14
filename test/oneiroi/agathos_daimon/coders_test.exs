defmodule Oneiroi.AgathosDaimon.CodersTest do
  @moduledoc """
  Her coders (sunna#217, sunna#218): the runtimes a coder adapter stands
  for, and the roles while her witness has set none, derived from her
  coder adapters in the order first registered.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    {:ok, id: resident.id, actor: Actor.new(:witness, witness.id)}
  end

  test "a coder adapter stands for its runtime; any other adapter for none" do
    assert AgathosDaimon.coder_runtimes() == ["claude-code", "codex"]
    assert AgathosDaimon.adapter_runtime("coder-codex") == "codex"
    assert AgathosDaimon.adapter_runtime("coder-claude-code") == "claude-code"
    assert AgathosDaimon.adapter_runtime("coding-agent") == "claude-code"
    assert AgathosDaimon.adapter_runtime("coder-openclaw") == nil
    assert AgathosDaimon.adapter_runtime("scrape") == nil
    assert AgathosDaimon.adapter_runtime(nil) == nil
  end

  test "never set, one coder is primary with no secondary; none is no primary", ctx do
    assert %{primary: nil, secondaries: [], fallback: true, cap: 4, set: false, limited: %{}} =
             AgathosDaimon.coders(ctx.id)

    {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "coding-agent", "brain", ctx.actor)
    {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "scrape", "reader", ctx.actor)

    assert %{primary: "claude-code", secondaries: [], set: false} = AgathosDaimon.coders(ctx.id)
  end

  test "never set, the first registered is primary and the later ones secondary", ctx do
    {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "coder-codex", "brain", ctx.actor)
    Clock.Fake.advance(60)
    {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "coder-claude-code", "brain", ctx.actor)

    assert %{primary: "codex", secondaries: ["claude-code"]} = AgathosDaimon.coders(ctx.id)

    # A revoked coder is no coder.
    :ok = AgathosDaimon.revoke_adapter(ctx.id, "coder-codex", ctx.actor)
    assert %{primary: "claude-code", secondaries: []} = AgathosDaimon.coders(ctx.id)
  end

  describe "her witness sets the roles (sunna#218)" do
    test "the whole record, and it stands over registration order", ctx do
      {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "coder-codex", "brain", ctx.actor)
      {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "coder-claude-code", "brain", ctx.actor)

      roles = %{primary: "claude-code", secondaries: ["codex"], fallback: false, cap: 2}
      assert :ok = AgathosDaimon.set_coders(ctx.id, roles, ctx.actor)

      assert %{primary: "claude-code", secondaries: ["codex"], fallback: false, cap: 2, set: true} =
               AgathosDaimon.coders(ctx.id)

      # The same record again records nothing new and stands.
      assert :ok = AgathosDaimon.set_coders(ctx.id, roles, ctx.actor)
    end

    test "only her witness sets them, and bad values are refused naming the check", ctx do
      ok = %{primary: "codex", secondaries: [], fallback: true, cap: 4}

      assert {:error, %{kind: :agathos_daimon_not_witnessed}} =
               AgathosDaimon.set_coders(ctx.id, ok, Actor.new(:resident, ctx.id))

      for bad <- [
            %{ok | primary: "openclaw"},
            %{ok | secondaries: ["codex"]},
            %{ok | secondaries: ["claude-code", "codex"]},
            %{ok | cap: 0},
            %{ok | cap: 17},
            %{ok | fallback: "yes"}
          ] do
        assert {:error, %{kind: :agathos_daimon_coders_invalid}} =
                 AgathosDaimon.set_coders(ctx.id, bad, ctx.actor)
      end
    end
  end

  describe "a limited secondary (sunna#218)" do
    test "recorded once, kept since, cleared by its reset or her witness", ctx do
      reset = DateTime.add(Clock.now(), 3600, :second)
      limit = %{runtime: "codex", reset: reset, delegation_id: "d1"}

      assert :ok = AgathosDaimon.record_secondary_limited(ctx.id, limit, Actor.platform())

      assert %{limited: %{"codex" => %{reset: ^reset, since: since}}} =
               AgathosDaimon.coders(ctx.id)

      Clock.Fake.advance(60)
      assert :ok = AgathosDaimon.record_secondary_limited(ctx.id, limit, Actor.platform())
      assert %{limited: %{"codex" => %{since: ^since}}} = AgathosDaimon.coders(ctx.id)

      assert {:error, %{kind: :agathos_daimon_not_witnessed}} =
               AgathosDaimon.clear_secondary_limited(ctx.id, "codex", "witness", Actor.platform())

      assert :ok = AgathosDaimon.clear_secondary_limited(ctx.id, "codex", "witness", ctx.actor)
      assert %{limited: limited} = AgathosDaimon.coders(ctx.id)
      assert limited == %{}

      assert {:error, %{kind: :agathos_daimon_coders_not_limited}} =
               AgathosDaimon.clear_secondary_limited(ctx.id, "codex", "witness", ctx.actor)
    end

    test "the sweep clears those whose reset came", ctx do
      reset = DateTime.add(Clock.now(), 60, :second)

      :ok =
        AgathosDaimon.record_secondary_limited(
          ctx.id,
          %{runtime: "codex", reset: reset},
          Actor.platform()
        )

      assert [] = AgathosDaimon.coder_limits_due(Clock.now())
      Clock.Fake.advance(120)
      assert [%{runtime: "codex"}] = AgathosDaimon.coder_limits_due(Clock.now())
    end
  end

  describe "the rename (sunna#217; examples 3 and 47)" do
    test "coding-agent becomes coder-claude-code, its token kept; registering coder-codex leaves it working",
         ctx do
      {:ok, token} = AgathosDaimon.register_adapter(ctx.id, "coding-agent", "brain", ctx.actor)

      assert ctx.id in AgathosDaimon.rename_coding_agents()
      assert [] == AgathosDaimon.rename_coding_agents()

      assert {:ok, %{adapter: "coder-claude-code", resident_id: id}} =
               AgathosDaimon.authenticate_adapter(token)

      assert id == ctx.id

      {:ok, _codex} = AgathosDaimon.register_adapter(ctx.id, "coder-codex", "brain", ctx.actor)
      assert {:ok, %{adapter: "coder-claude-code"}} = AgathosDaimon.authenticate_adapter(token)
      assert %{primary: "claude-code", secondaries: ["codex"]} = AgathosDaimon.coders(ctx.id)
    end
  end
end
