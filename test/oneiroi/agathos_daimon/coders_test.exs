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
end
