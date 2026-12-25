defmodule Oneiroi.Brain.PrivateRecallTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Live.Progress
  alias Oneiroi.Brain.Plugins.PrivateRecall
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Kumbukumbu.Retrieval.ProtectedRecall
  alias Oneiroi.Kumbukumbu.Retrieval.RecallReceipts
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.{Export, ProtectedArchive, Readable}
  alias OneiroiWeb.{ConversationController, ConversationJSON}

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
    owner = self()

    Fake.script(
      fn request ->
        send(owner, {:provider, Jason.encode!(request.messages)})
        {:ok, "I spent time outside."}
      end,
      for: resident.id
    )

    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, _} = Brain.turn(resident.id, key, "garden", actor)
    assert_received {:provider, request}
    refute request =~ @secret
    scope = {:account, witness.id}
    {:ok, _, [message | _]} = Kumbukumbu.transcript(scope, key)

    ctx = %{
      resident_id: resident.id,
      ref: message.turn_ref,
      identity: "transcript/#{key}/#{message.turn_ref}",
      mode: :local_fixture,
      surface: :chat,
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
      revision: 5,
      # Relevance is semantic or cited evidence, never the words
      # (kumbukumbu#236): the fixture's letter is near the query.
      semantic: 0.9
    }

    other = Ecto.UUID.generate()

    source = %{
      owner: resident.id,
      candidate: candidate,
      vector: %{owner: resident.id, current: true, authorized: true},
      body: "8812-secret " <> @secret,
      sources: [%{kind: :sealed, parties: [resident.id, other], current: true}]
    }

    {:ok,
     actor: Actor.new(:resident, resident.id),
     witness: actor,
     scope: scope,
     key: key,
     other: other,
     ctx: ctx,
     source: source}
  end

  defp enable, do: configure(%{{:brain, :resident_private_memory_enabled} => true})
  defp deliver(c), do: PrivateRecall.deliver(c.actor, c.ctx, @effective, fn -> [c.source] end)

  defp public(c) do
    id = c.ctx.resident_id
    {:ok, preview} = Brain.preview(id, c.key, "garden", c.witness)
    {:ok, _, messages} = Kumbukumbu.transcript(c.scope, c.key)

    {:ok, prefix} = Brain.adapter_prefix(id, runtime: "claude-code")

    conn =
      Phoenix.ConnTest.build_conn()
      |> Plug.Conn.assign(:principal, %Oneiroi.Gaia.Principal{
        account_id: c.witness.id,
        via: :session
      })

    api = ConversationController.show(conn, %{"key" => c.key}).resp_body
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("conversation-#{id}-#{c.key}")

    lines =
      events
      |> Enum.with_index(1)
      |> Enum.map(fn {e, n} ->
        Export.line(e, n, id) |> Jason.decode!()
      end)

    replay = Readable.render(lines) |> Map.new()
    assert Jason.encode!(replay) =~ "I spent time outside."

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
      receipt: Progress.of(id, c.key),
      adapter: prefix,
      api: api,
      replay: replay,
      events: lines,
      transcript: Enum.map(messages, &Map.take(&1, [:role, :content])),
      inspector:
        Enum.map(
          Kumbukumbu.injections(c.scope, c.ctx.ref),
          &ConversationJSON.injection/1
        ),
      learning: Kumbukumbu.retrieval(c.scope, []),
      stored: rows
    })
  end

  defp isolated(c, action) do
    before = public(c)
    {result, log} = ExUnit.CaptureLog.with_log(action)
    refute log =~ @secret
    refute log =~ @target
    refute_received {:provider, _}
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

      assert %{
               "used" => [@target],
               "read" => [%{"target" => @target}],
               "returned" => [%{"target" => @target}]
             } =
               isolated(c, fn -> deliver(fixture) end)

      assert ProtectedRecall.inspect_turn(c.witness, fixture.ctx.ref) == nil
      assert ProtectedRecall.inspect_turn(Actor.new(:resident, c.other), fixture.ctx.ref) == nil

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

  test "negative 32a protected open, refusal and silence share ordinary thinking receipts", c do
    enable()
    owner = self()
    id = c.actor.id
    :ok = PubSub.subscribe(:brain, :session)

    for {envelope, words} <- [
          {nil, "I spent time outside."},
          {:protected, "What shall we plant?"},
          {:protected, ""}
        ] do
      Fake.script(
        fn request ->
          %{turn_ref: ref} = Progress.of(id, c.key)
          ctx = %{c.ctx | envelope: envelope, ref: ref, identity: "transcript/#{c.key}/#{ref}"}
          result = deliver(%{c | ctx: ctx})
          send(owner, {:local, result, Jason.encode!(request.messages)})
          {:ok, words}
        end,
        for: id
      )

      assert {:ok, %{turn_ref: ref}} = Brain.turn(id, c.key, "garden", c.witness)
      assert_received {:local, result, wire}
      refute wire =~ @secret
      refute wire =~ @target

      if envelope do
        assert %{"read" => [%{"target" => @target}]} = result
      else
        assert :unavailable = result
      end

      assert_received {:oneiroi, _, {^id, _, {:status, ^ref, "thinking", nil}}, _}
      refute_received {:oneiroi, _, {^id, _, {:status, ^ref, "tool", _}}, _}
      assert %{calls: 0, rounds: 1, tool: nil} = Progress.of(id, c.key)
      visible = public(%{c | ctx: %{c.ctx | ref: ref}})
      refute visible =~ @target
      refute visible =~ @secret
      if words != "", do: assert(visible =~ words)
    end
  end

  test "negative 32b no envelope refuses before source access and keeps visible speech", c do
    enable()

    isolated(c, fn ->
      assert :unavailable =
               PrivateRecall.deliver(c.actor, %{c.ctx | envelope: nil}, @effective, fn ->
                 flunk("read")
               end)

      assert ProtectedRecall.inspect_turn(c.actor, c.ctx.ref) == nil

      for surface <- [:delegate, :oracle, :research] do
        assert :unavailable =
                 PrivateRecall.deliver(c.actor, %{c.ctx | surface: surface}, @effective, fn ->
                   flunk("inherited authority")
                 end)
      end

      fixture = %{c | ctx: Map.put(c.ctx, :searches, ["garden"])}

      assert %{
               "read" => [%{"via" => "open"}],
               "tools" => [
                 %{
                   "via" => "search",
                   "arguments" => "garden",
                   "result" => [%{"target" => @target}]
                 },
                 %{"via" => "open", "arguments" => @target, "result" => %{"words" => body}}
               ]
             } = deliver(fixture)

      assert body == c.source.body

      assert %{"read" => [_], "returned" => [], "tokens" => 0} =
               deliver(%{c | ctx: %{c.ctx | ref: "off", ranked: false}})
    end)
  end

  test "negative 32c private use and read-only feedback leave no public edge", c do
    enable()

    isolated(c, fn ->
      assert %{
               "steps" => steps,
               "citations" => [%{"to" => @target, "via" => ["list", "text"]}],
               "weights" => weights,
               "counts" => %{@target => %{"used" => 1, "returned" => 1, "read" => 1}}
             } =
               deliver(%{c | ctx: Map.put(c.ctx, :output, [@target, @target])})

      assert weights["letter/8812>" <> c.ctx.identity] == 0.2
      assert weights[c.ctx.identity <> ">letter/8812"] == 0.2
      assert map_size(steps) == 2

      assert %{
               "steps" => empty,
               "used" => [],
               "read" => [_],
               "citations" => [],
               "changes" => [],
               "weights" => ^weights
             } =
               deliver(%{c | ctx: %{c.ctx | ref: "empty", used: []}})

      assert empty == %{}
    end)
  end

  test "negative 32d unknown or tightened machine sources deny the entire derivative", c do
    enable()

    isolated(c, fn ->
      for kind <- ["oracle", "research", "digest"] do
        solo = %{kind: :solo, owner: c.actor.id, current: true}
        common = %{kind: :common, current: true}

        fixture = %{
          c
          | source: %{
              c.source
              | sources: [solo, common],
                candidate: %{c.source.candidate | kind: kind}
            },
            ctx: %{c.ctx | ref: kind}
        }

        assert %{"returned" => [_], "read" => [_]} = deliver(fixture)
        tightened = %{fixture.source | sources: [%{solo | current: false}, common]}
        assert :unavailable = deliver(%{fixture | source: tightened})

        assert %{"returned" => [], "read" => []} =
                 deliver(%{fixture | source: tightened, ctx: %{c.ctx | ref: kind <> "-later"}})
      end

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
      assert [] == RecallReceipts.read(c.actor)
      assert %{"returned" => [_]} = deliver(c)
    end)
  end

  test "positive 32c protected co-use pays and charges only the walked edge", c do
    enable()

    isolated(c, fn ->
      pair = pair(c)
      edge = "letter/8812>letter/8813"
      assert pair["weights"][edge] == 0.1
      assert pair["weights"]["letter/8813>letter/8812"] == 0.1
      paid = walk(c, "paid", ["owner:letter/8813"])
      assert paid["steps"][edge] == ["tick", "bonus"]
      assert_in_delta paid["weights"][edge], 0.181, 0.000001
      assert paid["weights"]["letter/8813>letter/8812"] == 0.1
      charged = walk(c, "charged", [])
      assert charged["steps"][edge] == ["tick", "charge"]
      assert_in_delta charged["weights"][edge], 0.104755, 0.000001
      assert charged == walk(c, "charged", [])
    end)
  end

  defp pair(c) do
    other = %{c.source | candidate: %{c.source.candidate | citation: "owner:letter/8813"}}

    PrivateRecall.deliver(
      c.actor,
      %{c.ctx | used: [@target, other.candidate.citation]},
      @effective,
      fn -> [c.source, other] end
    )
  end

  defp walk(c, ref, used) do
    hop = %{"from" => "letter/8812", "to" => "letter/8813", "type" => "memory"}
    route = %{origin: "learned", path: [hop]}

    other = %{
      c.source
      | candidate: %{c.source.candidate | citation: "owner:letter/8813", evidence: [route]}
    }

    ctx = %{c.ctx | ref: ref, identity: "transcript/session/" <> ref, used: used}
    PrivateRecall.deliver(c.actor, ctx, @effective, fn -> [c.source, other] end)
  end

  test "positive 42 resident replay restores only the protected plane", c do
    enable()
    destination = Actor.new(:resident, Fixtures.resident!(Fixtures.account!()).id)
    grant = %{mode: :local_fixture, current: true, from: c.actor.id, to: destination.id}

    isolated(c, fn ->
      first = pair(c)
      paid = walk(c, "paid", ["owner:letter/8813"])
      assert ProtectedRecall.inspect_turn(destination, c.ctx.ref) == nil
      archive = ProtectedArchive.export(c.actor, grant)
      refute archive =~ @secret
      assert {:ok, plain} = Vault.decrypt(archive)
      refute Map.has_key?(hd(Jason.decode!(plain)["turns"])["input"], "weights")
      assert :unavailable = ProtectedArchive.export(c.witness, grant)
      assert :unavailable = ProtectedArchive.restore(c.actor, grant, archive)
      assert :unavailable = ProtectedArchive.restore(c.witness, grant, archive)

      assert :unavailable =
               ProtectedArchive.restore(destination, %{grant | from: c.other}, archive)

      assert :unavailable = ProtectedArchive.restore(destination, grant, "{")

      assert :unavailable =
               ProtectedArchive.restore(
                 destination,
                 grant,
                 archive <> "changed"
               )

      assert :unavailable =
               ProtectedArchive.restore(destination, %{grant | current: false}, archive)

      configure(%{{:kumbukumbu, :edge_paid_permille} => 400})
      assert :ok = ProtectedArchive.restore(destination, grant, archive)
      receipts = RecallReceipts.read(c.actor) ++ RecallReceipts.read(destination)
      assert :unavailable == RecallReceipts.read(c.witness)

      for forbidden <- [@secret, @target, c.ctx.query, c.ctx.ref, c.other, c.actor.id],
          do: refute(Jason.encode!(receipts) =~ forbidden)

      assert Enum.any?(
               receipts,
               &match?(%{"decision" => "allowed", "version" => 7, "us" => _}, &1)
             )

      custody = Enum.reject(receipts, &(&1["route"] == "protected"))
      assert Enum.sort(Enum.map(custody, & &1["route"])) == ~w(export import transfer)
      assert [_] = Enum.uniq_by(custody, & &1["digest"])
      assert first == ProtectedRecall.inspect_turn(destination, c.ctx.ref)
      assert paid == ProtectedRecall.inspect_turn(destination, "paid")
      assert :unavailable = ProtectedArchive.restore(destination, grant, archive)
    end)
  end
end
