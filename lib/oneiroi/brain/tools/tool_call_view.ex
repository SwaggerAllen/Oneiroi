defmodule Oneiroi.Brain.Tools.ToolCallView do
  @moduledoc """
  A turn's tool calls opened raw (kumbukumbu#258, brain#227): the list,
  and each call whole, untruncated, as one reader may open it. Who may
  open which turn is Kumbukumbu's, and the result is given as it was
  returned to her (`Oneiroi.Kumbukumbu.Conversations.ToolCalls`); this module
  lays a call out: its arguments as emitted and as received with their
  comparison, the keys its tool's schema does not have, what she was
  shown back, the schema offered on that turn and the result.

  The labels claim no more than is known: "emitted" is the earliest copy
  the platform gets, and a runner's schema is the one given to the
  runner. A turn from before the records is read from its transcript
  lines, split only where the split is certain; otherwise its line is
  shown whole.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @not_done "Not done: "

  @platform_emitted "As emitted: the earliest copy the platform gets; a change upstream of it, by the provider or OpenRouter, is invisible here"
  @runner_emitted "As emitted: the input Claude Code reported for this call, the earliest copy the platform gets"
  @received "As received: the text that reached the tool code, before it was parsed"
  @before_built "not recorded: this turn is from before the emitted side was kept"
  @old_runner "emitted: not recorded by this runner version"
  @folded_check %{
    status: :folded,
    words:
      "This tool's family was folded on this turn: its actions' keys were not offered, so a key found nowhere here is not counted as a fault."
  }

  @type reader :: {:resident, String.t()} | {:account, String.t()}

  @doc "A turn's calls in order, as `reader` may list them; `:not_found` when the turn is not the reader's to open."
  @spec list(reader(), String.t(), String.t()) :: {:ok, map()} | :not_found
  def list(reader, resident_id, turn_ref) do
    case Kumbukumbu.tool_call_turn(reader, resident_id, turn_ref) do
      {:ok, turn} ->
        calls = calls(turn)

        {:ok,
         %{
           state: :open,
           turn_ref: turn_ref,
           record: record_state(turn, calls),
           calls: Enum.map(calls, &Map.take(&1, [:number, :tool, :action, :refused, :round]))
         }}

      {:closed, state, message} ->
        {:ok, %{state: state, message: message}}

      :not_found ->
        :not_found
    end
  end

  @doc "One call whole, its number counted from 1 in the turn; `{:past, count}` past the turn's last."
  @spec call(reader(), String.t(), String.t(), pos_integer()) ::
          {:ok, map()} | {:past, non_neg_integer()} | :not_found
  def call(reader, resident_id, turn_ref, number) do
    case Kumbukumbu.tool_call_turn(reader, resident_id, turn_ref) do
      {:ok, turn} ->
        calls = calls(turn)

        case Enum.find(calls, &(&1.number == number)) do
          nil ->
            {:past, length(calls)}

          call ->
            {:ok, call |> Map.put(:of, length(calls)) |> Map.put(:state, :open) |> lists(turn)}
        end

      {:closed, state, message} ->
        {:ok, %{state: state, message: message}}

      :not_found ->
        :not_found
    end
  end

  defp record_state(%{records: [_ | _]}, _calls), do: :kept
  defp record_state(%{missing?: true}, _calls), do: :missing
  defp record_state(%{failed?: true}, []), do: :not_kept
  defp record_state(_turn, _calls), do: :before

  defp calls(%{records: [_ | _] = records} = turn), do: Enum.map(records, &from_record(&1, turn))

  defp calls(turn) do
    turn.lines
    |> Enum.with_index(1)
    |> Enum.map(fn {line, number} -> from_line(line, number, turn) end)
  end

  # ---- a recorded call ----

  defp from_record(row, turn) do
    r = row.record
    texts = turn.texts
    text = &if(is_binary(&1), do: Map.get(texts, &1))
    runtime = if row.runtime == "runner", do: :runner, else: :platform
    received = text.(r["received"])
    emitted = emitted(runtime, r["emitted"] || %{}, text)
    schema = schema(runtime, r, text)
    action = r["action"]
    result = text.(r["result"])
    reached = r["reached"] != false

    %{
      turn_ref: turn.turn_ref,
      session_key: turn.session_key,
      number: r["number"],
      tool: r["tool"],
      action: action,
      refused: refused?(result),
      round: r["round"],
      head: %{
        round: r["round"],
        at: at(row.at),
        model: row.model,
        host: host(runtime, r["host"]),
        runtime: runtime
      },
      emitted: emitted,
      received: side(received, @received, "not recorded"),
      comparison: compare(emitted, received, runtime),
      shown_back: text.(r["shown_back"]) || nil,
      schema: schema,
      result: result(result, reached),
      line: nil,
      matched: if(runtime == :runner, do: r["matched"] != false),
      reached: reached,
      schema_digests: Enum.filter([r["schema"]], &is_binary/1)
    }
  end

  defp emitted(:platform, %{"pieces" => pieces} = e, text) when is_list(pieces) do
    joined = text.(e["joined"]) || Enum.map_join(pieces, &(text.(&1) || ""))

    %{
      recorded: true,
      text: joined,
      pieces: Enum.map(pieces, &(text.(&1) || "")),
      undecodable: e["undecodable"],
      why: nil,
      label: @platform_emitted
    }
  end

  defp emitted(:runner, %{"raw" => raw}, text) when is_binary(raw),
    do: %{
      recorded: true,
      text: text.(raw),
      pieces: nil,
      undecodable: nil,
      why: nil,
      label: @runner_emitted
    }

  defp emitted(runtime, e, _text) do
    why = e["why"] || if(runtime == :runner, do: @old_runner, else: @before_built)
    label = if runtime == :runner, do: @runner_emitted, else: @platform_emitted
    %{recorded: false, text: nil, pieces: nil, undecodable: nil, why: why, label: label}
  end

  # The upstream host the stream named (brain/tools#20): a runner's call,
  # a call from before it was kept and a stream that named none have none.
  defp host(:platform, host) when is_binary(host) and host != "", do: host
  defp host(_runtime, _none), do: nil

  defp side(text, label, _why) when is_binary(text),
    do: %{recorded: true, text: text, why: nil, label: label}

  defp side(_none, label, why), do: %{recorded: false, text: nil, why: why, label: label}

  defp at(nil), do: nil
  defp at(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp at(other), do: to_string(other)

  defp refused?(result) when is_binary(result), do: String.starts_with?(result, @not_done)
  defp refused?(_none), do: false

  defp result(text, false) when text in [nil, ""],
    do: %{text: nil, words: "Never reached the platform."}

  defp result(nil, _reached), do: %{text: nil, words: "The result was not recorded."}
  defp result(text, _reached), do: %{text: text, words: nil}

  # ---- the comparison ----

  @doc false
  def compare(%{recorded: false, why: why}, _received, _runtime), do: cannot(why)

  def compare(_emitted, nil, _runtime),
    do: cannot("The received side was not recorded: nothing to compare.")

  def compare(%{text: emitted}, received, _runtime) when emitted == received,
    do: %{
      verdict: :identical,
      words: "Identical, character for character.",
      removed_turn: false,
      added: [],
      missing: [],
      changed: []
    }

  def compare(%{text: emitted}, received, _runtime) do
    case {decode(emitted), decode(received)} do
      {{:ok, a}, {:ok, b}} ->
        objects(a, b)

      _unparsed ->
        %{
          verdict: :different,
          words: "Different, and one side does not read as a JSON object: compare the texts.",
          removed_turn: false,
          added: [],
          missing: [],
          changed: []
        }
    end
  end

  # Two sides that both read as JSON objects.
  defp objects(a, b) do
    removed_turn = Map.has_key?(a, "turn") and not Map.has_key?(b, "turn")
    a = if removed_turn, do: Map.delete(a, "turn"), else: a

    if a == b do
      %{
        verdict: :same_content,
        words:
          "The same content, written differently." <>
            if(removed_turn,
              do: " The runner's `turn` was removed before the tool code read it.",
              else: ""
            ),
        removed_turn: removed_turn,
        added: [],
        missing: [],
        changed: []
      }
    else
      added = Map.keys(b) -- Map.keys(a)
      missing = Map.keys(a) -- Map.keys(b)
      changed = for {k, v} <- b, Map.has_key?(a, k), a[k] != v, do: k

      %{
        verdict: :different,
        words: "Different: " <> different_words(added, missing, changed),
        removed_turn: removed_turn,
        added: Enum.sort(added),
        missing: Enum.sort(missing),
        changed: Enum.sort(changed)
      }
    end
  end

  defp different_words(added, missing, changed) do
    [
      {"added", added},
      {"missing", missing},
      {"changed", changed}
    ]
    |> Enum.reject(&(elem(&1, 1) == []))
    |> Enum.map_join("; ", fn {what, keys} ->
      "#{what} #{keys |> Enum.sort() |> Enum.join(", ")}"
    end)
    |> case do
      "" -> "the same keys, written differently."
      words -> words <> "."
    end
  end

  defp cannot(why),
    do: %{
      verdict: :cannot_compare,
      words: "Cannot compare: #{String.trim_trailing(why, ".")}.",
      removed_turn: false,
      added: [],
      missing: [],
      changed: []
    }

  defp decode(text) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, %{} = map} -> {:ok, map}
      _other -> :error
    end
  end

  defp decode(_none), do: :error

  # ---- the keys its schema does not have ----

  @doc false
  def unknown_keys(received, tool, action) do
    with {:ok, args} <- decode(received), %{} = params <- parameters(tool) do
      args
      |> Map.keys()
      |> Enum.reject(&(&1 in ["action", "turn"]))
      |> Enum.sort()
      |> Enum.flat_map(&key_verdict(&1, params, action))
    else
      _none -> []
    end
  end

  defp key_verdict(key, %{"oneOf" => variants}, action) when is_list(variants) do
    own = Enum.find(variants, &(const(&1) == action))

    if own && Map.has_key?(get_in(own, ["properties"]) || %{}, key) do
      []
    else
      others =
        for v <- variants,
            v != own,
            Map.has_key?(v["properties"] || %{}, key),
            a = const(v),
            do: a

      case others do
        [] ->
          [nowhere(key)]

        actions ->
          [
            %{
              key: key,
              verdict: :other_action,
              actions: actions,
              words: "belongs to another action: #{Enum.join(actions, ", ")}"
            }
          ]
      end
    end
  end

  defp key_verdict(key, params, _action) do
    if Map.has_key?(params["properties"] || %{}, key), do: [], else: [nowhere(key)]
  end

  defp nowhere(key),
    do: %{key: key, verdict: :nowhere, actions: [], words: "found nowhere in this tool's schema"}

  defp const(variant), do: get_in(variant, ["properties", "action", "const"])

  defp parameters(%{"function" => %{"parameters" => params}}), do: params
  defp parameters(%{"inputSchema" => params}), do: params
  defp parameters(%{"input_schema" => params}), do: params
  defp parameters(_tool), do: nil

  defp tool_name(%{"function" => %{"name" => name}}), do: name
  defp tool_name(%{"name" => name}), do: name
  defp tool_name(_tool), do: nil

  # ---- the schema ----

  defp schema(runtime, r, text) do
    heading =
      if runtime == :runner, do: "Schema given to the runner", else: "Schema offered on this turn"

    digest = r["schema"]

    case decode_list(text.(digest)) do
      {:ok, tools} ->
        case Enum.find(tools, &(tool_name(&1) == r["tool"])) do
          nil ->
            %{
              status: :not_offered,
              heading: heading,
              words: "not offered on this turn",
              tool: nil,
              digest: digest,
              lists: []
            }

          tool ->
            %{
              status: :offered,
              heading: heading,
              words: nil,
              tool: tool,
              digest: digest,
              lists: []
            }
        end

      :error ->
        %{
          status: :unknown,
          heading: heading,
          words: "The tool list this call's request carried was not kept.",
          tool: nil,
          digest: digest,
          lists: []
        }
    end
  end

  defp decode_list(text) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, tools} when is_list(tools) -> {:ok, tools}
      {:ok, %{"tools" => tools}} when is_list(tools) -> {:ok, tools}
      _other -> :error
    end
  end

  defp decode_list(_none), do: :error

  # The whole tool lists of the turn, one tap away: the recorded calls'
  # by their texts, an older turn's by the snapshots kept with it.
  defp lists(%{schema: schema} = call, turn) do
    recorded =
      for row <- turn.records,
          digest = row.record["schema"],
          is_binary(digest),
          {:ok, tools} <- [decode_list(Map.get(turn.texts, digest))],
          uniq: true,
          do: %{digest: digest, role: nil, first_round: row.record["round"], tools: tools}

    lists = if recorded == [], do: snapshot_lists(turn), else: Enum.uniq_by(recorded, & &1.digest)
    call = Map.delete(call, :schema_digests)
    older? = schema.status == :unknown and is_nil(schema.digest)
    call = %{call | schema: older_schema(%{schema | lists: lists}, call, lists)}
    keys_checked(call, older? and disagree?(lists, call.tool))
  end

  # The keys are checked against the schema as resolved for the call
  # (kumbukumbu#258): a schema not known, a tool not offered, two lists
  # that disagree on the tool, or arguments that do not read as an object
  # say they could not be checked, never an empty list.
  defp keys_checked(call, disagree?) do
    {keys, check} = key_check(call, disagree?)
    call |> Map.put(:unknown_keys, keys) |> Map.put(:keys_check, check)
  end

  defp key_check(%{schema: %{status: :unknown}}, _disagree?),
    do: unchecked("the tool list this call's request carried was not kept")

  defp key_check(%{schema: %{status: :not_offered}}, _disagree?),
    do: unchecked("the tool was not offered on this turn")

  defp key_check(%{schema: %{lists: lists}}, true),
    do:
      unchecked(
        "this turn had #{length(lists)} tool lists that disagree on this tool, and the call's round is unknown"
      )

  defp key_check(%{received: %{text: received}, schema: %{tool: tool}, action: action}, _d) do
    case decode(received) do
      {:ok, _args} ->
        keys = unknown_keys(received, tool, action)
        if folded?(tool), do: {keys, @folded_check}, else: {keys, %{status: :checked, words: nil}}

      :error ->
        unchecked("the arguments as received were not recorded or do not read as a JSON object")
    end
  end

  defp unchecked(why), do: {nil, %{status: :unchecked, words: "Could not be checked: #{why}."}}

  # A family folded on its turn is offered as a stub naming `action` alone
  # (brain#192), so every key reads as found nowhere, valid ones included.
  defp folded?(tool) do
    case parameters(tool) do
      %{"oneOf" => _variants} -> false
      %{"properties" => props} -> Map.keys(props) -- ["action", "turn"] == []
      _other -> false
    end
  end

  defp disagree?(lists, tool) do
    lists
    |> Enum.map(fn l -> Enum.find(l.tools, &(tool_name(&1) == tool)) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> length()
    |> Kernel.>(1)
  end

  # An older call's schema, from the turn's snapshots: offered when one
  # list had the tool, both offered when the call's round is unknown.
  defp older_schema(%{status: :unknown, digest: nil} = schema, call, [_ | _] = lists) do
    having = Enum.filter(lists, fn l -> Enum.any?(l.tools, &(tool_name(&1) == call.tool)) end)

    case {lists, having} do
      {_, []} ->
        %{schema | status: :not_offered, words: "not offered on this turn"}

      {[_one], [list]} ->
        %{
          schema
          | status: :offered,
            words: nil,
            digest: list.digest,
            tool: Enum.find(list.tools, &(tool_name(&1) == call.tool))
        }

      {_many, [list | _]} ->
        %{
          schema
          | status: :offered,
            words:
              "This turn had #{length(lists)} tool lists and the call's round is unknown: each is offered.",
            digest: list.digest,
            tool: Enum.find(list.tools, &(tool_name(&1) == call.tool))
        }
    end
  end

  defp older_schema(schema, _call, _lists), do: schema

  defp snapshot_lists(%{surface: %{presentations: [_ | _] = entries}}) do
    digests = Enum.map(entries, & &1["digest"])

    defs =
      Scope.platform(fn ->
        Repo.all(
          from(s in "brain_surface_snapshot",
            where: s.digest in ^digests,
            select: {s.digest, s.definitions}
          )
        )
      end)
      |> Map.new()

    for e <- entries, tools = defs[e["digest"]], is_list(tools) do
      %{
        digest: e["digest"],
        role: e["role"],
        first_round: e["first_round"],
        tools: stringify(tools)
      }
    end
  end

  defp snapshot_lists(_turn), do: []

  defp stringify(value), do: value |> Jason.encode!() |> Jason.decode!()

  # ---- as her read gives it (brain#228) ----

  @doc "A call as plain text, for her `transcript` read: every part whole, in the view's order."
  @spec text(map()) :: String.t()
  def text(call) do
    head = call.head

    [
      "Turn #{call.turn_ref}, call #{call.number} of #{call.of}: #{call.tool}" <>
        if(call.action, do: " (action #{call.action})", else: "") <>
        " · round #{head.round || "unknown"} · #{head.at || "time unknown"} · model #{head.model || "unreported"} · host #{Map.get(head, :host) || "not recorded"} · #{head.runtime}",
      call.comparison.words,
      panel(call.emitted),
      panel(call.received),
      unknown_text(call),
      call.shown_back && "You were shown back:\n" <> call.shown_back,
      schema_text(call.schema),
      call.line && "The stored line, whole:\n" <> call.line,
      result_text(call.result),
      call.matched == false && "Not matched: the emitted and received calls could not be paired."
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n\n")
  end

  defp panel(%{recorded: true, text: text, label: label} = side) do
    # A platform stream's count (brain/tools#20): zero said as 0, and a
    # count never kept said so, never left blank. A runner has no stream.
    undecodable =
      case {Map.get(side, :pieces), Map.get(side, :undecodable)} do
        {pieces, n} when is_list(pieces) and is_integer(n) ->
          " (#{n} stream #{if n == 1, do: "event", else: "events"} could not be decoded)"

        {pieces, _none} when is_list(pieces) ->
          " (stream events that could not be decoded: not recorded)"

        _runner ->
          ""
      end

    label <> undecodable <> ":\n" <> if(text == "", do: "Empty: no characters.", else: text)
  end

  defp panel(%{why: why, label: label}), do: label <> ": " <> why <> "."

  defp unknown_text(%{unknown_keys: nil, keys_check: %{words: words}}),
    do: "Keys this tool's schema does not have: " <> words

  defp unknown_text(%{unknown_keys: [], keys_check: %{status: :checked}}), do: nil

  defp unknown_text(%{unknown_keys: keys, keys_check: check}),
    do:
      "Keys this tool's schema does not have:" <>
        if(check.words, do: " " <> check.words, else: "") <>
        Enum.map_join(keys, "", &"\n- #{&1.key}: #{&1.words}")

  defp schema_text(%{tool: tool} = schema) when is_map(tool),
    do:
      schema.heading <>
        " (list #{schema.digest})" <>
        if(schema.words, do: ": " <> schema.words, else: "") <>
        ":\n" <> Jason.encode!(tool, pretty: true)

  defp schema_text(schema), do: schema.heading <> ": " <> (schema.words || "not kept")

  defp result_text(%{text: text}) when is_binary(text), do: "The result, as returned:\n" <> text
  defp result_text(%{words: words}), do: "The result: " <> words

  # ---- a call from before the records: its transcript line ----

  defp from_line(line, number, turn) do
    content = line.content || ""
    base = line_base(line, number, turn)
    from_split(split(content), base, content)
  end

  defp line_base(line, number, turn) do
    runtime = if turn.adapter in [nil, "brain"], do: :platform, else: :runner

    emitted = %{
      recorded: false,
      text: nil,
      pieces: nil,
      undecodable: nil,
      why: if(runtime == :runner, do: @old_runner, else: @before_built),
      label: if(runtime == :runner, do: @runner_emitted, else: @platform_emitted)
    }

    %{
      turn_ref: turn.turn_ref,
      session_key: turn.session_key,
      number: number,
      head: %{round: nil, at: at(line.sent_at), model: line.model, host: nil, runtime: runtime},
      emitted: emitted,
      comparison: cannot(emitted.why),
      shown_back: nil,
      schema: %{
        status: :unknown,
        heading:
          if(runtime == :runner,
            do: "Schema given to the runner",
            else: "Schema offered on this turn"
          ),
        words: "The tool list this call's request carried was not kept.",
        tool: nil,
        digest: nil,
        lists: []
      },
      matched: nil,
      reached: true,
      round: nil
    }
  end

  defp from_split({:ok, name, args, output}, base, _content) do
    action =
      case decode(args) do
        {:ok, %{"action" => a}} when is_binary(a) -> a
        _other -> nil
      end

    Map.merge(base, %{
      tool: name,
      action: action,
      refused: refused?(output),
      received: side(args, @received, "not recorded"),
      result: result(output, true),
      line: nil
    })
  end

  defp from_split(:uncertain, base, content) do
    Map.merge(base, %{
      tool: content |> String.split("(", parts: 2) |> hd(),
      action: nil,
      refused: String.contains?(content, ") -> " <> @not_done),
      received:
        side(
          nil,
          @received,
          "the stored line could not be split with certainty: it is shown whole"
        ),
      result: %{
        text: nil,
        words: "The stored line could not be split with certainty: it is shown whole."
      },
      line: content
    })
  end

  @doc """
  A stored line `name(arguments) -> output` split only where the split is
  certain: one `) -> ` in it, or only one whose arguments read as a JSON
  object. Anything else is `:uncertain`.
  """
  @spec split(String.t()) :: {:ok, String.t(), String.t(), String.t()} | :uncertain
  def split(content) do
    case Regex.run(~r/\A([A-Za-z0-9_\-]+)\((.*)\z/s, content) do
      [_, name, rest] -> certain(name, candidates(rest))
      _other -> :uncertain
    end
  end

  defp candidates(rest) do
    rest
    |> cuts()
    |> Enum.map(fn at ->
      {binary_part(rest, 0, at), binary_part(rest, at + 5, byte_size(rest) - at - 5)}
    end)
  end

  defp certain(name, [{args, output}]), do: {:ok, name, args, output}

  defp certain(name, many) do
    case Enum.filter(many, fn {args, _} -> args == "" or match?({:ok, _}, decode(args)) end) do
      [{args, output}] -> {:ok, name, args, output}
      _ -> :uncertain
    end
  end

  defp cuts(rest) do
    rest |> :binary.matches(") -> ") |> Enum.map(&elem(&1, 0))
  end
end
