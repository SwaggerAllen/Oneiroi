defmodule OneiroiWeb.AttemptRoutesTest do
  @moduledoc """
  A coder's routes (kumbukumbu#169-#171): the runtime is the token's word
  (example 26), a Codex conversation is `Codex · <folder>` (example 4), a
  capture records how its turn ended, the attempt record answers its
  settlement, the session's end and resume, and a Stop continuation's
  nonce; each held to a coder adapter of that resident.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Prompt

  setup %{conn: conn} do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    by = Actor.new(:witness, witness.id)
    {:ok, codex} = AgathosDaimon.register_adapter(resident.id, "coder-codex", "brain", by)
    {:ok, laptop} = AgathosDaimon.register_adapter(resident.id, "laptop", "brain", by)

    as = fn token -> put_req_header(conn, "authorization", "Bearer " <> token) end
    {:ok, his, _hash} = Oneiroi.Gaia.issue_token(witness.id, "t", by)

    {:ok,
     id: resident.id, codex: as.(codex), laptop: as.(laptop), his: as.(his), witness: witness}
  end

  defp open(ctx, body \\ %{label: "/home/w/Oneiroi/lily-code"}) do
    ctx.codex |> post("/v1/residents/#{ctx.id}/sessions", body) |> json_response(201)
  end

  @word String.upcase("ouroboros")
  @label ~s|document (action: "write")|

  defp begin_turn(ctx, key) do
    ref = Kumbukumbu.turn_ref()

    {:ok, _} =
      Kumbukumbu.start_turn(ctx.id, key, ref, Actor.new(:resident, ctx.id), %{
        runtime_turn_id: ref
      })

    ref
  end

  defp tool(ctx, name, args) do
    ctx.codex
    |> post("/mcp", %{
      jsonrpc: "2.0",
      id: 1,
      method: "tools/call",
      params: %{name: name, arguments: args}
    })
    |> json_response(200)
    |> Map.fetch!("result")
  end

  defp drop_write(ctx, ref) do
    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             tool(ctx, "document", %{turn: ref, action: "write", path: "brake.md", content: @word})

    assert text =~ @label
    assert {:error, _} = Oneiroi.Seshat.document(ctx.id, "brake.md")
  end

  defp capture_reply(ctx, key, ref, text) do
    ctx.codex
    |> post("/v1/residents/#{ctx.id}/turns", %{
      session_key: key,
      runtime_turn_id: ref,
      started_at: "2026-12-13T10:00:00Z",
      ending: "stop",
      messages: [%{role: "assistant", content: text}]
    })
    |> json_response(201)
  end

  defp read_back(ctx, ref) do
    assert %{"isError" => false} =
             tool(ctx, "document", %{
               turn: ref,
               action: "write",
               path: "brake.md",
               content: "ouroboros"
             })

    assert %{"isError" => false, "content" => [%{"text" => read}]} =
             tool(ctx, "library", %{turn: ref, action: "read", path: "brake.md"})

    assert read =~ "ouroboros"
  end

  test "E10 coder capture persists the first label and one platform line across retries", ctx do
    %{"key" => key} = open(ctx)
    ref = begin_turn(ctx, key)
    drop_write(ctx, ref)

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             tool(ctx, "library", %{turn: ref, action: "read", path: "brake.md"})

    assert text =~ "your safe word"
    assert text =~ @label
    capture_reply(ctx, key, ref, "Here.")
    refute Kumbukumbu.Conversations.coder_dropped(ctx.id, key, ref, nil)
    capture_reply(ctx, key, ref, "Here.")

    assert %{stopped: "ouroboros", dropped_call: @label} =
             Kumbukumbu.turn_record(ctx.id, key, ref)

    assert {:ok, _, [%{content: "Here."}, note]} = Kumbukumbu.transcript({:resident, ctx.id}, key)
    assert note.role == "system"
    assert note.actor_kind == "platform"

    assert note.content ==
             Prompt.render!("turn_stopped", %{
               how:
                 "by you: you wrote #{@word} inside a call to #{@label}, which was dropped and never ran"
             })

    read_back(ctx, begin_turn(ctx, key))
  end

  test "E22 reply alone is cut and followed by the stop line", ctx do
    %{"key" => key} = open(ctx)
    ref = begin_turn(ctx, key)
    capture_reply(ctx, key, ref, "Here. #{@word} later")
    assert %{stopped: "ouroboros", dropped_call: nil} = Kumbukumbu.turn_record(ctx.id, key, ref)
    assert {:ok, _, [said, note]} = Kumbukumbu.transcript({:resident, ctx.id}, key)
    assert said.content == "Here. #{@word}"
    assert note.content =~ "by you: you said #{@word}"
  end

  test "E23 session end clears an uncaptured latch before resume", ctx do
    %{"key" => key} = open(ctx)
    ref = begin_turn(ctx, key)
    drop_write(ctx, ref)
    assert @label == Kumbukumbu.Conversations.coder_dropped(ctx.id, key, ref, nil)

    for action <- ["end", "resume"] do
      ctx.codex
      |> post("/v1/residents/#{ctx.id}/sessions/#{key}/#{action}", %{})
      |> json_response(200)
    end

    refute Kumbukumbu.Conversations.coder_dropped(ctx.id, key, ref, nil)
    read_back(ctx, begin_turn(ctx, key))
  end

  test "MCP scans arrays before treating non-object arguments as empty", ctx do
    %{"key" => key} = open(ctx)
    ref = begin_turn(ctx, key)
    assert %{"isError" => true} = tool(ctx, "document", [%{body: @word}])
    assert Kumbukumbu.Conversations.coder_dropped(ctx.id, key, ref, nil) == "document"
    capture_reply(ctx, key, ref, "Here.")
  end

  test "E28 malformed input with an incomplete escape is dropped on MCP", ctx do
    %{"key" => key} = open(ctx)
    ref = begin_turn(ctx, key)
    assert %{"isError" => true} = tool(ctx, "document", ~s|{"body":"#{@word}\\u00|)
    assert Kumbukumbu.Conversations.coder_dropped(ctx.id, key, ref, nil) == "document"
    capture_reply(ctx, key, ref, "Here.")
  end

  test "a coder token's runtime is the bound one: another is refused, none records it", ctx do
    assert %{"error" => %{"kind" => "kumbukumbu_runtime_mismatch", "details" => details}} =
             ctx.codex
             |> post("/v1/residents/#{ctx.id}/sessions", %{runtime: "claude-code"})
             |> json_response(422)

    assert details["refusal"] == "runtime_mismatch"
    assert details["runtime"] == "codex"

    %{"key" => key} = open(ctx)
    assert %{runtime: "codex", title: "Codex · lily-code"} = Kumbukumbu.conversation(ctx.id, key)

    assert %{"error" => %{"kind" => "kumbukumbu_runtime_mismatch"}} =
             ctx.codex
             |> post("/v1/residents/#{ctx.id}/turn-start", %{
               session_key: key,
               text: "hi",
               runtime: "claude-code"
             })
             |> json_response(422)

    # An adapter bound to no coder runtime keeps the request's word.
    assert %{"key" => other} =
             ctx.laptop
             |> post("/v1/residents/#{ctx.id}/sessions", %{runtime: "claude-code"})
             |> json_response(201)

    assert %{runtime: "claude-code"} = Kumbukumbu.conversation(ctx.id, other)
  end

  test "a capture names its turn by the runtime's id and records how it ended", ctx do
    %{"key" => key} = open(ctx)
    ref = Kumbukumbu.turn_ref()
    me = Actor.new(:resident, ctx.id)
    {:ok, _} = Kumbukumbu.start_turn(ctx.id, key, ref, me, %{runtime_turn_id: "T9"})

    assert %{"turn_ref" => ^ref} =
             ctx.codex
             |> post("/v1/residents/#{ctx.id}/turns", %{
               session_key: key,
               runtime_turn_id: "T9",
               started_at: "2026-12-13T10:00:00Z",
               ending: "interrupted",
               messages: [%{role: "user", content: "stop there"}]
             })
             |> json_response(201)

    assert %{ending: "interrupted", closed_how: "interrupt"} =
             Kumbukumbu.turn_record(ctx.id, key, ref)

    assert %{"error" => %{"kind" => "kumbukumbu_ending_invalid"}} =
             ctx.codex
             |> post("/v1/residents/#{ctx.id}/turns", %{
               session_key: key,
               started_at: "2026-12-13T10:01:00Z",
               ending: "sideways",
               messages: [%{role: "user", content: "x"}]
             })
             |> json_response(422)
  end

  # Example 18: a captured Codex turn shows its runtime and the model as
  # reported; one whose input had no model shows `model unreported`.
  test "the transcript shows each coder turn's runtime and reported model", ctx do
    %{"key" => key} = open(ctx)
    me = Actor.new(:resident, ctx.id)

    for {rt, model, at} <- [{"A", "gpt-6.3-astra", "10:00"}, {"B", nil, "10:05"}] do
      {:ok, _} =
        Kumbukumbu.start_turn(ctx.id, key, Kumbukumbu.turn_ref(), me, %{
          runtime_turn_id: rt,
          model: model
        })

      ctx.codex
      |> post("/v1/residents/#{ctx.id}/turns", %{
        session_key: key,
        runtime_turn_id: rt,
        started_at: "2026-12-13T#{at}:00Z",
        messages: [%{role: "user", content: "hi #{rt}"}, %{role: "assistant", content: "ok"}]
      })
      |> json_response(201)
    end

    assert %{"session" => %{"title" => "Codex · lily-code"}, "turns" => turns} =
             ctx.his |> get("/v1/residents/#{ctx.id}/sessions/#{key}") |> json_response(200)

    assert turns |> Map.values() |> Enum.map(&{&1["runtime"], &1["model"]}) |> Enum.sort() ==
             [{"codex", "gpt-6.3-astra"}, {"codex", "model unreported"}]
  end

  # Claude Code reports no model at the turn's start and its Stop does:
  # a turn whose start recorded none takes the capture's, as reported;
  # one that recorded a model keeps it; one reported neither way stays
  # `model unreported`, the runtime always the bound one.
  test "a capture's model fills a turn whose start reported none, never one that did", ctx do
    by = Actor.new(:witness, ctx.witness.id)
    {:ok, token} = AgathosDaimon.register_adapter(ctx.id, "coder-claude-code", "brain", by)
    cc = put_req_header(ctx.codex, "authorization", "Bearer " <> token)

    %{"key" => key} =
      cc |> post("/v1/residents/#{ctx.id}/sessions", %{label: "Oneiroi"}) |> json_response(201)

    me = Actor.new(:resident, ctx.id)

    turns =
      for {started, captured, at} <- [
            {nil, "claude-opus-5-5", "10:00"},
            {"claude-sonnet-5", "claude-opus-5-5", "10:05"},
            {nil, " ", "10:10"}
          ] do
        ref = Kumbukumbu.turn_ref()
        {:ok, _} = Kumbukumbu.start_turn(ctx.id, key, ref, me, %{model: started})

        cc
        |> post("/v1/residents/#{ctx.id}/turns", %{
          session_key: key,
          turn_ref: ref,
          started_at: "2026-12-13T#{at}:00Z",
          model: captured,
          messages: [%{role: "user", content: "hi #{at}"}, %{role: "assistant", content: "ok"}]
        })
        |> json_response(201)

        ref
      end

    assert %{"turns" => shown} =
             ctx.his |> get("/v1/residents/#{ctx.id}/sessions/#{key}") |> json_response(200)

    assert Enum.map(turns, &{shown[&1]["runtime"], shown[&1]["model"]}) == [
             {"claude-code", "claude-opus-5-5"},
             {"claude-code", "claude-sonnet-5"},
             {"claude-code", "model unreported"}
           ]
  end

  test "the attempt record answers its settlement, idempotently", ctx do
    %{"key" => key} = open(ctx)
    path = "/v1/residents/#{ctx.id}/attempts"
    line = %{seq: 1, status: "failed", error: "boom", agent_id: nil}

    assert %{"settlement" => "pending", "verdict" => nil} =
             ctx.codex
             |> post(path, %{session_key: key, runtime_turn_id: "T", lines: [line]})
             |> json_response(202)

    body = %{
      session_key: key,
      runtime_turn_id: "T",
      lines: [line],
      terminal: %{kind: "stop", n: 1}
    }

    for _ <- 1..2 do
      assert %{"settlement" => "settled", "verdict" => "none"} =
               ctx.codex |> post(path, body) |> json_response(202)
    end

    assert %{"error" => %{"kind" => "attempt_invalid"}} =
             ctx.codex
             |> post(path, %{session_key: key, runtime_turn_id: "T", lines: [%{seq: "1"}]})
             |> json_response(422)
  end

  test "the session's end and resume, recorded once each", ctx do
    %{"key" => key} = open(ctx)

    assert %{"ended" => true} =
             ctx.codex
             |> post("/v1/residents/#{ctx.id}/sessions/#{key}/end", %{reason: "exit"})
             |> json_response(200)

    assert %{ended: true} = Kumbukumbu.conversation(ctx.id, key)

    assert %{"ended" => false} =
             ctx.codex
             |> post("/v1/residents/#{ctx.id}/sessions/#{key}/resume", %{})
             |> json_response(200)

    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, key)
  end

  test "a continuation for a waiting letter, refused by name when none waits", ctx do
    %{"key" => key} = open(ctx)
    path = "/v1/residents/#{ctx.id}/continuations"

    assert %{"error" => %{"kind" => "kumbukumbu_continuation_refused", "details" => d}} =
             ctx.codex |> post(path, %{session_key: key, letter: 1}) |> json_response(409)

    assert d["refusal"] == "nothing_waiting"

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{
          to: "coder",
          to_session: key,
          step: %{"household" => ctx.witness.id, "task" => 1, "act" => "1.1"},
          text: "an answer"
        },
        Actor.new(:witness, ctx.witness.id)
      )

    assert %{"nonce" => nonce, "line" => line} =
             ctx.codex |> post(path, %{session_key: key, letter: n}) |> json_response(201)

    assert nonce =~ ~r/\A[0-9a-f]{32}\z/
    assert line == "Oneiroi: letter ##{n} waits for this conversation."
  end

  test "a coder's routes refuse a non-coder adapter and a witness", ctx do
    %{"key" => key} = open(ctx)

    for {conn, status} <- [{ctx.laptop, 404}],
        path <- ["attempts", "continuations"] do
      assert conn
             |> post("/v1/residents/#{ctx.id}/#{path}", %{session_key: key})
             |> json_response(status)
    end

    assert ctx.laptop
           |> post("/v1/residents/#{ctx.id}/sessions/#{key}/end", %{})
           |> json_response(404)
  end
end
