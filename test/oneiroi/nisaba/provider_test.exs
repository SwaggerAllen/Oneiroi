defmodule Oneiroi.Nisaba.ProviderTest do
  @moduledoc """
  The port's two implementations, with no network: the fake's scripting
  and pricing, and the OpenRouter adapter's request shape, response
  parsing and stream parsing over an OpenAI-compatible fixture. The
  stream fixture is hand-written from OpenRouter's documented format,
  not recorded (conventions §9), and a live run on the witness's key is
  the measurement that confirms it.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Oneiroi.Nisaba.Error
  alias Oneiroi.Nisaba.Provider.{Embedding, Fake, OpenRouter, Request, Result, Usage}
  alias Oneiroi.Nisaba.Provider.OpenRouter.SSE

  @request Request.new("fake/model", [
             %{role: :user, content: "three words here"}
           ])

  describe "the fake" do
    test "answers from the request by default and prices every token the same" do
      assert {:ok, %Result{} = r} = Fake.complete(@request, "key")
      assert r.content == "The fake provider heard: three words here"
      assert r.refusal? == false
      assert r.usage.prompt_tokens == 3
      assert r.usage.completion_tokens == 7
      assert r.usage.cost_nanos == 10 * Fake.nanos_per_token()
      assert r.usage.estimated == false
    end

    test "refuses a tool message the chat format refuses, as the provider does" do
      tools = [%{type: "function", function: %{name: "t"}}]
      call = %{id: "c1", type: "function", function: %{name: "t", arguments: "{}"}}
      asks = %{role: :assistant, content: "", tool_calls: [call]}
      answers = %{role: :tool, tool_call_id: "c1", content: "done"}
      user = %{role: :user, content: "hi"}

      refused =
        &match?(
          {:error,
           %{
             kind: :nisaba_request_refused,
             site: :nisaba_fake_wire_refused,
             details: [reason: {:status, 400, _}]
           }},
          Fake.complete(&1, "k")
        )

      assert {:ok, %Result{}} =
               Fake.complete(Request.new("m", [user, asks, answers], tools: tools), "k")

      # A bare tool message, as a replayed transcript once sent one.
      assert refused.(Request.new("m", [user, %{role: :tool, content: "done"}], tools: tools))
      # An answer to a call nobody made.
      assert refused.(Request.new("m", [user, %{answers | tool_call_id: "c2"}], tools: tools))
      # A call left unanswered, before more words and at the end.
      assert refused.(Request.new("m", [user, asks, user], tools: tools))
      assert refused.(Request.new("m", [user, asks], tools: tools))
      # Either half in a request that names no tools.
      assert refused.(Request.new("m", [user, asks, answers]))
      # A call whose arguments are not one JSON object, as a provider refused
      # one object twice over (fixture run 41248366617).
      twice = put_in(asks.tool_calls, [%{call | function: %{name: "t", arguments: "{}{}"}}])
      assert refused.(Request.new("m", [user, twice, answers], tools: tools))
    end

    test "a scripted reply, refusal and failure, per process" do
      Fake.reply("scripted")
      assert {:ok, %Result{content: "scripted", refusal?: false}} = Fake.complete(@request, "k")

      Fake.refuse("I would rather not.")

      assert {:ok, %Result{content: "I would rather not.", refusal?: true}} =
               Fake.complete(@request, "k")

      Fake.fail(:transport)

      assert {:error, %{kind: :nisaba_provider_failed, site: :nisaba_fake_scripted_transport}} =
               Fake.complete(@request, "k")

      Fake.clear()

      assert {:ok, %Result{content: "The fake provider heard: " <> _}} =
               Fake.complete(@request, "k")
    end

    test "embeds deterministically at the pinned width, unit length, near for shared words, and fails when scripted" do
      assert {:ok, %Embedding{model: "fake/embed", vectors: [a, b, c], usage: usage}} =
               Fake.embed(
                 "fake/embed",
                 ["roses by the gate", "roses by the wall", "salt and gulls"],
                 "k"
               )

      assert length(a) == Fake.width() and Fake.width() == 1536
      assert_in_delta Enum.sum(Enum.map(a, &(&1 * &1))), 1.0, 1.0e-9

      assert a ==
               elem(
                 Fake.embed("fake/embed", ["roses by the gate"], "k")
                 |> elem(1)
                 |> Map.fetch!(:vectors)
                 |> List.pop_at(0),
                 0
               )

      dot = fn x, y -> Enum.zip(x, y) |> Enum.map(fn {p, q} -> p * q end) |> Enum.sum() end
      assert dot.(a, b) > dot.(a, c)
      assert usage.prompt_tokens == 11 and usage.completion_tokens == 0
      assert usage.cost_nanos == 11 * Fake.nanos_per_token()

      Fake.embed_fail(:transport)

      assert {:error, %{kind: :nisaba_provider_failed, site: :nisaba_fake_scripted_transport}} =
               Fake.embed("fake/embed", ["x"], "k")

      Fake.clear()
      assert {:ok, _} = Fake.embed("fake/embed", ["x"], "k")
    end

    test "streams the reply in pieces to the sink and returns the same result" do
      Fake.reply("one two three")
      parent = self()

      assert {:ok, %Result{content: "one two three"}} =
               Fake.stream(@request, "k", &send(parent, {:delta, &1}))

      assert_received {:delta, "one "}
      assert_received {:delta, "two "}
      assert_received {:delta, "three"}
    end
  end

  describe "the OpenRouter adapter, without a network" do
    test "the request body asks for the cost and carries only what was set" do
      body = OpenRouter.body(@request, false)
      assert body.model == "fake/model"
      assert body.messages == [%{role: "user", content: "three words here"}]
      assert body.usage == %{include: true}
      assert body.stream == false
      refute Map.has_key?(body, :max_tokens)

      body = OpenRouter.body(%{@request | max_tokens: 10, temperature: 0.2}, true)
      assert body.max_tokens == 10 and body.temperature == 0.2 and body.stream == true
    end

    test "a completion parses with its reported cost in nano-dollars" do
      assert {:ok, %Result{} = r} =
               OpenRouter.parse(%{
                 "model" => "openai/gpt-4o-mini",
                 "choices" => [
                   %{"message" => %{"content" => "hello"}, "finish_reason" => "stop"}
                 ],
                 "usage" => %{
                   "prompt_tokens" => 10,
                   "completion_tokens" => 2,
                   "cost" => 0.0000195
                 }
               })

      assert r.content == "hello" and r.model == "openai/gpt-4o-mini"

      assert r.usage == %Usage{
               prompt_tokens: 10,
               completion_tokens: 2,
               cost_nanos: 19_500,
               estimated: false
             }

      refute r.refusal?
    end

    test "a refusal is an ordinary result in the model's words, and a missing cost is marked estimated" do
      assert {:ok, %Result{} = r} =
               OpenRouter.parse(%{
                 "choices" => [
                   %{
                     "message" => %{"content" => nil, "refusal" => "I can't help with that."},
                     "finish_reason" => "stop"
                   }
                 ],
                 "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 2}
               })

      assert r.refusal? and r.content == "I can't help with that."
      assert r.usage.estimated and r.usage.cost_nanos == 0

      assert {:error,
              %{
                kind: :nisaba_request_refused,
                site: :nisaba_open_router_completion_body,
                details: [reason: {:unexpected_body, "no"}]
              }} = OpenRouter.parse(%{"error" => %{"message" => "no"}})

      # A streamed refusal is raw text: its message is kept and its
      # metadata, where a moderation hit's input would sit, is not.
      raw =
        Jason.encode!(%{
          "error" => %{
            "message" => "Input was flagged",
            "metadata" => %{"flagged_input" => "what she said"}
          }
        })

      assert OpenRouter.summarize(raw) == "Input was flagged"
      assert OpenRouter.summarize("<html>bad gateway</html>") == "<html>bad gateway</html>"
      assert OpenRouter.summarize(~s({"other": 1})) == :unparseable
    end

    test "tool calls carry the arguments as the model wrote them" do
      assert [%{id: "c1", name: "bookmark_add", arguments: ~s({"line":"x"})}] =
               OpenRouter.tool_calls([
                 %{
                   "id" => "c1",
                   "type" => "function",
                   "function" => %{"name" => "bookmark_add", "arguments" => ~s({"line":"x"})}
                 }
               ])
    end

    test "a stream of deltas assembles the reply, the usage from the last chunk, and the sink saw every delta" do
      wire =
        ": OPENROUTER PROCESSING\n\n" <>
          ~s(data: {"model":"openai/gpt-4o-mini","choices":[{"delta":{"content":"Hel"},"finish_reason":null}]}\n\n) <>
          ~s(data: {"choices":[{"delta":{"content":"lo"},"finish_reason":"stop"}]}\n\n) <>
          ~s(data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":1,"cost":0.000001}}\n\n) <>
          "data: [DONE]\n\n"

      # Fed in two halves split mid-event, as a socket delivers it.
      {a, b} = String.split_at(wire, 70)
      {events1, rest} = SSE.feed(a)
      {events2, ""} = SSE.feed(rest <> b)

      parent = self()

      state =
        Enum.reduce(
          events1 ++ events2,
          SSE.initial(),
          &SSE.absorb(&2, &1, fn d -> send(parent, {:delta, d}) end)
        )

      assert %Result{content: "Hello", model: "openai/gpt-4o-mini", finish_reason: "stop"} =
               r = SSE.result(state)

      assert r.usage == %Usage{
               prompt_tokens: 5,
               completion_tokens: 1,
               cost_nanos: 1_000,
               estimated: false
             }

      assert_received {:delta, "Hel"}
      assert_received {:delta, "lo"}
    end

    test "streamed tool calls assemble by index across deltas" do
      chunks = [
        %{
          "choices" => [
            %{
              "delta" => %{
                "tool_calls" => [
                  %{
                    "index" => 0,
                    "id" => "c1",
                    "function" => %{"name" => "f", "arguments" => "{\"a\":"}
                  }
                ]
              }
            }
          ]
        },
        %{
          "choices" => [
            %{
              "delta" => %{
                "tool_calls" => [%{"index" => 0, "function" => %{"arguments" => "1}"}}]
              },
              "finish_reason" => "tool_calls"
            }
          ]
        }
      ]

      state = Enum.reduce(chunks, SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end))

      assert %Result{
               tool_calls: [%{id: "c1", name: "f", arguments: "{\"a\":1}"}],
               finish_reason: "tool_calls"
             } = SSE.result(state)
    end
  end

  describe "the tool-call trace (nisaba#21)" do
    test "each streamed piece is a line with its provider and arguments as they came, and each call as assembled" do
      piece = fn args ->
        %{
          "provider" => "SomeHost",
          "choices" => [
            %{
              "delta" => %{
                "tool_calls" => [
                  %{
                    "index" => 0,
                    "id" => "c1",
                    "function" => %{"name" => "f", "arguments" => args}
                  }
                ]
              }
            }
          ]
        }
      end

      assert [line] = OpenRouter.trace_lines(piece.(~s({"a":1})))
      assert line =~ "provider=SomeHost" and line =~ "name=f"
      assert line =~ "arguments=" <> inspect(~s({"a":1}))

      assert OpenRouter.trace_lines(%{"choices" => [%{"delta" => %{"content" => "words"}}]}) == []
      assert OpenRouter.trace_lines(:done) == []

      state =
        Enum.reduce(
          [piece.(~s({"a":1})), piece.(~s({"a":1}))],
          SSE.initial(),
          &SSE.absorb(&2, &1, fn _ -> :ok end)
        )

      # The join as this adapter makes it: two whole pieces, one call.
      assert [assembled] = OpenRouter.assembled_lines(state)
      assert assembled =~ "arguments=" <> inspect(~s({"a":1}{"a":1}))
    end
  end

  describe "a stream that answered nothing" do
    # Fixture run 41240586421: eight turns ended with no words and no
    # usage, each read as a reply and recorded at zero cost.
    defp absorbed(chunks),
      do: Enum.reduce(chunks, SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end))

    test "an error event mid-stream fails the call with the provider's words, as documented" do
      chunks = [
        %{"choices" => [%{"delta" => %{"content" => "Hal"}}]},
        %{
          "error" => %{"code" => "server_error", "message" => "Provider disconnected"},
          "choices" => [%{"delta" => %{"content" => ""}, "finish_reason" => "error"}]
        }
      ]

      assert {:error,
              %{
                kind: :nisaba_provider_failed,
                site: :nisaba_open_router_stream_error_event,
                details: [reason: {:status, "server_error", "Provider disconnected"}]
              }} = SSE.outcome(absorbed(chunks))
    end

    test "a finish of error without an error body fails it too" do
      chunks = [%{"choices" => [%{"delta" => %{}, "finish_reason" => "error"}]}]

      assert {:error,
              %{
                kind: :nisaba_provider_failed,
                site: :nisaba_open_router_stream_finished_in_error,
                details: [reason: {:status, "error", _}]
              }} = SSE.outcome(absorbed(chunks))
    end

    test "nothing at all is a failure; a silent reply with its usage is a reply" do
      assert {:error,
              %{
                kind: :nisaba_provider_failed,
                site: :nisaba_open_router_stream_carried_nothing,
                details: [reason: {:status, 200, "the stream carried nothing"}]
              }} =
               SSE.outcome(
                 absorbed([%{"choices" => [%{"delta" => %{}, "finish_reason" => "stop"}]}])
               )

      usage = %{"prompt_tokens" => 5, "completion_tokens" => 0, "cost" => 0}

      assert {:ok, %Result{content: "", usage: %Usage{estimated: false}}} =
               SSE.outcome(absorbed([%{"choices" => [], "usage" => usage}]))

      assert {:ok, %Result{content: "Hi"}} =
               SSE.outcome(absorbed([%{"choices" => [%{"delta" => %{"content" => "Hi"}}]}]))
    end
  end

  # nisaba#32 (production, 2026-12-19): a resident on a slow-starting
  # model had turns fail at about 125 s, OpenRouter's stream opened, its
  # upstream silent, then an error event, 504 "Upstream idle timeout
  # exceeded". The wires below are hand-written from OpenRouter's
  # documented stream format and that log's code and message, not
  # recorded (conventions §9).
  describe "a stream whose upstream stalled (nisaba#32)" do
    @stall ": OPENROUTER PROCESSING\n\n" <>
             ~s(data: {"id":"g1","provider":"SlowHost","error":{"code":504,"message":"Upstream idle timeout exceeded"},"choices":[{"delta":{"content":""},"finish_reason":"error"}]}\n\n)

    @answer ~s(data: {"model":"moonshotai/kimi","choices":[{"delta":{"content":"Hello"},"finish_reason":"stop"}]}\n\n) <>
              ~s(data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":1,"cost":0.000001}}\n\n) <>
              "data: [DONE]\n\n"

    # One attempt as the adapter's collector makes it: the wire fed
    # through the parser, the sink told each delta.
    defp attempt_of(wire, sink) do
      {events, _rest} = SSE.feed(wire)

      state =
        events
        |> Enum.reduce(SSE.initial(), &SSE.absorb(&2, &1, sink))
        |> SSE.stamp(1_000)

      {SSE.outcome(state), state, 125_000}
    end

    # The attempts in order, one wire each; the test process is told of
    # each attempt and each delta.
    defp attempts(wires) do
      parent = self()
      {:ok, queue} = Agent.start_link(fn -> wires end)
      sink = &send(parent, {:delta, &1})

      fn ->
        wire = Agent.get_and_update(queue, fn [w | rest] -> {w, rest} end)
        send(parent, :attempt)
        attempt_of(wire, sink)
      end
    end

    test "an idle timeout before anything arrived is asked once more, and the second answer is the call's" do
      log =
        capture_log(fn ->
          assert {:ok, %Result{content: "Hello", usage: %Usage{cost_nanos: 1_000}}} =
                   OpenRouter.retrying(attempts([@stall, @answer]), "moonshotai/kimi")
        end)

      assert_received :attempt
      assert_received :attempt
      refute_received :attempt
      assert_received {:delta, "Hello"}

      assert log =~ "asking once more" and log =~ "model=moonshotai/kimi"
      assert log =~ "provider=SlowHost" and log =~ "code=504" and log =~ "after=125.0s"
      assert log =~ "no data from upstream before the error"
    end

    test "twice stalled is the error, as it was, carrying the upstream's liveness" do
      capture_log(fn ->
        assert {:error,
                %{
                  kind: :nisaba_provider_failed,
                  site: :nisaba_open_router_stream_error_event,
                  details: [
                    reason: {:status, 504, "Upstream idle timeout exceeded"},
                    upstream: %{
                      provider: "SlowHost",
                      liveness: :no_data,
                      waited_ms: 125_000,
                      retried: true
                    }
                  ]
                } = e} = OpenRouter.retrying(attempts([@stall, @stall]), "m")

        assert Error.upstream_text(e) ==
                 "upstream SlowHost, no data from upstream before the error, failed after 125.0 s, on the retry"
      end)

      assert_received :attempt
      assert_received :attempt
      refute_received :attempt
    end

    test "a stall after words reached the sink is never asked again: the words would come twice" do
      wire =
        ~s(data: {"choices":[{"delta":{"content":"Hal"}}]}\n\n) <>
          ~s(data: {"error":{"code":504,"message":"Upstream idle timeout exceeded"},"choices":[{"delta":{},"finish_reason":"error"}]}\n\n)

      assert {:error, %{details: [reason: {:status, 504, _}, upstream: %{retried: false}]}} =
               OpenRouter.retrying(attempts([wire, @answer]), "m")

      assert_received :attempt
      refute_received :attempt
      assert_received {:delta, "Hal"}
    end

    test "a stall after a tool-call piece or a refusal is not asked again either" do
      tool =
        ~s(data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"f","arguments":"{"}}]}}]}\n\n) <>
          ~s(data: {"error":{"code":504,"message":"Upstream idle timeout exceeded"}}\n\n)

      refusal =
        ~s(data: {"choices":[{"delta":{"refusal":"No."}}]}\n\n) <>
          ~s(data: {"error":{"code":504,"message":"Upstream idle timeout exceeded"}}\n\n)

      for wire <- [tool, refusal] do
        assert {:error, _} = OpenRouter.retrying(attempts([wire, @answer]), "m")
        assert_received :attempt
        refute_received :attempt
      end
    end

    test "an error that is not a stall is not asked again" do
      for error <- [
            ~s({"code":"server_error","message":"Provider disconnected"}),
            ~s({"code":429,"message":"Rate limit exceeded"}),
            ~s({"code":500,"message":"Internal error"})
          ] do
        wire = ~s(data: {"error":#{error},"choices":[{"delta":{},"finish_reason":"error"}]}\n\n)

        assert {:error, %{site: :nisaba_open_router_stream_error_event}} =
                 OpenRouter.retrying(attempts([wire, @answer]), "m")

        assert_received :attempt
        refute_received :attempt
      end
    end

    test "the stall predicate: its codes, a timeout named in words, and nothing delivered or charged" do
      stalled = fn error_json ->
        {events, _} = SSE.feed(~s(data: {"error":#{error_json}}\n\n))

        events
        |> Enum.reduce(SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end))
        |> SSE.upstream_stall?()
      end

      assert stalled.(~s({"code":504,"message":"x"}))
      assert stalled.(~s({"code":408,"message":"x"}))
      assert stalled.(~s({"code":502,"message":"x"}))
      assert stalled.(~s({"code":"504","message":"x"}))
      assert stalled.(~s({"code":"error","message":"Upstream idle timeout exceeded"}))
      assert stalled.(~s({"code":"error","message":"upstream timed out"}))
      refute stalled.(~s({"code":503,"message":"Service unavailable"}))
      refute stalled.(~s({"code":"server_error","message":"Provider disconnected"}))
      refute stalled.(~s({"code":400,"message":"context length exceeded"}))

      charged =
        [%{"error" => %{"code" => 504, "message" => "x"}, "usage" => %{"cost" => 0.01}}]
        |> Enum.reduce(SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end))

      refute SSE.upstream_stall?(charged)
      refute SSE.upstream_stall?(nil)
      refute SSE.upstream_stall?(SSE.initial())
    end

    test "a status or transport failure before any stream is not asked again here" do
      fun = fn ->
        send(self(), :attempt)

        {{:error, Error.new(:nisaba_provider_failed, :nisaba_open_router_stream_transport)}, nil,
         5}
      end

      assert {:error, %{site: :nisaba_open_router_stream_transport, details: details}} =
               OpenRouter.retrying(fun, "m")

      refute Keyword.has_key?(details, :upstream)
      assert_received :attempt
      refute_received :attempt
    end

    test "reasoning is liveness, never words: not sent on, not in the content, and named when it stalls" do
      wire =
        ~s(data: {"provider":"SlowHost","choices":[{"delta":{"role":"assistant","content":"","reasoning":"Let me think"}}]}\n\n) <>
          ~s(data: {"choices":[{"delta":{"reasoning_content":"more"}}]}\n\n) <>
          ~s(data: {"choices":[{"delta":{"reasoning_details":[{"type":"reasoning.text","text":"x"}]}}]}\n\n) <>
          ~s(data: {"error":{"code":504,"message":"Upstream idle timeout exceeded"},"choices":[{"delta":{},"finish_reason":"error"}]}\n\n)

      {outcome, state, _} = attempt_of(wire, &send(self(), {:delta, &1}))

      assert {:error, _} = outcome
      assert state.reasoning? and state.data_events == 3 and state.first_data_ms == 1_000
      assert IO.iodata_to_binary(state.content) == ""
      assert SSE.liveness(state) == :reasoning_then_stalled
      assert SSE.upstream_stall?(state)
      refute_received {:delta, _}

      assert Error.liveness_text(:reasoning_then_stalled, 1_000) ==
               "reasoning arrived at 1.0 s, then stalled"

      # A reasoning-led reply keeps only its words.
      {:ok, %Result{content: "Hi"}} =
        SSE.outcome(
          SSE.absorb(
            %{state | error: nil, finish_reason: nil},
            %{"choices" => [%{"delta" => %{"content" => "Hi", "reasoning" => "hm"}}]},
            &send(self(), {:delta, &1})
          )
        )

      assert_received {:delta, "Hi"}
      refute_received {:delta, "hm"}
    end

    test "OpenRouter's keep-alive comments are counted but are not data" do
      {events, ""} = SSE.feed(": OPENROUTER PROCESSING\n\n: OPENROUTER PROCESSING\n\n")
      state = Enum.reduce(events, SSE.initial(), &SSE.absorb(&2, &1, fn _ -> :ok end))
      assert state.keepalives == 2 and state.data_events == 0
      assert SSE.liveness(state) == :no_data
      assert SSE.stamp(state, 5).first_data_ms == nil
    end
  end

  # nisaba#30 (production, 2026-12-03): a nominee's reading wake met
  # OpenRouter's 402 and read as a malformed request.
  describe "a status the provider answered" do
    test "402 is the account out of credits, carrying the provider's words and never the request" do
      body = %{
        "error" => %{
          "code" => 402,
          "message" =>
            "This request's maximum cost exceeds your available credits. Add credits, or lower max_tokens or prompt size.",
          "metadata" => %{"flagged_input" => "the garden key is under the blue stone"}
        }
      }

      assert {:error,
              %{
                kind: :nisaba_credits_exhausted,
                site: :nisaba_open_router_credits,
                details: [reason: {:status, 402, message}]
              } = e} = OpenRouter.classify(402, body)

      assert message =~ "exceeds your available credits"
      refute inspect(e) =~ "garden key"
      assert e.meaning =~ "OpenRouter is out of credits for this request"

      assert Error.text(e) =~
               "nisaba_credits_exhausted: 402 This request's maximum cost"

      # A streamed 402 arrives as raw text, decoded the same way.
      assert {:error,
              %{kind: :nisaba_credits_exhausted, details: [reason: {:status, 402, ^message}]}} =
               OpenRouter.classify(402, Jason.encode!(body))
    end

    test "other statuses keep their kinds" do
      assert {:error, %{kind: :nisaba_request_refused, site: :nisaba_open_router_status_refused}} =
               OpenRouter.classify(400, %{"error" => %{"message" => "bad"}})

      assert {:error, %{kind: :nisaba_provider_failed}} = OpenRouter.classify(429, "")
      assert {:error, %{kind: :nisaba_provider_failed}} = OpenRouter.classify(503, "")
    end
  end

  describe "the OpenRouter embeddings reply" do
    test "is parsed in input order with its usage, and a wrong shape is a refused request" do
      body = %{
        "model" => "openai/text-embedding-3-small",
        "data" => [
          %{"index" => 1, "embedding" => [0.5, 0.5]},
          %{"index" => 0, "embedding" => [1.0, 0.0]}
        ],
        "usage" => %{"prompt_tokens" => 6, "total_tokens" => 6}
      }

      assert {:ok,
              %Embedding{
                model: "openai/text-embedding-3-small",
                vectors: vectors,
                usage: %Usage{prompt_tokens: 6, cost_nanos: 0, estimated: true}
              }} =
               OpenRouter.parse_embedding(body, "asked/model")

      assert vectors == [[1.0, 0.0], [0.5, 0.5]]

      assert {:error,
              %{
                kind: :nisaba_request_refused,
                site: :nisaba_open_router_embedding_shape,
                details: [reason: :embedding_shape]
              }} =
               OpenRouter.parse_embedding(%{"data" => [%{"embedding" => "no"}]}, "m")

      assert {:error,
              %{
                kind: :nisaba_request_refused,
                site: :nisaba_open_router_embedding_body,
                details: [reason: {:unexpected_body, "nope"}]
              }} =
               OpenRouter.parse_embedding(%{"error" => %{"message" => "nope"}}, "m")
    end
  end
end
