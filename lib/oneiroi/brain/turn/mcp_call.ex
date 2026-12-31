defmodule Oneiroi.Brain.Turn.MCPCall do
  @moduledoc """
  One MCP tool call from an adapter, and one tools/list, from the
  request's params to the answer (spec §8; kumbukumbu/conversations#2, brain#155,
  brain#172): the turn the call lands on, the safe word's brake, the
  turn check, the one execute path (brain#137) and, for a runner, the
  call kept for its turn's capture. The MCP server's controller keeps
  only the transport: JSON-RPC, the bearer token, the request id and
  the turn header.

  Every tool runs in a turn: the one the call names in `turn` when that
  is an open turn of this adapter's; when it names a closed turn of one
  of the adapter's conversations, that conversation's open turn, or
  none, the call refused naming the turn it named; else the adapter's
  newest open turn (kumbukumbu/conversations#2); for a runner adapter the
  turn its run's header pins comes first (brain#172). Memory/use uses `turn` for the learning
  subject and `source_turn` for attribution. A tool that needs a turn
  with none open answers in words, as the brain's own tools do on misuse.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Runner
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Kumbukumbu

  @typedoc "An MCP `tools/call` result: its content, whether it is an error, and where it landed."
  @type result :: map()

  @doc """
  Runs one `tools/call`: `params` as the request carried them, `call_id`
  the call's own identity (brain#225), `pinned` the turn the run's header
  names, if any. Always answers a result; a refusal is one with
  `isError` true.
  """
  @spec call(AdapterPrincipal.t(), String.t(), map(), String.t() | nil, String.t() | nil) ::
          {:ok, result()}
  def call(%AdapterPrincipal{} = adapter, name, params, call_id, pinned),
    do: call_tool(name, params, call_id, adapter, ref(pinned))

  @doc """
  The tools a `tools/list` is served (brain#216): for a runner the
  listing its selected lease was first served, refused by name when its
  header's turn is not its own or the turn it names is one her witness
  stopped (brain#157); for any other adapter the tools of the
  turn it would land on. A refusal is its words, never an error: the
  call that met it did nothing wrong in the platform.
  """
  @spec listing(AdapterPrincipal.t(), map(), String.t() | nil) ::
          {:ok, list()} | {:refused, String.t()}
  def listing(%AdapterPrincipal{} = adapter, params, pinned) do
    named = ref(Map.get(arguments(params), "turn"))
    tools_for(adapter, named, ref(pinned))
  end

  defp coder?(%AdapterPrincipal{role: "brain", adapter: name}),
    do: AgathosDaimon.adapter_runtime(name) != nil

  defp coder?(_adapter), do: false

  defp tools_for(%AdapterPrincipal{role: "runner"} = adapter, named, pinned) do
    case Runner.listing(adapter.resident_id, adapter.adapter, named, pinned) do
      {:ok, tools} ->
        {:ok, tools}

      {:safe_word, label} ->
        {:refused, SafeWord.refusal(label)}

      {:error, %{kind: kind}} ->
        {:refused, turn_refused(kind, pinned, named)}

      nil ->
        {:ok, Tools.mcp_listing(%{resident_id: adapter.resident_id, surface_kind: :unclassified})}
    end
  end

  defp tools_for(adapter, named, _pinned) do
    case Kumbukumbu.attribute(adapter.resident_id, adapter.adapter, named) do
      %{rule: :closed} -> {:refused, closed_refused(named)}
      attribution -> {:ok, Tools.mcp_listing(turn_of(adapter, attribution))}
    end
  end

  # Her runner's turn (brain#155, #159, #172): the call lands on the
  # runner turn its adapter holds, the one its run's header pins, else the
  # one it names, else its newest, and is kept for that turn's capture as
  # the platform's loop keeps its calls.
  defp call_tool(
         name,
         params,
         call_id,
         %AdapterPrincipal{role: "runner"} = adapter,
         pinned
       ) do
    {named, arguments} = tool_arguments(name, params)
    encoded = encode(arguments)
    label = dropped_label(name, encoded)

    case Runner.turn_for(adapter.resident_id, adapter.adapter, ref(named), pinned, label) do
      {:safe_word, first} ->
        stopped(first)

      {:ok, %{turn_ref: turn_ref, session_key: key} = held} ->
        turn = %{
          surface_kind: Map.get(held, :surface_kind, :unclassified),
          surface: Map.get(held, :surface),
          model: Map.get(held, :model),
          mode: :chat,
          wake_refs: held.wake_refs,
          runner_refusal: held.runner_refusal,
          resident_id: adapter.resident_id,
          session_key: key,
          turn_ref: turn_ref,
          started_at: Map.get(held, :started_at, Clock.now()),
          resident: Actor.new(:resident, adapter.resident_id)
        }

        {output, updated} = Tools.execute(name, encoded, turn, uses: :record, call_id: call_id)

        :ok =
          Runner.tool_called(adapter.resident_id, turn_ref, %{
            role: :tool,
            content: "#{name}(#{encoded}) -> #{output}",
            sent_at: Clock.now(),
            actor: turn.resident,
            surface_families: Tools.surface_families(updated),
            # The call as it reached this endpoint (brain#227), `turn`
            # still in it, written out again from the parsed request,
            # with the id Claude Code names it by to pair it with what
            # the kit says was emitted.
            call: %{
              tool: name,
              tool_use_id: tool_use_id(params),
              received: received(params),
              result: output
            }
          })

        {:ok,
         %{
           content: [%{type: "text", text: output}],
           isError: false,
           _meta: %{"oneiroi/turn" => %{ref: turn_ref, rule: "runner"}}
         }}

      {:error, %{kind: kind}} ->
        refused(%{resident_id: adapter.resident_id}, name, arguments, label)

        {:ok,
         %{
           content: [%{type: "text", text: turn_refused(kind, pinned, ref(named))}],
           isError: true
         }}

      nil ->
        refused(%{resident_id: adapter.resident_id}, name, arguments, label)

        {:ok,
         %{
           content: [%{type: "text", text: "No turn of yours is leased to this runner."}],
           isError: true
         }}
    end
  end

  defp call_tool(
         name,
         params,
         call_id,
         %AdapterPrincipal{} = adapter,
         _pinned
       ) do
    {named, arguments} = tool_arguments(name, params)
    attribution = Kumbukumbu.attribute(adapter.resident_id, adapter.adapter, ref(named))

    if attribution.rule == :closed do
      closed(adapter, name, arguments, ref(named))
    else
      landed(name, call_id, adapter, named, arguments, attribution)
    end
  end

  # A call naming a closed turn whose conversation has none open
  # (kumbukumbu/conversations#2) ran nowhere: refused by name, and her
  # safe word in it is still a drop with nothing to stop.
  defp closed(adapter, name, arguments, named) do
    label = dropped_label(name, encode(arguments))
    refused(%{resident_id: adapter.resident_id}, name, arguments, label)

    if label,
      do: stopped(label),
      else: {:ok, %{content: [%{type: "text", text: closed_refused(named)}], isError: true}}
  end

  defp landed(name, call_id, adapter, named, arguments, attribution) do
    turn = turn_of(adapter, attribution)

    encoded = encode(arguments)
    label = dropped_label(name, encoded)

    first =
      if turn.coder do
        Kumbukumbu.coder_dropped(
          turn.resident_id,
          turn.session_key,
          turn.turn_ref,
          label
        )
      else
        label
      end

    if first do
      stopped(first)
    else
      execute(name, encoded, Map.put(turn, :call_id, call_id), attribution, named, arguments)
    end
  end

  # A call the brake found the safe word in is dropped, and a drop is
  # never counted, refused included (brain#213): the exemption is the
  # brake's own finding, so the counter still reads no arguments.
  defp refused(_turn, _name, _arguments, label) when is_binary(label), do: :ok

  defp refused(turn, name, arguments, nil),
    do: Tools.refused_before_execute(turn, name, selector(arguments))

  # Only the dispatcher's selector, and none from arguments that are not
  # an object.
  defp selector(%{} = arguments), do: arguments["action"]
  defp selector(_arguments), do: nil

  defp stopped(label),
    do: {:ok, %{content: [%{type: "text", text: SafeWord.refusal(label)}], isError: true}}

  defp dropped_label(name, encoded) do
    if SafeWord.in?(encoded), do: Tools.call_label(name, encoded)
  end

  defp execute(name, encoded, turn, attribution, named, arguments) do
    action = Tools.action_spec(name, encoded)

    text =
      if match?(%{needs_turn: true}, action) and turn.turn_ref == nil do
        refused(turn, name, arguments, nil)
        "No turn is open: report turn-start first, then call this."
      else
        # What the call did with retrieval's targets is recorded against
        # the turn it landed on (`Oneiroi.Brain.Toolkit.Uses`), read off the tool's
        # own answer before the note on where it landed is added.
        {output, _turn} = Tools.execute(name, encoded, turn, uses: :record, call_id: turn.call_id)

        output <>
          fallback_note(
            action && action.kind,
            attribution_key(name, arguments),
            named,
            attribution
          )
      end

    {:ok,
     %{
       content: [%{type: "text", text: text}],
       isError: false,
       _meta: %{
         "oneiroi/turn" => %{ref: attribution.turn_ref, rule: Atom.to_string(attribution.rule)}
       }
     }}
  end

  # Scan malformed MCP strings as received, without promoting them to
  # executable argument objects. Ordinary non-objects still supply no args.
  # Claude Code names each MCP call by its tool-use id in the request's
  # `_meta` (verified with Claude Code 2.1.354): the id its stream gives
  # the same call.
  defp tool_use_id(%{"_meta" => %{"claudecode/toolUseId" => id}}) when is_binary(id), do: id
  defp tool_use_id(_params), do: nil

  defp received(%{"arguments" => args}) when is_map(args), do: Jason.encode!(args)
  defp received(%{"arguments" => args}) when is_binary(args), do: args
  defp received(_params), do: "{}"

  defp encode(raw) when is_binary(raw), do: if(SafeWord.in?(raw), do: raw, else: "{}")
  defp encode(args) when is_list(args), do: encode(Jason.encode!(args))
  defp encode(args), do: Jason.encode!(args)

  defp tool_arguments(_name, %{"arguments" => raw}) when is_binary(raw) or is_list(raw),
    do: {nil, raw}

  defp tool_arguments(name, params) do
    args = params |> Map.get("arguments", %{}) |> arguments()
    Map.pop(args, attribution_key(name, args))
  end

  defp attribution_key("memory", %{"action" => "use"}), do: "source_turn"
  defp attribution_key(_name, _args), do: "turn"

  # The turn the tool runs in, as `Kumbukumbu.attribute/3` chose it,
  # with the resident's actor; the instant stands in for the turn's start.
  defp turn_of(%AdapterPrincipal{resident_id: id} = adapter, attribution) do
    coder = coder?(adapter)

    %{
      resident_id: id,
      coder: coder,
      surface_kind:
        if(coder,
          do: :runner,
          else: Tools.normalize_surface_kind(Map.get(attribution, :surface_kind))
        ),
      session_key: attribution.session_key,
      turn_ref: attribution.turn_ref,
      coder_session: if(coder, do: sure(attribution)),
      started_at: Clock.now(),
      resident: Actor.new(:resident, id)
    }
  end

  # The conversation a coder's call surely came from, for a take to bind
  # its step there (sunna#219): the one whose open turn the call named,
  # the one whose closed turn it named (kumbukumbu/conversations#2), or
  # the only one with a turn open; nil when the newest of several was a
  # guess, or none is open.
  defp sure(%{rule: :named, session_key: key}), do: key
  defp sure(%{rule: :conversation, session_key: key}), do: key
  defp sure(%{rule: :newest, open: 1, session_key: key}), do: key
  defp sure(_attribution), do: nil

  # The turn a run's own MCP config pinned, refused by the check that
  # fired (brain#172): the call ran nowhere, and no other turn took it.
  # Unpinned, the board refuses only a named turn her witness stopped
  # (brain#157), and the words name the call's own `turn`, not a header.
  defp turn_refused(kind, pinned, _named) when is_binary(pinned), do: pinned_refused(kind, pinned)

  defp turn_refused(:brain_runner_turn_stopped, nil, named),
    do:
      "Not done: the turn this call names (#{named}) was stopped by her witness. The call ran on no other turn."

  defp pinned_refused(:brain_runner_no_such_turn, ref),
    do:
      "Not done: the turn this run's x-oneiroi-turn header names (#{ref}) is not on the board: it ended or never was. The call ran on no other turn."

  defp pinned_refused(:brain_runner_turn_stopped, ref),
    do:
      "Not done: the turn this run's x-oneiroi-turn header names (#{ref}) was stopped by her witness. The call ran on no other turn."

  defp pinned_refused(:brain_runner_lease_lapsed, ref),
    do:
      "Not done: the turn this run's x-oneiroi-turn header names (#{ref}) is not leased to this runner: its lease lapsed or another runner holds it. The call ran on no other turn."

  # A call naming a closed turn of a conversation with none open
  # (kumbukumbu/conversations#2): its own words name the turn, as a
  # runner's refusals do (brain#172).
  defp closed_refused(named),
    do:
      "Not done: the turn this call names (#{named}) has closed, and its conversation has no turn open now. The call ran on no other turn."

  defp arguments(%{} = arguments), do: arguments
  defp arguments(_other), do: %{}

  defp ref(named) when is_binary(named) and named != "", do: named
  defp ref(_other), do: nil

  # Said only when the call wrote something somewhere it did not name
  # and there was more than one place it could have gone: the resident
  # can see which conversation it went to, and name the turn next time.
  # A read needs no word on it, nor a call with one open turn to go to.
  defp fallback_note(:write, key, named, %{rule: :newest, label: label, open: open})
       when open >= 2 do
    where = if label, do: "the conversation in #{label}", else: "the newest open conversation"

    why =
      if ref(named),
        do: "The turn named is not one open here",
        else: "No turn was named"

    "\n\n(#{why}, so this went to #{where}. Name this turn as `#{key}`, as your context gives it, to keep it on this conversation.)"
  end

  # A write that named a closed turn and stayed in its conversation says
  # so, whatever else was open (kumbukumbu/conversations#2).
  defp fallback_note(:write, key, _named, %{rule: :conversation}),
    do:
      "\n\n(The turn named has closed, so this went to the turn open now in its own conversation. Name this turn as `#{key}`, as your context gives it, to keep it on this conversation.)"

  defp fallback_note(_kind, _key, _named, _attribution), do: ""
end
