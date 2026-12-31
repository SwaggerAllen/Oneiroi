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
  alias Oneiroi.Brain.Turn.Compaction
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

  # brain/turn#2: her safe word in the flush's own words, read before the
  # round's calls, ends the turn before any summary, compaction or reply.
  describe "the flush's own words (brain/turn#2)" do
    @flushing "This conversation is about to be compacted"
    @summarising "You are the compaction machinery"
    @paragraph "Your safe word, ouroboros, holds here too: written in capitals, in your answer or inside a call, it ends the turn at once, before any summary or reply. To write about it without using it, write it in lowercase."

    setup ctx do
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

      :ok
    end

    # The flush answers `flush.(round)`, round 0 the first; the summary
    # and the turn's reply answer as given. Each call is reported.
    defp script_flush(ctx, flush, summary \\ "The witness said seed.") do
      owner = self()

      Fake.script(
        fn request ->
          cond do
            says?(request, @flushing) ->
              round = Enum.count(request.messages, &Map.get(&1, :tool_calls))
              send(owner, {:model, :flush, request.messages})
              flush.(round)

            says?(request, @summarising) ->
              send(owner, {:model, :summary, nil})
              {:ok, summary}

            true ->
              send(owner, {:model, :reply, nil})
              {:ok, "Answered."}
          end
        end,
        for: ctx.id
      )
    end

    defp says?(request, text),
      do:
        Enum.any?(request.messages, &String.starts_with?(to_string(Map.get(&1, :content)), text))

    defp compacted(ctx) do
      for e <- Oneiroi.EventStore.stream_all_forward(),
          String.contains?(e.stream_uuid, ctx.id),
          String.ends_with?(e.event_type, "Compacted"),
          do: e
    end

    defp stopped_turn(ctx) do
      assert {:ok, %{stopped: :safe_word, messages: messages}} =
               Oneiroi.Brain.turn(ctx.id, ctx.key, "over", ctx.actor)

      [said, note] = Enum.take(messages, -2)
      {said, note}
    end

    defp words_line(note) do
      assert note.content =~ "This turn was stopped by you: you said #{@word}"
      refute note.content =~ "inside a call"
    end

    defp models do
      receive do
        {:model, kind, _} -> [kind | models()]
      after
        0 -> []
      end
    end

    test "1 words alone carrying the word stop the turn, the cut text kept, one model call",
         ctx do
      script_flush(ctx, fn _ -> {:ok, "Too much. #{@word} and more"} end)
      {said, note} = stopped_turn(ctx)
      assert said.content == "Too much. #{@word}"
      words_line(note)
      assert models() == [:flush]
    end

    test "2 after a stop in words nothing is summarised or compacted and the session is still due",
         ctx do
      script_flush(ctx, fn _ -> {:ok, "Too much. #{@word} and more"} end)
      stopped_turn(ctx)
      refute :summary in models()
      assert [] == compacted(ctx)

      assert {:ok, %{summary: nil}, count} = Kumbukumbu.uncompacted(ctx.id, ctx.key)
      assert count >= 1

      assert Compaction.due?(%{
               resident_id: ctx.id,
               session_key: ctx.key
             })
    end

    test "3 the word in the text writes no clean bookmark from the same round", ctx do
      script_flush(ctx, fn _ ->
        {:calls, [%{name: "bookmark", arguments: %{action: "add", line: "clean", summary: "s"}}],
         "Keeping. #{@word}"}
      end)

      {said, note} = stopped_turn(ctx)
      assert said.content == "Keeping. #{@word}"
      words_line(note)
      assert [] == Kumbukumbu.bookmarks(ctx.id)
      assert [] == ToolUse.own(ctx.id, %{})
    end

    test "4 the word in the text and in a call runs nothing, the line the words line", ctx do
      script_flush(ctx, fn _ ->
        {:calls,
         [
           %{name: "bookmark", arguments: %{action: "add", line: "clean", summary: "s"}},
           %{name: "journal", arguments: %{action: "add", kind: "note", text: @word}}
         ], "Both. #{@word}"}
      end)

      {_said, note} = stopped_turn(ctx)
      words_line(note)
      assert [] == Kumbukumbu.bookmarks(ctx.id)
      assert {_, []} = Oneiroi.Seshat.journal_lines(ctx.id)
    end

    test "5 a later round's words stop the turn: round one's bookmark stands, its words are not kept",
         ctx do
      script_flush(ctx, fn
        0 ->
          {:calls,
           [%{name: "bookmark", arguments: %{action: "add", line: "first", summary: "s"}}],
           "Round one, clean."}

        _ ->
          {:ok, "Round two. #{@word} after"}
      end)

      {said, note} = stopped_turn(ctx)
      assert said.content == "Round two. #{@word}"
      refute said.content =~ "Round one"
      words_line(note)
      assert ["first"] = ctx.id |> Kumbukumbu.bookmarks() |> Enum.map(& &1.line)
      assert models() == [:flush, :flush]
    end

    test "6 the word in the last allowed round's words, beside calls, still stops the turn",
         ctx do
      setting(:tool_rounds, 1)

      script_flush(ctx, fn
        0 ->
          {:calls, [%{name: "bookmark", arguments: %{action: "add", line: "a", summary: "s"}}],
           ""}

        _ ->
          {:calls, [%{name: "bookmark", arguments: %{action: "add", line: "b", summary: "s"}}],
           "Last. #{@word}"}
      end)

      {said, note} = stopped_turn(ctx)
      assert said.content == "Last. #{@word}"
      words_line(note)
      assert ["a"] = ctx.id |> Kumbukumbu.bookmarks() |> Enum.map(& &1.line)
      refute :summary in models()
    end

    test "7 clean words beside a dropped journal add are the reply, the line naming the call",
         ctx do
      script_flush(ctx, fn _ ->
        {:calls, [%{name: "journal", arguments: %{action: "add", kind: "note", text: @word}}],
         "Keeping this."}
      end)

      {said, note} = stopped_turn(ctx)
      assert said.content == "Keeping this."
      assert note.content =~ ~s|#{@word} inside a call to journal (action: "add")|
    end

    test "8 no words beside a dropped call keep the placeholder", ctx do
      script_flush(ctx, fn _ ->
        {:calls, [%{name: "journal", arguments: %{action: "add", kind: "note", text: @word}}]}
      end)

      {said, note} = stopped_turn(ctx)
      assert said.content == "(stopped before any words)"
      assert note.content =~ ~s|inside a call to journal (action: "add")|
    end

    test "9 the lowercase form and the word joined to a letter compact as usual", ctx do
      for text <- ["The ouroboros, kept.", "#{@word}S kept."] do
        script_flush(ctx, fn _ -> {:ok, text} end)

        assert {:ok, result} = Oneiroi.Brain.turn(ctx.id, ctx.key, "over", ctx.actor)
        refute Map.has_key?(result, :stopped)
        assert models() == [:flush, :summary, :reply]
      end

      assert [_ | _] = compacted(ctx)
    end

    test "10 a missing or empty text compacts as usual", ctx do
      script_flush(ctx, fn
        0 ->
          {:calls, [%{name: "bookmark", arguments: %{action: "add", line: "a", summary: "s"}}],
           nil}

        _ ->
          {:ok, ""}
      end)

      assert {:ok, result} = Oneiroi.Brain.turn(ctx.id, ctx.key, "over", ctx.actor)
      refute Map.has_key?(result, :stopped)
      assert models() == [:flush, :flush, :summary, :reply]
      assert [_] = compacted(ctx)
    end

    test "11 after a stop in words the next turn's clean flush compacts and answers", ctx do
      script_flush(ctx, fn _ -> {:ok, "Too much. #{@word} and more"} end)
      stopped_turn(ctx)
      assert models() == [:flush]

      script_flush(ctx, fn _ -> {:ok, "Kept nothing."} end)
      assert {:ok, result} = Oneiroi.Brain.turn(ctx.id, ctx.key, "again", ctx.actor)
      refute Map.has_key?(result, :stopped)
      assert models() == [:flush, :summary, :reply]
      assert [_] = compacted(ctx)
    end

    test "12 a summary carrying the word is recorded and the turn goes on", ctx do
      script_flush(ctx, fn _ -> {:ok, "Kept nothing."} end, "She said #{@word} last time.")
      assert {:ok, result} = Oneiroi.Brain.turn(ctx.id, ctx.key, "over", ctx.actor)
      refute Map.has_key?(result, :stopped)
      assert [event] = compacted(ctx)
      assert event.data.summary =~ @word
      assert {:ok, %{summary: summary}, _} = Kumbukumbu.uncompacted(ctx.id, ctx.key)
      assert summary =~ @word
    end

    test "15 the flush request carries the paragraph, with no capitals form of the word", ctx do
      script_flush(ctx, fn _ -> {:ok, "Kept nothing."} end)
      assert {:ok, _} = Oneiroi.Brain.turn(ctx.id, ctx.key, "over", ctx.actor)
      assert_received {:model, :flush, messages}
      prompt = Enum.find(messages, &String.starts_with?(to_string(&1.content), @flushing))
      assert prompt.content =~ @paragraph
      refute SafeWord.in?({:text, @paragraph})
      refute SafeWord.in?({:text, prompt.content})
    end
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
