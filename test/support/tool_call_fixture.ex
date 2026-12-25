defmodule Oneiroi.ToolCallFixture do
  @moduledoc """
  Translate a test's scripted flat handler names to canonical model calls.
  Use the Fake provider or Tools directly when testing old-name refusal.
  """

  use Boundary, top_level?: true, deps: [Oneiroi.Brain, Oneiroi.Nisaba, Jason]

  alias Oneiroi.Brain
  alias Oneiroi.Nisaba

  def calls(calls, reply, opts \\ []),
    do: Nisaba.fake_calls(Enum.map(calls, &canonical/1), reply, opts)

  def script(fun, opts \\ []) do
    Nisaba.fake_script(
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
    Brain.execute_tool(call.name, raw, turn, opts)
  end

  def action(legacy, definitions \\ Brain.tool_definitions()) do
    %{family: family, action: action} = Brain.previous_tool_action(legacy)

    with %{function: function} <- Enum.find(definitions, &(&1.function.name == family)),
         %{oneOf: variants} <- function.parameters,
         %{properties: _} = parameters <-
           Enum.find(variants, &(&1.properties.action.const == action)) do
      description =
        function.description
        |> String.split("\n- ", trim: true)
        |> Enum.find(&String.starts_with?(&1, action <> ": "))

      %{description: description, parameters: parameters}
    else
      _unavailable -> nil
    end
  end

  def expanded(resident_id) do
    families = Enum.map(Brain.tool_definitions(), & &1.function.name)

    Brain.tool_definitions_for(resident_id, %{
      surface_kind: :chat,
      surface_state: %{"core" => families}
    })
  end

  def offered(resident_id) do
    definitions = expanded(resident_id)

    for spec <- Brain.tool_specs(),
        Brain.previous_tool_action(spec.name),
        %{description: description} when is_binary(description) <- [
          action(spec.name, definitions)
        ],
        not String.contains?(description, "[Held:"),
        do: spec.name
  end

  def canonical(%{name: name} = call) do
    case Brain.previous_tool_action(name) do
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
  # Only the outer keys are bare. Let OTP's JSON decoder consume a
  # complete value, including any nested delimiters and escaped text.
  def parse_example(words) do
    [line] = for "A call that fits: " <> call <- String.split(words, "\n"), do: call
    [family, fields] = String.split(line, " (", parts: 2)
    {family, parse_fields(fields, %{})}
  end

  defp parse_fields(fields, acc) do
    [key, encoded] = String.split(fields, ": ", parts: 2)
    {value, _, tail} = :json.decode(encoded, :ok, %{})
    false = Map.has_key?(acc, key)

    case tail do
      ")" -> Map.put(acc, key, value)
      ", " <> rest -> parse_fields(rest, Map.put(acc, key, value))
    end
  end
end
