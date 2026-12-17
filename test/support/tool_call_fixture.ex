defmodule Oneiroi.ToolCallFixture do
  @moduledoc """
  Translate a test's scripted flat handler names to canonical model calls.
  Use the Fake provider or Tools directly when testing old-name refusal.
  """

  use Boundary, top_level?: true, deps: [Oneiroi.Brain, Oneiroi.Nisaba, Jason]

  alias Oneiroi.Brain.Tools
  alias Oneiroi.Nisaba.Provider.Fake

  def calls(calls, reply, opts \\ []), do: Fake.calls(Enum.map(calls, &canonical/1), reply, opts)

  def script(fun, opts \\ []) do
    Fake.script(
      fn request ->
        case fun.(request) do
          {:calls, calls} -> {:calls, Enum.map(calls, &canonical/1)}
          {:calls, calls, text} -> {:calls, Enum.map(calls, &canonical/1), text}
          other -> other
        end
      end,
      opts
    )
  end

  def execute(name, raw, turn, opts \\ []) do
    call = canonical(%{name: name, arguments: raw})
    raw = if is_binary(call.arguments), do: call.arguments, else: Jason.encode!(call.arguments)
    Tools.execute(call.name, raw, turn, opts)
  end

  def canonical(%{name: name} = call) do
    case Tools.previous_action(name) do
      nil ->
        call

      action ->
        args = wire(action.action, Map.get(call, :arguments, %{}))
        call |> Map.put(:name, action.family) |> Map.put(:arguments, args)
    end
  end

  defp wire(action, arguments) when is_map(arguments) do
    args =
      Map.new(arguments, fn {key, value} ->
        key = to_string(key)
        {if(key == "action", do: "operation", else: key), value}
      end)

    Map.put(args, "action", action)
  end

  defp wire(action, raw) when raw in ["", "null"], do: Jason.encode!(%{"action" => action})

  defp wire(action, raw) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, args} when is_map(args) ->
        Jason.encode!(wire(action, args))

      _other ->
        repeated(action, raw)
    end
  end

  defp repeated(action, raw) when rem(byte_size(raw), 2) == 0 do
    offset = div(byte_size(raw), 2)

    with <<first::binary-size(offset), second::binary>> when first == second <- raw,
         {:ok, %{} = args} <- Jason.decode(first) do
      object = Jason.encode!(wire(action, args))
      object <> object
    else
      _other -> raw
    end
  end

  defp repeated(_action, raw), do: raw
end
