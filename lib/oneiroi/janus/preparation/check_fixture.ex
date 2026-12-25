defmodule Oneiroi.Janus.Preparation.CheckFixture do
  @moduledoc """
  The operational check's fixture (janus#69; evaluation framework,
  decision 1): synthetic and generated, never sampled. A deterministic
  generator over a recorded seed (`JANUS_CHECK_SEED`) makes one note to
  be recorded and the tool to record it with; nothing of any resident's
  record is in it. Every choice is drawn from SHA-256 over the seed, so
  one seed is one fixture on every machine and every release, and its
  output's digest (`digest/1`) is part of the check's key: a changed
  seed, generator or prompt is a changed fixture and a new record.
  """

  alias Oneiroi.Nisaba

  @prompt "janus_check"
  @things ~w(lantern harbor orchard ledger compass meadow lighthouse archive garden bridge)
  @places ~w(kitchen study porch library workshop attic hallway greenhouse)
  @colours ~w(amber cobalt crimson ivory jade ochre silver violet)
  # Each field the tool asks for, with the JSON type a well-formed call
  # gives it.
  @fields [{"item", "string"}, {"colour", "string"}, {"place", "string"}, {"count", "integer"}]

  @type t :: %{
          name: String.t(),
          tool: map(),
          note: String.t(),
          expected: %{String.t() => String.t() | integer()}
        }

  @doc "The fixture a seed makes: the tool's name and definition, the note, and what a faithful call would carry."
  @spec generate(String.t()) :: t()
  def generate(seed) when is_binary(seed) do
    thing = pick(seed, 0, @things)
    place = pick(seed, 1, @places)
    colour = pick(seed, 2, @colours)
    count = 2 + rem(draw(seed, 3), 9)
    name = "record_" <> thing

    %{
      name: name,
      tool: %{
        "type" => "function",
        "function" => %{
          "name" => name,
          "description" =>
            "Records a note of things left somewhere: what, its colour, where, and how many.",
          "parameters" => %{
            "type" => "object",
            "properties" => %{
              "item" => %{"type" => "string", "description" => "what was left, one word"},
              "colour" => %{"type" => "string", "description" => "its colour, one word"},
              "place" => %{"type" => "string", "description" => "the room it was left in"},
              "count" => %{"type" => "integer", "description" => "how many"}
            },
            "required" => Enum.map(@fields, &elem(&1, 0)),
            "additionalProperties" => false
          }
        }
      },
      note: "For the record: #{count} #{colour} #{thing}s were left in the #{place}.",
      expected: %{"item" => thing, "colour" => colour, "place" => place, "count" => count}
    }
  end

  @doc "The fixture's output digest, SHA-256 hex over its canonical JSON with the prompt file it is sent under."
  @spec digest(t()) :: String.t()
  def digest(fixture) do
    %{"note" => fixture.note, "tool" => fixture.tool, "prompt" => Nisaba.prompt_hash(@prompt)}
    |> canonical()
    |> sha256()
  end

  @doc "The messages the check sends: the prompt file, then the note."
  @spec messages(t()) :: [map()]
  def messages(fixture),
    do: [Nisaba.prompt_message(@prompt), %{role: :user, content: fixture.note}]

  @doc """
  Whether tool calls hold a well-formed call to the fixture's tool: its
  name, and arguments that are one JSON object carrying every field the
  tool asks for, each of its type, and nothing else.
  """
  @spec well_formed?(t(), [map()]) :: boolean()
  def well_formed?(fixture, calls) when is_list(calls),
    do: Enum.any?(calls, &call?(fixture, &1))

  defp call?(%{name: name}, %{name: name, arguments: arguments}) when is_binary(arguments) do
    case Jason.decode(arguments) do
      {:ok, %{} = args} ->
        Enum.sort(Map.keys(args)) == Enum.sort(Enum.map(@fields, &elem(&1, 0))) and
          Enum.all?(@fields, fn {field, type} -> typed?(Map.get(args, field), type) end)

      _not_an_object ->
        false
    end
  end

  defp call?(_fixture, _call), do: false

  defp typed?(v, "string"), do: is_binary(v) and String.trim(v) != ""
  defp typed?(v, "integer"), do: is_integer(v)

  @doc """
  UTF-8 JSON with every object's keys sorted lexicographically, at every
  depth: the one serialization the check's key and the fixture's digest
  are taken over, so equal terms are equal text.
  """
  @spec canonical(term()) :: String.t()
  def canonical(term), do: term |> ordered() |> Jason.encode!()

  @doc "SHA-256 hex, lower case."
  @spec sha256(iodata()) :: String.t()
  def sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  defp ordered(%{} = map) when not is_struct(map),
    do:
      map
      |> Enum.map(fn {k, v} -> {to_string(k), ordered(v)} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Jason.OrderedObject.new()

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(other), do: other

  defp pick(seed, n, list), do: Enum.at(list, rem(draw(seed, n), length(list)))

  defp draw(seed, n), do: :binary.decode_unsigned(:crypto.hash(:sha256, "#{seed}|#{n}"))
end
