defmodule Oneiroi.Brain.FingerprintTest do
  @moduledoc """
  A turn's input, fingerprinted (kumbukumbu#120; the witness, 2026-11-29,
  after a corrupted wake could be ruled out only by elimination): every
  section's length and SHA-256, the withheld markers' and the whole of
  what the model was sent, recorded with the turn and never its words.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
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
end
