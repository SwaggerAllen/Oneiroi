defmodule Oneiroi.Brain.ExecuteGoldenTest do
  @moduledoc """
  The golden tool answers: one list of calls run through each of the
  three places a tool runs (the turn loop, compaction's flush and the
  MCP server), on a fresh resident each, and every answer held to the
  file it was recorded in, so the refactors that move execution into
  one path show byte for byte that no caller's answers changed. Ids and
  instants are normalised; nothing else is. The bound on one answer is
  set low here so that what is cut, where, and the call that reads on
  (brain#139) are recorded too. A change meant to change an answer records the file again, on
  purpose, in its own commit:

      GOLDEN_EXECUTE=record mix test test/oneiroi/brain/execute_golden_test.exs
  """
  use OneiroiWeb.ConnCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake

  @path Path.expand("../../fixtures/brain/tool_outputs.json", __DIR__)
  @store {Oneiroi.Config, :values}

  # name and the arguments exactly as a model wrote them.
  @calls [
    {"position_list", "{}"},
    {"position_take", ~s({"statement":"The garden is mine, and the hedge too."})},
    {"position_take",
     ~s({"statement":"A second thing I hold, said at more length than the first."})},
    {"position_list", "null"},
    {"position_take",
     Jason.encode!(%{
       statement:
         "A third, long enough that the list of them runs past the bound this test sets on one answer: " <>
           String.duplicate("the hedge, the garden, the gate; ", 12)
     })},
    {"position_list", "{}"},
    {"position_list", ~s({"from":300})},
    {"position_list", ~s({"from":-1})},
    {"position_list", ~s({"from":90000})},
    {"bookmark_add", ~s({"line":"keep this","summary":"the ask"})},
    {"bookmark_list", ""},
    {"commitment_make", ~s({"to":"witness","text":"write the letter"})},
    {"commitment_list", "{}"},
    {"state_set", ~s({"key":"mood","text":"steady"})},
    {"household_read", "{}"},
    {"seed_plant", ~s({"text":"a seed"})},
    {"figure_list", "[1]"},
    {"nope", "{}"},
    {"library_read", ~s({"path":"nothing/here.md","from":-3})}
  ]

  setup do
    Sandbox.start_owner!(Oneiroi.Repo, shared: true)
    |> then(&on_exit(fn -> Sandbox.stop_owner(&1) end))

    values = :persistent_term.get(@store)
    :persistent_term.put(@store, Map.put(values, {:brain, :tool_result_chars}, 400))
    on_exit(fn -> :persistent_term.put(@store, values) end)

    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, witness: witness, resident: resident, key: key, actor: actor}
  end

  defp scripted,
    do:
      Enum.with_index(@calls, fn {name, raw}, i -> %{id: "c#{i}", name: name, arguments: raw} end)

  test "the turn loop's answers are the recorded ones", ctx do
    Fake.calls(scripted(), "Done with the tools.", for: ctx.resident.id)

    assert {:ok, %{messages: messages}} =
             Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "use them", ctx.actor)

    golden("turn", for(%{role: :tool, content: c} <- messages, do: c))
  end

  test "compaction's flush answers are the recorded ones", ctx do
    at = Clock.now()
    resident_actor = Actor.new(:resident, ctx.resident.id, "fake/model")

    messages =
      for n <- 1..8, do: %{role: :user, content: "line #{n}", sent_at: at, actor: resident_actor}

    :ok = Kumbukumbu.capture(ctx.resident.id, ctx.key, "big", at, messages, resident_actor)
    test = self()

    Fake.script(
      fn %{messages: msgs} ->
        system = fn prefix ->
          Enum.any?(msgs, &(&1.role == :system and String.starts_with?(&1.content, prefix)))
        end

        cond do
          system.("You are the compaction machinery") ->
            {:ok, "SUMMARY"}

          system.("This conversation is about to be compacted") ->
            case Enum.filter(msgs, &(&1.role == :tool)) do
              [] ->
                {:calls, scripted()}

              results ->
                send(test, {:flushed, results})
                {:ok, "nothing to keep"}
            end

          true ->
            {:ok, "after the compaction"}
        end
      end,
      for: ctx.resident.id
    )

    assert {:ok, _turn} = Oneiroi.Brain.turn(ctx.resident.id, ctx.key, "ninth", ctx.actor)
    assert_received {:flushed, results}
    golden("compaction", Enum.map(results, & &1.content))
  end

  test "the MCP server's answers are the recorded ones", ctx do
    {:ok, token} =
      AgathosDaimon.register_adapter(ctx.resident.id, "claude-code", "brain", ctx.actor)

    texts =
      for {name, raw} <- @calls do
        arguments = if String.trim(raw) == "", do: nil, else: Jason.decode!(raw)

        %{"result" => %{"content" => [%{"text" => text}]}} =
          ctx.conn
          |> put_req_header("authorization", "Bearer " <> token)
          |> post("/mcp", %{
            jsonrpc: "2.0",
            id: 1,
            method: "tools/call",
            params: %{name: name, arguments: arguments}
          })
          |> json_response(200)

        text
      end

    golden("mcp", texts)
  end

  defp golden(key, outputs) do
    got = Enum.map(outputs, &normalise/1)

    if System.get_env("GOLDEN_EXECUTE") == "record" do
      recorded = if File.exists?(@path), do: @path |> File.read!() |> Jason.decode!(), else: %{}
      File.mkdir_p!(Path.dirname(@path))

      File.write!(
        @path,
        recorded |> Map.put(key, got) |> Jason.encode_to_iodata!(pretty: true)
      )
    end

    want = @path |> File.read!() |> Jason.decode!() |> Map.fetch!(key)
    assert length(want) == length(got)

    for {{w, g}, {name, _raw}} <- Enum.zip(Enum.zip(want, got), @calls) do
      assert g == w, "#{key}: #{name}'s answer departed from #{@path}"
    end
  end

  @uuid ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/
  @instant ~r/\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(:\d{2}(\.\d+)?)?Z?/
  @day ~r/\d{4}-\d{2}-\d{2}/
  @clock ~r/\b\d{2}:\d{2}\b/

  defp normalise(text) do
    text
    |> String.replace(@uuid, "<id>")
    |> String.replace(@instant, "<at>")
    |> String.replace(@day, "<day>")
    |> String.replace(@clock, "<hh:mm>")
  end
end
