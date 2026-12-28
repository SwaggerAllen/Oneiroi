defmodule Oneiroi.Brain.Plugins.SplatTool do
  @moduledoc """
  The splat as a tool of hers (brain/bookmarks#2): any string, and
  optionally her own expression, an audience, K and the reached room's
  limits, each within the house maximum and the language's own limits.
  The string is cut and queried as default context's recall text is
  (kumbukumbu/retrieval#13), its anchors chosen as default context's are
  (kumbukumbu/retrieval#12), and one splat runs from them
  (kumbukumbu/retrieval#11), the same mechanism, `Recall.assemble/5`,
  with no random draw. Its answer has default context's shape, is kept
  as a run she and her witness read back (kumbukumbu/traversal#6), and
  changes nothing in this turn's default context. With an audience, each
  record is decided by its owner's policy for that audience before it
  can anchor and at every hop, and the withheld line names to her alone
  what was withheld (kumbukumbu/retrieval#15).

  Its returns are returned items of the turn's retrieval record, with
  every path they came by (kumbukumbu/edges#3), and join the turn's
  ledger beside what it holds (kumbukumbu/domains#17).

  A second tool sets her own default expression, or clears it back to
  the platform's (brain/bookmarks#2).
  """

  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu

  @tool "memory_splat"
  @default "memory_splat_default"

  @expression "your own expression in place of the default, from the anchors: one branch a line, each the hops after the start written as the traversal language writes them (e.g. {citation=all, dir=both} ** | lily:bookmark/*), optionally opening with <anchors> |; at most 5 hops a branch"

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      Toolkit.spec_new(
        @tool,
        "Splat your memory around any words: they are cut into paragraphs and queried as default context's recall is, the closest records anchor, and one traversal spreads from the anchors along the connections memory holds, every line saying why it came. Changes nothing in this turn's context. words: any text. expression: #{@expression}; none runs your default, or the platform's. audience: who you mean to write for (household; person with to as your sibling's name; correspondent with to as platform:account; publication; researcher; workspace or processor with to as its id): what it may not hear never anchors or arrives, and one line to you alone names what was withheld. k: how many anchors. lines and tokens: the reached room's limits. Read a long answer on with memory_traverse, run and from.",
        %{
          words: %{type: "string"},
          expression: %{type: "string"},
          audience: %{type: "string"},
          to: %{type: "string"},
          k: %{type: "integer", minimum: 1},
          lines: %{type: "integer", minimum: 1},
          tokens: %{type: "integer", minimum: 1}
        },
        [:words],
        kind: :read
      ),
      Toolkit.spec_new(
        @default,
        "Set your own default expression for the splat, which default context runs from your next turn and every readback names as yours; clear: true sets it back to the platform's. expression: #{@expression}.",
        %{expression: %{type: "string"}, clear: %{type: "boolean"}},
        [],
        kind: :write,
        constraints: [%{exactly_one: ~w(expression clear)}]
      )
    ]
  end

  @doc "Runs a call."
  def call(@tool, args, turn), do: Toolkit.delivery_text(deliver(args, turn))

  def call(@default, args, turn) do
    case default_args(args) do
      {:ok, branches} ->
        case Kumbukumbu.splat_default_set(turn.resident_id, branches, turn.resident) do
          :ok when branches == nil ->
            "Your default expression is cleared: from your next turn default context runs the platform's."

          :ok ->
            "Your default expression is set: from your next turn default context runs it, and every readback names it as yours.\n" <>
              Enum.join(branches, "\n")

          _failed ->
            Toolkit.not_done() <>
              "your default expression could not be recorded (a store fault); nothing changed, and the same call can be made again."
        end

      {:refused, why} ->
        Toolkit.not_done() <> why
    end
  end

  @doc "A trial's answer to one of its writes: nothing is set."
  def answered(_name, _args, turn), do: {"Done (a trial: nothing was set).", turn}

  @doc "The tool's answer, its units the returned records (`Oneiroi.Brain.Toolkit.Uses`)."
  def deliver(args, turn) do
    with {:ok, words} <- words(args["words"]),
         {:ok, expression} <- expression(args["expression"], turn),
         {:ok, k} <- bounded(args["k"], "k", :splat_max_anchors),
         {:ok, lines} <- bounded(args["lines"], "lines", :splat_max_reached_lines),
         {:ok, tokens} <- bounded(args["tokens"], "tokens", :splat_max_reached_tokens),
         {:ok, audience, name} <- audience(args["audience"], args["to"], turn) do
      run(turn, words, %{
        k: k,
        branches: expression[:branches],
        whose: expression[:whose],
        limits: limits(lines, tokens),
        audience: audience,
        audience_name: name
      })
    else
      {:refused, why} -> Toolkit.not_done() <> why
    end
  end

  defp run(turn, words, splat) do
    slug = Kumbukumbu.traversal_slug(turn.resident_id)

    tool_turn =
      turn
      |> Map.put(:composed_for, splat.audience)
      # Her deliberate reach, every domain of hers; the room's door is
      # default context's alone (kumbukumbu/retrieval#14).
      |> Map.put(:recall_room, :all)
      |> Map.put(:splat, Map.delete(splat, :audience))
      |> Map.delete(:recall)

    index =
      case queries(turn, words) do
        %{queries: []} -> Recall.no_anchors(tool_turn, slug, [], :nothing_to_compare)
        opening -> Recall.assemble(tool_turn, slug, words, opening, [])
      end

    case index[:traversal] do
      [%{expression: expression, record: record} | _] ->
        number = record!(turn, expression, record)
        view = Kumbukumbu.traversal_splat_her_view(record)
        Bookmarks.splat_answer(turn, number, view, nil)

      _no_anchors ->
        no_anchors(index, splat)
    end
  end

  # No anchors: the reason, and the withheld line when the audience held
  # back what would have anchored; no traversal ran, so no run is kept.
  defp no_anchors(index, splat) do
    reason = index |> Map.get(:text, "") |> String.split("\n") |> hd()

    withheld =
      case Map.get(index, :withheld, []) do
        [] ->
          []

        ws ->
          [
            "Withheld for the audience, told to you alone (kumbukumbu/retrieval#15): " <>
              Enum.map_join(
                ws,
                "; ",
                &"#{&1["citation"]} (#{Enum.join(List.wrap(&1["domains"]), ", ")}; decision #{&1["decision"]})"
              ) <> "."
          ]
      end

    audience = if splat.audience_name, do: ["Audience: #{splat.audience_name}"], else: []
    Enum.join(["[#{@tool} · anchors: 0 · reached: 0]" | audience] ++ [reason | withheld], "\n")
  end

  defp record!(turn, expression, record) do
    ctx = %{
      session_key: Map.get(turn, :session_key),
      turn_ref: Map.get(turn, :turn_ref),
      actor: turn.resident,
      record: Map.get(turn, :mode) != :trial
    }

    case Kumbukumbu.traversal_record_splat(turn.resident_id, ctx, expression, record) do
      {:ok, n} -> n
      _failed -> nil
    end
  end

  defp queries(%{resident: %Oneiroi.Actor{} = actor} = turn, words) do
    if String.trim(words) == "" do
      %{queries: []}
    else
      case Kumbukumbu.memory_query(turn.resident_id, words, actor, paragraphs: true) do
        %{queries: _} = opening -> opening
        _vector -> %{queries: []}
      end
    end
  end

  defp queries(_turn, _words), do: %{queries: []}

  defp words(w) when is_binary(w), do: {:ok, w}
  defp words(_), do: {:refused, "words is the text to splat around, as a string"}

  # Hers, else her default, else the platform's.
  defp expression(nil, turn) do
    case Kumbukumbu.splat_default(turn.resident_id) do
      %{branches: [_ | _] = branches} -> {:ok, %{branches: branches, whose: "hers"}}
      _platform -> {:ok, %{}}
    end
  end

  defp expression(text, _turn) do
    with {:ok, branches} <- branches(text), do: {:ok, %{branches: branches, whose: "hers"}}
  end

  @doc """
  Her expression as branches, each checked by the language from a stand-in
  anchor: `{:ok, branches}` or `{:refused, the language's reason}`.
  """
  @spec branches(term()) :: {:ok, [String.t()]} | {:refused, String.t()}
  def branches(text) when is_binary(text) do
    lines =
      text
      |> String.split("\n")
      |> Enum.map(
        &(&1
          |> String.trim()
          |> String.replace_prefix("<anchors>", "")
          |> String.trim())
      )
      |> Enum.map(&(&1 |> String.replace_prefix("|", "") |> String.trim()))
      |> Enum.reject(&(&1 == ""))

    case lines do
      [] ->
        {:refused, "expression is the hops after the anchors, e.g. {citation=all} **"}

      lines ->
        Enum.reduce_while(lines, {:ok, lines}, &parsed/2)
    end
  end

  def branches(_other), do: {:refused, "expression is the hops after the anchors, as text"}

  # One branch read by the language from a stand-in anchor.
  defp parsed(line, ok) do
    case Kumbukumbu.traversal_parse("x:bookmark/1 | " <> line) do
      {:ok, _ast} -> {:cont, ok}
      {:refused, reason} -> {:halt, {:refused, reason}}
    end
  end

  defp default_args(%{"clear" => true} = args) when not is_map_key(args, "expression"),
    do: {:ok, nil}

  defp default_args(%{"expression" => text} = args) when not is_map_key(args, "clear"),
    do: branches(text)

  defp default_args(_args),
    do: {:refused, "give expression (your default) or clear: true (the platform's), one of them"}

  defp bounded(nil, _key, _max), do: {:ok, nil}

  defp bounded(n, key, max) when is_integer(n) and n > 0 do
    house = house_max(max)

    if n <= house,
      do: {:ok, n},
      else: {:refused, "#{key} is at most #{house}, the house maximum: #{n} is past it"}
  end

  defp bounded(n, key, _max),
    do: {:refused, "#{key} is a whole number from 1: #{inspect(n)} is not one"}

  defp house_max(:splat_max_anchors), do: Config.fetch!(:kumbukumbu, :splat_max_anchors)

  defp house_max(:splat_max_reached_lines),
    do: Config.fetch!(:kumbukumbu, :splat_max_reached_lines)

  defp house_max(:splat_max_reached_tokens),
    do: Config.fetch!(:kumbukumbu, :splat_max_reached_tokens)

  defp limits(nil, nil), do: nil

  defp limits(lines, tokens),
    do: Map.reject(%{lines: lines, tokens: tokens}, fn {_k, v} -> is_nil(v) end)

  # The audience as the oracle takes one (kumbukumbu/domains#16): the dyad
  # and a conversation refused by name, one that does not resolve refused,
  # nothing embedded or run.
  defp audience(none, _to, _turn) when none in [nil, ""], do: {:ok, nil, nil}

  defp audience(kind, _to, _turn) when kind in ~w(dyad conversation),
    do:
      {:refused,
       "#{kind} is no audience: nothing inside you and your witness's dyad is decided, so nothing is filtered for it. Name who the words are for: household, person, workspace, correspondent, publication, researcher or processor. Nothing was embedded or run."}

  defp audience(kind, to, turn) do
    name = if to in [nil, ""], do: kind, else: "#{kind}:#{to}"

    case Toolkit.oracle_audience(kind, to, turn) do
      {:ok, %{"kind" => k, "id" => id}} ->
        {:ok, Kumbukumbu.audience(k, id), name}

      _refused ->
        {:refused, "no such audience: #{name}. Nothing was embedded or run."}
    end
  end
end
