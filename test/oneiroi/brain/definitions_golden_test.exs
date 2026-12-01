defmodule Oneiroi.Brain.DefinitionsGoldenTest do
  @moduledoc """
  The golden tool definitions: what the model receives as its tools,
  name, description and parameter schema, held to the file it was
  recorded in. `Tools.definitions/0` whole, and `definitions_for/2` for
  four residents: one held from her house (no agreement in force), one
  admitted, the triage resident, and an admitted one in a housekeeping
  turn. The refactors of the tool surface (one spec per tool, one
  execution path, the split by family) move these around without
  changing them, and this is the test that says so. A change meant to
  change what a resident is offered records the file again, on purpose,
  in its own commit:

      GOLDEN_TOOLS=record mix test test/oneiroi/brain/definitions_golden_test.exs
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures

  @path Path.expand("../../fixtures/brain/tool_definitions.json", __DIR__)
  @store {Oneiroi.Config, :values}

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Process.put(Oneiroi.Gaia.Feedbacks, "feedback-test-#{System.unique_integer([:positive])}")

    witness = Fixtures.account!()
    held = Fixtures.resident!(witness)
    admitted = Fixtures.resident!(witness)
    Fixtures.agreed!(admitted.id, witness.id)
    triage = Fixtures.resident!(witness)
    Fixtures.agreed!(triage.id, witness.id)

    values = :persistent_term.get(@store)
    :persistent_term.put(@store, Map.put(values, {:gaia, :triage_resident}, triage.slug))
    on_exit(fn -> :persistent_term.put(@store, values) end)

    {:ok, held: held, admitted: admitted, triage: triage}
  end

  # The request's own encoding, read back: what the model is sent.
  defp wire(definitions), do: definitions |> Jason.encode!() |> Jason.decode!()

  defp capture(ctx) do
    names = fn defs -> Enum.map(defs, & &1["function"]["name"]) end

    %{
      "definitions" => wire(Tools.definitions()),
      "held" => names.(wire(Tools.definitions_for(ctx.held.id))),
      "admitted" => names.(wire(Tools.definitions_for(ctx.admitted.id))),
      "triage" => names.(wire(Tools.definitions_for(ctx.triage.id))),
      "housekeeping" => names.(wire(Tools.definitions_for(ctx.admitted.id, housekeeping: true)))
    }
  end

  test "every definition, and every resident's offer, is the recorded one", ctx do
    got = capture(ctx)

    if System.get_env("GOLDEN_TOOLS") == "record" do
      File.mkdir_p!(Path.dirname(@path))
      File.write!(@path, Jason.encode_to_iodata!(got, pretty: true) |> IO.iodata_to_binary())
    end

    want = @path |> File.read!() |> Jason.decode!()

    for key <- ~w(held admitted triage housekeeping) do
      assert want[key] == got[key], """
      The tools offered to the #{key} resident departed from #{@path}.
      Gone: #{inspect(want[key] -- got[key])}
      New: #{inspect(got[key] -- want[key])}
      """
    end

    by_name = fn defs -> Map.new(defs, &{&1["function"]["name"], &1}) end
    {want_defs, got_defs} = {by_name.(want["definitions"]), by_name.(got["definitions"])}

    for {name, definition} <- want_defs do
      assert got_defs[name] == definition, "#{name}'s definition departed from #{@path}"
    end

    assert Enum.map(want["definitions"], & &1["function"]["name"]) ==
             Enum.map(got["definitions"], & &1["function"]["name"]),
           """
           The tool list departed from #{@path} (a tool added, removed or moved). If it is
           meant to, record the file again and commit it with the change that meant it:

               GOLDEN_TOOLS=record mix test test/oneiroi/brain/definitions_golden_test.exs
           """

    # A resident's offer is a selection of the definitions, never a rewording.
    for key <- ~w(held admitted triage housekeeping), name <- want[key] do
      assert Map.has_key?(want_defs, name), "#{key} is offered #{name}, which no definition names"
    end
  end
end
