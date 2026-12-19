defmodule Oneiroi.Brain.AssemblyGoldenTest do
  @moduledoc """
  The golden assembled request: what one turn of a fixture session sends
  the model (every message's role and words, and the tools offered), held
  to the file it was recorded in, so the split of the turn into its loop,
  assembly, notices and capture shows it sends the same request. Ids and
  instants are normalised; nothing else is. A change meant to change the
  request records the file again, on purpose, in its own commit:

      GOLDEN_ASSEMBLY=record mix test test/oneiroi/brain/assembly_golden_test.exs
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake

  @path Path.expand("../../fixtures/brain/assembled_request.json", __DIR__)

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, witness: witness, resident: resident, key: key, actor: actor}
  end

  test "a turn of a fixture session sends the recorded request", ctx do
    brain = Actor.new(:resident, ctx.resident.id, "fake/model")
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.resident.id,
        ctx.key,
        "t-before",
        at,
        [
          %{role: :user, content: "Tell me about the garden.", sent_at: at, actor: ctx.actor},
          %{
            role: :tool,
            content: ~s|position_list({}) -> You hold no positions yet.|,
            sent_at: at,
            actor: brain
          },
          %{role: :assistant, content: "The garden is mine.", sent_at: at, actor: brain}
        ],
        brain
      )

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        ctx.resident.id,
        %{session_key: ctx.key, anchor_ref: "t-before", anchor_at: at, line: "the garden"},
        brain
      )

    test = self()

    Fake.script(
      fn request ->
        send(test, {:request, request})
        {:ok, "Answered."}
      end,
      for: ctx.resident.id
    )

    assert {:ok, _turn} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "And the hedge?", ctx.actor,
               surface_kind: :chat
             )

    assert_received {:request, request}

    got = %{
      "messages" =>
        Enum.map(request.messages, fn m ->
          %{
            "role" => to_string(m.role),
            "content" => normalise(m[:content] || ""),
            "tool_calls" => m |> Map.get(:tool_calls, []) |> Enum.map(& &1.function.name)
          }
        end),
      "tools" => Enum.map(request.tools, & &1.function.name)
    }

    if System.get_env("GOLDEN_ASSEMBLY") == "record" do
      File.mkdir_p!(Path.dirname(@path))
      File.write!(@path, Jason.encode_to_iodata!(got, pretty: true))
    end

    want = @path |> File.read!() |> Jason.decode!()
    assert want["tools"] == got["tools"]
    assert length(want["messages"]) == length(got["messages"])

    for {{w, g}, i} <- Enum.with_index(Enum.zip(want["messages"], got["messages"])) do
      assert g == w, "message #{i} of the assembled request departed from #{@path}"
    end
  end

  @uuid ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/
  @key ~r/\b[A-Za-z0-9_-]{22}\b/
  @instant ~r/\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?Z?/
  @day ~r/\d{4}-\d{2}-\d{2}/
  @clock ~r/\b\d{1,2}:\d{2}\b/
  @weekday ~r/\b(Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)\b/

  defp normalise(text) do
    text
    |> String.replace(~r/\blily-\d+\b/, "<slug>")
    |> String.replace(@uuid, "<id>")
    |> String.replace(@key, "<key>")
    |> String.replace(@instant, "<at>")
    |> String.replace(@day, "<day>")
    |> String.replace(@clock, "<hh:mm>")
    |> String.replace(@weekday, "<weekday>")
  end
end
