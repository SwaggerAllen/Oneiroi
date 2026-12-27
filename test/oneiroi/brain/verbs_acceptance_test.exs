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
end
