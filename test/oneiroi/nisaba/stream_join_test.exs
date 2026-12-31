defmodule Oneiroi.Nisaba.StreamJoinTest do
  @moduledoc """
  The stream's join and its count (brain/tools#20; task #246, section 5
  items 2 to 4, examples 1, 6, 7 and 8 on the stream's side): the pieces
  of a call's arguments join by the call's index to exactly the text the
  pieces make, and no key appears that was in no piece; the two silent
  losses are counted with the undecodable events, and what is read does
  not change; the upstream host the stream names is kept on the result.
  The streams are written by hand in the OpenAI-compatible format
  OpenRouter documents, never recorded (conventions §9).
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Tools
  alias Oneiroi.Nisaba.Provider.OpenRouter
  alias Oneiroi.Nisaba.Provider.OpenRouter.SSE

  defp piece(args, opts) do
    call =
      %{"function" => %{"arguments" => args}}
      |> then(
        &if(Keyword.has_key?(opts, :index), do: Map.put(&1, "index", opts[:index]), else: &1)
      )
      |> then(&if(opts[:name], do: put_in(&1, ["function", "name"], opts[:name]), else: &1))
      |> then(&if(opts[:id], do: Map.put(&1, "id", opts[:id]), else: &1))

    %{"choices" => [%{"delta" => %{"tool_calls" => [call]}}]}
    |> then(&if(opts[:provider], do: Map.put(&1, "provider", opts[:provider]), else: &1))
  end

  defp wire(chunks), do: Enum.map_join(chunks, &("data: " <> Jason.encode!(&1) <> "\n\n"))

  defp absorbed(text) do
    {events, rest} = SSE.feed(text)
    {Enum.reduce(events, SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end)), rest}
  end

  defp calls(state), do: SSE.result(state).tool_calls

  # Every key of the joined object, if it is one, is in the call's own
  # pieces as sent: the join made up no key.
  defp no_new_key(call) do
    sent = Enum.join(call.pieces)

    case Jason.decode(call.arguments) do
      {:ok, %{} = args} -> Enum.each(Map.keys(args), &assert(sent =~ Jason.encode!(&1)))
      _not_an_object -> :ok
    end
  end

  describe "the join (item 2)" do
    test "example 1 pieces split in the middle of a key join to one object with action and pathx" do
      pieces = [~s({"action":"re), ~s(ad","pathx":"y"})]

      {state, ""} =
        absorbed(
          wire([
            piece(Enum.at(pieces, 0), index: 0, id: "c1", name: "household"),
            piece(Enum.at(pieces, 1), index: 0)
          ])
        )

      assert [call] = calls(state)
      assert call.arguments == ~s({"action":"read","pathx":"y"})
      assert call.pieces == pieces
      assert Jason.decode!(call.arguments) |> Map.keys() |> Enum.sort() == ["action", "pathx"]
      no_new_key(call)

      # Split in the middle of the key itself.
      {state, ""} =
        absorbed(
          wire([piece(~s({"action":"read","pa), index: 0), piece(~s(thx":"y"}), index: 0)])
        )

      assert [%{arguments: ~s({"action":"read","pathx":"y"})} = call] = calls(state)
      no_new_key(call)
    end

    test "two calls with their pieces interleaved each join their own" do
      {state, ""} =
        absorbed(
          wire([
            piece(~s({"action":), index: 0, id: "a", name: "household"),
            piece(~s({"action":"li), index: 1, id: "b", name: "bookmark"),
            piece(~s("read","path":"x"}), index: 0),
            piece(~s(st"}), index: 1)
          ])
        )

      assert [first, second] = calls(state)

      assert {first.id, first.name, first.arguments} ==
               {"a", "household", ~s({"action":"read","path":"x"})}

      assert {second.id, second.name, second.arguments} ==
               {"b", "bookmark", ~s({"action":"list"})}

      assert first.pieces == [~s({"action":), ~s("read","path":"x"})]
      Enum.each([first, second], &no_new_key/1)
    end

    test "two calls with no index join as two objects end to end, never one with keys of both" do
      {state, ""} =
        absorbed(
          wire([piece(~s({"action":"list"}), []), piece(~s({"action":"read","path":"x"}), [])])
        )

      assert [call] = calls(state)
      assert call.arguments == ~s({"action":"list"}{"action":"read","path":"x"})
      assert {:error, _} = Jason.decode(call.arguments)
      assert Tools.decode_arguments(call.arguments) == %{}

      # Two identical ones are read as one (the repeat nisaba#21 named).
      {state, ""} =
        absorbed(wire([piece(~s({"action":"list"}), []), piece(~s({"action":"list"}), [])]))

      assert [twice] = calls(state)
      assert Tools.decode_arguments(twice.arguments) == %{"action" => "list"}
    end

    test "a lost piece leaves text that is not JSON, or an object without the whole field it held" do
      # The middle piece's event lost on the wire: undecodable, counted, not read.
      text =
        wire([piece(~s({"action":"read",), index: 0)]) <>
          ~s(data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"path\\":"\n\n) <>
          wire([piece(~s("x"}), index: 0)])

      {state, ""} = absorbed(text)
      assert [call] = calls(state)
      assert call.arguments == ~s({"action":"read","x"})
      assert {:error, _} = Jason.decode(call.arguments)
      assert SSE.result(state).undecodable == 1

      # A piece that held one whole field and nothing else.
      {state, ""} =
        absorbed(
          wire([
            piece(~s({"action":"read"), index: 0),
            piece(~s(}), index: 0)
          ])
        )

      assert [%{arguments: ~s({"action":"read"})} = call] = calls(state)
      no_new_key(call)
    end
  end

  describe "the two silent losses, counted (item 3)" do
    test "example 6 a stream whose last event has no blank line after it counts 1, not 0" do
      text =
        wire([piece(~s({"action":"list"}), index: 0)]) <>
          ~s(data: {"choices":[],"usage":{"prompt_tokens":1,"completion_tokens":1}}\n)

      {state, rest} = absorbed(text)
      assert SSE.result(state).undecodable == 0
      finished = SSE.finish(state, rest, false)
      assert SSE.result(finished).undecodable == 1
      # Counted, never read: the usage it held is not taken.
      assert finished.usage == nil

      # With no newline at all, the same.
      {state, rest} = absorbed(wire([piece(~s({}), index: 0)]) <> ~s(data: {"x":1}))
      assert SSE.result(SSE.finish(state, rest, false)).undecodable == 1
    end

    test "example 7 a data line with no space is counted, and still not read" do
      text =
        ~s(data:{"choices":[{"delta":{"content":"lost"}}]}\n\n) <>
          ~s(data: {"choices":[{"delta":{"content":"kept"}}]}\n\n)

      {state, ""} = absorbed(text)
      result = SSE.result(state)
      assert result.undecodable == 1
      assert result.content == "kept"
    end

    test "a leftover that lost nothing is not counted; neither is a cut of our own" do
      {state, _rest} = absorbed(wire([piece(~s({}), index: 0)]))

      for rest <- [
            "",
            "  \n",
            "\r\n",
            ": OPENROUTER PROCESSING",
            ": OPENROUTER PROCESSING\n",
            "data: [DONE]",
            "data: [DONE]\n",
            "event: message\nid: 7\nretry: 100\n"
          ] do
        assert SSE.finish(state, rest, false).undecodable == 0, inspect(rest)
      end

      # A leftover with data in it is one loss, however many lines.
      assert SSE.finish(state, ~s(data: {"a":1}\ndata: {"b":2}), false).undecodable == 1
      assert SSE.finish(state, ~s(: ping\ndata: {"a"), false).undecodable == 1

      # Our own stop (Halt.halted?()): the leftover is our cut.
      assert SSE.finish(state, ~s(data: {"a":1}), true).undecodable == 0
    end

    test "blank lines and the event's other fields are not losses" do
      text =
        "event: message\nid: 3\nretry: 1000\n" <>
          ~s(data: {"choices":[{"delta":{"content":"a"}}]}\n\n\n\n) <>
          ": OPENROUTER PROCESSING\n\n"

      {state, ""} = absorbed(text)
      assert SSE.result(state).undecodable == 0
      assert SSE.result(state).content == "a"
    end
  end

  describe "the host (item 4)" do
    test "example 8 a stream that names its host SomeHost keeps it on the result; one that names none, nil" do
      {state, ""} = absorbed(wire([piece(~s({"action":"list"}), index: 0, provider: "SomeHost")]))
      assert SSE.result(state).host == "SomeHost"

      {state, ""} = absorbed(wire([piece(~s({"action":"list"}), index: 0)]))
      assert SSE.result(state).host == nil
    end

    test "a reply that is not streamed keeps the host its body names, and none when it names none" do
      body = %{"choices" => [%{"message" => %{"content" => "hi"}, "finish_reason" => "stop"}]}
      assert {:ok, %{host: "SomeHost"}} = OpenRouter.parse(Map.put(body, "provider", "SomeHost"))
      assert {:ok, %{host: nil}} = OpenRouter.parse(body)
      assert {:ok, %{host: nil}} = OpenRouter.parse(Map.put(body, "provider", ""))
    end
  end
end
