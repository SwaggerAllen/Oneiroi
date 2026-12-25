defmodule Oneiroi.Brain.FingerprintTest do
  @moduledoc """
  A turn's input, fingerprinted (kumbukumbu#120; the witness, 2026-11-29,
  after a corrupted wake could be ruled out only by elimination): every
  section's length and SHA-256, the withheld markers' and the whole of
  what the model was sent, recorded with the turn and never its words.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, witness: witness, resident: resident, key: key, actor: actor}
  end

  defp sha256(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)

  test "the whole input's digest is the SHA-256 of what the model was sent, each section's of its own words",
       ctx do
    test = self()

    Fake.script(
      fn %{messages: messages} ->
        send(test, {:request, messages})
        {:ok, "hello"}
      end,
      for: ctx.resident.id
    )

    assert {:ok, %{turn_ref: ref, drew_on: drew_on}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "hi", ctx.actor)

    assert_received {:request, sent}
    prints = Kumbukumbu.fingerprints({:account, ctx.witness.id}, ref)

    # The whole input: exactly what the provider was handed, in order.
    whole = Enum.find(prints, &(&1.label == "context"))
    text = Enum.map_join(sent, "\n", &"#{&1.role}: #{&1.content}")
    assert whole.digest == sha256(text)
    assert whole.chars == String.length(text)

    # Each section's: its own words as sent (the prompt is the first).
    [prompt | _] = for %{role: :system, content: c} <- sent, do: c
    assert %{digest: digest} = Enum.find(prints, &(&1.label == "prompt"))
    assert digest == sha256(prompt)
    assert Enum.any?(prints, &(&1.label == "withheld"))

    # Fingerprints are never something the turn drew on, and carry no words.
    labels = {:account, ctx.witness.id} |> Kumbukumbu.injections(ref) |> Enum.map(& &1.label)
    refute "context" in labels or "withheld" in labels
    assert drew_on == length(labels)
    refute Enum.any?(prints, &Map.has_key?(&1, :text))
  end

  test "recorded context verifies both texts and keeps the first write", ctx do
    complete = "A fully recorded section"
    reason = "The reason it came"
    injections = [%{label: "demo", text: complete, reason: reason, tokens: 6}]
    id = ctx.resident.id
    scope = {:account, ctx.witness.id}
    first = Kumbukumbu.turn_ref()
    next = Kumbukumbu.turn_ref()

    assert :ok = Kumbukumbu.record_context(id, ctx.key, first, injections, ctx.actor)
    Clock.Fake.advance(60)
    assert :ok = Kumbukumbu.record_context(id, ctx.key, next, injections, ctx.actor)

    digest = sha256(complete)
    assert {:ok, [row]} = Kumbukumbu.Conversations.context_of(scope, first)
    assert row.status == :stored
    assert row.text == complete
    assert row.reason == reason
    assert row.cites == ["sha256:" <> digest]
    assert Oneiroi.Ref.extract(hd(row.cites), Oneiroi.Ref.pattern([])) == []

    assert {:error,
            %{kind: :kumbukumbu_no_such_context, site: :kumbukumbu_conversations_context_absent}} =
             Kumbukumbu.Conversations.context_of({:account, Ecto.UUID.generate()}, first)

    assert {:error,
            %{kind: :kumbukumbu_no_such_context, site: :kumbukumbu_conversations_context_absent}} =
             Kumbukumbu.Conversations.context_of(scope, "unknown")

    {:ok, _} =
      Oneiroi.Scope.resident(id, fn ->
        Oneiroi.Repo.query!(
          "SELECT at, text FROM kumbukumbu_context_text WHERE digest = $1",
          [digest]
        )
        |> then(fn %{rows: [[at, words]]} ->
          assert at == DateTime.to_naive(row.at)
          assert words == complete
        end)

        Oneiroi.Repo.query(
          "UPDATE kumbukumbu_context_text SET text = convert_to('corrupt', 'UTF8') WHERE digest = $1",
          [digest]
        )
      end)

    assert {:ok, [%{status: :differs, text: nil, digest: ^digest}]} =
             Kumbukumbu.Conversations.context_of(scope, next)
  end

  test "the context event excludes section and reason text", ctx do
    words = String.duplicate("representative recurring context words ", 500)
    reason = String.duplicate("reason ", 20)
    fields = %{label: "demo", tokens: 1000, reason: reason, text: words}
    ref = Kumbukumbu.turn_ref()
    id = ctx.resident.id
    assert :ok = Kumbukumbu.record_context(id, ctx.key, ref, [fields], ctx.actor)

    uuid = "conversation-" <> id <> "-" <> ctx.key
    {:ok, events} = Oneiroi.EventStore.read_stream_forward(uuid, 0, 10)
    event = Enum.find(events, &match?(%Oneiroi.Kumbukumbu.Events.ContextAssembled{}, &1.data))
    wire = Jason.encode!(event.data)
    assert event.data.__struct__.__version__() == 4
    assert [%{cites: ["sha256:" <> _], digest: _}] = event.data.injections
    refute wire =~ words
    refute wire =~ reason

    legacy = Jason.encode!(%{event.data | injections: [fields]})
    assert byte_size(wire) < div(byte_size(legacy), 10)

    assert {:ok, [%{text: ^words, reason: ^reason}]} =
             Kumbukumbu.Conversations.context_of({:resident, id}, ref)

    IO.puts(
      "context event bytes: #{byte_size(legacy)} -> #{byte_size(wire)}; new raw text bytes: #{byte_size(words) + byte_size(reason)}"
    )
  end
end
