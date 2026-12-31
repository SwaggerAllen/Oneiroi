defmodule Oneiroi.Brain.RefusalExamplesTest do
  use Oneiroi.DataCase, async: true
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.{Action, Structure}
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Family
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Fixtures

  @thread "threads/2026-12-18-tool-families-work"
  @refs %{thread: @thread, letter: 87, reply: 2, task: 223, act: "223.4"}
  @rebuilt Path.expand("../../fixtures/brain/rebuilt/native.json", __DIR__)

  setup do
    account = Fixtures.account!()
    r = Fixtures.resident!(account)
    Fixtures.agreed!(r.id, account.id)

    turn = %Oneiroi.Brain.Turn.Run{
      resident_id: r.id,
      resident: Actor.new(:resident, r.id),
      started_at: Clock.now(),
      turn_ref: "refusals",
      wake_refs: @refs,
      surface: SurfaceKind.state(:chat)
    }

    {:ok, turn: Tools.open_surface(turn)}
  end

  defp refused(turn, family, raw) do
    {text, updated} = Tools.execute(family, raw, turn)
    assert String.starts_with?(text, Structure.opening()), text
    assert map_size(updated.refused) > 0
    text
  end

  # Rebuilt candidate presentations and reported raw calls, see rebuilt/README.md.
  test "F1 replayed twice, F3 and F5 through folded and expanded candidates", %{turn: turn} do
    rebuilt = Jason.decode!(File.read!(@rebuilt))

    expected =
      Path.expand("../../fixtures/brain/refusals.json", __DIR__)
      |> File.read!()
      |> Jason.decode!()

    for {family, action} <- [{"household", "read"}, {"memory", "feedback"}, {"journal", "add"}] do
      assert refused(turn, family, Jason.encode!(%{action: action})) == expected[family]
    end

    for style <- ~w(folded expanded) do
      opened = SurfaceKind.put_opened(turn, %{definitions: rebuilt[style], notice: []})
      raw = ~s|{"action":"read"}|
      answer = refused(opened, "household", raw)
      assert answer =~ "path: this wake's thread is #{@thread}."
      assert answer =~ ~s|A call that fits: household (action: "read", path: "#{@thread}")|
      assert answer =~ ~s|household (action: "list") lists the shelf|
      assert answer == refused(opened, "household", raw)
      refute refused(%{opened | wake_refs: %{}}, "household", raw) =~ "this wake"
      assert refused(opened, "journal", ~s|{"action":"add"}|) =~ "A call that fits: journal"

      assert refused(opened, "memory", ~s|{"action":"feedback"}|) =~
               "at least one of used and no_memory"
    end
  end

  test "F2 synthetic reply without thread or content", %{turn: turn} do
    answer = refused(turn, "household", ~s|{"action":"reply"}|)
    assert answer =~ "thread: this wake's thread is #{@thread}."
    assert answer =~ "at least one of content, vote and kept"

    assert answer =~
             ~s|A call that fits: household (action: "reply", thread: "#{@thread}", content: "…")|
  end

  test "2b only a matching slot at fault in the same space gets an offer", %{turn: turn} do
    for op <- ~w(read reply watch edit post), space <- ~w(mine succession) do
      text = refused(turn, "household", Jason.encode!(%{action: op, space: space, bad: 1}))
      refute text =~ @thread
    end

    for op <- ~w(edit post) do
      refute refused(turn, "household", Jason.encode!(%{action: op, bad: true})) =~ @thread
    end

    for op <- ~w(task_open task_wait answer archive drop project_open templates) do
      refute refused(turn, "queue", Jason.encode!(%{action: op, bad: true})) =~ "this run"
    end

    for op <- ~w(move decide question task fill_slot task_document) do
      text = refused(turn, "queue", Jason.encode!(%{action: op}))
      assert text =~ "task: this run's task is 223."
      if op in ~w(move decide question), do: assert(text =~ "this run's activity is 223.4.")
    end

    refute refused(turn, "queue", ~s|{"action":"move","space":"succession"}|) =~ "this run"
    workspace = %{turn | wake_refs: Map.put(@refs, :space, "succession")}
    refute refused(workspace, "queue", ~s|{"action":"move"}|) =~ "this run"
    refute refused(workspace, "household", ~s|{"action":"read"}|) =~ @thread
    refute refused(turn, "household", ~s|{"action":"reply","thread":"threads/x"}|) =~ @thread
    assert refused(turn, "household", ~s|{"action":"watch"}|) =~ @thread

    assert refused(turn, "household", ~s|{"action":"reply","in_reply_to":""}|) =~
             "this wake's reply is 2."

    assert refused(turn, "letter", ~s|{"action":"send","in_reply_to":""}|) =~
             "the letter this wake answers is 87."

    refute refused(turn, "letter", ~s|{"action":"send"}|) =~ "this wake"
    spec = put_in(Tools.Runtime.spec("household_reply").params.thread.type, "integer")
    assert {:refused, words} = Structure.check(spec, %{}, %{wake_refs: @refs})
    refute words =~ @thread
  end

  test "F3, 3a and F4 feedback takes the slot only on acceptance", %{turn: turn} do
    assert Tools.Runtime.spec("memory_feedback").constraints == [
             %{at_least_one: ~w(used no_memory)}
           ]

    for args <- [%{}, %{no_memory: false}] do
      {words, next} =
        Tools.execute("memory", Jason.encode!(Map.put(args, :action, "feedback")), turn)

      assert words =~ "at least one of used and no_memory"
      assert words =~ ~s|A call that fits: memory (action: "feedback", used: [])|
      assert next.feedback.answer == nil

      for fields <- [%{no_memory: true}, %{used: [], no_memory: true}] do
        {result, done} =
          Tools.execute("memory", Jason.encode!(Map.put(fields, :action, "feedback")), next)

        assert result == "Noted: this turn called for no memory."
        assert done.feedback.answer.reading == "flag"
      end
    end
  end

  test "5 repeats use normalized arguments and the first round on this turn", %{turn: turn} do
    first = %{turn | tool_round: 3}
    {a, next} = Tools.execute("queue", ~s|{"action":"move","task":"#3","turn":"a"}|, first)
    assert a =~ Structure.opening()
    refute a =~ "same call"
    raw = ~s|{"turn":"b","task":3,"action":"move"}|
    assert refused(%{next | tool_round: 5}, "queue", raw) =~ "same call refused in round 3"
    refute refused(%{turn | turn_ref: "new"}, "queue", raw) =~ "same call"
    {_, seen} = Tools.execute("bookmark", ~s|{"action":"list","pinned":"true","bad":1}|, turn)
    assert refused(seen, "bookmark", ~s|{"action":"list","bad":1,"pinned":true}|) =~ "same call"
  end

  test "1b targeted reads, discovery and defaults", %{turn: turn} do
    targeted =
      ~w(household_read book_read bookmark_open seed_open queue_task source_read repo_read external_read correspondence_read library_read journal_read presence_read transcript_read writing_get)

    for key <- targeted, do: assert({:refused, _} = Structure.check(Tools.Runtime.spec(key), %{}))

    empty =
      for a <- Action.all(),
          a.action in ~w(read open),
          match?({:ok, _}, Structure.check(Tools.Runtime.spec(a.key), %{})),
          do: a.key

    assert empty == ["surface_read"]

    for args <- [%{"changes" => "C1"}, %{"changes" => "C1", "path" => @thread, "cursor" => 0}] do
      assert {:ok, ^args} = Structure.check(Tools.Runtime.spec("household_read"), args)
    end

    assert refused(turn, "household", ~s|{"action":"read","path":"x","cursor":0}|) =~
             "cursor needs changes"

    assert refused(turn, "book", ~s|{"action":"read"}|) =~ "slug is required"

    assert {:ok, _} =
             Structure.check(Tools.Runtime.spec("book_read"), %{"slug" => "the-long-field"})
  end

  # Recorded against d115d8cd before the list split, with the same
  # empty resident and the same small source tree.
  test "1b and 8 discovery answers are byte-identical", %{turn: turn} do
    configure(%{{:brain, :source_dir} => Path.dirname(@rebuilt)})

    cases =
      Path.expand("../../fixtures/brain/discovery.json", __DIR__)
      |> File.read!()
      |> Jason.decode!()

    lists =
      for a <- Action.all(), a.action == "list" or String.ends_with?(a.action, "_list"), do: a.key

    assert lists -- Enum.map(cases, &hd/1) == []

    for [key, args, expected] <- cases do
      a = Action.handler(key)
      raw = Jason.encode!(Map.put(args, "action", a.action))
      {actual, _} = Tools.execute(a.family, raw, turn)
      # A JSON answer is compared by value: a small map's atom keys encode in
      # atom-table order (OTP 26+), which differs with module load order, so
      # its bytes vary between runs while what it says does not.
      assert same_answer?(actual, expected), key <> ": " <> actual
    end
  end

  test "8 old pairs and runner rules, folded and expanded definitions, MCP and empty library", %{
    turn: turn
  } do
    rebuilt = Jason.decode!(File.read!(@rebuilt))
    # The two bookmark actions arrived on staging after the rebuilt release.
    before =
      rebuilt["registry"] ++
        for op <- ~w(citation_restore citation_revoke), do: ["bookmark", op, op, "deny"]

    # Task #20's own read (brain#214) arrived after it too.
    before = before ++ [["platform", "tool_use", "platform_tool_use", "deny"]]

    additions = for f <- ~w(household book), do: [f, "list", f <> "_list", "deny"]

    additions =
      additions ++ for op <- ~w(read record search), do: ["noun", op, "noun_" <> op, "deny"]

    # Task #226 (brain#177) denies runners both memory report actions.
    additions =
      additions ++
        [
          ["memory", "report_effect", "memory_report_effect", "deny"],
          ["memory", "report_found", "memory_report_found", "deny"]
        ]

    # Task #146 (brain#219) keeps reads under existing checks and allows coder writes.
    reads = ~w(labels batch_preview batch backlog)

    writes =
      ~w(label_define label_retire task_labels mark mark_concern mark_answer
                mark_refer mark_withdraw batch_make batch_edit batch_open batch_close batch_delete)

    additions =
      additions ++
        for {ops, runner} <- [{reads, "deny"}, {writes, "allow"}],
            op <- ops,
            do: ["queue", op, "queue_" <> op, runner]

    # Task #148 (brain#223) adds the delegated session's fire, denied to runners.
    additions = additions ++ [["session", "fire", "session_fire", "deny"]]

    # Task #60 (brain/bookmarks#2) adds the splat and her default expression.
    additions =
      additions ++
        [
          ["memory", "splat", "memory_splat", "deny"],
          ["memory", "splat_default", "memory_splat_default", "deny"]
        ]

    # Task #150 (brain/queue#3) adds the activity plugins' read and the gate act;
    # task #257 (sunna/work#3) her yes and her share, denied to runners.
    additions =
      additions ++
        [
          ["queue", "activity_plugins", "activity_plugin_list", "deny"],
          ["queue", "gate", "queue_gate", "allow"],
          ["schedule", "work_consent", "work_consent", "deny"],
          ["schedule", "work_session_share", "work_session_share", "deny"]
        ]

    # Task #153 (sunna/queue#12) adds triage's read and its three decisions.
    additions =
      additions ++
        for op <- ~w(triage triage_accept triage_fold triage_drop),
            do: ["queue", op, "queue_" <> op, "allow"]

    # Task #258 (brain/queue#2) adds resident triage: the flat list denied
    # to runners, the writes allowed as task #146's are.
    triage = ~w(task_priority batch_place batch_unplace backlog_move bulk restore task_reset)

    additions =
      additions ++
        [["queue", "task_list", "queue_task_list", "deny"]] ++
        for(op <- triage, do: ["queue", op, "queue_" <> op, "allow"])

    # The publications' list and the unpublish (seshat/library#21, #22): the
    # read denied to runners, the write allowed as the publish is.
    additions =
      additions ++
        [
          ["document", "published", "document_published", "deny"],
          ["document", "unpublish", "document_unpublish", "allow"]
        ]

    assert Enum.sort(before ++ additions) ==
             Enum.sort(
               for a <- Action.all(), do: [a.family, a.action, a.key, to_string(a.runner)]
             )

    assert Tools.Runtime.spec("household_list").holds == :house

    for family <- ~w(book household) do
      a = Action.resolve(family, "list")
      assert Action.previous(a.key) == a
      assert a.runner == :deny
      assert Tools.Runtime.spec(a.key).kind == :read
      defn = Enum.find(Tools.Runtime.mcp_definitions_for(turn), &(&1.function.name == family))
      assert Enum.any?(defn.function.parameters.oneOf, &(&1.properties.action.const == "list"))
    end

    # Exclude task #146's, task #150's activity plugins' read and gate act (brain/queue#3)
    # and task #258's new actions to compare the rebuilt queue exactly.
    # definitions_golden covers the full current queue.
    # Task #257's schedule actions (sunna/work#3) likewise.
    rows =
      registry(
        Enum.map(reads ++ writes ++ ["task_list" | triage], &("queue_" <> &1)) ++
          ["activity_plugin_list", "queue_gate", "work_consent", "work_session_share"]
      )

    for {style, expanded} <- [{"expanded", :all}, {"folded", []}] do
      {defs, _} = Family.render(rows, expanded, :chat)
      actual = Jason.decode!(Jason.encode!(Enum.map(defs, &historical/1)))

      # Tasks #20 (contract switches and platform tool_use), #82
      # (document and household from), #146 (queue) and #226 (memory reports)
      # changed definitions after the rebuilt release, as did #153 (the queue's
      # triage and task_open's filing), and kumbukumbu#245
      # the transcript search's (its approximate argument), seshat#198 the
      # library search's, and task #150 presence's (brain/bookmarks#3: both
      # actions name their pass) and the queue's (its edit cites
      # sunna/queue#31, its opening and templates the plugins' fields), and
      # task #256 the journal's and the scene's (seshat/journal#2: a repeat is
      # the row there, and the same call again is safe).
      # definitions_golden pins their current bytes.
      for original <- rebuilt[style],
          name = original["function"]["name"],
          name not in ~w(contract platform document household transcript library presence queue journal scene),
          style == "folded" or name not in ~w(book household memory seed) do
        old =
          if style == "expanded" and name == "bookmark", do: staging_bookmark(), else: original

        assert Jason.encode!(old) ==
                 Jason.encode!(Enum.find(actual, &(&1["function"]["name"] == name)))
      end
    end

    assert {"No books in your library yet; your witness imports one.", _} =
             Tools.execute("book", ~s|{"action":"list"}|, turn)
  end

  defp historical(definition) do
    update_in(definition.function.parameters.properties, &Map.take(&1, [:action]))
  end

  defp registry(excluded \\ []) do
    Action.all()
    |> Enum.reject(&(&1.key in excluded))
    |> Enum.map(&{&1, Tools.Runtime.spec(&1.key), :offered})
    |> Enum.group_by(fn {a, _, _} -> a.family end)
    |> Enum.sort()
  end

  test "expanded native and MCP expose every branch field, folded native only action" do
    rows = registry()
    {native, _} = Family.render(rows, :all, :chat)
    {mcp, _} = Family.render(rows, [], :chat, :mcp)
    {folded, _} = Family.render(rows, [], :chat)

    assert length(native) == length(rows)

    for {full, client, short} <- Enum.zip([native, mcp, folded]) do
      schema = full.function.parameters
      assert schema == client.function.parameters
      assert schema.required == [:action]
      assert schema.properties.for_action

      for branch <- schema.oneOf,
          key <- Map.keys(branch.properties),
          do: assert(Map.has_key?(schema.properties, key))

      assert short.function.parameters == %{
               type: "object",
               properties: %{action: %{type: "string"}},
               required: [:action]
             }
    end
  end

  test "a string in the root union remains invalid for an integer offset", %{turn: turn} do
    defn =
      Enum.find(
        Tools.definitions_for(turn.resident_id, turn),
        &(&1.function.name == "transcript")
      )

    assert Enum.any?(defn.function.parameters.properties.from.anyOf, &(&1.type == "string"))
    answer = refused(turn, "transcript", ~s|{"action":"read","session":"s","from":"yesterday"}|)
    assert answer =~ "from"
    assert answer =~ "integer"
  end

  test "chat opens only the families named by house wake references", %{turn: turn} do
    core = ~w(journal bookmark state memory library transcript)

    for {refs, extra} <- [
          {%{}, []},
          {%{thread: @thread}, ["household"]},
          {%{thread: @thread, space: "house"}, ["household"]},
          {%{thread: @thread, space: "succession"}, []},
          {%{letter: 87}, ["letter"]},
          {%{task: 223}, ["queue"]},
          {%{act: "223.4"}, ["queue"]},
          {@refs, ~w(household letter queue)}
        ] do
      opened = Tools.open_surface(%{turn | wake_refs: refs})

      expanded =
        for %{function: %{name: name, parameters: %{oneOf: _}}} <-
              Tools.definitions_for(turn.resident_id, opened),
            do: name

      assert Enum.sort(expanded) == Enum.sort(core ++ extra)
    end
  end

  defp staging_bookmark do
    Path.expand("../../fixtures/brain/staging_bookmark.json", __DIR__)
    |> File.read!()
    |> Jason.decode!()
  end

  defp same_answer?(actual, expected) do
    case {Jason.decode(actual), Jason.decode(expected)} do
      {{:ok, a}, {:ok, e}} when is_map(e) -> a == e
      _ -> actual == expected
    end
  end
end
