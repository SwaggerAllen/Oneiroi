defmodule Oneiroi.Nisaba.Provider.OpenRouter do
  @moduledoc """
  The real provider: OpenRouter's chat completions over Req (spec §2.1),
  on the witness's own key. The only module in the tree that talks to a
  model provider, which the `model_port` check holds.

  OpenRouter reports the call's cost when asked (`usage: {include: true}`)
  and the cost is what the ledger records; when it is absent the record
  is marked estimated and carries zero rather than a guess (spec §6.11
  allows a list-price estimate, and a price list is a measurement this
  codebase has not taken).

  Status classification follows conventions §8: 408, 409, 425, 429 and
  every 5xx are transport failures (retryable); 402 is the account out of
  credits (`nisaba_credits_exhausted`, nisaba#30); any other non-2xx is a
  request the provider refused (cancelled). A model's refusal arrives as
  a 200 and is an ordinary result. Every failure leaves here as a sited
  `Nisaba.Error` (`nisaba_provider_failed`, `nisaba_credits_exhausted` or
  `nisaba_request_refused`);
  Req's own failure is wrapped by its class, never its message.
  """
  @behaviour Oneiroi.Nisaba.Provider

  alias Oneiroi.Config
  alias Oneiroi.Nisaba.Error
  alias Oneiroi.Nisaba.Halt
  alias Oneiroi.Nisaba.Money
  alias Oneiroi.Nisaba.Provider.{Embedding, Model, Request, Result, Usage}
  alias Oneiroi.Nisaba.Provider.OpenRouter.SSE

  require Logger

  @transport_statuses [408, 409, 425, 429]

  @impl Oneiroi.Nisaba.Provider
  def complete(%Request{} = request, key) when is_binary(key) do
    case Req.post(url(),
           json: body(request, false),
           headers: headers(key),
           receive_timeout: timeout()
         ) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        parse(body)

      {:ok, %Req.Response{status: status, body: body}} ->
        classify(status, body)

      {:error, reason} ->
        {:error,
         Error.caught(:nisaba_provider_failed, :nisaba_open_router_complete_transport, reason)}
    end
  end

  @impl Oneiroi.Nisaba.Provider
  def stream(%Request{} = request, key, sink) when is_binary(key) and is_function(sink, 1) do
    trace? = Config.fetch!(:nisaba, :trace_tool_deltas)
    retrying(fn -> attempt(request, key, sink, trace?) end, request.model)
  end

  @typedoc "One streamed attempt: its outcome, the absorbed stream (nil when none) and the milliseconds it took."
  @type attempt :: {{:ok, Result.t()} | {:error, Error.t()}, SSE.state() | nil, non_neg_integer()}

  @doc """
  Runs `attempt` and asks it once more when its stream stalled upstream
  before anything was delivered (`SSE.upstream_stall?/1`, nisaba#32),
  never after a stop was asked (nisaba#22). The second outcome is the
  call's, whatever it is. A failure carries the upstream's liveness in
  its `upstream:` detail. Public so the decision is testable without a
  network: `attempt` is what `stream/3` passes, one request each call.
  """
  @spec retrying((-> attempt()), String.t() | nil) :: {:ok, Result.t()} | {:error, Error.t()}
  def retrying(attempt, model) when is_function(attempt, 0) do
    {outcome, state, waited} = attempt.()

    if match?({:error, _}, outcome) and __MODULE__.SSE.upstream_stall?(state) and
         not Halt.halted?() do
      Logger.warning(
        "nisaba: an upstream stalled before answering; asking once more: " <>
          stall_line(model, state, waited),
        component: "nisaba"
      )

      {outcome, state, waited} = attempt.()
      upstream(outcome, state, waited, true)
    else
      upstream(outcome, state, waited, false)
    end
  end

  # A failed call's upstream liveness, beside its reason: which provider
  # OpenRouter named, when the first data came and how long the call ran,
  # and whether it was the retry's. Never content.
  defp upstream({:error, %Error{details: details} = e}, %{} = state, waited, retried?) do
    {:error,
     %{
       e
       | details:
           (details || []) ++
             [
               upstream: %{
                 provider: state.provider,
                 first_data_ms: state.first_data_ms,
                 waited_ms: waited,
                 liveness: __MODULE__.SSE.liveness(state),
                 retried: retried?
               }
             ]
     }}
  end

  defp upstream(outcome, _state, _waited, _retried?), do: outcome

  defp stall_line(model, state, waited) do
    {code, _message} = state.error

    "model=#{model} provider=#{state.provider || "unnamed"} code=#{code} " <>
      "after=#{Float.round(waited / 1000, 1)}s, " <>
      Error.liveness_text(__MODULE__.SSE.liveness(state), state.first_data_ms)
  end

  defp attempt(request, key, sink, trace?) do
    started = System.monotonic_time(:millisecond)

    result =
      Req.post(url(),
        json: body(request, true),
        headers: headers(key),
        receive_timeout: timeout(),
        into: collector(sink, trace?, started)
      )

    waited = System.monotonic_time(:millisecond) - started

    case result do
      {:ok, %Req.Response{status: 200, private: %{sse_state: state} = private}} ->
        # The unfinished end of the stream, counted once now it has
        # ended, unless the cut was ours (brain/tools#20).
        state =
          __MODULE__.SSE.finish(state, Map.get(private, :sse_buffer) || "", Halt.halted?())

        trace_assembled(state, trace?)
        {__MODULE__.SSE.outcome(state), state, waited}

      {:ok, %Req.Response{status: 200}} ->
        {{:error,
          Error.new(:nisaba_request_refused, :nisaba_open_router_stream_empty,
            reason: :empty_stream
          )}, nil, waited}

      {:ok, %Req.Response{status: status, private: private}} ->
        {classify(status, Map.get(private, :raw, "")), nil, waited}

      {:error, reason} ->
        {{:error,
          Error.caught(:nisaba_provider_failed, :nisaba_open_router_stream_transport, reason)},
         nil, waited}
    end
  end

  # The stream's collector: each chunk's events fed through the SSE
  # parser into the state the response carries, the raw text beside it,
  # and the first data's arrival stamped against the call's start.
  defp collector(sink, trace?, started) do
    fn {:data, data}, {req, resp} ->
      {events, rest} = __MODULE__.SSE.feed((resp.private[:sse_buffer] || "") <> data)
      trace_events(events, trace?)

      state =
        events
        |> Enum.reduce(resp.private[:sse_state] || __MODULE__.SSE.initial(), fn event, acc ->
          __MODULE__.SSE.absorb(acc, event, sink)
        end)
        |> __MODULE__.SSE.stamp(System.monotonic_time(:millisecond) - started)

      resp =
        resp
        |> Req.Response.put_private(:sse_buffer, rest)
        |> Req.Response.put_private(:sse_state, state)
        |> Req.Response.put_private(:raw, (resp.private[:raw] || "") <> data)

      # A stop asked by the sink (nisaba#22): the call ends here, what
      # came so far is the result.
      if Halt.halted?(), do: {:halt, {req, resp}}, else: {:cont, {req, resp}}
    end
  end

  defp trace_events(_events, false), do: :ok

  defp trace_events(events, true),
    do: events |> Enum.flat_map(&trace_lines/1) |> Enum.each(&trace/1)

  defp trace_assembled(_state, false), do: :ok
  defp trace_assembled(state, true), do: state |> assembled_lines() |> Enum.each(&trace/1)

  # Where a call's arguments arrive twice over (fixture runs 41240586421,
  # 41248366617 and PR 26's, six in the last): from the provider, or from
  # this adapter joining a piece twice, is not measured. Each streamed
  # tool-call piece is logged as it came, with the upstream provider the
  # chunk names, and each call as assembled, so one fixture run with the
  # trace on answers it (nisaba#21). Content, so off but in that run.
  @doc false
  @spec trace_lines(term()) :: [String.t()]
  def trace_lines(%{} = chunk) do
    provider = Map.get(chunk, "provider")

    for %{"delta" => %{"tool_calls" => [_ | _] = calls}} = choice <-
          List.wrap(Map.get(chunk, "choices")),
        call <- calls do
      function = Map.get(call, "function") || %{}

      "tool-call piece provider=#{provider} index=#{call["index"]} id=#{call["id"]} " <>
        "name=#{function["name"]} finish=#{choice["finish_reason"]} " <>
        "arguments=#{inspect(function["arguments"])}"
    end
  end

  def trace_lines(_other), do: []

  @doc false
  @spec assembled_lines(map()) :: [String.t()]
  def assembled_lines(%{tool_calls: calls}) do
    for {index, call} <- Enum.sort_by(calls, &elem(&1, 0)) do
      "tool call assembled index=#{index} id=#{call.id} name=#{call.name} " <>
        "arguments=#{inspect(call.arguments)}"
    end
  end

  defp trace(line), do: Logger.info("nisaba: " <> line, component: "nisaba")

  # The embeddings endpoint is OpenAI-shaped (`POST /embeddings` with
  # `model` and `input`, answered by `data[].embedding` in input order and
  # a `usage`), read from OpenRouter's documentation and not yet measured
  # against a live reply on this build: a claim until the first index run
  # on a witness's key (conventions §9). A cost is not expected in the
  # reply, so the record is marked estimated with zero, as `usage/1` does.
  @impl Oneiroi.Nisaba.Provider
  def embed(model, texts, key) when is_binary(model) and is_list(texts) and is_binary(key) do
    case Req.post(Config.fetch!(:nisaba, :openrouter_url) <> "/embeddings",
           json: %{model: model, input: texts, encoding_format: "float"},
           headers: headers(key),
           receive_timeout: timeout()
         ) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        parse_embedding(body, model)

      {:ok, %Req.Response{status: status, body: body}} ->
        classify(status, body)

      {:error, reason} ->
        {:error,
         Error.caught(:nisaba_provider_failed, :nisaba_open_router_embed_transport, reason)}
    end
  end

  # The list is public (no key): OpenRouter's `/models`, every model it
  # routes with its prices per token as decimal strings (nisaba#24).
  @impl Oneiroi.Nisaba.Provider
  def models do
    case Req.get(Config.fetch!(:nisaba, :openrouter_url) <> "/models", receive_timeout: timeout()) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        parse_models(body)

      {:ok, %Req.Response{status: status, body: body}} ->
        classify(status, body)

      {:error, reason} ->
        {:error,
         Error.caught(:nisaba_provider_failed, :nisaba_open_router_models_transport, reason)}
    end
  end

  @doc """
  A `/models` reply into the port's shape; public so the shape is
  testable without a network. A model whose price is not a plain
  per-token figure (a router's `-1`, an absent field) is left out: the
  catalog prices what it lists.
  """
  @spec parse_models(term()) :: {:ok, [Model.t()]} | {:error, Error.t()}
  def parse_models(%{"data" => data}) when is_list(data) do
    {:ok,
     for(
       %{"id" => id, "pricing" => %{"prompt" => p, "completion" => c}} = m <- data,
       is_binary(id),
       input = per_token_nanos(p),
       output = per_token_nanos(c),
       is_integer(input) and is_integer(output),
       do: %Model{
         id: id,
         name: m["name"],
         description: m["description"],
         input_nanos: input,
         output_nanos: output,
         context: m["context_length"],
         tools?: "tools" in List.wrap(m["supported_parameters"])
       }
     )}
  end

  def parse_models(_other),
    do: {:error, Error.new(:nisaba_provider_failed, :nisaba_open_router_models_shape)}

  # Dollars a token as a decimal string, into whole nano-dollars; a
  # negative price is a router's "varies" and is no price.
  defp per_token_nanos(value) when is_binary(value) do
    case Decimal.parse(value) do
      {d, ""} ->
        if Decimal.negative?(d),
          do: nil,
          else: d |> Decimal.mult(1_000_000_000) |> Decimal.round(0) |> Decimal.to_integer()

      _other ->
        nil
    end
  end

  defp per_token_nanos(_other), do: nil

  @doc "An embeddings reply into the port's shape; public so the shape is testable without a network."
  @spec parse_embedding(term(), String.t()) ::
          {:ok, Embedding.t()} | {:error, Error.t()}
  def parse_embedding(%{"data" => data} = body, model) when is_list(data) do
    vectors =
      data
      |> Enum.sort_by(&Map.get(&1, "index", 0))
      |> Enum.map(&Map.get(&1, "embedding"))

    if vectors != [] and
         Enum.all?(vectors, &(is_list(&1) and Enum.all?(&1, fn x -> is_number(x) end))),
       do:
         {:ok,
          %Embedding{
            model: Map.get(body, "model") || model,
            vectors: vectors,
            usage: usage(Map.get(body, "usage"))
          }},
       else:
         {:error,
          Error.new(:nisaba_request_refused, :nisaba_open_router_embedding_shape,
            reason: :embedding_shape
          )}
  end

  def parse_embedding(other, _model),
    do:
      {:error,
       Error.new(:nisaba_request_refused, :nisaba_open_router_embedding_body,
         reason: {:unexpected_body, summarize(other)}
       )}

  @doc "The request body OpenRouter receives; public so the shape is testable without a network."
  @spec body(Request.t(), boolean()) :: map()
  def body(%Request{} = request, stream?) do
    %{
      model: request.model,
      messages: Enum.map(request.messages, &message/1),
      usage: %{include: true},
      stream: stream?
    }
    |> put_unless_nil(:max_tokens, request.max_tokens)
    |> put_unless_nil(:temperature, request.temperature)
    |> put_unless_empty(:tools, request.tools)
    |> then(
      &if(request.tool_choice, do: Map.put(&1, :tool_choice, request.tool_choice), else: &1)
    )
  end

  @doc "A result from a non-streaming response body; public for the same reason as `body/2`."
  @spec parse(term()) :: {:ok, Result.t()} | {:error, Error.t()}
  def parse(%{"choices" => [choice | _]} = body) do
    message = Map.get(choice, "message", %{})
    refusal = Map.get(message, "refusal")
    finish = Map.get(choice, "finish_reason")

    {:ok,
     %Result{
       content: Map.get(message, "content") || refusal || "",
       model: Map.get(body, "model"),
       finish_reason: finish,
       refusal?: is_binary(refusal) or finish == "content_filter",
       tool_calls: tool_calls(Map.get(message, "tool_calls")),
       usage: usage(Map.get(body, "usage")),
       host: host(Map.get(body, "provider"))
     }}
  end

  def parse(other),
    do:
      {:error,
       Error.new(:nisaba_request_refused, :nisaba_open_router_completion_body,
         reason: {:unexpected_body, summarize(other)}
       )}

  # The upstream host a reply names (brain/tools#20): kept as a record,
  # nil when it names none.
  defp host(value) when is_binary(value) and value != "", do: value
  defp host(_none), do: nil

  @doc "Usage from OpenRouter's usage object; absent cost is estimated zero, marked."
  @spec usage(term()) :: Usage.t()
  def usage(%{} = u) do
    cost = Map.get(u, "cost")

    %Usage{
      prompt_tokens: Map.get(u, "prompt_tokens") || 0,
      completion_tokens: Map.get(u, "completion_tokens") || 0,
      cost_nanos: if(is_number(cost), do: Money.from_usd(cost), else: 0),
      estimated: not is_number(cost)
    }
  end

  def usage(_absent), do: %Usage{estimated: true}

  @doc "Tool calls in the port's shape: id, name and the arguments as the JSON string the model wrote."
  @spec tool_calls(term()) :: [map()]
  def tool_calls(calls) when is_list(calls) do
    for %{"id" => id, "function" => %{"name" => name} = f} <- calls do
      %{id: id, name: name, arguments: Map.get(f, "arguments") || "{}"}
    end
  end

  def tool_calls(_other), do: []

  @doc """
  A non-200 answer as a sited error: transport statuses and every 5xx
  retryable (`nisaba_provider_failed`), 402 out of credits
  (`nisaba_credits_exhausted`, nisaba#30), anything else refused. The
  status and the provider's own message ride `reason:` in the details,
  which the brain shows on a failed turn (brain#39); never the request.
  """
  @spec classify(integer(), term()) :: {:error, Error.t()}
  def classify(status, body) when status in @transport_statuses or status >= 500,
    do:
      {:error,
       Error.new(:nisaba_provider_failed, :nisaba_open_router_status_transport,
         reason: {:status, status, summarize(body)}
       )}

  # Out of credits (nisaba#30): OpenRouter's 402, the account short of
  # what the request could cost. Not a malformed request, and not the
  # resident's doing: its own kind, so the reader says what to do.
  def classify(402, body),
    do:
      {:error,
       Error.new(:nisaba_credits_exhausted, :nisaba_open_router_credits,
         reason: {:status, 402, summarize(body)}
       )}

  def classify(status, body),
    do:
      {:error,
       Error.new(:nisaba_request_refused, :nisaba_open_router_status_refused,
         reason: {:status, status, summarize(body)}
       )}

  # The provider's error message, never the request: a body echoing a
  # prompt back would put resident text in an error's details.
  @doc """
  An error body's message, and nothing else of it. A streamed refusal
  arrives as raw text, which is decoded first: sliced as it came, its
  first 200 bytes would carry the error's `metadata`, where OpenRouter
  documents putting a moderation hit's flagged input, and the summary
  rides a capture failure's reason (brain#39).
  """
  @spec summarize(term()) :: String.t() | :unparseable
  def summarize(%{"error" => %{"message" => message}}) when is_binary(message), do: message
  def summarize(%{"error" => error}) when is_binary(error), do: error

  def summarize(text) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, %{} = body} -> summarize(body)
      _not_json -> String.slice(text, 0, 200)
    end
  end

  def summarize(_other), do: :unparseable

  defp message(%{role: role, content: content} = m) do
    %{role: Atom.to_string(role), content: content}
    |> put_unless_nil(:name, m[:name])
    |> put_unless_nil(:tool_call_id, m[:tool_call_id])
    |> put_unless_nil(:tool_calls, m[:tool_calls])
  end

  defp put_unless_nil(map, _key, nil), do: map
  defp put_unless_nil(map, key, value), do: Map.put(map, key, value)
  defp put_unless_empty(map, _key, []), do: map
  defp put_unless_empty(map, key, value), do: Map.put(map, key, value)

  defp url, do: Config.fetch!(:nisaba, :openrouter_url) <> "/chat/completions"
  defp timeout, do: Config.fetch!(:nisaba, :request_timeout_ms)

  defp headers(key) do
    [{"authorization", "Bearer " <> key}, {"x-title", "Oneiroi"}]
  end

  defmodule SSE do
    @moduledoc """
    The streaming half, pure: server-sent events split from the wire and
    absorbed into a result. Public and network-free so its parsing is
    testable; the fixture it is tested against is the OpenAI-compatible
    stream format OpenRouter documents, written by hand rather than
    recorded, and says so where it is used (conventions §9).
    """

    alias Oneiroi.Nisaba.Error
    alias Oneiroi.Nisaba.Provider.OpenRouter
    alias Oneiroi.Nisaba.Provider.{Result, Usage}

    @type state :: %{
            content: iodata(),
            model: String.t() | nil,
            finish_reason: String.t() | nil,
            refusal: iodata(),
            usage: Usage.t() | nil,
            tool_calls: %{non_neg_integer() => map()},
            error: {term(), String.t() | :unparseable} | nil,
            data_events: non_neg_integer(),
            keepalives: non_neg_integer(),
            reasoning?: boolean(),
            provider: String.t() | nil,
            first_data_ms: non_neg_integer() | nil,
            undecodable: non_neg_integer()
          }

    @doc "An empty accumulator."
    @spec initial() :: state()
    def initial,
      do: %{
        content: [],
        model: nil,
        finish_reason: nil,
        refusal: [],
        usage: nil,
        tool_calls: %{},
        error: nil,
        data_events: 0,
        keepalives: 0,
        reasoning?: false,
        provider: nil,
        first_data_ms: nil,
        undecodable: 0
      }

    @doc "Complete events in `buffer`, decoded, and the unterminated rest."
    @spec feed(String.t()) :: {[term()], String.t()}
    def feed(buffer) do
      {complete, rest} =
        case String.split(buffer, ~r/\r?\n\r?\n/) do
          [only] -> {[], only}
          parts -> {Enum.drop(parts, -1), List.last(parts)}
        end

      {Enum.flat_map(complete, &decode/1), rest}
    end

    defp decode(block) do
      block
      |> String.split(~r/\r?\n/)
      |> Enum.flat_map(fn
        "data: [DONE]" -> [:done]
        "data: " <> json -> decode_json(json)
        # A data line without the space after its colon: counted with
        # the events that do not decode, and still not read
        # (brain/tools#20).
        "data:" <> _no_space -> [:undecodable]
        # A comment line, OpenRouter's ": OPENROUTER PROCESSING" among
        # them: no data, but the router alive (nisaba#32).
        ":" <> _comment -> [:keepalive]
        _other -> []
      end)
    end

    # An event that does not decode is counted, never read (brain#227):
    # dropped without a trace before, it is the count beside a call's
    # emitted side.
    defp decode_json(json) do
      case Jason.decode(json) do
        {:ok, %{} = chunk} -> [chunk]
        _other -> [:undecodable]
      end
    end

    @doc """
    The stream at its end, with what was left unfinished in the buffer
    (brain/tools#20): a leftover that held data is counted once among
    the undecodable events, and never read. A leftover of blank lines,
    comments, `data: [DONE]` or the event's other fields (`event:`,
    `id:`, `retry:`) lost nothing and is not counted; nor is any
    leftover when the stream was cut by our own stop (`halted?`), since
    that cut is ours and no loss.
    """
    @spec finish(state(), String.t(), boolean()) :: state()
    def finish(state, _rest, true), do: state

    def finish(state, rest, false) do
      if rest |> String.split(~r/\r?\n/) |> Enum.any?(&held_data?/1),
        do: %{state | undecodable: Map.get(state, :undecodable, 0) + 1},
        else: state
    end

    defp held_data?(line) do
      case String.trim(line) do
        "" -> false
        ":" <> _comment -> false
        "data: [DONE]" -> false
        "event:" <> _ -> false
        "id:" <> _ -> false
        "retry:" <> _ -> false
        _data_or_part -> true
      end
    end

    @doc "Folds one decoded event into the state, calling `sink` with any content delta."
    @spec absorb(state(), term(), (String.t() -> any())) :: state()
    def absorb(state, :done, _sink), do: state
    def absorb(state, :keepalive, _sink), do: %{state | keepalives: state.keepalives + 1}

    def absorb(state, :undecodable, _sink),
      do: %{state | undecodable: Map.get(state, :undecodable, 0) + 1}

    def absorb(state, %{} = chunk, sink) do
      # The error event itself is no sign of life (nisaba#32).
      state = %{
        state
        | data_events: state.data_events + if(Map.has_key?(chunk, "error"), do: 0, else: 1),
          provider: state.provider || string_or_nil(Map.get(chunk, "provider"))
      }

      state =
        if u = Map.get(chunk, "usage"),
          do: %{state | usage: OpenRouter.usage(u)},
          else: state

      state =
        case Map.get(chunk, "error") do
          %{} = e -> %{state | error: {Map.get(e, "code", "error"), OpenRouter.summarize(chunk)}}
          _none -> state
        end

      state = %{state | model: state.model || Map.get(chunk, "model")}

      case Map.get(chunk, "choices") do
        [choice | _] -> choice(state, choice, sink)
        _none -> state
      end
    end

    defp choice(state, choice, sink) do
      delta = Map.get(choice, "delta") || %{}
      content = Map.get(delta, "content")
      if is_binary(content) and content != "", do: sink.(content)

      %{
        state
        | reasoning?: state.reasoning? or reasoning?(delta),
          content: if(is_binary(content), do: [state.content, content], else: state.content),
          refusal:
            if(is_binary(delta["refusal"]),
              do: [state.refusal, delta["refusal"]],
              else: state.refusal
            ),
          finish_reason: Map.get(choice, "finish_reason") || state.finish_reason,
          tool_calls: tool_deltas(state.tool_calls, Map.get(delta, "tool_calls"))
      }
    end

    # Reasoning tokens, as OpenRouter passes them (`reasoning`) and as
    # some providers do (`reasoning_content`, `reasoning_details`): seen
    # as a sign the upstream is alive, never sent on or kept as words.
    defp reasoning?(delta) do
      Enum.any?(["reasoning", "reasoning_content"], &(is_binary(delta[&1]) and delta[&1] != "")) or
        match?([_ | _], delta["reasoning_details"])
    end

    defp string_or_nil(value) when is_binary(value), do: value
    defp string_or_nil(_other), do: nil

    @doc "The state with the first data's arrival, `ms` after the call began, if it has just come."
    @spec stamp(state(), non_neg_integer()) :: state()
    def stamp(%{first_data_ms: nil, data_events: n} = state, ms) when n > 0,
      do: %{state | first_data_ms: ms}

    def stamp(state, _ms), do: state

    @doc """
    How alive the upstream was before the stream ended: no data at all
    (OpenRouter's keep-alive comments are not data), reasoning and no
    more, or data that carried none of the reply.
    """
    @spec liveness(state()) ::
            :no_data | :reasoning_then_stalled | :data_then_stalled | :delivered
    def liveness(state) do
      cond do
        delivered?(state) -> :delivered
        state.data_events == 0 -> :no_data
        state.reasoning? -> :reasoning_then_stalled
        true -> :data_then_stalled
      end
    end

    @stall_codes [408, 502, 504]

    @doc """
    Whether the stream ended in an error event that says its upstream
    stalled, with nothing of the reply delivered and nothing charged:
    the one stream a second ask cannot duplicate or double-bill
    (nisaba#32). A stall is an error code of 408, 502 or 504 (a number
    or its digits), or a message naming an idle or upstream timeout.
    Nothing delivered is no words, no refusal and no tool-call piece;
    nothing charged is no usage. Every other stream is not one.
    """
    @spec upstream_stall?(state() | nil) :: boolean()
    def upstream_stall?(%{error: {code, message}, usage: nil} = state),
      do: (stall_code?(code) or stall_message?(message)) and not delivered?(state)

    def upstream_stall?(_other), do: false

    defp stall_code?(code) when is_integer(code), do: code in @stall_codes

    defp stall_code?(code) when is_binary(code),
      do: match?({n, ""} when n in @stall_codes, Integer.parse(code))

    defp stall_code?(_other), do: false

    defp stall_message?(message) when is_binary(message),
      do: message =~ ~r/\b(idle|upstream)\b.*\btime(d)?[ -]?out\b/i

    defp stall_message?(_other), do: false

    defp delivered?(state),
      do:
        IO.iodata_length(state.content) > 0 or IO.iodata_length(state.refusal) > 0 or
          map_size(state.tool_calls) > 0

    defp tool_deltas(calls, nil), do: calls

    defp tool_deltas(calls, deltas) when is_list(deltas) do
      Enum.reduce(deltas, calls, fn d, acc ->
        index = Map.get(d, "index", 0)
        f = Map.get(d, "function", %{})
        current = Map.get(acc, index, %{id: nil, name: nil, arguments: "", pieces: []})
        piece = Map.get(f, "arguments")

        # Each piece kept as it came, before the join (brain#227): the
        # emitted side a call's record carries.
        Map.put(acc, index, %{
          id: current.id || Map.get(d, "id"),
          name: current.name || Map.get(f, "name"),
          arguments: current.arguments <> (piece || ""),
          pieces: if(is_binary(piece), do: current.pieces ++ [piece], else: current.pieces)
        })
      end)
    end

    @doc """
    What the absorbed stream amounts to: the result, or the failure it
    carried. OpenRouter documents an error after streaming has begun as
    an event in the stream under a 200, with `finish_reason` `error`.
    Read as a result, as it was, such a stream is a reply with no words
    and no usage: fixture run 41240586421 ended eight of its twelve turns
    so, each recorded `ok` at zero cost. Whether those eight carried an
    error event or nothing at all was not recorded; both now fail the
    call, the provider's words kept when it gave them, and a stream
    with no words, no call, no refusal and no usage is read as nothing
    having answered.
    """
    @spec outcome(state()) :: {:ok, Result.t()} | {:error, Error.t()}
    def outcome(%{error: {code, message}}),
      do:
        {:error,
         Error.new(:nisaba_provider_failed, :nisaba_open_router_stream_error_event,
           reason: {:status, code, message}
         )}

    def outcome(%{finish_reason: "error"}),
      do:
        {:error,
         Error.new(:nisaba_provider_failed, :nisaba_open_router_stream_finished_in_error,
           reason: {:status, "error", "the stream ended in an error"}
         )}

    def outcome(%{usage: nil, tool_calls: calls} = state) when map_size(calls) == 0 do
      if IO.iodata_length(state.content) == 0 and IO.iodata_length(state.refusal) == 0,
        do:
          {:error,
           Error.new(:nisaba_provider_failed, :nisaba_open_router_stream_carried_nothing,
             reason: {:status, 200, "the stream carried nothing"}
           )},
        else: {:ok, result(state)}
    end

    def outcome(state), do: {:ok, result(state)}

    @doc "The result the absorbed stream amounts to."
    @spec result(state()) :: Result.t()
    def result(state) do
      refusal = IO.iodata_to_binary(state.refusal)
      content = IO.iodata_to_binary(state.content)

      %Result{
        content: if(content == "" and refusal != "", do: refusal, else: content),
        model: state.model,
        finish_reason: state.finish_reason,
        refusal?: refusal != "" or state.finish_reason == "content_filter",
        tool_calls: state.tool_calls |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)),
        usage: state.usage || %Usage{estimated: true},
        undecodable: Map.get(state, :undecodable, 0),
        host: state.provider
      }
    end
  end
end
