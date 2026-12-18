defmodule Oneiroi.Brain.PrivateRecallTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Brain
  alias Oneiroi.Brain.PrivateRecall
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall.Candidate
  alias Oneiroi.Kumbukumbu.ProtectedRecall
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @effective %{
    version: 7,
    proposed_by: :witness,
    agreed_by: :resident,
    state: :in_force,
    full_preview_exception: :resident_private_recall
  }
  @secret "private-lark-922"
  @target "owner:letter/8812"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    Fake.reply("I spent time outside.", for: resident.id)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, _} = Brain.turn(resident.id, key, "garden", actor)
    scope = {:account, witness.id}
    {:ok, _, [message | _]} = Kumbukumbu.transcript(scope, key)

    ctx = %{
      resident_id: resident.id,
      ref: message.turn_ref,
      identity: "transcript/#{key}/#{message.turn_ref}",
      mode: :local_fixture,
      envelope: :protected,
      remaining: 150,
      ranked: true,
      learning: true,
      query: "garden",
      opens: [@target],
      used: [@target]
    }

    candidate = %Candidate{
      kind: "letter",
      citation: @target,
      excerpt: "garden " <> @secret,
      labels: ["sealed"],
      revision: 5
    }

    source = %{
      owner: resident.id,
      candidate: candidate,
      sources: [%{kind: :sealed, parties: [resident.id, "party"], current: true}]
    }

    {:ok,
     actor: Actor.new(:resident, resident.id),
     witness: actor,
     scope: scope,
     key: key,
     ctx: ctx,
     source: source}
  end

  defp enable, do: configure(%{{:brain, :resident_private_memory_enabled} => true})
  defp deliver(c), do: PrivateRecall.deliver(c.actor, c.ctx, @effective, fn -> [c.source] end)

  defp public(c) do
    id = c.ctx.resident_id
    {:ok, preview} = Brain.preview(id, c.key, "garden", c.witness)
    {:ok, _, messages} = Kumbukumbu.transcript(c.scope, c.key)

    rows =
      Scope.run(c.scope, fn ->
        assert Repo.all(ProtectedRecall) == []

        Repo.query!(
          """
          SELECT jsonb_build_object(
            'messages', (SELECT jsonb_agg(m ORDER BY position) FROM kumbukumbu_message m),
            'injections', (SELECT jsonb_agg(i ORDER BY position) FROM kumbukumbu_context_injection i),
            'facts', (SELECT jsonb_agg(u ORDER BY position) FROM kumbukumbu_retrieval_use u),
            'counts', (SELECT jsonb_agg(c ORDER BY target) FROM kumbukumbu_retrieval_count c),
            'edges', (SELECT jsonb_agg(e) FROM kumbukumbu_record_edge e))
          """,
          []
        ).rows
      end)

    Jason.encode!(%{
      preview: preview,
      transcript: Enum.map(messages, &Map.take(&1, [:role, :content])),
      inspector:
        Enum.map(
          Kumbukumbu.injections(c.scope, c.ctx.ref),
          &Map.take(&1, [:label, :tokens, :reason, :text, :cites])
        ),
      learning: Kumbukumbu.retrieval(c.scope, []),
      stored: rows
    })
  end

  defp isolated(c, action) do
    before = public(c)
    result = action.()
    assert before == public(c)
    assert before =~ "I spent time outside."

    for forbidden <- [@secret, @target, "8812-secret", "private_recall", "private_memory"],
        do: refute(before =~ forbidden)

    result
  end

  test "positive 31 sealed-party read and feedback are resident-only", c do
    enable()

    for surface <- [:chat, :work, :household] do
      fixture = %{c | ctx: Map.merge(c.ctx, %{ref: to_string(surface), surface: surface})}
      assert %{"used" => [@target], "read" => [%{"target" => @target}]} = deliver(fixture)
      assert ProtectedRecall.inspect_turn(c.witness, fixture.ctx.ref) == nil

      assert ProtectedRecall.inspect_turn(
               Actor.new(:resident, Ecto.UUID.generate()),
               fixture.ctx.ref
             ) == nil
    end
  end

  test "positive 32 solo recall supplies a reason without requiring speech", c do
    enable()
    solo = %{kind: :solo, owner: c.actor.id, current: true}

    source = %{
      c.source
      | candidate: %{c.source.candidate | kind: "transcript", citation: "owner:transcript/solo/t"},
        sources: [solo]
    }

    assert %{"returned" => [%{"origins" => [_], "target" => "owner:transcript/solo/t"}]} =
             isolated(c, fn -> deliver(%{c | source: source}) end)
  end

  test "negative 32a serialized public payloads and account rows are identical", c do
    enable()
    record = isolated(c, fn -> deliver(c) end)
    assert record == ProtectedRecall.inspect_turn(c.actor, c.ctx.ref)
    assert Jason.encode!(record) =~ @secret
    assert record["tokens"] == 13
    assert record["tokens"] <= c.ctx.remaining
  end

  test "negative 32b no envelope refuses before source access and keeps visible speech", c do
    enable()

    isolated(c, fn ->
      assert :unavailable =
               PrivateRecall.deliver(c.actor, %{c.ctx | envelope: nil}, @effective, fn ->
                 flunk("read")
               end)

      assert %{"read" => [%{"via" => "open"}]} = deliver(c)
    end)
  end

  test "negative 32c private use and read-only feedback leave no public edge", c do
    enable()

    isolated(c, fn ->
      assert %{"steps" => steps} = deliver(c)
      assert map_size(steps) == 2

      assert %{"steps" => empty, "used" => [], "read" => [_]} =
               deliver(%{c | ctx: %{c.ctx | ref: "empty", used: []}})

      assert empty == %{}
    end)
  end

  test "negative 32d unknown or tightened machine sources deny the entire derivative", c do
    enable()

    isolated(c, fn ->
      for {source, i} <-
            Enum.with_index([
              %{},
              %{kind: :solo, owner: c.actor.id, current: false},
              %{kind: :sealed, parties: [], current: true}
            ]) do
        derived = %{c.source | sources: [source | c.source.sources]}

        assert %{"returned" => [], "read" => [], "used" => []} =
                 deliver(%{c | source: derived, ctx: %{c.ctx | ref: "derived#{i}"}})
      end
    end)
  end

  test "positive and negative 32e only an effective express amendment and local gate admit recall",
       c do
    assert :unavailable = deliver(c)
    enable()

    isolated(c, fn ->
      for amendment <- [
            %{version: 6},
            %{state: :declined},
            %{state: :proposed},
            %{state: :pending},
            %{agreed_by: nil},
            %{proposed_by: :resident},
            %{full_preview_exception: nil}
          ] do
        assert :unavailable =
                 PrivateRecall.deliver(c.actor, c.ctx, Map.merge(@effective, amendment), fn ->
                   flunk("private query")
                 end)
      end

      assert :unavailable = deliver(%{c | ctx: %{c.ctx | mode: :live}})
      assert %{"returned" => [_]} = deliver(c)
    end)
  end

  test "positive 42 resident replay restores only the protected plane", c do
    enable()

    isolated(c, fn ->
      original = deliver(c)
      assert original["tokens"] <= 150
      archive = Jason.encode!(original)

      Scope.resident(c.actor.id, fn ->
        row = Repo.get_by!(ProtectedRecall, resident_id: c.actor.id, turn_ref: c.ctx.ref)
        Repo.delete!(row)
        assert ProtectedRecall.inspect_turn(c.actor, c.ctx.ref) == nil

        Repo.insert!(%ProtectedRecall{
          resident_id: c.actor.id,
          turn_ref: c.ctx.ref,
          record: Jason.decode!(archive)
        })
      end)

      assert original == deliver(c)
      assert original == ProtectedRecall.inspect_turn(c.actor, c.ctx.ref)
    end)
  end
end
