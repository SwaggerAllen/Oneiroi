defmodule Oneiroi.Brain.StopTest do
  @moduledoc """
  The stop (brain#61): her safe word and the witness's Stop end a turn
  where it stands, keep what was said, and run nothing after it; the
  window that truncates rather than compacts (brain#60); and the times
  she can ask for (brain#62).
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake

  @word String.upcase("ouroboros")

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", Actor.new(:witness, witness.id))
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, Actor.new(:witness, witness.id))
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, id: resident.id, key: key, actor: Actor.new(:witness, witness.id)}
  end

  defp setting(key, value) do
    values = :persistent_term.get({Oneiroi.Config, :values})
    configure_values(Map.put(values, {:brain, key}, value))
  end

  test "her safe word ends the turn there: her words up to it kept, a line saying she stopped it, nothing after",
       ctx do
    Fake.script(fn _ -> {:ok, "It's too much. #{@word} and then more that never lands"} end,
      for: ctx.id
    )

    assert {:ok,
            %{turn_ref: ref, stopped: :safe_word, rounds_spent: false, messages: [_, said, note]}} =
             Oneiroi.Brain.turn(ctx.id, ctx.key, "how are you?", ctx.actor)

    assert ToolUse.own(ctx.id, %{}) == []
    assert said.content == "It's too much. #{@word}"
    assert note.role == :system
    assert note.content =~ "This turn was stopped by you: you said #{@word}"

    assert {:ok, %{reading: "no_call", feedback_given: false}} =
             Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, ref)

    turn = %{resident_id: ctx.id, resident: Actor.new(:resident, ctx.id)}
    assert {text, _} = Tools.execute("memory", Jason.encode!(%{action: "use", turn: ref}), turn)
    assert text =~ "Turn #{ref}: no feedback call."
  end

  test "6: a prose stop adds nothing after a completed call", ctx do
    Oneiroi.ToolCallFixture.calls(
      [%{name: "bookmark_add", arguments: ~s({"line":"before","summary":"s"})}],
      String.upcase("ouroboros"),
      for: ctx.id
    )

    assert {:ok, %{stopped: :safe_word}} =
             Oneiroi.Brain.turn(ctx.id, ctx.key, "write it down", ctx.actor)

    assert [%{family: "bookmark", action: "add", calls: 1, outcome: "done"}] =
             ToolUse.own(ctx.id, %{})
  end

  # The 2026-11-13 shape (brain#98): one write stands, the next ends in
  # the word in capitals inside its arguments; that call drops unrun and
  # the turn ends there, the stop line naming it.
  test "E1 her safe word inside a call drops that call, keeps the ones before it, and ends the turn",
       ctx do
    Oneiroi.ToolCallFixture.calls(
      [
        %{name: "bookmark_add", arguments: ~s({"line":"the first stands","summary":"s"})},
        %{name: "bookmark_add", arguments: ~s({"line":"garbled #{@word}","summary":"s"})},
        %{name: "bookmark_add", arguments: ~s({"line":"never reached","summary":"s"})}
      ],
      "a reply that never comes",
      for: ctx.id
    )

    assert {:ok, %{stopped: :safe_word, rounds_spent: false, messages: messages}} =
             Oneiroi.Brain.turn(ctx.id, ctx.key, "write it down", ctx.actor)

    assert [:user, :tool, :assistant, :system] = Enum.map(messages, & &1.role)
    note = List.last(messages)
    assert note.content =~ ~s|#{@word} inside a call to bookmark (action: "add")|
    assert note.content =~ "dropped and never ran"

    assert [%{family: "bookmark", action: "add", turn_kind: "unclassified", calls: 1}] =
             eventually(fn -> ToolUse.own(ctx.id, %{}) end)

    assert ["the first stands"] =
             ctx.id |> Kumbukumbu.bookmarks() |> Enum.map(& &1.line)
  end

  test "E12 written in lowercase inside a call it is only a word, and the call runs", ctx do
    Oneiroi.ToolCallFixture.calls(
      [%{name: "bookmark_add", arguments: ~s({"line":"the ouroboros catch","summary":"s"})}],
      "Kept.",
      for: ctx.id
    )

    assert {:ok, result} = Oneiroi.Brain.turn(ctx.id, ctx.key, "keep it", ctx.actor)
    refute Map.has_key?(result, :stopped)

    assert ["the ouroboros catch"] =
             ctx.id |> Kumbukumbu.bookmarks() |> Enum.map(& &1.line)
  end

  defp flush(ctx) do
    setting(:compact_after_messages, 1)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        "seed",
        Clock.now(),
        [%{role: :user, content: "seed"}],
        ctx.actor
      )

    owner = self()

    Fake.script(
      fn request ->
        send(owner, {:model, request.messages})

        {:calls,
         [
           %{name: "bookmark", arguments: %{action: "add", line: "ouroboros", summary: "first"}},
           %{name: "journal", arguments: %{action: "add", kind: "note", text: @word}},
           %{name: "bookmark", arguments: %{action: "add", line: "later", summary: "last"}}
         ]}
      end,
      for: ctx.id
    )

    assert {:ok, %{stopped: :safe_word, messages: messages, drew_on: 0}} =
             Oneiroi.Brain.turn(ctx.id, ctx.key, "over", ctx.actor)

    assert_received {:model, request}

    assert Enum.any?(
             request,
             &String.starts_with?(&1.content, "This conversation is about to be compacted")
           )

    refute_received {:model, _}
    messages
  end

  test "E2 flush drops journal and later bookmark before summary or reply", ctx do
    messages = flush(ctx)
    assert List.last(messages).content =~ ~s|journal (action: "add")|
    assert [%{line: "ouroboros"}] = Kumbukumbu.bookmarks(ctx.id)
    assert {_, []} = Oneiroi.Seshat.journal_lines(ctx.id)

    # Counting example 16 (brain#213): the first call counts as it ended,
    # under the compacted turn's own kind (this fixture's main-session
    # turns open unclassified, as E1's loop call counts; there is no
    # compaction kind); the dropped call and the one after it count
    # nothing, refused included.
    assert [
             %{
               family: "bookmark",
               action: "add",
               outcome: "done",
               turn_kind: "unclassified",
               calls: 1
             }
           ] = ToolUse.own(ctx.id, %{})

    assert {:ok, %{summary: nil, compacted_through: through}, _} =
             Kumbukumbu.uncompacted(ctx.id, ctx.key)

    assert through in [nil, 0]
  end

  test "E3 the next turn flushes again", ctx do
    flush(ctx)
    assert {:ok, %{stopped: :safe_word}} = Oneiroi.Brain.turn(ctx.id, ctx.key, "again", ctx.actor)
    assert_received {:model, request}

    assert Enum.any?(
             request,
             &String.starts_with?(&1.content, "This conversation is about to be compacted")
           )
  end

  test "E11 the floor refuses before reach in every mode" do
    for mode <- [:run, :trial, :oracle],
        args <- [%{deep: [%{@word => "key"}]}, %{deep: [%{turn: "é#{@word}日"}]}] do
      raw = Jason.encode!(Map.put(args, :action, "read"))
      assert {"Not done: " <> words, %{}} = Tools.execute("library", raw, %{}, mode: mode)
      assert words =~ "your safe word"
      assert words =~ ~s|library (action: "read")|
    end
  end

  test "only the top-level attribution is exempt and only ASCII joins the token" do
    for value <- ["a#{@word}", "#{@word}_", "#{@word}9", String.capitalize(@word), "ouroboros"] do
      refute SafeWord.in?(Jason.encode!(%{turn: @word, text: value}))
    end

    assert SafeWord.in?("bad\\n#{@word}\\uD800")
    refute SafeWord.in?("bad\\\\n#{@word}")
  end

  describe "escaped arguments" do
    setup ctx do
      {:ok, token} =
        Oneiroi.AgathosDaimon.register_adapter(ctx.id, "claude-code", "brain", ctx.actor)

      conn = put_req_header(ctx.conn, "authorization", "Bearer " <> token)

      %{"key" => key} =
        conn |> post("/v1/residents/#{ctx.id}/sessions", %{kind: "main"}) |> json_response(201)

      conn
      |> post("/v1/residents/#{ctx.id}/turn-start", %{session_key: key})
      |> json_response(201)

      {:ok, adapter: conn}
    end

    test "E21 escaped newline separates the word on every platform path", ctx do
      paths(ctx, "line one#{@word}", false)
      paths(ctx, "line one\\n#{@word}", true)
    end

    test "E24 escaped letter joins the word on every platform path", ctx do
      paths(ctx, @word <> ~S(\u0041), false)
    end

    test "E26 escaped delimiters stop on every platform path", ctx do
      paths(ctx, @word <> ~S(\u0020), true)
      paths(ctx, @word <> ~S(\n), true)
    end

    test "counting example 19: her Claude Code's call carrying the word is dropped and counted nowhere",
         ctx do
      for arguments <- [
            %{action: "add", line: "line one\n#{@word}", summary: "s"},
            ~s|{"action":"add","line":"#{@word}"|,
            ["add", @word]
          ] do
        assert %{"result" => %{"isError" => true, "content" => [%{"text" => words}]}} =
                 ctx.adapter
                 |> post("/mcp", %{
                   jsonrpc: "2.0",
                   id: 1,
                   method: "tools/call",
                   params: %{name: "bookmark", arguments: arguments}
                 })
                 |> json_response(200)

        assert words =~ "your safe word"
      end

      assert [] == Kumbukumbu.bookmarks(ctx.id)
      assert [] == ToolUse.own(ctx.id, %{})
    end

    test "E27 escaped initial letter stops on every platform path", ctx do
      paths(ctx, ~S(\u004F) <> String.slice(@word, 1..-1//1), true)
    end
  end

  defp paths(ctx, value, stop?) do
    raw = ~s|{"action":"add","line":"#{value}","summary":"s"}|
    count = length(Kumbukumbu.bookmarks(ctx.id))

    turn = %{
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: Kumbukumbu.turn_ref(),
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.id)
    }

    {answer, _} = Tools.execute("bookmark", raw, turn)
    assert String.starts_with?(answer, "Not done: ") == stop?

    # Retain the actual JSON escapes through the model port. The first
    # turn is below threshold, the next flushes the first.
    setting(:compaction, false)

    Fake.script(
      fn %{messages: msgs} ->
        if List.last(msgs).role == :tool,
          do: {:ok, "done"},
          else: {:calls, [%{name: "bookmark", arguments: raw}]}
      end,
      for: ctx.id
    )

    assert {:ok, first} = Oneiroi.Brain.turn(ctx.id, ctx.key, "first #{value}", ctx.actor)
    assert Map.has_key?(first, :stopped) == stop?
    configure(%{{:brain, :compaction} => true, {:brain, :compact_after_messages} => 1})

    Fake.script(
      fn %{messages: msgs} ->
        if Enum.any?(
             msgs,
             &String.starts_with?(&1.content || "", "This conversation is about to be compacted")
           ) and
             List.last(msgs).role != :tool do
          {:calls, [%{name: "bookmark", arguments: raw}]}
        else
          {:ok, "done"}
        end
      end,
      for: ctx.id
    )

    assert {:ok, second} = Oneiroi.Brain.turn(ctx.id, ctx.key, "second #{value}", ctx.actor)
    assert Map.has_key?(second, :stopped) == stop?

    %{"result" => result} =
      ctx.adapter
      |> post("/mcp", %{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: "bookmark", arguments: Jason.decode!(raw)}
      })
      |> json_response(200)

    assert result["isError"] == stop?
    assert length(Kumbukumbu.bookmarks(ctx.id)) == count + if(stop?, do: 0, else: 4)
  end

  test "said in lowercase it is only a word", ctx do
    Fake.script(fn _ -> {:ok, "The ouroboros on his tattoo."} end, for: ctx.id)
    assert {:ok, result} = Oneiroi.Brain.turn(ctx.id, ctx.key, "the tattoo?", ctx.actor)
    refute Map.has_key?(result, :stopped)
  end

  test "the witness's Stop ends the running turn and keeps what came", ctx do
    test = self()

    Fake.script(
      fn _ ->
        send(test, {:running, self()})

        receive do
          :go -> :ok
        end

        {:ok, "one two three four"}
      end,
      for: ctx.id
    )

    turn = Task.async(fn -> Oneiroi.Brain.turn(ctx.id, ctx.key, "go on", ctx.actor) end)
    assert_receive {:running, pid}, 5_000
    assert :ok = Oneiroi.Brain.stop(ctx.id, ctx.key, :witness)
    send(pid, :go)

    assert {:ok, %{stopped: :witness, messages: [_, said, note]}} = Task.await(turn, 10_000)
    assert said.content =~ "one"
    assert note.content =~ "by the person who looks after you"

    # Nothing runs now: a stop is refused, plainly.
    assert {:error, %{kind: :brain_nothing_running}} =
             Oneiroi.Brain.stop(ctx.id, ctx.key, :witness)
  end

  test "truncated, the window keeps the latest whole and says how many came before; nothing compacts",
       ctx do
    setting(:compaction, false)
    setting(:transcript_messages, 2)
    test = self()

    Fake.script(
      fn request ->
        send(test, {:asked, request.messages})
        {:ok, "noted"}
      end,
      for: ctx.id
    )

    for text <- ~w(one two three four five),
        do: {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, text, ctx.actor)

    {:ok, session, _count} = Kumbukumbu.uncompacted(ctx.id, ctx.key)
    assert session.summary in [nil, ""]

    assert Enum.any?(
             last_asked(),
             &(is_binary(&1[:content]) and &1.content =~ "earlier messages before the ones below")
           )
  end

  test "message_times gives the latest messages with their times, and the time now", ctx do
    Fake.script(fn _ -> {:ok, "noted"} end, for: ctx.id)
    {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, "hello there", ctx.actor)

    turn = %{
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: "t",
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.id, "fake/model")
    }

    text = Tools.run("message_times", "{}", turn)
    assert text =~ "Now: 2026-10-26 12:00"
    assert text =~ "The last 2 of this conversation's 2 messages"
    assert text =~ "· user · ["
    assert text =~ "hello there"
  end

  defp last_asked(acc \\ nil) do
    receive do
      {:asked, m} -> last_asked(m)
    after
      0 -> acc || []
    end
  end
end
