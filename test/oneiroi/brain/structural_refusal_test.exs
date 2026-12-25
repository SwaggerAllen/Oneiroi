defmodule Oneiroi.Brain.StructuralRefusalTest do
  @moduledoc """
  The structural check (brain#182 to #186): the acceptance examples, the
  runner and mode matrix, and the generated property over every spec.
  Examples 1 and 5 need a succession in reach, so they stand with the
  succession's own tests (`Oneiroi.Janus.RitesTest`,
  `Oneiroi.Janus.ScreeningTest`); every other example is here.
  """
  # Sync: the matrix runs whole turns, a trial and the oracle on the one
  # board and the one fake provider, and reads the event store's streams.
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Family
  alias Oneiroi.Brain.Turn.Oracle
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus.Screening.ToolUse
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Catalog.Row
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @opus "anthropic/claude-opus-4.5"

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, witness)
    on_exit(fn -> Fake.clear(for: resident.id) end)

    turn = %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t-structure",
      started_at: Clock.now(),
      resident: brain
    }

    {:ok,
     id: resident.id,
     account: account,
     witness: witness,
     brain: brain,
     key: key,
     turn: turn,
     slug: resident.slug}
  end

  defp exec(ctx, name, args, opts \\ []) do
    raw = if is_binary(args), do: args, else: Jason.encode!(args)
    Oneiroi.ToolCallFixture.execute(name, raw, ctx.turn, opts)
  end

  defp refusal(name, args) do
    assert {:refused, words} = Structure.check(Tools.Runtime.spec(name), args)
    words
  end

  # What a refused call must not have touched: the journal's stream and
  # the library's.
  defp streams(ctx), do: {version("schedule-" <> ctx.id), version("library-" <> ctx.id)}

  defp version(stream) do
    case Oneiroi.EventStore.read_stream_forward(stream, 0, 100_000) do
      {:ok, events} -> length(events)
      {:error, :stream_not_found} -> 0
    end
  end

  defp opening, do: Structure.opening()

  describe "the acceptance examples (brain#182 to #186)" do
    test "the fixed opening is countable: janus#11 counts it, and no other answer starts so" do
      assert String.starts_with?(opening(), "Not done: ")
      assert Enum.any?(ToolUse.failures(), &String.starts_with?(opening(), &1))
    end

    test "2: an unknown key with its content missing, under a run and under a trial", ctx do
      before = streams(ctx)
      args = %{"kind" => "note", "txt" => "hello"}

      {ran, turn} = exec(ctx, "journal_add", args)
      assert Map.delete(turn, :refused) == ctx.turn
      assert String.starts_with?(ran, opening())

      assert ran =~
               ~s|txt (sent as "hello") is not one of this tool's parameters; probably text was meant.|

      assert ran =~ "text is required and was not given."
      assert ran =~ "journal (action: \"add\")'s parameters: day, kind, register, summary, text."

      # The trial meets the same refusal before its mock, and mints nothing.
      trial_turn = Map.merge(ctx.turn, %{mode: :trial, minted: %{}})

      {tried, after_trial} =
        Oneiroi.ToolCallFixture.execute("journal_add", Jason.encode!(args), trial_turn,
          mode: :trial
        )

      assert tried == ran
      assert Map.delete(after_trial, :refused) == trial_turn

      assert streams(ctx) == before
    end

    test "3: missing required, at the top level and nested", ctx do
      {:ok, _} =
        Oneiroi.Seshat.write(ctx.id, "writing/a.md", "# A\n\nx and y.", ctx.brain)

      before = streams(ctx)

      {no_edits, _} = exec(ctx, "document_edit", %{"path" => "writing/a.md"})
      assert String.starts_with?(no_edits, opening())
      assert no_edits =~ "edits is required and was not given."

      {not_object, _} = exec(ctx, "document_edit", %{"path" => "writing/a.md", "edits" => ["x"]})
      assert not_object =~ ~s|edits[1] was sent as "x", which is not an object.|

      {no_new, _} =
        exec(ctx, "document_edit", %{"path" => "writing/a.md", "edits" => [%{"old" => "x"}]})

      assert no_new =~ "edits[1].new is required and was not given."
      assert streams(ctx) == before

      # An empty new deletes, as the tool says: blank text inside a
      # declared object is a value, not a missing one.
      {deleted, _} =
        exec(ctx, "document_edit", %{
          "path" => "writing/a.md",
          "edits" => [%{"old" => " and y", "new" => ""}]
        })

      refute String.starts_with?(deleted, "Not done")
    end

    test "a nested near miss names the meant parameter at its own path, with its own type" do
      # `nw` is one edit from `new`; the At-fault line once named the bare
      # `new`, looked up at the top level (so `any`), beside the nested one.
      words =
        refusal("document_edit", %{
          "path" => "writing/a.md",
          "edits" => [%{"old" => "x", "nw" => "y"}]
        })

      assert String.split(words, "\n") == [
               opening(),
               ~s|- edits[1].nw (sent as "y") is not one of this tool's parameters; probably edits[1].new was meant.|,
               "- edits[1].new is required and was not given.",
               "At fault: edits[1].new: string.",
               "document_edit's parameters: edits, path.",
               "The shortest call document_edit takes carries path and edits; fix each fault above.",
               ~s|A call that fits: document_edit (path: "…", edits: [{"new":"…","old":"…"}])|
             ]
    end

    test "4: one_of and when, on correspondence_read", ctx do
      Fixtures.agreed!(ctx.id, ctx.account.id)

      {neither, _} = exec(ctx, "correspondence_read", %{})
      assert String.starts_with?(neither, opening())
      assert neither =~ ~s|the rule "exactly one of number and thread" is broken|

      {both, _} = exec(ctx, "correspondence_read", %{"number" => 1, "thread" => "t"})
      assert both =~ ~s|the rule "exactly one of number and thread" is broken|

      {from, _} = exec(ctx, "correspondence_read", %{"number" => 1, "from" => 10})
      assert from =~ ~s|the rule "from needs thread" is broken: thread was not given.|
    end

    test "6: offered and reserved keys are never unknown", ctx do
      # A read paged by the bound, called with the `from` it is offered.
      {paged, _} = exec(ctx, "position_list", %{"from" => 0})
      refute String.starts_with?(paged, "Not done")

      # `turn`, in the brain's own path (over MCP, in the matrix).
      {turned, _} = exec(ctx, "position_list", %{"turn" => "some-ref"})
      refute String.starts_with?(turned, "Not done")

      # A tool that takes nothing, called with null or nothing.
      for raw <- ["null", "", "{}"] do
        {listed, _} = exec(ctx, "figure_list", raw)
        refute String.starts_with?(listed, "Not done"), inspect(raw)
      end
    end

    test "7: a legal call that means something else is not a case", ctx do
      Fixtures.agreed!(ctx.id, ctx.account.id)
      {shelf, _} = exec(ctx, "household_list", %{"from" => 0})
      refute String.starts_with?(shelf, opening())
    end

    test "8: precedence kept", ctx do
      # A held resident (no agreement yet) and a held tool: the hold's words.
      {held, _} = exec(ctx, "household_read", %{"pth" => "x"})
      assert held =~ "your household opens once you and your witness agree your first contract"
      refute held =~ opening()

      # Under the oracle, a write with an unknown key: the oracle's words.
      {oracle, _} =
        exec(ctx, "journal_add", %{"kind" => "note", "txt" => "x"}, mode: :oracle)

      assert oracle == "Not done: the oracle reads; it writes nothing but its answer."

      # Arguments that are not a JSON object, and a name no tool has.
      assert {"Not done: the arguments were not a JSON object.", _} =
               exec(ctx, "position_list", "[1]")

      assert {words, _} = exec(ctx, "nope", %{"x" => 1})
      assert words =~ "There is no family named nope."
    end

    test "the coercion table: rows 1 to 5 accepted and normalized, rows 6 to 9 refused" do
      check = fn name, args -> Structure.check(Tools.Runtime.spec(name), args) end

      # Row 1: digits for a whole number.
      assert {:ok, %{"number" => 3}} = check.("bookmark_open", %{"number" => "3"})
      # Row 2: `#12`, where the tool read it so.
      assert {:ok, %{"task" => 12}} = check.("queue_task", %{"task" => "#12"})
      assert {:refused, _} = check.("bookmark_open", %{"number" => "#3"})
      # Row 3: a number or a boolean where text is wanted.
      assert {:ok, %{"text" => "42", "kind" => "note"}} =
               check.("journal_add", %{"kind" => "note", "text" => 42})

      # Row 4: "true" only where the tool read it so.
      assert {:ok, %{"pinned" => true}} = check.("bookmark_list", %{"pinned" => "true"})
      assert {:refused, _} = check.("book_read", %{"path" => "a", "contents" => "true"})
      # Row 5: one value for a list, where the tool wrapped it.
      assert {:ok, %{"times" => ["09:00"]}} = check.("free_time_set", %{"times" => "09:00"})
      assert {:refused, _} = check.("pr_diffs", %{"number" => 1, "files" => "a.ex"})

      # Row 6 and 7: a list or an object where text is wanted.
      assert {:refused, six} = check.("journal_add", %{"kind" => "note", "text" => ["a", "b"]})
      assert six =~ ~s|text was sent as ["a","b"], which is not text.|
      assert {:refused, _} = check.("journal_add", %{"kind" => "note", "text" => %{"a" => 1}})
      # Row 8: other wrong types for a whole number.
      for bad <- ["three", 1.5, true] do
        assert {:refused, _} = check.("bookmark_open", %{"number" => bad})
      end

      # Row 9: a value outside its enum.
      assert {:refused, nine} = check.("journal_add", %{"kind" => "diary", "text" => "x"})
      assert nine =~ "kind was sent as \"diary\", which is not one of plan, note, todo, wrap."
    end

    test "constraints: an explicit false never counts toward a required one_of" do
      spec = Tools.Runtime.spec("succession_room")

      assert {:refused, words} =
               Structure.check(spec, %{
                 "operation" => "draft",
                 "resident" => "Lily",
                 "withheld" => false
               })

      assert words =~ "exactly one of model and withheld"

      assert {:ok, _} =
               Structure.check(spec, %{
                 "operation" => "draft",
                 "resident" => "Lily",
                 "withheld" => true
               })
    end

    test "the definitions stay byte-identical: no constraint or coercion is offered" do
      for %Spec{} = spec <- Tools.Runtime.specs() do
        definition = Spec.definition(spec)
        assert Enum.sort(Map.keys(definition.function)) == [:description, :name, :parameters]

        assert Enum.sort(Map.keys(definition.function.parameters)) ==
                 [:properties, :required, :type]
      end
    end
  end

  # ---- the runner and mode matrix ----

  # Examples 1 and 2, example 3's nested case, one write and one read.
  # Example 1's near miss is carried by `succession_status`, the
  # succession tool in reach of a resident with no succession.
  @reps [
    {"succession_status", %{"residnet" => "Lily"}},
    {"journal_add", %{"kind" => "note", "txt" => "hello"}},
    {"document_edit", %{"path" => "writing/a.md", "edits" => [%{"old" => "x"}]}},
    {"bookmark_weigh", %{"number" => 1}},
    {"bookmark_list", %{"pinned" => "yes"}}
  ]

  defp reads, do: Enum.filter(@reps, fn {name, _} -> Tools.Runtime.trial_kind(name) == :read end)

  defp expected(reps), do: Enum.map(reps, fn {name, args} -> action_refusal(name, args) end)

  defp action_refusal(name, args) do
    action = Action.handler(name)
    spec = Tools.Runtime.spec(name)
    assert {:refused, words} = Structure.check(Family.action_spec(action, spec), args)
    words <> "\n" <> Family.details(action, spec)
  end

  defp scripted(reps),
    do:
      Enum.with_index(reps, fn {name, args}, i ->
        %{id: "s#{i}", name: name, arguments: Jason.encode!(args)}
      end)

  defp unrounded(text), do: String.replace(text, ~r/\n\n\(Tool round .*\z/s, "")

  test "a wake carries its refs through the session, without reading the note for a path", ctx do
    Fixtures.agreed!(ctx.id, ctx.account.id)
    Fake.calls([%{name: "household", arguments: %{action: "read"}}], "done", for: ctx.id)

    assert {:ok, %{messages: messages}} =
             Brain.wake_for(ctx.id, ctx.key, "A mention.", :chat,
               surface_kind: :household,
               wake_refs: %{thread: "threads/reference"}
             )

    assert Enum.any?(
             messages,
             &(&1.role == :tool and &1.content =~ "this wake's thread is threads/reference.")
           )
  end

  describe "the runner and mode matrix" do
    test "the turn loop under a run", ctx do
      before = streams(ctx)
      Oneiroi.ToolCallFixture.calls(scripted(@reps), "Done with the tools.", for: ctx.id)

      assert {:ok, %{messages: messages}} =
               Brain.turn(ctx.id, ctx.key, "use them", ctx.witness)

      # The turn keeps each call as `name(arguments) -> answer`.
      got =
        for %{role: :tool, content: c} <- messages,
            do: c |> String.split(") -> ", parts: 2) |> List.last() |> unrounded()

      assert got == expected(@reps)
      assert streams(ctx) == before
    end

    test "the turn loop under a trial: refused before the mock, nothing minted", ctx do
      Fake.reply("I hear you.", for: ctx.id)
      {:ok, _} = Brain.turn(ctx.id, ctx.key, "hello", ctx.witness)
      before = streams(ctx)
      test = self()

      Oneiroi.ToolCallFixture.script(
        fn request ->
          send(test, {:asked, request})

          if Enum.any?(request.messages, &(&1[:role] == :tool)),
            do: {:ok, "I remember."},
            else: {:calls, scripted(@reps)}
        end,
        for: ctx.id
      )

      assert {:ok, _result, _trace} = Brain.trial(ctx.id, "m1", "anything", ctx.witness)

      got =
        receive_answers()
        |> Enum.map(&unrounded/1)

      assert got == expected(@reps)
      assert streams(ctx) == before
    end

    test "the turn loop under the oracle: the reads meet the check, the writes its own refusal",
         ctx do
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          ctx.id,
          ctx.key,
          "anchor",
          at,
          [%{role: :user, content: "the heron", sent_at: at, actor: ctx.witness}],
          ctx.brain
        )

      {:ok, 1} =
        Kumbukumbu.add_bookmark(
          ctx.id,
          %{session_key: ctx.key, anchor_ref: "anchor", line: "the heron", summary: "dawn"},
          ctx.brain
        )

      Tools.run(
        "oracle_ask",
        Jason.encode!(%{questions: [%{question: "The heron?", sources: ["bookmark/1"]}]}),
        ctx.turn
      )

      before = streams(ctx)
      test = self()

      Oneiroi.ToolCallFixture.script(
        fn request ->
          send(test, {:asked, request})

          if Enum.any?(request.messages, &(&1[:role] == :tool)),
            do:
              {:ok,
               "At dawn.\nNot asked: nothing.\nUsed: bookmark/1\nConfidence: high, it is there."},
            else: {:calls, scripted(@reps)}
        end,
        for: ctx.id
      )

      assert :ok = Oracle.run(ctx.id, 1)
      got = receive_answers() |> Enum.map(&unrounded/1)

      want =
        for {name, args} <- @reps do
          if Tools.Runtime.trial_kind(name) == :read,
            do: action_refusal(name, args),
            else: "Not done: the oracle reads; it writes nothing but its answer."
        end

      assert got == want
      assert length(reads()) == 2
      # The oracle files its answer in the library; the journal is untouched.
      assert elem(streams(ctx), 0) == elem(before, 0)
      assert [%{number: 1}] = Kumbukumbu.bookmarks(ctx.id)
    end

    test "compaction's flush under a run", ctx do
      at = Clock.now()
      resident_actor = Actor.new(:resident, ctx.id, "fake/model")

      messages =
        for n <- 1..8,
            do: %{role: :user, content: "line #{n}", sent_at: at, actor: resident_actor}

      :ok = Kumbukumbu.capture(ctx.id, ctx.key, "big", at, messages, resident_actor)
      before = streams(ctx)
      test = self()

      Oneiroi.ToolCallFixture.script(
        fn %{messages: msgs} ->
          system = fn prefix ->
            Enum.any?(msgs, &(&1.role == :system and String.starts_with?(&1.content, prefix)))
          end

          cond do
            system.("You are the compaction machinery") ->
              {:ok, "SUMMARY"}

            system.("This conversation is about to be compacted") ->
              case Enum.filter(msgs, &(&1.role == :tool)) do
                [] ->
                  {:calls, scripted(@reps)}

                results ->
                  send(test, {:flushed, results})
                  {:ok, "nothing to keep"}
              end

            true ->
              {:ok, "after the compaction"}
          end
        end,
        for: ctx.id
      )

      assert {:ok, _turn} = Brain.turn(ctx.id, ctx.key, "ninth", ctx.witness)
      assert_received {:flushed, results}
      assert Enum.map(results, &unrounded(&1.content)) == expected(@reps)
      assert streams(ctx) == before
    end

    test "the MCP server's adapter call under a run, `turn` reserved", ctx do
      {:ok, token} =
        AgathosDaimon.register_adapter(ctx.id, "structural-fixture", "brain", ctx.witness)

      before = streams(ctx)

      got = for {name, args} <- @reps, do: mcp(ctx.conn, token, name, args)
      assert Enum.map(got, &unnoted/1) == expected(@reps)

      # A call carrying `turn` passes: the server takes it off first.
      refute mcp(ctx.conn, token, "position_list", %{"turn" => "ref-x"}) =~ "Not done"
      # So does rounds_extend, checked like any tool over MCP.
      assert mcp(ctx.conn, token, "rounds_extend", %{"too" => 12}) =~ opening()
      assert streams(ctx) == before
    end

    test "the MCP server's runner call under a run", ctx do
      ctx = on_runner(ctx)
      before = streams(ctx)

      got = for {name, args} <- @reps, do: mcp(ctx.conn, ctx.runner, name, args)
      {name, args} = hd(@reps)
      assert mcp(ctx.conn, ctx.runner, name, args) =~ "same call refused in round 1"
      assert got == expected(@reps)
      assert streams(ctx) == before

      assert post(
               as(ctx.runner),
               "/v1/residents/#{ctx.id}/runner/turns/ref-structure-01/complete",
               %{
                 reply: "Done."
               }
             )
             |> response(204)
    end
  end

  defp receive_answers do
    receive do
      {:asked, %{messages: messages}} ->
        case Enum.filter(messages, &(&1[:role] == :tool)) do
          [] -> receive_answers()
          tools -> Enum.map(tools, & &1.content)
        end
    after
      0 -> flunk("no request carried the tools' answers")
    end
  end

  defp mcp(conn, token, name, args) do
    call = Oneiroi.ToolCallFixture.canonical(%{name: name, arguments: args})

    %{"result" => %{"content" => [%{"text" => text}]}} =
      conn
      |> recycle()
      |> put_req_header("authorization", "Bearer " <> token)
      |> post("/mcp", %{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: call.name, arguments: call.arguments}
      })
      |> json_response(200)

    text
  end

  # The adapter's note on where a call landed is the transport's own.
  defp unnoted(text), do: String.replace(text, ~r/\n\n\(.*\z/s, "")

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp on_runner(ctx) do
    Scope.platform(fn ->
      Repo.insert!(%Row{
        model_id: @opus,
        name: @opus,
        input_nanos: 5,
        output_nanos: 25,
        tools: true,
        fetched_at: Clock.now()
      })
    end)

    :ok = AgathosDaimon.pin_model(ctx.id, @opus, "witness", ctx.witness)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(ctx.account.id, "t", ctx.witness)

    put(as(token), "/v1/residents/#{ctx.id}/runtime", %{runtime: "runner", offline: "dont_accept"})
    |> json_response(200)

    {:ok, runner} = AgathosDaimon.register_adapter(ctx.id, "runner", "runner", ctx.witness)

    post(as(runner), "/v1/residents/#{ctx.id}/runner/heartbeat", %{backend: "claude-code"})
    |> json_response(200)

    {:ok, _} = Brain.submit(ctx.id, ctx.key, "hello", ctx.witness, "ref-structure-01")

    assert %{"turn_ref" => "ref-structure-01"} =
             as(runner)
             |> get("/v1/residents/#{ctx.id}/runner/next?wait=5")
             |> json_response(200)

    Map.put(ctx, :runner, runner)
  end

  # ---- the first-occurrence proof ----

  describe "the generated property (brain#186's acceptance)" do
    test "every structurally visible fault of every spec is refused at its first call, in one form, with nothing run",
         ctx do
      :rand.seed(:exsss, {6, 25, 186})

      cases =
        for %Spec{} = spec <- Tools.Runtime.specs(),
            base = valid(spec),
            {label, args, named} <- faults(spec, base) do
          {spec, label, args, named}
        end

      assert length(cases) > 500

      for {spec, label, args, named} <- cases do
        assert {:refused, words} = Structure.check(spec, args),
               "#{spec.name} #{label}: #{inspect(args)} was not refused"

        assert String.starts_with?(words, opening()), "#{spec.name} #{label}"
        assert words =~ named, "#{spec.name} #{label}: #{named} not named in\n#{words}"
        assert words =~ "#{spec.name}'s parameters: "
      end

      # The same cases through the one path, in the turn loop's run
      # mode, for every tool in reach of this resident: a bounded,
      # seeded sample, and nothing ran.
      before = streams(ctx)

      sample =
        cases
        |> Enum.filter(fn {spec, _, _, _} ->
          spec.triage != :only and Tools.Runtime.reach(spec, ctx.id) == nil
        end)
        |> Enum.take_random(400)

      for {spec, label, args, _named} <- sample do
        {words, turn} = exec(ctx, spec.name, args)
        assert String.starts_with?(words, opening()), "#{spec.name} #{label}: #{words}"
        assert Map.delete(turn, :refused) == ctx.turn
      end

      assert streams(ctx) == before
    end

    test "6: each emitted call parses losslessly and passes as printed" do
      full = %{thread: "threads/test", reply: 3, letter: 9, task: 37, act: "37.1"}

      for original <- Tools.Runtime.specs() do
        action = Action.handler(original.name)
        spec = Family.action_spec(action, original)

        for {_, args, _} <- faults(original, valid(original)), refs <- [%{}, full] do
          context = %{wake_refs: refs, action: action}
          assert {:refused, words} = Structure.check(spec, args, context)
          assert {:ok, example} = Structure.example(spec, args, context)
          {family, parsed} = Oneiroi.ToolCallFixture.parse_example(words)
          assert family == action.family
          assert {operation, params} = Map.pop(parsed, "action")
          assert operation == action.action
          assert params == example
          assert {:ok, _} = Structure.check(spec, params, context)
        end
      end
    end

    test "every spec has a call that passes the check" do
      for %Spec{} = spec <- Tools.Runtime.specs() do
        assert {:ok, _} = Structure.check(spec, valid(spec)), spec.name
      end
    end
  end

  describe "when an example cannot be shown (brain#185)" do
    setup do
      key = {Structure, :unsatisfiable, "contradiction", "left"}
      :persistent_term.erase(key)
      on_exit(fn -> :persistent_term.erase(key) end)

      spec =
        Spec.new(
          "contradiction",
          "",
          %{left: %{type: "integer"}, right: %{type: "integer"}},
          [:left, :right],
          kind: :write,
          constraints: [%{exactly_one: ~w(left right)}]
        )

      {:ok, spec: spec}
    end

    test "7: completing a choice already filled on both sides fails explicitly", %{spec: spec} do
      assert {:unsatisfiable, "left"} = Structure.example(spec, %{"left" => 1}, %{})
      assert {:refused, words} = Structure.check(spec, %{"left" => 1}, %{})

      assert words ==
               Enum.join(
                 [
                   opening(),
                   "- right is required and was not given.",
                   "At fault: right: integer.",
                   "contradiction's parameters: left, right.",
                   "Send the call again with right (integer)."
                 ],
                 "\n"
               )
    end

    test "8: the sample fails its own check at a nested field" do
      item = %{
        type: "object",
        properties: %{choice: %{type: "string", enum: []}},
        required: [:choice]
      }

      spec = Spec.new("empty_enum", "", %{item: item}, [:item], kind: :write)
      assert {:unsatisfiable, "item.choice"} = Structure.example(spec, %{}, %{})
      assert {:refused, words} = Structure.check(spec, %{}, %{})
      assert words =~ "item is required"
      refute words =~ "A call that fits:"
    end

    test "9: a missing sample property leaves the refusal and listing intact" do
      spec = Spec.new("missing_property", "", %{}, [:slug], kind: :write)
      context = %{action: %{family: "book", action: "read"}}
      assert {:refused, words} = Structure.check(spec, %{}, context)

      assert words ==
               Enum.join(
                 [
                   opening(),
                   "- slug is required and was not given.",
                   "At fault: slug: any.",
                   "missing_property's parameters: none.",
                   "Send the call again with slug (any).",
                   ~s|book (action: "list") lists your books.|
                 ],
                 "\n"
               )
    end

    test "10: warn once for the tool and sample field without the call", %{spec: spec} do
      log =
        ExUnit.CaptureLog.capture_log([level: :warning], fn ->
          for _ <- 1..2 do
            assert {:refused, _} =
                     Structure.check(spec, %{"sentinel_key" => "sentinel_value"}, %{})
          end
        end)

      assert length(Regex.scan(~r/contradiction at left/, log)) == 1
      refute log =~ "sentinel_key"
      refute log =~ "sentinel_value"
    end
  end

  # A call that fits: each required parameter (and each a constraint
  # needs) with a value of its declared shape.
  defp valid(%Spec{} = spec) do
    params = Spec.definition(spec).function.parameters
    base = fill(params)
    satisfy(spec, base, 6)
  end

  defp fill(%{properties: props} = schema) do
    for name <- schema[:required] || [], into: %{} do
      name = to_string(name)
      {name, sample(prop(props, name))}
    end
  end

  defp prop(props, name), do: props[String.to_atom(name)] || props[name] || %{}

  defp sample(%{enum: [first | _]}), do: first
  defp sample(%{type: "string"}), do: "x"
  defp sample(%{type: "integer"} = s), do: max(Map.get(s, :minimum, 1), 1)
  defp sample(%{type: "boolean"}), do: true
  defp sample(%{type: "array", items: item}), do: [sample(item)]
  defp sample(%{type: "array"}), do: []
  defp sample(%{type: "object", properties: _} = s), do: fill(s)
  defp sample(%{type: "object"}), do: %{}
  defp sample(_schema), do: "x"

  # Adds what a broken constraint asks for, until none is broken.
  defp satisfy(_spec, args, 0), do: args

  defp satisfy(spec, args, tries) do
    props = Spec.definition(spec).function.parameters.properties

    case Enum.find(spec.constraints, &constraint_broken?(&1, args)) do
      nil ->
        args

      c ->
        satisfy(spec, mend(c, args, props), tries - 1)
    end
  end

  # One of a set given more than once keeps its first; a need unmet is
  # given its first name's sample.
  defp mend(c, args, props) do
    one = c[:exactly_one] || c[:at_most_one]

    if one && Enum.count(one, &Structure.given?(args[&1])) > 1 do
      Map.drop(args, tl(one))
    else
      names = c[:all] || c[:together] || Enum.take(c[:at_least_one] || one || [], 1)
      Enum.reduce(names, args, &Map.put(&2, &1, sample(prop(props, &1))))
    end
  end

  defp constraint_broken?(c, args), do: triggered?(c[:when], args) and unmet?(c, args)

  defp triggered?(nil, _args), do: true
  defp triggered?({param, :any}, args), do: Structure.given?(args[param])

  defp triggered?({param, values}, args),
    do: Structure.given?(args[param]) and to_string(args[param]) in values

  defp unmet?(%{all: names}, args), do: not Enum.all?(names, &Structure.given?(args[&1]))
  defp unmet?(%{at_least_one: names}, args), do: not Enum.any?(names, &Structure.given?(args[&1]))

  defp unmet?(%{exactly_one: names}, args),
    do: Enum.count(names, &Structure.given?(args[&1])) != 1

  defp unmet?(%{at_most_one: names}, args),
    do: Enum.count(names, &Structure.given?(args[&1])) > 1

  defp unmet?(%{together: names}, args),
    do: Enum.count(names, &Structure.given?(args[&1])) not in [0, length(names)]

  # Every fault the definition can see, each with the words that must
  # name it.
  defp faults(%Spec{} = spec, base) do
    params = Spec.definition(spec).function.parameters
    props = Map.new(params.properties, fn {k, v} -> {to_string(k), v} end)

    dropped(params, base) ++
      nested_dropped(props, base) ++
      unknown(props, base) ++
      near(props, base) ++ broken(spec, props, base) ++ shapes(spec, props, base)
  end

  defp dropped(params, base),
    do:
      for(
        name <- Enum.map(params.required, &to_string/1),
        do: {"drops #{name}", Map.delete(base, name), "#{name} is required"}
      )

  # The items of a declared array of objects, as the valid call carries them.
  defp object_items(props, base) do
    for {name, value} <- base,
        %{type: "array", items: %{type: "object", properties: _} = item} <- [props[name]],
        is_list(value) and value != [],
        do: {name, hd(value), item}
  end

  defp nested_dropped(props, base) do
    for {name, first, item} <- object_items(props, base),
        req <- Enum.map(item[:required] || [], &to_string/1) do
      {"drops #{name}[1].#{req}", Map.put(base, name, [Map.delete(first, req)]),
       "#{name}[1].#{req} is required"}
    end
  end

  defp unknown(props, base) do
    nested =
      for {name, first, _item} <- object_items(props, base) do
        {"adds an unknown key in #{name}[1]",
         Map.put(base, name, [Map.put(first, "zz_unknown", 1)]), "#{name}[1].zz_unknown"}
      end

    [{"adds an unknown key", Map.put(base, "zz_unknown", 1), "zz_unknown (sent as 1)"} | nested]
  end

  defp near(props, base) do
    top =
      for name <- Map.keys(props), name != "turn", not Map.has_key?(props, name <> "_") do
        value = Map.get(base, name, sample(props[name]))

        {"near miss of #{name}", base |> Map.delete(name) |> Map.put(name <> "_", value),
         "#{name}_ (sent as"}
      end

    top ++ nested_near(props, base)
  end

  # A near miss inside each declared object: the At-fault line names
  # the meant parameter at its own path, never the bare name.
  defp nested_near(props, base) do
    for {name, first, item} <- object_items(props, base),
        key <- item.properties |> Map.keys() |> Enum.map(&to_string/1),
        not Map.has_key?(item.properties, String.to_atom(key <> "_")) do
      value = Map.get(first, key, sample(prop(item.properties, key)))
      moved = first |> Map.delete(key) |> Map.put(key <> "_", value)

      {"near miss of #{name}[1].#{key}", Map.put(base, name, [moved]),
       "At fault: #{name}[1].#{key}: "}
    end
  end

  defp broken(spec, props, base) do
    for c <- spec.constraints, args = break(c, base, props), args != nil do
      {"breaks #{Structure.rule(c)}", args, Structure.rule(c)}
    end
  end

  defp shapes(spec, props, base) do
    for {name, schema} <- props,
        name != "turn",
        not (name == "from" and bound_from?(spec)),
        {bad, why} <- wrong(schema, spec, name) do
      {"sends #{name} as #{why}", Map.put(base, name, bad), "#{name}"}
    end
  end

  # The `from` a read paged by the bound is offered: its value is the
  # offset reader's, never the check's (brain#183).
  defp bound_from?(%Spec{kind: :read, params: params}), do: not Map.has_key?(params, :from)
  defp bound_from?(_spec), do: false

  # A valid call with the constraint's condition set and its need unmet.
  defp break(c, base, props) do
    args = c |> trigger(base, props) |> unmeet(c, props)
    if constraint_broken?(c, args), do: args, else: nil
  end

  defp trigger(%{when: {param, :any}}, base, props),
    do: Map.put(base, param, sample(props[param] || %{}))

  defp trigger(%{when: {param, [value | _]}}, base, _props), do: Map.put(base, param, value)
  defp trigger(_c, base, _props), do: base

  defp unmeet(args, %{all: names}, _props), do: Map.drop(args, names)
  defp unmeet(args, %{at_least_one: names}, _props), do: Map.drop(args, names)

  defp unmeet(args, %{exactly_one: names}, props),
    do: Enum.reduce(names, args, &Map.put(&2, &1, sample(props[&1] || %{})))

  defp unmeet(args, %{at_most_one: names}, props),
    do: Enum.reduce(names, args, &Map.put(&2, &1, sample(props[&1] || %{})))

  defp unmeet(args, %{together: [first | rest]}, props),
    do: args |> Map.drop(rest) |> Map.put(first, sample(props[first] || %{}))

  # Shapes the coercion table refuses, for one declared parameter.
  defp wrong(%{enum: _}, _spec, _name), do: [{"zz-not-offered", "a value outside its enum"}]

  defp wrong(%{type: "string"}, _spec, _name),
    do: [{["a", "b"], "a list"}, {%{"a" => 1}, "an object"}]

  defp wrong(%{type: "integer"}, _spec, _name),
    do: [{"three", "words"}, {1.5, "a fraction"}, {true, "a boolean"}]

  defp wrong(%{type: "boolean"}, spec, name) do
    text =
      if :bool_text in List.wrap(spec.coerce[name]), do: [], else: [{"true", "the text true"}]

    [{"yes", "yes"}, {1, "a number"}] ++ text
  end

  defp wrong(%{type: "array", items: item}, spec, name) do
    single = if :wrap in List.wrap(spec.coerce[name]), do: [], else: [{sample(item), "one value"}]

    items =
      for {bad, why} <- wrong(item, spec, name <> "[]"), do: {[bad], "a list of #{why}"}

    single ++ items
  end

  defp wrong(%{type: "object"}, _spec, _name), do: [{"x", "text"}]
  defp wrong(_schema, _spec, _name), do: []
end
