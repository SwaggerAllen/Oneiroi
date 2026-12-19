defmodule OneiroiWeb.MCPController do
  @moduledoc """
  Memory tools over MCP (spec §8, interface 1): a streamable-HTTP MCP
  server at `/mcp`, JSON-RPC 2.0 over POST, answering `initialize`,
  `ping`, `tools/list` and `tools/call` with the brain's own tool table
  (`Oneiroi.Brain.Tools`), for a bearer token naming a resident and the
  brain role or the runner's (brain#155), whose calls land on the runner
  turn it holds. Coding adapters get the resident's ordinary tools
  (dioscuri#21). Hands roles get no tools in this phase.

  Every tool runs in a turn (a bookmark's anchor, an enactment, the room
  a search reaches): the one the call names in `turn` when that is an
  open turn of this adapter's, else the adapter's newest open turn
  (kumbukumbu#41). Two Claude Code sessions open at once each have an
  open turn, and nothing Claude Code sends an HTTP MCP server says which
  session a call came from, so the ref rides the call: each turn's
  context names it, and every tool here takes it. A runner's run is
  started by the daemon, which writes each run an MCP config of its own
  carrying the `x-oneiroi-turn` header (brain#172): that header comes
  first, so a runner running several turns at once never relies on the
  model to keep a call on its turn. A header naming a turn this adapter
  does not hold is refused by its check. Memory/use uses `turn` for the
  learning subject and `source_turn` for attribution. A tool that needs a
  turn with none open answers in words, as the brain's own tools do on
  misuse. Responses are plain JSON rather than an event stream, which
  the streamable-HTTP transport allows for a request that needs no
  server-initiated messages.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.SurfaceKind
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Kumbukumbu

  @protocol "2025-06-18"

  plug(:brain_adapter)

  operation(:rpc, false)

  def rpc(conn, %{"jsonrpc" => "2.0", "method" => method} = request) do
    id = Map.get(request, "id")
    params = Map.get(request, "params", %{})

    case {method, id} do
      {"notifications/" <> _, _} -> send_resp(conn, 202, "")
      {_, nil} -> send_resp(conn, 202, "")
      _ -> json(conn, response(id, handle(method, params, adapter(conn), pinned(conn))))
    end
  end

  def rpc(conn, _params) do
    conn
    |> put_status(400)
    |> json(%{
      jsonrpc: "2.0",
      id: nil,
      error: %{code: -32_600, message: "not a JSON-RPC 2.0 request"}
    })
  end

  defp handle("initialize", _params, _adapter, _pinned) do
    {:ok,
     %{
       protocolVersion: @protocol,
       capabilities: %{tools: %{listChanged: false}},
       serverInfo: %{name: "oneiroi", version: "0.1.0"}
     }}
  end

  defp handle("ping", _params, _adapter, _pinned), do: {:ok, %{}}

  defp handle("tools/list", params, adapter, pinned) do
    with {:ok, turn} <- listing_turn(adapter, ref(Map.get(arguments(params), "turn")), pinned) do
      tools =
        for %{function: f} <-
              Tools.mcp_definitions_for(Map.put_new(turn, :resident_id, adapter.resident_id)) do
          %{
            name: f.name,
            description: f.description,
            inputSchema: with_turn(f.parameters, f.name)
          }
        end

      {:ok, %{tools: tools}}
    end
  end

  defp handle("tools/call", %{"name" => name} = params, adapter, pinned) when is_binary(name),
    do: call_tool(name, params, adapter, pinned)

  defp handle("tools/call", _params, _adapter, _pinned),
    do: {:error, -32_602, "tools/call needs a name"}

  defp handle(method, _params, _adapter, _pinned), do: {:error, -32_601, "no method " <> method}

  defp coder?(%AdapterPrincipal{role: "brain", adapter: name}),
    do: AgathosDaimon.adapter_runtime(name) != nil

  defp coder?(_adapter), do: false

  defp listing_turn(%AdapterPrincipal{role: "runner"} = adapter, named, pinned) do
    case Brain.runner_turn(adapter.resident_id, adapter.adapter, named, pinned) do
      {:ok, turn} -> {:ok, turn}
      {:safe_word, label} -> {:error, -32_602, SafeWord.refusal(label)}
      {:error, %{kind: kind}} -> {:error, -32_602, pinned_refused(kind, pinned)}
      nil -> {:ok, %{surface_kind: :unclassified}}
    end
  end

  defp listing_turn(adapter, named, _pinned) do
    attribution = Kumbukumbu.attribute(adapter.resident_id, adapter.adapter, named)
    {:ok, turn_of(adapter, attribution)}
  end

  # Her runner's turn (brain#155, #159, #172): the call lands on the
  # runner turn its adapter holds, the one its run's header pins, else the
  # one it names, else its newest, and is kept for that turn's capture as
  # the platform's loop keeps its calls.
  defp call_tool(
         name,
         params,
         %AdapterPrincipal{role: "runner"} = adapter,
         pinned
       ) do
    {named, arguments} = tool_arguments(name, params)
    encoded = encode(arguments)
    label = dropped_label(name, encoded)

    case Brain.runner_turn(adapter.resident_id, adapter.adapter, ref(named), pinned, label) do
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

        {output, updated} = Tools.execute(name, encoded, turn, uses: :record)

        :ok =
          Brain.runner_tool_called(adapter.resident_id, turn_ref, %{
            role: :tool,
            content: "#{name}(#{encoded}) -> #{output}",
            sent_at: Clock.now(),
            actor: turn.resident,
            surface_families: SurfaceKind.families_of(updated)
          })

        {:ok,
         %{
           content: [%{type: "text", text: output}],
           isError: false,
           _meta: %{"oneiroi/turn" => %{ref: turn_ref, rule: "runner"}}
         }}

      {:error, %{kind: kind}} ->
        refused(%{resident_id: adapter.resident_id}, name, arguments, label)

        {:ok, %{content: [%{type: "text", text: pinned_refused(kind, pinned)}], isError: true}}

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
         %AdapterPrincipal{} = adapter,
         _pinned
       ) do
    {named, arguments} = tool_arguments(name, params)
    attribution = Kumbukumbu.attribute(adapter.resident_id, adapter.adapter, ref(named))
    turn = turn_of(adapter, attribution)

    encoded = encode(arguments)
    label = dropped_label(name, encoded)

    first =
      if turn.coder do
        Kumbukumbu.Conversations.coder_dropped(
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
      execute(name, encoded, turn, attribution, named, arguments)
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
        # the turn it landed on (`Oneiroi.Brain.Uses`), read off the tool's
        # own answer before the note on where it landed is added.
        {output, _turn} = Tools.execute(name, encoded, turn, uses: :record)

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
  defp encode(raw) when is_binary(raw), do: if(SafeWord.in?(raw), do: raw, else: "{}")
  defp encode(args) when is_list(args), do: encode(Phoenix.json_library().encode!(args))
  defp encode(args), do: Phoenix.json_library().encode!(args)

  defp tool_arguments(_name, %{"arguments" => raw}) when is_binary(raw) or is_list(raw),
    do: {nil, raw}

  defp tool_arguments(name, params) do
    args = params |> Map.get("arguments", %{}) |> arguments()
    Map.pop(args, attribution_key(name, args))
  end

  defp attribution_key("memory", %{"action" => "use"}), do: "source_turn"
  defp attribution_key(_name, _args), do: "turn"

  defp response(id, {:ok, result}), do: %{jsonrpc: "2.0", id: id, result: result}

  defp response(id, {:error, code, message}),
    do: %{jsonrpc: "2.0", id: id, error: %{code: code, message: message}}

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
          else: SurfaceKind.normalize(Map.get(attribution, :surface_kind))
        ),
      session_key: attribution.session_key,
      turn_ref: attribution.turn_ref,
      coder_session: if(coder, do: sure(attribution)),
      started_at: Clock.now(),
      resident: Actor.new(:resident, id)
    }
  end

  # The conversation a coder's call surely came from, for a take to bind
  # its step there (sunna#219): the one whose open turn the call named, or
  # the only one with a turn open; nil when the newest of several was a
  # guess, or none is open.
  defp sure(%{rule: :named, session_key: key}), do: key
  defp sure(%{rule: :newest, open: 1, session_key: key}), do: key
  defp sure(_attribution), do: nil

  # The turn a run's own MCP config pinned, refused by the check that
  # fired (brain#172): the call ran nowhere, and no other turn took it.
  defp pinned_refused(:brain_runner_no_such_turn, ref),
    do:
      "Not done: the turn this run's x-oneiroi-turn header names (#{ref}) is not on the board: it ended or never was. The call ran on no other turn."

  defp pinned_refused(:brain_runner_turn_stopped, ref),
    do:
      "Not done: the turn this run's x-oneiroi-turn header names (#{ref}) was stopped by her witness. The call ran on no other turn."

  defp pinned_refused(:brain_runner_lease_lapsed, ref),
    do:
      "Not done: the turn this run's x-oneiroi-turn header names (#{ref}) is not leased to this runner: its lease lapsed or another runner holds it. The call ran on no other turn."

  # The turn a runner's run is pinned to by its own MCP config's header
  # (brain#172), nil when the call carries none.
  defp pinned(conn), do: conn |> get_req_header("x-oneiroi-turn") |> List.first() |> ref()

  defp arguments(%{} = arguments), do: arguments
  defp arguments(_other), do: %{}

  defp ref(named) when is_binary(named) and named != "", do: named
  defp ref(_other), do: nil

  # Every tool takes the turn it belongs to (kumbukumbu#41), beside its
  # own arguments and never required, so a runtime that cannot name it
  # still calls the tool and gets the newest open turn.
  @turn_property %{
    type: "string",
    description:
      "The turn this call belongs to, exactly as this turn's context names it. With two conversations open at once, it is what keeps this call on this conversation."
  }

  defp with_turn(%{properties: properties} = schema, "memory") do
    turn = %{
      @turn_property
      | description:
          "For action use, the recorded turn to inspect. For other actions, the open turn this call belongs to."
    }

    source = %{
      @turn_property
      | description: "For action use, the open turn this call belongs to, if needed."
    }

    schema = %{schema | properties: Map.merge(properties, %{turn: turn, source_turn: source})}

    case schema do
      %{oneOf: variants} ->
        %{schema | oneOf: Enum.map(variants, &memory_attribution(&1, source))}

      _folded ->
        schema
    end
  end

  defp with_turn(%{properties: properties} = schema, _family),
    do: %{schema | properties: Map.put(properties, :turn, @turn_property)}

  defp with_turn(schema, _family), do: schema

  defp memory_attribution(
         %{properties: %{action: %{const: "use"}} = properties} = schema,
         source
       ),
       do: %{schema | properties: Map.put(properties, :source_turn, source)}

  defp memory_attribution(schema, _source), do: schema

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

  defp fallback_note(_kind, _key, _named, _attribution), do: ""

  defp brain_adapter(conn, _opts) do
    case adapter(conn) do
      %AdapterPrincipal{role: role} when role in ["brain", "runner"] ->
        conn

      _other ->
        conn
        |> put_status(401)
        |> json(%{
          jsonrpc: "2.0",
          id: nil,
          error: %{code: -32_001, message: "a brain adapter's bearer token is required"}
        })
        |> halt()
    end
  end
end
