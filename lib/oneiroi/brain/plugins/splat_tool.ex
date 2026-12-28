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
        "Splat your memory around any words: they are cut into paragraphs and queried as default context's recall is, the closest records anchor, and one traversal spreads from the anchors along the connections memory holds, every line saying why it came. Changes nothing in this turn's context. words: any text. expression: #{@expression}; none runs your default, or the platform's. audience: who you mean to write for (household; person with to as your sibling's name; correspondent with to as platform:account; publication; researcher; workspace or processor with to as its id): what it may not hear never anchors or arrives, and one line to you alone names what was withheld. k: how many anchors. lines and tokens: the reached room's limits. Read a long answer on with memory_traverse, run and from. continue: a splat run's number, or 0 for this turn's default context, in place of words: what its limits left out, from the same anchors by the same expression and for the same audience, past what it and its earlier continuations showed; it teaches as the splat does, and lines and tokens set its room.",
        %{
          words: %{type: "string"},
          continue: %{type: "integer", minimum: 0},
          expression: %{type: "string"},
          audience: %{type: "string"},
          to: %{type: "string"},
          k: %{type: "integer", minimum: 1},
          lines: %{type: "integer", minimum: 1},
          tokens: %{type: "integer", minimum: 1}
        },
        [],
        kind: :read,
        constraints: [%{exactly_one: ~w(words continue)}]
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
  def deliver(%{"continue" => n} = args, turn) when not is_map_key(args, "words") do
    with {:ok, row} <- continued(n, turn),
         {:ok, lines} <- bounded(args["lines"], "lines", :splat_max_reached_lines),
         {:ok, tokens} <- bounded(args["tokens"], "tokens", :splat_max_reached_tokens),
         {:ok, audience, name} <- stored_audience(row.record["splat"], turn) do
      continue_run(turn, row, limits(lines, tokens), audience, name)
    else
      {:refused, why} -> Toolkit.not_done() <> why
    end
  end

  def deliver(%{"continue" => _}, _turn),
    do: Toolkit.not_done() <> "give words (a new splat) or continue (a run's rest), one of them"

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

  # ---- the splat's own continuation (kumbukumbu/edges#3) ----

  # The run continued: a splat's run of hers by its number, or with 0 this
  # turn's default context's.
  defp continued(0, turn) do
    case turn
         |> Map.get(:turn_ref)
         |> on_turn(turn)
         |> Enum.filter(&(&1.origin == "default_context")) do
      [_ | _] = runs -> splat_row(List.last(runs), "this turn's default context")
      [] -> {:refused, "this turn has no default context's splat to continue"}
    end
  end

  defp continued(n, turn) when is_integer(n) and n > 0 do
    case Kumbukumbu.traversal_get(turn.resident_id, n) do
      nil -> {:refused, "no run #{n} of yours"}
      row -> splat_row(row, "run #{n}")
    end
  end

  defp continued(n, _turn),
    do:
      {:refused,
       "continue is a splat run's number, or 0 for this turn's default context: #{inspect(n)} is not one"}

  defp on_turn(nil, _turn), do: []
  defp on_turn(ref, turn), do: Kumbukumbu.traversal_on_turn(turn.resident_id, ref)

  # A run continues from its anchors and its draws (kumbukumbu/traversal#6):
  # a continuation left with draws alone is a run of its own.
  defp splat_row(%{record: %{"splat" => %{"anchors" => [_ | _]}}} = row, _name), do: {:ok, row}
  defp splat_row(%{record: %{"splat" => %{"draws" => [_ | _]}}} = row, _name), do: {:ok, row}

  defp splat_row(%{record: %{"splat" => _}}, name),
    do: {:refused, "#{name} had no anchors or draws, so nothing was left out to continue"}

  defp splat_row(_row, name),
    do:
      {:refused,
       "#{name} is no splat's run: memory_traverse with continue takes up a written traversal"}

  # The audience the continued run was decided for, resolved again now:
  # the one it was composed for, else the one she named.
  defp stored_audience(%{"audience_for" => %{"kind" => kind, "id" => id}} = s, _turn),
    do: {:ok, Kumbukumbu.audience(kind, id), s["audience"]}

  defp stored_audience(%{"audience" => name}, turn) when is_binary(name) do
    case String.split(name, ":", parts: 2) do
      [kind, to] -> audience(kind, to, turn)
      [kind] -> audience(kind, nil, turn)
    end
  end

  defp stored_audience(_splat, _turn), do: {:ok, nil, nil}

  # The run taken up from its own record (kumbukumbu/traversal#6): its
  # anchors (each checked again under her rights now), its draws as
  # citation sources, its room, what it carried, its audience and its
  # expression, past what it and its earlier continuations showed:
  # deterministic, the rest of the same room comes next.
  defp continue_run(turn, row, limits, audience, name) do
    s = row.record["splat"]
    slug = Kumbukumbu.traversal_slug(turn.resident_id)
    shown = Enum.uniq((s["shown"] || []) ++ Enum.map(s["placed"] || [], & &1["citation"]))

    tool_turn =
      turn
      |> Map.put(:composed_for, audience)
      |> Map.put(:splat, continuation_splat(s, row, limits, name))
      |> Map.delete(:recall)

    tool_turn
    |> Recall.continue_splat(slug, Enum.map(s["anchors"], &anchor/1),
      draws: s["draws"] || [],
      carried: Enum.uniq((s["carried"] || []) ++ shown),
      room: room(s, row)
    )
    |> continued_answer(turn, s, row, shown)
  end

  # The continued run's expression: hers as it ran, else the platform's.
  defp continuation_splat(%{"whose" => "hers"}, row, limits, name),
    do: %{
      branches: row.expression |> String.split("\n") |> Enum.map(&after_start/1),
      whose: "hers",
      limits: limits,
      audience_name: name
    }

  defp continuation_splat(_s, _row, limits, name),
    do: %{branches: nil, whose: nil, limits: limits, audience_name: name}

  defp continued_answer(:none, _turn, _s, _row, _shown),
    do:
      Toolkit.not_done() <>
        "none of the anchors of the run continued can be opened now, so there is nothing to continue"

  defp continued_answer(%{expression: expression, record: record}, turn, s, row, shown) do
    record =
      update_in(record, ["splat"], fn r ->
        Map.merge(r, %{
          "continues" => s["continues"] || row.number,
          "shown" => Enum.uniq(shown ++ Enum.map(r["placed"], & &1["citation"]))
        })
      end)

    number = record!(turn, expression, record)
    view = Kumbukumbu.traversal_splat_her_view(record)
    Bookmarks.splat_answer(turn, number, view, nil)
  end

  defp anchor(a),
    do: %{
      citation: a["citation"],
      why: a["why"],
      similarity: a["similarity"],
      paragraph: a["paragraph"],
      filing: a["filing"]
    }

  # The room the run was admitted in: as recorded, else its origin's
  # (default context's the conversation's current domain, the tool's
  # every domain of hers, kumbukumbu/retrieval#14).
  defp room(%{"room" => "all"}, _row), do: :all
  defp room(%{"room" => %{"common" => true}}, _row), do: nil
  defp room(%{"room" => %{"person" => p, "domain" => d}}, _row), do: %{person: p, domain: d}

  defp room(_s, %{origin: "default_context"} = row),
    do: Kumbukumbu.domain_now(row.resident_id, row.session_key)

  defp room(_s, _row), do: :all

  defp after_start(line) do
    case String.split(line, " | ", parts: 2) do
      [_start, rest] -> rest
      [only] -> only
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
