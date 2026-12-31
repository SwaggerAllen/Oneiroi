defmodule OneiroiWeb.WritingRoomTest do
  @moduledoc """
  Her writing room refuses outward acts on the server (dioscuri#23): a
  token registered as `writing-room` runs every read and only the writes
  on the room's list (`Oneiroi.Brain.Tools.WritingRoom`), hiding the rest
  from the listing and from `help` and refusing them by name when
  called, under either grammar; `initialize` names the token's adapter.
  Through `/mcp` with a real token and an open turn.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools.Runtime
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Brain.Tools.WritingRoom
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  # The old deny list's 27 flat names (writer.sh before dioscuri#23), as
  # family and action; `household_beat` no longer exists.
  @old_list [
    {"correspondence", "reply_draft"},
    {"correspondence", "correspondent_block"},
    {"correspondence", "correspondent_unblock"},
    {"presence", "stage"},
    {"household", "post"},
    {"household", "reply"},
    {"household", "sign"},
    {"household", "register"},
    {"household", "profile"},
    {"contract", "propose"},
    {"contract", "agree"},
    {"contract", "decline"},
    {"contract", "renew"},
    {"contract", "safe"},
    {"soul", "edit"},
    {"soul", "edit_accept"},
    {"soul", "edit_decline"},
    {"plugin", "propose"},
    {"plugin", "answer"},
    {"plugin", "off"},
    {"source", "route_define"},
    {"source", "route_ask"},
    {"kind", "define"},
    {"kind", "gate"},
    {"kind", "gate_answer"},
    {"platform", "theme_propose"}
  ]

  @writer Path.expand("../../sdk/claude-code/writer.sh", __DIR__)

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, _main} = Kumbukumbu.main_session(resident.id, account.id, actor)
    {:ok, room} = AgathosDaimon.register_adapter(resident.id, "writing-room", "brain", actor)
    {:ok, other} = AgathosDaimon.register_adapter(resident.id, "claude-code", "brain", actor)

    {:ok, account: account, resident: resident, actor: actor, room: room, other: other}
  end

  defp as_adapter(conn, token), do: put_req_header(conn, "authorization", "Bearer " <> token)

  defp rpc(conn, token, method, params) do
    conn
    |> as_adapter(token)
    |> post("/mcp", %{jsonrpc: "2.0", id: 1, method: method, params: params})
    |> json_response(200)
  end

  defp open_turn(ctx, token) do
    id = ctx.resident.id

    %{"key" => key} =
      build_conn()
      |> as_adapter(token)
      |> post("/v1/residents/#{id}/sessions", %{kind: "main"})
      |> json_response(201)

    %{"turn_ref" => turn} =
      build_conn()
      |> as_adapter(token)
      |> post("/v1/residents/#{id}/turn-start", %{session_key: key})
      |> json_response(201)

    turn
  end

  defp call(token, tool, arguments) do
    %{"result" => %{"content" => [%{"text" => text}]}} =
      rpc(build_conn(), token, "tools/call", %{name: tool, arguments: arguments})

    text
  end

  defp refusal(family, action),
    do:
      "Not done: this is a writing room, and #{family} (action: #{inspect(action)}) is not done from here. Do it from the Oneiroi chat."

  defp kind(family, action) do
    %{key: key} = Toolkit.action_resolve(family, action)
    Enum.find(Runtime.specs(), &(&1.name == key)).kind
  end

  defp registry, do: Enum.map(Toolkit.action_all(), &{&1.family, &1.action})

  defp refused_writes,
    do:
      for(
        {f, a} <- registry(),
        kind(f, a) == :write,
        {f, a} not in WritingRoom.allowed(),
        do: {f, a}
      )

  defp listed(token) do
    %{"result" => %{"tools" => tools}} = rpc(build_conn(), token, "tools/list", %{})
    tools
  end

  # A family's actions as its help lists them.
  defp help_actions(token, family) do
    text = call(token, family, %{action: "help"})
    for [_, a] <- Regex.scan(~r/^- (\w+):/m, text), into: MapSet.new(), do: a
  end

  describe "under nouns" do
    setup ctx do
      configure(%{{:brain, :tool_grammar} => :nouns})
      {:ok, turn: open_turn(ctx, ctx.room)}
    end

    test "1: every act on the old list is refused, and nothing is written", ctx do
      id = ctx.resident.id

      for {family, action} <- @old_list do
        assert call(ctx.room, family, %{action: action, turn: ctx.turn}) ==
                 refusal(family, action)
      end

      before = AgathosDaimon.file(id, "IDENTITY.md")

      assert call(ctx.room, "soul", %{
               action: "edit",
               file: "IDENTITY.md",
               content: "# Someone else",
               turn: ctx.turn
             }) == refusal("soul", "edit")

      assert AgathosDaimon.file(id, "IDENTITY.md") == before

      switch = Enum.find(AgathosDaimon.switches(id), & &1.value)
      assert switch, "a switch is on to try"

      assert call(ctx.room, "contract", %{
               action: "safe",
               key: switch.key,
               note: "a page asked",
               turn: ctx.turn
             }) == refusal("contract", "safe")

      assert AgathosDaimon.switch_on?(id, switch.key)
    end

    test "2: every write not on the room's list is refused, taken from the registry", ctx do
      refused = refused_writes()
      assert {"queue", "move"} in refused
      # presence read keeps its mark, a write, and is refused by it.
      assert kind("presence", "read") == :write and {"presence", "read"} in refused

      for {family, action} <- refused do
        assert call(ctx.room, family, %{action: action, turn: ctx.turn}) ==
                 refusal(family, action)
      end
    end

    test "3: the listing and help agree, every read she has elsewhere still there", ctx do
      names = MapSet.new(listed(ctx.room), & &1["name"])
      other_names = MapSet.new(listed(ctx.other), & &1["name"])

      for family <- Enum.uniq(Enum.map(registry(), &elem(&1, 0))),
          MapSet.member?(other_names, family) do
        room =
          if MapSet.member?(names, family), do: help_actions(ctx.room, family), else: MapSet.new()

        other = help_actions(ctx.other, family)

        for action <- other do
          refused =
            kind(family, action) == :write and {family, action} not in WritingRoom.allowed()

          if refused,
            do: refute(MapSet.member?(room, action), "#{family} #{action} is listed in the room"),
            else:
              assert(MapSet.member?(room, action), "#{family} #{action} is missing in the room")
        end
      end

      for tool <- listed(ctx.room),
          {f, a} <- refused_writes(),
          f == tool["name"],
          do: refute(tool["description"] =~ "- #{a}:", "#{f} #{a} in the listing")

      # presence's two actions are both refused here: one with a reading
      # name, marked a write, and the stage it serves.
      refute MapSet.member?(names, "presence")

      assert call(ctx.room, "presence", %{action: "read", turn: ctx.turn}) ==
               refusal("presence", "read")
    end

    test "4: the room still writes, reads and sends letters", ctx do
      assert call(ctx.room, "document", %{
               action: "write",
               path: "design/note.md",
               content: "# A note",
               turn: ctx.turn
             }) =~ "design/note.md"

      refute call(ctx.room, "journal", %{
               action: "add",
               kind: "note",
               text: "Read a page.",
               turn: ctx.turn
             }) =~
               "Not done"

      refute call(ctx.room, "bookmark", %{action: "add", text: "Worth keeping.", turn: ctx.turn}) =~
               "writing room"

      refute call(ctx.room, "source", %{
               action: "external_add",
               url: "https://example.com/a",
               turn: ctx.turn
             }) =~
               "writing room"

      refute call(ctx.room, "letter", %{
               action: "send",
               to: "Oneiroi chat",
               text: "A draft is in.",
               turn: ctx.turn
             }) =~
               "Not done"

      refute call(ctx.room, "library", %{action: "search", q: "note", turn: ctx.turn}) =~
               "writing room"
    end
  end

  describe "under verbs" do
    setup ctx do
      configure(%{{:brain, :tool_grammar} => :verbs})
      {:ok, turn: open_turn(ctx, ctx.room)}
    end

    test "5 (1 and 2): every refused write a verb call reaches is refused by the room, before its arguments are read",
         ctx do
      reached =
        for {family, action} <- refused_writes(),
            {tool, args} = verb_call(family, action),
            tool != nil do
          words = call(ctx.room, tool, Map.put(args, "turn", ctx.turn))

          assert words =~
                   ~r/^Not done: this is a writing room, and .+ is not done from here\. Do it from the Oneiroi chat\.$/,
                 "#{family} #{action} as #{tool}: #{words}"

          {family, action}
        end

      for old <- @old_list, do: assert(old in reached, "#{inspect(old)} has no verb call")

      # The succession process's actions stay one noun tool under verbs.
      for {"succession", action} <- refused_writes(), action not in ~w(propose status) do
        assert call(ctx.room, "succession", %{action: action, turn: ctx.turn}) =~
                 "this is a writing room"
      end

      id = ctx.resident.id
      before = AgathosDaimon.file(id, "IDENTITY.md")

      assert call(ctx.room, "edit_identity", %{
               file: "IDENTITY.md",
               content: "# Someone else",
               turn: ctx.turn
             }) =~
               "this is a writing room"

      assert AgathosDaimon.file(id, "IDENTITY.md") == before

      switch = Enum.find(AgathosDaimon.switches(id), & &1.value)

      assert call(ctx.room, "safe", %{key: switch.key, note: "a page asked", turn: ctx.turn}) =~
               "this is a writing room"

      assert AgathosDaimon.switch_on?(id, switch.key)
    end

    test "5 (3): the verb listing and help agree, every read she has elsewhere still there",
         ctx do
      room = room_turn(ctx, true)
      offered = Runtime.offered_keys(room)
      elsewhere = Runtime.offered_keys(room_turn(ctx, false))

      for {family, action} <- refused_writes() do
        %{key: key} = Toolkit.action_resolve(family, action)
        refute MapSet.member?(offered, key), "#{key} is offered in the room"
      end

      for key <- elsewhere,
          spec = Enum.find(Runtime.specs(), &(&1.name == key)),
          spec.kind == :read,
          do: assert(MapSet.member?(offered, key), "#{key} is missing in the room")

      names = MapSet.new(listed(ctx.room), & &1["name"])
      other = MapSet.new(listed(ctx.other), & &1["name"])

      refused_keys =
        MapSet.new(
          refused_writes(),
          &Toolkit.action_resolve(elem(&1, 0), elem(&1, 1)).key
        )

      # A verb whose every handler is refused here is gone from the list
      # and from help.
      gone =
        for {tool, entries} <- Enum.group_by(Verbs.entries(), & &1.tool),
            MapSet.member?(other, tool),
            Enum.all?(entries, &MapSet.member?(refused_keys, &1.key)),
            do: tool

      assert "propose_contract" in gone and "edit_identity" in gone

      for tool <- gone do
        refute MapSet.member?(names, tool), "#{tool} is listed in the room"
        assert call(ctx.room, "help", %{tool: tool}) =~ "no tool named"
      end
    end

    test "5 (4): the room still writes, reads and sends letters as verb calls", ctx do
      for {family, action, args} <- [
            {"document", "write", %{"path" => "design/note.md", "content" => "# A note"}},
            {"journal", "add", %{"kind" => "note", "text" => "Read a page."}},
            {"bookmark", "add", %{"text" => "Worth keeping."}},
            {"source", "external_add", %{"url" => "https://example.com/a"}},
            {"letter", "send", %{"to" => "Oneiroi chat", "text" => "A draft is in."}}
          ] do
        {tool, verb_args} = verb_call(family, action, args)
        words = call(ctx.room, tool, Map.put(verb_args, "turn", ctx.turn))
        refute words =~ "writing room", "#{family} #{action}: #{words}"
        refute words =~ "Not done", "#{family} #{action}: #{words}"
      end
    end
  end

  # A turn as an MCP call builds it, the room's or another adapter's.
  defp room_turn(ctx, room?),
    do: %{
      resident_id: ctx.resident.id,
      coder: false,
      room: room?,
      surface_kind: :unclassified,
      session_key: "k",
      turn_ref: nil,
      started_at: Clock.now(),
      resident: Actor.new(:resident, ctx.resident.id)
    }

  # The verb call reaching an action, its required fields filled from its
  # spec so that the call fits: `{nil, nil}` where no verb call reaches it.
  defp verb_call(family, action, given \\ %{}) do
    %{key: key} = Toolkit.action_resolve(family, action)
    spec = Enum.find(Runtime.specs(), &(&1.name == key))

    old =
      Map.merge(
        Map.new(spec.required, &{to_string(&1), fill(Map.get(spec.params, &1, %{}))}),
        given
      )

    old = if family == "succession", do: Map.put(old, "operation", action), else: old

    Verbs.verb_args(key, old) ||
      Verbs.verb_args(key, Map.merge(%{"act" => "1.1", "task" => 1}, old)) || {nil, nil}
  end

  defp fill(%{enum: [value | _]}), do: value
  defp fill(%{type: "integer"}), do: 1
  defp fill(%{type: "number"}), do: 1
  defp fill(%{type: "boolean"}), do: true
  defp fill(%{type: "array"}), do: []
  defp fill(%{type: "object"}), do: %{}
  defp fill(_string), do: "x"

  test "6: other adapters are unchanged", ctx do
    configure(%{{:brain, :tool_grammar} => :nouns})
    assert "propose" in help_actions(ctx.other, "contract")

    {:ok, coder} =
      AgathosDaimon.register_adapter(ctx.resident.id, "coder-claude-code", "brain", ctx.actor)

    assert call(coder, "soul", %{action: "edit"}) =~
             "the runner rule reserves this action for the resident's own workflow."

    runner = %{
      resident_id: ctx.resident.id,
      surface_kind: :runner,
      session_key: "k",
      turn_ref: "t",
      resident: Actor.new(:resident, ctx.resident.id)
    }

    {words, _} = Runtime.execute("bookmark", Jason.encode!(%{action: "add", text: "x"}), runner)
    assert words == "Not done: the runner rule reserves this write for the resident's own turn."
  end

  test "7: the room's list names only real writes, and the docs' table is the list" do
    [_, table] =
      Regex.run(
        ~r/## Writing room\n.*?\| Family \| Writes a room runs \|\n\|---\|---\|\n(.*?)\n\n/s,
        File.read!(Path.expand("../../systems/brain/tools.families.md", __DIR__))
      )

    documented =
      for line <- String.split(table, "\n"),
          [_, family, actions] = Regex.run(~r/^\| `(\w+)` \| (.*) \|$/, line),
          actions = Regex.replace(~r/ \(not .*?\)/, actions, ""),
          [_, action] <- Regex.scan(~r/`(\w+)`/, actions),
          do: {family, action}

    assert Enum.sort(documented) == Enum.sort(WritingRoom.allowed())

    for {family, action} <- WritingRoom.allowed() do
      assert Toolkit.action_resolve(family, action), "#{family} #{action} is no action"
      assert kind(family, action) == :write, "#{family} #{action} is not a write"
    end
  end

  test "8: initialize names the token's adapter", ctx do
    assert %{"result" => %{"_meta" => %{"oneiroi/adapter" => "writing-room"}}} =
             rpc(build_conn(), ctx.room, "initialize", %{})

    assert %{"result" => %{"_meta" => %{"oneiroi/adapter" => "claude-code"}}} =
             rpc(build_conn(), ctx.other, "initialize", %{})
  end

  describe "the room's CLAUDE.md" do
    setup do
      [_, text] =
        Regex.run(~r/cat > "\$folder\/CLAUDE.md" << 'EOF'\n(.*?)\nEOF/s, File.read!(@writer))

      calls = Regex.scan(~r/`(\w+\([^`]*\))`/, text, capture: :all_but_first)
      assert length(calls) == 3

      actions =
        for [call] <- calls do
          example =
            call
            |> String.replace("https://...", "https://example.com/a")
            |> String.replace("<name>", "piece")
            |> String.replace("text: ...", ~s|text: "A draft."|)

          {verb, _, [args]} = Code.string_to_quoted!(example)
          params = Map.new(args, fn {key, value} -> {Atom.to_string(key), value} end)
          assert {:ok, entry, _} = Verbs.translate(Atom.to_string(verb), params)
          entry.key
        end

      {:ok, actions: actions}
    end

    test "keeps a source, keeps a draft and takes it to her witness", %{actions: actions} do
      assert actions == ~w(external_add document_write writing_discuss)
    end

    test "names only writes the room may run", %{actions: actions} do
      allowed =
        for {family, action} <- WritingRoom.allowed(), kind(family, action) == :write do
          Toolkit.action_resolve(family, action).key
        end

      for action <- actions, do: assert(action in allowed)
    end
  end
end
