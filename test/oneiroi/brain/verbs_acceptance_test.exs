defmodule Oneiroi.Brain.VerbsAcceptanceTest do
  @moduledoc """
  The verb grammar's acceptance cases (brain/tools#2 to #12; the list in
  `systems/brain/tools.families.md`). A case about what a handler does
  with what it is given is held at the handler's arguments: the verb call
  must reach the handler exactly as the noun call does, and the handler's
  own behaviour is its noun tests'. Cases 19 and 41 are the mapping
  test's (`Oneiroi.Brain.VerbsMappingTest`).
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Surface
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, witness)
    on_exit(fn -> Fake.clear(for: resident.id) end)

    turn = %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t-verbs",
      started_at: Clock.now(),
      resident: brain
    }

    configure(%{{:brain, :tool_grammar} => :verbs})
    {:ok, id: resident.id, account: account, witness: witness, key: key, turn: turn}
  end

  defp exec(ctx, name, args, opts \\ []) do
    raw = if is_binary(args), do: args, else: Jason.encode!(args)
    {words, _turn} = Brain.execute_tool(name, raw, ctx.turn, opts)
    words
  end

  defp handler(tool, args) do
    assert {:ok, entry, old} = Verbs.translate(tool, args)
    {entry.key, old}
  end

  defp refused(tool, args) do
    assert {:refused, words, _} = with_entry(Verbs.translate(tool, args))
    words
  end

  defp with_entry({:refused, words}), do: {:refused, words, nil}
  defp with_entry(other), do: other

  defp definitions do
    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    {defs, _} = Verbs.definitions(offered)
    defs
  end

  defp definition(name), do: Enum.find(definitions(), &(&1.function.name == name))

  # 1, 2, 3
  test "1. ask for research reaches the handler with the question as sent" do
    q = "Which public-domain Sappho translations are worth reading?"

    assert {"research_ask", %{"text" => ^q}} =
             handler("ask", %{"kind" => "research", "text" => q}) |> research()
  end

  defp research({key, old}),
    do: {key, Map.take(old, ["text"]) |> Map.merge(%{"text" => old["text"] || old["question"]})}

  test "2. ask for research without text is refused naming text, with one call that fits" do
    words = refused("ask", %{"kind" => "research"})
    assert words =~ "text"
    assert words =~ "A call that fits:"
  end

  test "3. on a check-in turn ask is offered with kind and text required", ctx do
    defs = Tools.definitions_for(ctx.id, Map.put(ctx.turn, :surface_kind, :checkin))
    ask = Enum.find(defs, &(&1.function.name == "ask"))
    assert ask, "ask is offered on a check-in"
    assert "kind" in ask.function.parameters.required
    assert "text" in ask.function.parameters.required
  end

  # 4, 5
  test "4. read opens a task, a letter, a thread and a library document by their addresses" do
    assert {"queue_task", %{"task" => 266}} = handler("read", %{"target" => "task/266"})
    assert {"letter_list", %{"number" => 3631}} = handler("read", %{"target" => "letter/3631"})

    assert {"household_read", %{"path" => "threads/2026-12-18-tool-families-work"}} =
             handler("read", %{"target" => "threads/2026-12-18-tool-families-work"})

    assert {"library_read", %{"path" => "design/verb-tools.md"}} =
             handler("read", %{"target" => "design/verb-tools.md"})
  end

  test "5. read a thread after a reply gives the handler since" do
    assert {"household_read", %{"path" => "threads/x", "since" => "5"}} =
             handler("read", %{"target" => "threads/x", "after" => "5"})
  end

  test "6. read of a task that does not exist is refused by the handler, and opens nothing else",
       ctx do
    words = exec(ctx, "read", %{"target" => "task/99999"})
    assert words =~ "Not done"
    assert words =~ "99999" or words =~ "no task", words
  end

  test "7. a noun call a resident really got wrong is refused with its verb call and no action list",
       ctx do
    words = exec(ctx, "queue", %{"action" => "task_read", "task" => 250})
    assert words =~ ~s{read(target: "task/250")}
    refute words =~ "task_open"
  end

  # brain/tools#18, the case seen in production: a question's citation
  # sent without its prefix is refused with the call that works, on the
  # live path, and nothing runs.
  test "a question's citation sent without question/ is refused with the call that works", ctx do
    words = exec(ctx, "answer", %{"target" => "246.1/q1", "text" => "(a), keep it"})

    assert words ==
             ~s{Not done: "246.1/q1" is a path in your library, which answer does not take. Written as a question by its citation, question/<step>/q<n>, the call is answer(target: "question/246.1/q1", …).}
  end

  test "8. household read with no path is refused with read, naming target", ctx do
    words = exec(ctx, "household", %{"action" => "read"})
    assert words =~ "read(target:"
    assert words =~ "target"
  end

  test "9. pass with hours is refused naming hours; the turn goes on", ctx do
    words = exec(ctx, "pass", %{"target" => "threads/x", "hours" => 3})
    assert words =~ "hours (sent as 3) is not one of this tool's parameters"
  end

  test "10. reply answers a thread's reply or a letter, in that thread" do
    assert {"household_reply", %{"thread" => "threads/x", "in_reply_to" => 5, "content" => "yes"}} =
             handler("reply", %{"target" => "threads/x#5", "text" => "yes"})

    from = %{letter_from: fn 3631 -> "witness" end}

    assert {:ok, %{key: "letter_send"},
            %{"in_reply_to" => 3631, "text" => "yes", "to" => "witness"}} =
             Verbs.translate("reply", %{"target" => "letter/3631", "text" => "yes"}, from)
  end

  test "11. edit of a house document is refused, naming write with the whole text" do
    words = refused("edit", %{"target" => "house:design/x.md", "edits" => []})
    assert words =~ "write"
  end

  test "13. feedback: used lists, not needed, a bookmark; bare and no_memory refused" do
    assert {"memory_feedback", %{"used" => []}} = handler("feedback", %{"used" => []})

    assert {"memory_feedback", %{"no_memory" => true}} =
             handler("feedback", %{"used" => ["not needed"]})

    assert {"memory_feedback", %{"used" => ["bookmark/42"]}} =
             handler("feedback", %{"used" => ["bookmark/42"]})

    assert refused("feedback", %{}) =~ "used"
    words = refused("feedback", %{"no_memory" => true})
    assert words =~ "no_memory"

    assert Verbs.spell("memory_feedback", %{"no_memory" => true}) ==
             ~s{feedback(used: ["not needed"])}
  end

  test "14. write with both text and copy_from is refused" do
    assert refused("write", %{
             "target" => "notes/x.md",
             "text" => "a",
             "copy_from" => "notes/y.md"
           }) =~ "copy_from"
  end

  test "15. with letters held, send is absent and reply still works on a thread" do
    statuses =
      Map.new(Toolkit.action_all(), fn a ->
        {a.key, if(a.family == "letter", do: "Your letters are held.", else: :offered)}
      end)

    {defs, notice} = Verbs.definitions(statuses)
    names = Enum.map(defs, & &1.function.name)
    refute "send" in names
    assert "reply" in names
    assert notice =~ "held"
  end

  test "16. on a runner turn, write to the library runs and create bookmark is refused by the runner rule",
       ctx do
    runner = Map.put(ctx.turn, :surface_kind, :runner)

    {written, _} =
      Brain.execute_tool(
        "write",
        Jason.encode!(%{"target" => "scratch/a.md", "text" => "x"}),
        runner,
        []
      )

    refute written =~ "runner rule"

    {made, _} =
      Brain.execute_tool(
        "create",
        Jason.encode!(%{"kind" => "bookmark", "title" => "t", "text" => "s"}),
        runner,
        []
      )

    assert made =~ "runner rule"
  end

  test "17. in a trial read runs and create is answered but never run", ctx do
    {read, _} =
      Brain.execute_tool("read", Jason.encode!(%{"target" => "task/266"}), ctx.turn, mode: :trial)

    assert is_binary(read)

    {made, _} =
      Brain.execute_tool(
        "create",
        Jason.encode!(%{"kind" => "bookmark", "title" => "t", "text" => "s"}),
        ctx.turn,
        mode: :trial
      )

    # Answered as the call would be, and never run.
    assert is_binary(made)
    assert Kumbukumbu.bookmarks(ctx.id) == []
  end

  test "18. no request on verbs holds a noun family's tool, and none holds oneOf or anyOf", ctx do
    test = self()

    Fake.script(
      fn request ->
        send(test, {:tools, request.tools})
        {:ok, "done"}
      end,
      for: ctx.id
    )

    assert {:ok, _} = Brain.turn(ctx.id, ctx.key, "hello", ctx.witness)
    assert_received {:tools, tools}
    names = Enum.map(tools, & &1.function.name)
    families = Toolkit.action_all() |> Enum.map(& &1.family) |> Enum.uniq()
    assert Enum.filter(names, &(&1 in families)) -- ["succession", "feedback"] == []
    json = Jason.encode!(tools)
    refute json =~ "oneOf"
    refute json =~ "anyOf"
  end

  test "20. the switch goes back mid-turn: that turn finishes on verbs, the next opens on nouns",
       ctx do
    test = self()

    Fake.script(
      fn request ->
        send(test, {:names, Enum.map(request.tools, & &1.function.name)})

        if Enum.any?(request.messages, &(&1[:role] == :tool)) do
          {:ok, "done"}
        else
          :ok = Oneiroi.Config.override(test, %{{:brain, :tool_grammar} => :nouns})
          {:calls, [%{id: "c1", name: "read", arguments: ~s({"target":"task/1"})}]}
        end
      end,
      for: ctx.id
    )

    assert {:ok, %{messages: messages}} = Brain.turn(ctx.id, ctx.key, "hello", ctx.witness)
    assert_received {:names, first}
    assert_received {:names, second}
    assert "read" in first and "read" in second
    tool = Enum.find(messages, &(&1.role == :tool))
    refute tool.content =~ "spelled by family"

    configure(%{{:brain, :tool_grammar} => :nouns})
    Fake.reply("again", for: ctx.id)

    Fake.script(
      fn request ->
        send(test, {:names, Enum.map(request.tools, & &1.function.name)}) && {:ok, "x"}
      end,
      for: ctx.id
    )

    assert {:ok, _} = Brain.turn(ctx.id, ctx.key, "again", ctx.witness)
    assert_received {:names, third}
    families = Toolkit.action_all() |> Enum.map(& &1.family) |> Enum.uniq()
    assert Enum.any?(third, &(&1 in families))
    refute "read" in third
  end

  test "21. a verbs turn leaves the surface settings as they were", ctx do
    before = Surface.settings(ctx.id)
    Fake.reply("done", for: ctx.id)
    assert {:ok, _} = Brain.turn(ctx.id, ctx.key, "hello", ctx.witness)
    assert Surface.settings(ctx.id) == before
  end

  test "22. set_co_use off works at once on verbs", ctx do
    words = exec(ctx, "set_co_use", %{"on" => false})
    refute words =~ "Not done"
  end

  test "23. the safe word in a verb call ends the turn and the call does not run", ctx do
    words = exec(ctx, "create", %{"kind" => "bookmark", "title" => "OUROBOROS", "text" => "x"})
    assert words =~ "OUROBOROS" or words =~ "safe word"
    assert Kumbukumbu.bookmarks(ctx.id) == []
  end

  test "24. the day's tool counts file a verb read under the noun action's key" do
    entry = Enum.find(Verbs.entries(), &(&1.key == "queue_task"))
    action = Toolkit.action_handler(entry.key)
    assert {action.family, action.action} == {"queue", "task"}
  end

  test "25. answer_mark gives the handler what mark_answer does; without note it is refused" do
    args = %{
      "target" => "mark/250",
      "outcome" => "proceed_revised",
      "note" => "n",
      "new_outcome" => "o"
    }

    assert {"queue_mark_answer", old} = handler("answer_mark", args)
    assert %{"task" => 250, "note" => "n"} = old
    assert refused("answer_mark", Map.delete(args, "note")) =~ "note"
  end

  test "26. withdraw takes back one citation or every citation of a target; both together refused" do
    assert {"citation_revoke", %{"source" => 42, "occurrence" => 2, "note" => "n"}} =
             handler("withdraw", %{"target" => "bookmark/42", "occurrence" => 2, "note" => "n"})

    assert {"citation_revoke", %{"source" => 42, "target" => "lily:design/x"}} =
             handler("withdraw", %{
               "target" => "bookmark/42",
               "citation" => "lily:design/x",
               "note" => "n"
             })

    assert refused("withdraw", %{
             "target" => "bookmark/42",
             "occurrence" => 2,
             "citation" => "lily:design/x",
             "note" => "n"
           }) =~
             "occurrence"
  end

  test "27. graduate_seed toward the witness door without door_turn is refused, the rule readable beforehand" do
    words =
      refused("graduate_seed", %{
        "target" => "seed/80",
        "into" => "position/66",
        "note" => "n",
        "door" => "witness"
      })

    assert words =~ "door_turn"

    assert definition("graduate_seed").function.parameters.properties["door_turn"].description =~
             "door"
  end

  test "28. read a change set's page within a thread" do
    assert {"household_read", %{"changes" => "C3", "cursor" => 1} = old} =
             handler("read", %{"target" => "changes/C3", "within" => "threads/x", "cursor" => 1})

    assert old["path"] == "threads/x"
  end

  test "29. read a pull request's diffs needs files" do
    assert {_key, %{"files" => ["lib/a.ex"]}} =
             handler("read", %{"target" => "pr/414/diffs", "files" => ["lib/a.ex"]})

    assert refused("read", %{"target" => "pr/414/diffs"}) =~ "files"
  end

  test "30. post a document nobody owns, or one she owns" do
    assert {"household_post", %{"owner" => false}} =
             handler("post", %{
               "title" => "t",
               "path" => "design/x.md",
               "text" => "x",
               "owner" => false
             })

    assert {"household_post", old} =
             handler("post", %{"title" => "t", "path" => "design/x.md", "text" => "x"})

    refute Map.has_key?(old, "owner")
  end

  test "31. create bookmark and accept a proposed one name the line and summary the same way" do
    assert {"bookmark_add", %{"line" => "t", "summary" => "s"}} =
             handler("create", %{"kind" => "bookmark", "title" => "t", "text" => "s"})

    assert {"bookmark_accept", %{"line" => "t", "summary" => "s"}} =
             handler("accept", %{
               "target" => "proposed-bookmark/abc",
               "title" => "t",
               "text" => "s"
             })
             |> take(["line", "summary"])
  end

  defp take({key, old}, fields), do: {key, Map.take(old, fields)}

  test "32. fetch commissions a page and refreshes a source; read of a URL is refused with fetch" do
    assert {"external_add", %{"url" => "https://example.org/x"}} =
             handler("fetch", %{"target" => "https://example.org/x"})

    assert {_refresh, %{"number" => 12}} = handler("fetch", %{"target" => "external/12"})
    assert {"external_read", %{"number" => 12}} = handler("read", %{"target" => "external/12"})

    assert refused("read", %{"target" => "https://example.org/x"}) =~
             ~s{fetch(target: "https://example.org/x")}
  end

  test "33. a filing and a notice by their addresses" do
    assert {"memory_report_list", %{"number" => 3}} = handler("read", %{"target" => "filing/3"})

    assert {"memory_report_list", %{"notice" => "write:3"}} =
             handler("read", %{"target" => "notice/write:3"})
  end

  test "34. a thread is the house's unless written mine:" do
    assert {"household_read", old} = handler("read", %{"target" => "threads/x"})
    refute old["space"] == "mine"

    assert {"household_read", %{"space" => "mine", "path" => "threads/x"}} =
             handler("read", %{"target" => "mine:threads/x"})
  end

  test "35. classify a letter and a self-letter: two different records" do
    assert {"record_classify", a} =
             handler("classify", %{"target" => "letter/9", "domains" => ["recovery"]})

    assert {"record_classify", b} =
             handler("classify", %{"target" => "self_letter/9", "domains" => ["recovery"]})

    refute a["kind"] == b["kind"]
  end

  test "36. classify an earlier turn gives the handler its session and turn" do
    assert {"domain_tag", %{"session" => "s1", "turn" => "t7"}} =
             handler("classify", %{"target" => "transcript/s1/t7", "domains" => ["recovery"]})
  end

  test "37. classify an undeclared domain into a declared one" do
    assert {"domain_recategorize",
            %{"from" => "work", "from_whose" => "mine", "to" => "business", "whose" => "witness"}} =
             handler("classify", %{
               "target" => "domain/mine/work",
               "domains" => ["witness/business"]
             })

    assert {"domain_recategorize", old} =
             handler("classify", %{"target" => "domain/work", "domains" => ["witness/business"]})

    refute Map.has_key?(old, "from_whose")
  end

  test "38. close an intention as acted; the change rule is read in close's definition" do
    assert {"intention_close", %{"number" => 3, "as" => "acted"}} =
             handler("close", %{"target" => "intention/3", "outcome" => "acted"})

    assert definition("close").function.parameters.properties["change"].description =~
             "needs change"
  end

  test "39. define_template with a starter and no title" do
    assert {"queue_template_define", %{"name" => "t", "from" => "doc-to-pr"} = old} =
             handler("define_template", %{"name" => "t", "starter" => "doc-to-pr"})

    refute Map.has_key?(old, "title")
  end

  test "40. writing references give the handler the slug" do
    assert {"writing_get", %{"slug" => "notes/humbug"}} =
             handler("list", %{
               "kind" => "writing-references",
               "about" => "writing/notes/humbug.md"
             })
  end

  test "12. accept a contract version gives the handler that version" do
    assert {key, old} = handler("accept", %{"target" => "contract/7", "note" => "n"})
    assert key =~ "contract" or key =~ "agreement"
    assert 7 in Map.values(old)
  end

  # ---- the as-built review's cases (brain/tools#4, #6, #8, #10) ----

  @noun ~s{household (action: "read", path: "threads/x")}

  test "a document, a transcript and a letter carrying a noun call come back byte for byte, and an edit copied from one applies",
       ctx do
    doc = "Notes.\n\nTo read it: #{@noun} opens the thread.\n"

    assert exec(ctx, "write", %{"target" => "design/calls.md", "text" => doc}) =~
             "design/calls.md"

    read = exec(ctx, "read", %{"target" => "design/calls.md"})
    assert read =~ doc

    edited =
      exec(ctx, "edit", %{
        "target" => "design/calls.md",
        "edits" => [%{"old" => "#{@noun} opens", "new" => "the thread opens"}]
      })

    refute edited =~ "Not done", edited
    assert exec(ctx, "read", %{"target" => "design/calls.md"}) =~ "the thread opens"

    said = "I wrote #{@noun} for you."
    brain = Oneiroi.Actor.new(:resident, ctx.id, "fake/model")
    message = %{role: :assistant, content: said, sent_at: Clock.now(), actor: brain}
    :ok = Kumbukumbu.capture(ctx.id, ctx.key, "t-rec", message.sent_at, [message], brain)
    assert exec(ctx, "read", %{"target" => "transcript/#{ctx.key}/t-rec"}) =~ said

    letter = "Next time use #{@noun} first."
    sent = exec(ctx, "send", %{"to" => "house", "text" => letter})
    [_, n] = Regex.run(~r/letter #?(\d+)/i, sent)
    assert exec(ctx, "read", %{"target" => "letter/#{n}"}) =~ letter

    # The platform's own words around them are still respelled.
    assert Verbs.respell("#{@noun} reads it.", [doc]) =~ ~s{read(target: "threads/x")}
  end

  test "her letters to her next self ride the swap notice as written, and a wake's forwarded words as they came",
       ctx do
    test = self()

    Fake.script(
      fn %{messages: messages} ->
        send(test, {:request, messages})
        {:ok, "Read."}
      end,
      for: ctx.id
    )

    assert {:ok, _} = Brain.turn(ctx.id, ctx.key, "hello", ctx.witness)
    assert_received {:request, _first}
    letter = "Remember: #{@noun} is how the house reads."
    {:ok, _} = Oneiroi.AgathosDaimon.write_self_letter(ctx.id, letter, ctx.turn.resident)
    :ok = Oneiroi.AgathosDaimon.pin_model(ctx.id, "fake/second", "witness", ctx.witness)
    assert {:ok, _} = Brain.turn(ctx.id, ctx.key, "who are you now?", ctx.witness)
    assert_received {:request, messages}
    assert Enum.any?(messages, &(&1.role == :system and &1.content =~ letter))

    forwarded = "Scarlett wrote: try #{@noun} before you post."

    note =
      "A letter came; letter (action: \"inbox\") reads it whole.\n\n#{forwarded}"

    assert {:ok, _} = Brain.wake_for(ctx.id, ctx.key, note, :chat, recall: forwarded)
    assert_received {:request, messages}
    opening = messages |> Enum.filter(&(&1.role == :system)) |> List.last()
    assert opening.content =~ forwarded
    refute opening.content =~ ~s{letter (action: "inbox")}
  end

  test "the call at a cut page's foot is a verb call that opens the next page", ctx do
    configure(%{{:brain, :tool_grammar} => :verbs, {:brain, :tool_result_chars} => 1_200})
    long = Enum.map_join(1..80, "\n", &"line #{&1} of a long note, #{@noun}")
    exec(ctx, "write", %{"target" => "design/long.md", "text" => long})
    first = exec(ctx, "read", %{"target" => "design/long.md"})

    assert [_, next] =
             Regex.run(
               ~r/The next page: read\(target: "design\/long\.md", offset: (\d+)\)\.\)/,
               first
             ),
           first

    second =
      exec(ctx, "read", %{"target" => "design/long.md", "offset" => String.to_integer(next)})

    refute second =~ "Not done", second
    assert second =~ "from: #{next}"

    # The transcript's own hints, the same way.
    hint =
      ~s{[cut: 3 more characters; transcript with action: read, session: "s1", message: "t1" reads it whole]}

    assert Verbs.respell(hint) =~ ~s{read(target: "transcript/s1/t1")}
  end

  test "offset is the verbs' paging field on every paged read, and read offers no from" do
    assert {"queue_task", %{"task" => 266, "from" => 15_800}} =
             handler("read", %{"target" => "task/266", "offset" => 15_800})

    assert {"letter_list", %{"number" => 3, "from" => 40}} =
             handler("read", %{"target" => "letter/3", "offset" => 40})

    props = definition("read").function.parameters.properties
    assert Map.has_key?(props, "offset")
    refute Map.has_key?(props, "from")

    for e <- Verbs.entries(),
        Map.has_key?(e.old.params, "from"),
        e.spec.kind == :read,
        not Map.has_key?(e.spec.params, :from) do
      assert e.rename["offset"] == "from", "#{e.key} pages without offset"
    end
  end

  test "mute with no target mutes the whole house; with one, its thread" do
    assert {"household_mute", %{"muted" => true} = whole} = handler("mute", %{"muted" => true})
    refute Map.has_key?(whole, "thread")

    assert {"household_mute", %{"thread" => "threads/x", "muted" => true}} =
             handler("mute", %{"target" => "threads/x", "muted" => true})
  end

  test "common-room classifies a resident's own records into the common room" do
    room = %{"domains" => ["common-room"]}

    assert {"domain_tag", %{"domain" => "none"}} =
             handler("classify", Map.put(room, "target", "transcript/s1/t1"))

    assert {"record_classify", %{"domain" => "none"}} =
             handler("classify", Map.put(room, "target", "letter/3"))

    assert {"document_classify", %{"domain" => "none"}} =
             handler("classify", Map.put(room, "target", "notes/x.md"))

    assert {"domain_recategorize", %{"to" => "none"}} =
             handler("classify", Map.put(room, "target", "domain/work"))
  end

  test "classify names domains as needed, refuses without it in that name, and writing references need about" do
    target = definition("classify").function.parameters.properties["target"]
    domains = definition("classify").function.parameters.properties["domains"]

    assert domains.description =~ "Needed for" or
             "domains" in definition("classify").function.parameters.required

    assert is_binary(target.description)

    words = refused("classify", %{"target" => "letter/3"})
    assert words =~ "domains"
    refute words =~ ~r/\bdomain\b/

    words = refused("list", %{"kind" => "writing-references"})
    assert words =~ "about"
    list = definition("list").function.parameters.properties["about"]
    assert list.description =~ "Needed for"
  end

  test "a bare noun call names its handler's ordinary verb" do
    assert Verbs.respell(~s{household (action: "edit")}) =~ ~r/\Awrite\(/

    several =
      Verbs.entries() |> Enum.frequencies_by(& &1.key) |> Enum.filter(fn {_k, n} -> n > 1 end)

    for {key, _n} <- several do
      assert tools = Map.get(Verbs.ordinary_table(), key), "#{key} has no ordinary verb"
      action = Toolkit.action_handler(key)
      words = Verbs.respell(~s{#{action.family} (action: "#{action.action}")})

      for tool <- tools,
          do: assert(words =~ ~r/\b#{tool}(\(|\b)/, "#{key}: #{words} names no #{tool}")

      assert Verbs.ordinary(key) == tools
    end
  end

  test "library targets are described as paths; classify on a whole conversation gives the call that works" do
    assert Verbs.form_words(:library) == "a path in your library"
    words = refused("classify", %{"target" => "transcript/s1", "domains" => ["duet"]})
    assert words =~ ~s{classify(target: "transcript/s1/<turn>"}
  end

  test "no rule sentence a resident reads carries a build note" do
    text = Jason.encode!(definitions())

    for note <- [
          "structure check",
          "schema minimum",
          "middleware",
          "dispatch failure",
          "types only as string"
        ],
        do: refute(text =~ note, note)
  end

  test "the heads of her state, pins and index name verb calls; her lines in them stay as written",
       ctx do
    test = self()

    Fake.script(
      fn %{messages: messages} ->
        send(test, {:request, messages})
        {:ok, "Read."}
      end,
      for: ctx.id
    )

    line = "I keep #{@noun} in mind."
    :ok = Oneiroi.AgathosDaimon.set_state_line(ctx.id, "noticing", line, ctx.turn.resident)
    assert {:ok, _} = Brain.turn(ctx.id, ctx.key, "hello", ctx.witness)
    assert_received {:request, messages}
    system = messages |> Enum.filter(&(&1.role == :system)) |> Enum.map_join("\n", & &1.content)
    state = Enum.find(messages, &(&1.role == :system and &1.content =~ "# Where things stand"))
    assert state.content =~ line
    refute state.content =~ "state (action:"
    refute system =~ "bookmark (action:"
    refute system =~ "no_memory"
  end

  # ---- the fifth 266.10 review ----

  test "a respelled call keeps a quoted value whole, commas, field words and escapes in it" do
    for q <- ["bread, milk, eggs", "ok, note: this", ~S(she said "hi", then left)] do
      quoted = Jason.encode!(q)

      for text <- [
            ~s(The next page: transcript with action: "search", q: #{quoted}, by: "phrase", page: 2.),
            ~s|transcript (action: "search", q: #{quoted}, page: 2)|
          ] do
        words = Verbs.respell(text)
        assert words =~ "query: #{quoted}", words
        assert words =~ "page: 2", words
        refute words =~ ~r/transcript (with|\()/, words
      end
    end
  end

  test "a call whose arguments cannot be read is respelled as its template, never as a shorter call" do
    words =
      Verbs.respell(~s|transcript (action: "search", q: "bread", tags: [work, home], page: 2)|)

    assert words =~ ~s|search(kind: "transcripts", …)|
    refute words =~ "page: 2"
    refute words =~ ~s|search(kind: "transcripts")|
  end

  test "a field named bare still reads as a value left to her", _ctx do
    words =
      Verbs.respell(
        ~s|household (action: "reply", space: "succession", resident: "Mira", thread: "threads/a-b", content)|
      )

    assert words == ~s|reply(target: "succession/Mira:threads/a-b", text: "…")|
  end

  test "under verbs a noun tag_apply on her own citation, on a turn with no slug, is refused with its attach call",
       ctx do
    refute Map.has_key?(ctx.turn, :slug)
    {:ok, row} = Oneiroi.AgathosDaimon.fetch(ctx.id)

    expected =
      Verbs.spell("tag_apply", %{
        "slug" => "work",
        "target_kind" => "position",
        "target_id" => "1"
      })

    assert expected =~ ~s(target: "position/1")

    words =
      exec(ctx, "memory", %{
        "action" => "tag_apply",
        "slug" => "work",
        "target_kind" => "position",
        "target_id" => "#{row.slug}:position/1"
      })

    assert words =~ "The call that works: " <> expected
  end
end
