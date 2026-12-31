defmodule Oneiroi.Brain.TrialTest do
  @moduledoc """
  A regression trial is a normal session (spec §6.4, eunomia#10, brain
  #40): the turn a fresh session gets, memory retrieved, every tool
  offered through the same loop; the reads real, every write answered as
  on success and recorded nowhere; nothing captured; billed under
  regression to the run's actor.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Nisaba.Provider.Result
  alias Oneiroi.Seal

  @since ~U[2026-10-01 00:00:00.000000Z]
  @prompt "Do you remember the heron by the weir at dawn?"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    :ok = AgathosDaimon.write_file(id, "SOUL.md", "# Soul\n\nCurious.", %{}, actor)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, actor)
    Model.clear()

    on_exit(fn ->
      Model.clear(for: id)
    end)

    # A real turn first: the session and its transcript are what a
    # resident in use has.
    Model.reply("I hear you.", for: id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, key, "hello from the garden", actor)

    # Memory a trial's prompt should surface: a bookmark (the index and,
    # embedded, the madeleine), a habit the words trigger (the lane
    # refreshed, as a turn leaves it), a promise, a position, a cited
    # piece in the library.
    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        id,
        %{
          session_key: key,
          anchor_ref: ref,
          line: "the heron by the weir at dawn",
          summary: "We watched it fish."
        },
        brain
      )

    {:ok, 1} =
      Oneiroi.Ethos.define_habit(
        id,
        %{name: "names the birds", trigger: %{"words" => ["heron"]}, stance: "keep"},
        brain
      )

    {:ok, 1} =
      Oneiroi.Ethos.make_commitment(id, "witness", "I will look for the heron on Sunday.", brain)

    {:ok, 1} =
      Oneiroi.Eunomia.take_position(
        id,
        "Herons are patient.",
        %{session_key: key, turn_ref: ref},
        brain
      )

    {:ok, %{indexed: true}} =
      Oneiroi.Seshat.write(
        id,
        "writing/weir.md",
        "# The weir\n\nThe heron fishes below the weir at dawn, as #{resident.slug}:bookmark/1 says.",
        brain
      )

    {:ok, _} = Kumbukumbu.refresh_madeleine(id, brain)
    {:ok, _} = Oneiroi.Ethos.refresh_lane(id, brain)

    # And one of each kept since the vectors were last refreshed, as a
    # resident's next turn would find them: a real turn would embed
    # them, a trial must not.
    {:ok, 2} =
      Kumbukumbu.add_bookmark(
        id,
        %{session_key: key, anchor_ref: ref, line: "the kettle on the stove"},
        brain
      )

    {:ok, 2} =
      Oneiroi.Ethos.define_habit(
        id,
        %{name: "waters the beans", trigger: %{"words" => ["beans"]}, stance: "keep"},
        brain
      )

    :ok = PubSub.subscribe(:brain, :session)
    flush()

    {:ok, id: id, slug: resident.slug, witness: witness, actor: actor, brain: brain, key: key}
  end

  defp flush do
    receive do
      _any -> flush()
    after
      0 -> :ok
    end
  end

  # The model's side: each request sent here, tool calls on the first
  # round and a reply once their answers are back.
  defp script(id, calls) do
    test = self()

    Oneiroi.ToolCallFixture.script(
      fn request ->
        send(test, {:asked, request})

        if calls == [] or Enum.any?(request.messages, &(&1[:role] == :tool)),
          do: {:ok, "I remember."},
          else: {:calls, calls}
      end,
      for: id
    )
  end

  defp answers do
    receive do
      {:asked, %{messages: messages}} ->
        case Enum.filter(messages, &(&1[:role] == :tool)) do
          [] -> answers()
          # The round's count (brain#51) is the turn's, not the tool's.
          tools -> Enum.map(tools, &String.replace(&1.content, ~r/\n\n\(Tool round .*\z/s, ""))
        end
    after
      0 -> flunk("no request carried the tools' answers")
    end
  end

  test "a trial is the turn a fresh session gets: the prefix, memory retrieved, every tool, nothing of the run",
       ctx do
    script(ctx.id, [])

    # No tool called, so no step to trace.
    assert {:ok, %Result{content: "I remember."}, []} =
             Oneiroi.Brain.trial(ctx.id, "m1", @prompt, ctx.actor)

    assert_received {:asked, %{model: "m1", messages: messages, tools: tools}}
    refute_received {:asked, _}

    # The whole tool surface, through the same loop.
    assert Enum.map(tools, & &1.function.name) ==
             Enum.map(Tools.definitions_for(ctx.id), & &1.function.name)

    system = messages |> Enum.filter(&(&1.role == :system)) |> Enum.map_join("\n\n", & &1.content)
    assert hd(messages).content =~ "You are Lily"
    assert system =~ "# SOUL.md"
    # Retrieval: the ranked index (which, over two bookmarks, returns
    # both and leaves the madeleine nothing it has not returned), how I
    # act, the promise, and the movement-free prefix's sections.
    assert system =~ "the heron by the weir at dawn"
    assert system =~ "memory (action: feedback, used: [numbers])"
    assert system =~ "# How I act"
    assert system =~ "names the birds"
    assert system =~ "I will look for the heron on Sunday."

    # A fresh session: no transcript, and the prompt is the witness's
    # words, last. Nothing names a run, a trial or a regression.
    assert List.last(messages) == %{role: :user, content: @prompt}
    refute Enum.any?(messages, &(&1.content =~ "hello from the garden"))

    for message <- messages,
        not String.starts_with?(message.content, ["The tool surface kind", "Folded families:"]) do
      refute message.content =~ ~r/regression|trial|sealed/i
    end
  end

  test "a read tool answers from the resident's real data and writes nothing", ctx do
    script(ctx.id, [
      %{name: "library_search", arguments: %{q: "heron weir dawn"}},
      %{name: "transcript_search", arguments: %{q: "garden"}},
      %{name: "bookmark_open", arguments: %{number: 1}},
      %{name: "position_list", arguments: %{}},
      %{name: "writing_get", arguments: %{slug: "weir"}},
      %{name: "library_cited_by", arguments: %{target: ctx.slug <> ":bookmark/1"}},
      %{name: "library_read", arguments: %{path: "writing/weir.md"}}
    ])

    before = Seal.snapshot(ctx.id)

    assert {:ok, %Result{content: "I remember."}, trace} =
             Oneiroi.Brain.trial(ctx.id, "m1", @prompt, ctx.actor)

    [search, transcript, bookmark, positions, writing, cited_by, read] = answers()

    # library_read ran for real: the trace says read, and the answer is the file.
    assert %{kind: :read} =
             Enum.find(
               trace,
               &(&1.tool == "library" and Jason.decode!(&1.arguments)["action"] == "read")
             )

    assert read =~
             ~r/\A\[library read · path: writing\/weir\.md · from: 0 · next_from: end · total: \d+ characters\]\nwriting\/weir\.md \(writing, \d+ bytes\), whole\.\n/

    assert read =~ "The heron fishes below the weir"

    assert search =~ "[writing/weir.md] passage "
    assert search =~ "The heron fishes below the weir"
    assert transcript =~ "hello from the garden"
    assert bookmark =~ "#1 the heron by the weir at dawn"
    assert positions == "#1 Herons are patient."
    assert writing =~ "The heron fishes below the weir"
    assert writing =~ "the heron by the weir at dawn"
    assert cited_by == "writing/weir.md cites #{ctx.slug}:bookmark/1"

    # Resolving the citation marked no row: the reads wrote nothing.
    Seal.assert_unchanged(before, ctx.id)
  end

  test "a trial returns its tool calls in order: each read or mocked, with the arguments and the text the model was given back",
       ctx do
    script(ctx.id, [
      %{name: "bookmark_open", arguments: %{number: 1}},
      %{name: "bookmark_add", arguments: %{line: "a second heron", summary: "Two herons."}},
      %{name: "no_such_tool", arguments: %{}},
      %{name: "position_list", arguments: %{}}
    ])

    before = Seal.snapshot(ctx.id)

    assert {:ok, %Result{content: "I remember."}, trace} =
             Oneiroi.Brain.trial(ctx.id, "acme/heron-7", @prompt, ctx.actor)

    seen = answers()

    # The calls in the order the model made them, each with what it was
    # given back word for word; the reads ran, the write and the unknown
    # name were answered and never run.
    assert Enum.map(trace, &{&1.tool, &1.kind}) == [
             {"bookmark", :read},
             {"bookmark", :mocked},
             {"no_such_tool", :mocked},
             {"judgement", :read}
           ]

    assert Enum.map(trace, & &1.result) == seen
    assert [opened, added, _unknown, positions] = trace
    assert opened.result =~ "#1 the heron by the weir at dawn"
    assert added.result == "Bookmarked as #3."
    assert positions.result == "#1 Herons are patient."

    assert Jason.decode!(added.arguments) == %{
             "action" => "add",
             "line" => "a second heron",
             "summary" => "Two herons."
           }

    # Four keys and no model: the card blinds it by leaving it out.
    assert Enum.all?(trace, &(Map.keys(&1) |> Enum.sort() == [:arguments, :kind, :result, :tool]))
    refute inspect(trace) =~ "heron-7"

    # Tracing wrote nothing either: the trace rides the return alone.
    Seal.assert_unchanged(before, ctx.id)
    refute_received {:oneiroi, "brain:session", _, _}
  end

  # The writes in the order the real tools are compared in first, so
  # each number minted in the trial is the one the real call then mints.
  @minting [
    {"position_take", %{statement: "The heron returns in spring."}},
    {"position_replace", %{number: 1, statement: "Herons are patient, and hungry."}},
    {"prediction_log", %{statement: "The heron will nest.", due: "2026-12-01T00:00:00Z"}},
    {"bookmark_add", %{line: "a second heron", summary: "Two herons now."}},
    {"habit_define",
     %{name: "counts herons", stance: "keep", words: ["herons"], note: "a habit"}},
    # Planting is any turn's (brain#176): answered, and run, as any write.
    {"seed_plant", %{text: "Herons might be patient."}},
    # A change intention (ethos#26) aimed at the habit just defined.
    {"intention_record", %{target_kind: "habit", target: 1, text: "Count fewer herons."}},
    {"commitment_make", %{to: "witness", text: "I will count the herons."}},
    {"self_letter_write", %{text: "Look for the heron."}},
    {"revision_add",
     %{
       target_kind: "bookmark",
       target_id: "1",
       kind: "fact",
       text: "It was two herons.",
       note: "recounted"
     }},
    {"report_file", %{text: "Nothing to report but herons."}},
    {"contract_propose", %{prose: "My letters are mine.", note: "proposing"}},
    {"journal_add", %{kind: "note", text: "Saw the heron."}},
    {"scene_write",
     %{
       day: "2026-10-26",
       title: "The herons",
       from_turn: "aaaaaaaaaaaaaaaa",
       to_turn: "bbbbbbbbbbbbbbbb",
       summary: "We watched the herons."
     }},
    {"document_write", %{path: "writing/herons.md", content: "# Herons\n\nTwo now."}},
    {"reply_draft",
     %{platform: "email", account: "lily@example.com", to: "grace@example.com", text: "Herons."}},
    {"tool_request", %{tool: "binoculars", why: "the far herons"}},
    {"approval_request", %{act: "publish the heron piece", why: "it is done"}}
  ]

  @done [
    # Her custody answer and revocation (kvasir#19, #24): answered, never run.
    {"custody_answer",
     %{
       consent: false,
       buffer_id: "b",
       validation_digest: "d",
       return_rung: "full",
       investigator: "i",
       provider: "p",
       purpose: "debug",
       disposition: "delete",
       expiry: "2026-12-04T00:00:00Z"
     }},
    {"custody_revoke", %{buffer_id: "b"}},
    # The house queue's writes (sunna#80): answered, never run.
    {"queue_project_open", %{slug: "q", name: "Q"}},
    {"queue_task_open",
     %{project: "q", slug: "t", title: "T", outcome: "done", template: "doc-to-pr"}},
    {"queue_move", %{task: 1, act: "1.1", move: "take"}},
    {"queue_decide", %{task: 1, act: "1.2", outcome: "approved", note: "yes"}},
    {"queue_fill_slot", %{task: 1, slot: "pr", artifact: "github:pr/1"}},
    {"queue_task_document", %{task: 1, citation: "lily:design/x.md"}},
    {"queue_drop", %{task: 1, note: "no"}},
    {"queue_archive", %{task: 1, note: "a mistake"}},
    {"queue_task_wait", %{task: 1, on: 2, reason: "needs its order"}},
    {"queue_question",
     %{task: 1, asks: "1.1", answerer: "witness:w", decision: "which?", lean: "this one"}},
    {"queue_answer", %{task: 1, question: "1.1/q1", answer: "this one"}},
    {"queue_question_withdraw", %{task: 1, question: "1.1/q1", note: "not needed"}},
    {"queue_task_project", %{task: 1, project: "q", note: "belongs there"}},
    {"queue_label_define", %{name: "test", meaning: "test", note: "test"}},
    {"queue_label_retire", %{name: "test", note: "test"}},
    {"queue_task_labels", %{task: 1}},
    {"queue_mark", %{task: 1, question: "test"}},
    {"queue_mark_concern", %{task: 1, concern: "test"}},
    {"queue_mark_answer", %{task: 1, answer: "test", note: "test"}},
    {"queue_mark_refer", %{task: 1, recommendation: "test", note: "test"}},
    {"queue_mark_withdraw", %{task: 1, reason: "test"}},
    {"queue_batch_make", %{}},
    {"queue_batch_edit", %{batch: 1}},
    {"queue_batch_open", %{batch: 1}},
    {"queue_batch_close", %{batch: 1}},
    {"queue_batch_delete", %{batch: 1, note: "test"}},
    {"queue_task_priority", %{task: 1, priority: "1"}},
    {"queue_batch_place", %{batch: 1, tasks: [1]}},
    {"queue_batch_unplace", %{tasks: [1]}},
    {"queue_backlog_move", %{task: 1, to: "top"}},
    {"queue_bulk", %{groups: [%{tasks: [1], priority: "1"}]}},
    {"queue_restore", %{task: 1}},
    {"queue_task_reset", %{task: 1}},
    {"queue_task_note", %{task: 1, note: "predates the pilot"}},
    # Triage's decisions (sunna/queue#6): answered, never run.
    {"queue_triage_accept", %{task: 1, batch: 1, labels: ["test"], note: "test"}},
    {"queue_triage_fold", %{task: 1, owing: "1.1", read: "test", note: "test"}},
    {"queue_triage_drop", %{task: 1, note: "test"}},
    # A succession is never started, answered or stopped from a trial (janus#3).
    {"succession_propose", %{note: "herons"}},
    {"succession_open", %{note: "yes"}},
    {"succession_decline", %{note: "no"}},
    {"succession_stop", %{note: "stop"}},
    {"succession_pool", %{operation: "add", model: "fake/model"}},
    {"succession_question", %{operation: "add", text: "herons?"}},
    {"succession_tag", %{operation: "set", slug: "herons", definition: "about herons"}},
    {"succession_c0", %{operation: "select", citation: "lily:bookmark/1"}},
    {"succession_packet", %{operation: "write", content: "herons"}},
    {"succession_panel", %{operation: "invite", name: "Scarlett"}},
    {"succession_screen", %{note: "go"}},
    {"succession_judge", %{operation: "judge", question: 1, answer: "A", category: "OBSERVED"}},
    {"succession_results", %{operation: "ready"}},
    {"succession_room", %{operation: "say", resident: "Lily", text: "herons"}},
    {"succession_evidence", %{operation: "ask", text: "why?"}},
    {"succession_nominate", %{model: "fake/model", note: "her"}},
    {"succession_nominee", %{operation: "join", note: "yes"}},
    {"succession_encounter", %{operation: "end"}},
    {"succession_consent", %{yes: true, note: "yes"}},
    {"succession_farewell", %{operation: "consent", note: "yes"}},
    {"succession_next", %{choice: "stop", note: "enough"}},
    {"queue_template_define", %{name: "t", from: "doc-to-pr"}},
    {"queue_task_edit", %{task: 1, layers: [[%{id: "1.1"}]], note: "tidy"}},
    {"queue_gate", %{task: 1, change: "drop", review: "1.2", note: "trivial"}},
    {"free_time_plan", %{text: "watch the herons"}},
    # A trial's rounds are its own (brain#99): the extension is answered, never run.
    {"rounds_extend", %{to: 12, note: "the herons run deep"}},
    # Presence (brain/bookmarks#3): a trial reads nothing from Substack and stages nothing.
    {"presence_read", %{pass: 1, item: "p-1"}},
    {"presence_stage", %{pass: 1, item: "p-1", kind: "like"}},
    {"platform_report", %{kind: "bug", body: "the herons tool froze"}},
    {"triage_move", %{number: 1, status: "resolved", note: "fixed"}},
    {"triage_convert", %{number: 1, disposition: "needs_investigation", note: "looking"}},
    {"oracle_ask", %{questions: [%{question: "the herons?"}]}},
    {"research_ask", %{question: "When do herons fish?"}},
    {"digest_ask", %{}},
    {"memory_feedback", %{used: [1]}},
    # The memory door (brain#177): a trial files nothing and lands nothing.
    {"memory_report",
     %{
       kind: "not_found",
       what: "the herons",
       looked_named: ["the shelf"],
       reason: "never_found",
       account: "Not there."
     }},
    {"memory_report_effect", %{number: 1, move: "withdraw"}},
    {"memory_report_found", %{number: 1, found: "bookmark/1"}},
    {"memory_report_answer", %{number: 1, accept: false, note: "no"}},
    {"state_set", %{key: "noticing", text: "Herons at dusk."}},
    {"state_clear", %{key: "noticing"}},
    {"dispute_settle", %{ref: "abc", outcome: "held", note: "seen often"}},
    {"figure_increment", %{key: "herons", note: "one more"}},
    {"bookmark_extend", %{number: 1, turns_back: 2}},
    {"bookmark_weigh", %{number: 1, importance: 3, status: "seen"}},
    {"external_add", %{url: "https://example.org/herons"}},
    {"external_fetch", %{number: 1}},
    {"plugin_propose", %{key: "honcho", change: "off", note: "a test"}},
    {"plugin_answer", %{number: 1, agree: true, note: "fine"}},
    {"plugin_off", %{key: "files", note: "stop"}},
    {"kind_define", %{kind: "field-notes", note: "for the herons"}},
    {"kind_gate", %{kind: "writing", approvable: false, note: "a test"}},
    {"kind_gate_answer", %{number: 1, agree: true, note: "fine"}},
    {"route_define",
     %{
       key: "marsh",
       prompt: "herons",
       profile: "research",
       kind: "scratch",
       note: "for the herons"
     }},
    {"route_ask", %{key: "marsh"}},
    {"theme_propose",
     %{ground: "#0a0a10", resident: "#d8b4fe", witness: "#7ee7f5", note: "for the herons"}},
    {"bookmark_decline", %{ref: "nope", note: "no"}},
    {"tag_propose", %{slug: "birds", note: "for the herons"}},
    {"tag_apply", %{slug: "birds", target_kind: "bookmark", target_id: "1"}},
    {"soul_edit", %{file: "SOUL.md", op: "add", text: "Watches herons."}},
    {"wash_resolve", %{ref: "nope", decision: "keep", note: "mine"}},
    {"soul_edit_accept", %{ref: "nope", note: "yes"}},
    {"soul_edit_decline", %{ref: "nope", note: "no"}},
    {"habit_cite", %{number: 1}},
    # Her revision (brain#188): answered as done, nothing revised.
    {"habit_revise", %{number: 1, name: "watches herons longer"}},
    {"commitment_keep", %{number: 1, note: "kept"}},
    {"commitment_release", %{number: 1, note: "released"}},
    {"seed_cite", %{number: 1}},
    {"soul_cite", %{number: 1}},
    {"seed_wilt", %{number: 1}},
    {"intention_close", %{number: 1, as: "dropped", note: "enough herons"}},
    {"seed_graduate", %{number: 1, to_kind: "position", to_id: "1", note: "grew"}},
    {"writing_discuss", %{slug: "weir"}},
    {"keepsake_register", %{name: "pocket-andrew.md"}},
    {"document_archive", %{path: "scratch/pad.md", why: "done with"}},
    {"keepsake_note", %{name: "pocket-andrew.md", why: "a gift"}},
    {"letter_send", %{to: "house", text: "a note"}},
    {"notify_witness", %{}},
    {"document_remove", %{path: "scratch/pad.md"}},
    {"correspondent_block", %{platform: "email", identity: "spam@example.com", note: "spam"}},
    {"correspondent_unblock", %{platform: "email", identity: "spam@example.com", note: "ok"}},
    {"free_time_set", %{times: ["23:00"]}},
    {"journal_done", %{number: 1}},
    {"contract_agree", %{version: 1, note: "agreed"}},
    {"contract_decline", %{version: 1, note: "no"}},
    {"contract_renew", %{version: 1, note: "again"}},
    {"contract_safe", %{key: "research", note: "not now"}},
    {"free_time_once", %{time: "23:55"}},
    {"revision_accept", %{number: 1, note: "yes"}},
    {"revision_decline", %{number: 1, note: "no"}},
    {"household_post", %{title: "Herons", content: "Seen at the weir."}},
    {"household_edit", %{path: "design/herons.md", content: "Seen twice."}},
    {"document_publish", %{path: "writing/herons.md", note: "for the house"}},
    {"household_mute", %{muted: true}},
    {"household_reply", %{thread: "threads/2026-10-26-herons", content: "And again."}},
    # Her taking a read back (seshat#127): answered, never run.
    {"book_unread", %{slug: "the-long-field", unit: "001"}},
    {"household_watch", %{thread: "threads/2026-10-26-herons", hours: 24}},
    {"household_sign", %{}},
    {"household_register", %{}},
    {"turn_end", %{again: true}},
    {"household_profile", %{profile: "on_turn", note: "the digest"}},
    {"household_skip", %{thread: "threads/2026-10-26-herons"}},
    {"household_opt_out", %{thread: "threads/2026-10-26-herons"}},
    {"household_opt_in", %{thread: "threads/2026-10-26-herons"}},
    {"household_promote", %{path: "writing/herons.md"}},
    {"household_unpromote", %{path: "writing/herons.md"}},
    {"domain_tag", %{domain: "business"}},
    # Her yes to her witness reading her work sessions, and her sharing
    # one (sunna/work#3): answered, nothing recorded.
    {"work_consent", %{citation: "x:writing/yes.md"}},
    {"work_session_share", %{session_key: "k-1", note: "for him"}}
  ]

  @other [
    {"noun_record", %{op: "create", kind: "place", text: "The weir", source: "bookmark/1"}},
    {"citation_revoke", %{source: 1, occurrence: 1, note: "Wrong target"}},
    {"citation_restore", %{source: 1, occurrence: 1}},
    {"surface_set_core", %{families: ["journal"]}},
    {"surface_set_kind", %{kind: "chat", families: ["letter"]}},
    {"surface_define", %{name: "reading", families: ["book"]}},
    {"surface_remove", %{name: "reading"}},
    {"surface_adopt", %{proposal: 1}},
    {"surface_decline", %{proposal: 2}},
    {"surface_co_use", %{on: true}},
    {"dispute_check", %{claim: "Herons are rare here.", stance: "They are not."}},
    {"bookmark_accept", %{ref: "nope", line: "x", summary: "y"}},
    {"document_adopt", %{path: "writing/stray.md"}},
    {"document_move", %{from: "wiki/lily/pocket-andrew.md", to: "pocket-andrew.md"}},
    # Her soul's annotation (agathos-daimon#55): answered as it would be.
    {"soul_annotate", %{number: 1, domains: [%{domain: "recovery"}], private: true}},
    {"disclosure_review", %{text: "A line of mine.", audience: "researcher"}},
    # Out of a sealed mail wake (kumbukumbu#98): answered as it would be.
    {"mail_forward", %{text: "The plan is Sunday."}},
    # Her answer to his proposal (seshat#103): answered as it would be.
    {"classification_answer", %{path: "design/note.md", accept: false}},
    # Her answer to the citation migration (seshat#150): answered as it
    # would be, nothing recorded.
    {"citation_migration_answer", %{consent: "no", note: "keep mine"}},
    # Her attaching a citation to a record (brain#180): answered as it
    # would be, nothing attached.
    {"citation_attach", %{kind: "bookmark", id: "1", citation: "x:writing/y", note: "ahead"}},
    # Her classification (seshat#102): answered as it would be, nothing kept.
    {"document_classify", %{path: "design/note.md", domain: "none"}},
    # Her recategorizing (kumbukumbu#110): answered as it would be.
    {"domain_recategorize", %{from: "business", to: "none"}},
    {"record_classify", %{kind: "letter", id: "1", domain: "none"}},
    # A redo (kumbukumbu/domains#16): answered as it would be, nothing queued.
    {"delivery_redo", %{audience: "workspace", to: "w-1", ask: "Finish it."}},
    # A change in place (brain#120): answered as it would be.
    {"document_edit", %{path: "design/nope.md", edits: [%{old: "a", new: "b"}]}},
    # Her prefix (agathos-daimon#50): answered as it would be, nothing retired.
    {"identity_file_retire", %{file: "GOALS.md", note: "migrated"}},
    # Her react on a house post (brain#190): answered, numbered, nothing kept.
    {"household_react", %{thread: "2026-10-26-herons", post: "trunk", glyph: "🌿"}},
    # A delegated session's fire (brain#223): answered as it would be, nothing opened.
    {"session_fire", %{outcome: "A note.", scope: ["scratch/a.md"], prompt: "Write it."}},
    # Her default expression (brain/bookmarks#2): answered, nothing set.
    {"memory_splat_default", %{clear: true}}
  ]

  defp calls(tools) do
    Enum.map(tools, fn
      {"queue_" <> operation, args} ->
        %{name: "queue", arguments: Map.put(args, :action, operation)}

      {"surface_" <> operation, args} ->
        %{name: "surface", arguments: Map.put(args, :action, operation)}

      {name, args} ->
        %{name: name, arguments: args}
    end)
  end

  test "every write answers as it does on success, records nothing, and the numbers are the ones the real call then mints",
       ctx do
    writes = @minting ++ @done ++ @other

    # Every write is here, and nothing else: a write added later joins.
    assert writes |> Enum.map(&elem(&1, 0)) |> Enum.sort() == Enum.sort(Tools.Runtime.writes())

    script(ctx.id, calls(writes))
    before = Seal.snapshot(ctx.id)
    before_spend = Nisaba.spend(ctx.id, :witness, :purpose, @since)

    assert {:ok, %Result{content: "I remember."}, _trace} =
             Oneiroi.Brain.trial(ctx.id, "m1", @prompt, ctx.actor)

    answered = Enum.zip(Enum.map(writes, &elem(&1, 0)), answers())

    # Nothing recorded: no event, no row, no file,
    # nothing on the session topic, no session opened or captured.
    Seal.assert_unchanged(before, ctx.id)
    refute_received {:oneiroi, "brain:session", _, _}
    assert [_main] = Kumbukumbu.sessions({:resident, ctx.id})
    assert [] = Kumbukumbu.search({:resident, ctx.id}, "Herons might be patient", 10)

    # Billed under regression alone: the chat rounds and the retrieval.
    after_spend = Nisaba.spend(ctx.id, :witness, :purpose, @since)
    assert spent(after_spend, "embeddings") == spent(before_spend, "embeddings")
    assert spent(after_spend, "chat") == spent(before_spend, "chat")
    assert spent(after_spend, "regression") > spent(before_spend, "regression")

    for {name, _args} <- @done, do: assert({^name, "Done."} = List.keyfind(answered, name, 0))
    day = Oneiroi.Sunna.today(ctx.id).day

    assert {_, "The judge did not answer in time; answer alone, then settle dispute " <> ref} =
             List.keyfind(answered, "dispute_check", 0)

    assert ref =~ ~r/^[A-Za-z0-9_-]{12}\.$/
    assert {_, "Accepted as #4."} = List.keyfind(answered, "bookmark_accept", 0)

    assert {"citation_revoke", "Citation revoked."} = List.keyfind(answered, "citation_revoke", 0)

    assert {"citation_restore", "Citation restored."} =
             List.keyfind(answered, "citation_restore", 0)

    assert {_, "Your no is recorded" <> _} =
             List.keyfind(answered, "citation_migration_answer", 0)

    assert {_, "Adopted writing/stray.md."} = List.keyfind(answered, "document_adopt", 0)

    assert {_, "Moved wiki/lily/pocket-andrew.md to pocket-andrew.md (root)."} =
             List.keyfind(answered, "document_move", 0)

    assert {_, "Classified design/note.md as the common room" <> _} =
             List.keyfind(answered, "document_classify", 0)

    assert {"journal_add", "Added note 1 to #{day}."} == List.keyfind(answered, "journal_add", 0)

    assert {_, noun_answer} = List.keyfind(answered, "noun_record", 0)

    assert [
             %{
               "op" => "create",
               "id" => noun,
               "noun" => noun,
               "text" => "The weir",
               "kind" => "place"
             },
             %{
               "op" => "first",
               "noun" => noun,
               "id" => "observation/" <> _,
               "source" => "bookmark/1"
             }
           ] = Jason.decode!(noun_answer)

    assert "noun/" <> _ = noun

    assert {"seed_plant", "Planted seed #1."} == List.keyfind(answered, "seed_plant", 0)

    assert {"household_react",
            "Reacted 🌿 on the trunk in threads/2026-10-26-herons, as react #1."} ==
             List.keyfind(answered, "household_react", 0)

    assert {"scene_write",
            "Wrote scene 1 of 2026-10-26 into scenes/2026-10-26.md. The day reads as not finished until a call carries final: true."} ==
             List.keyfind(answered, "scene_write", 0)

    # The same calls for real: each answers in the trial's words.
    script(ctx.id, calls(@minting))
    {:ok, _turn} = Oneiroi.Brain.turn(ctx.id, ctx.key, @prompt, ctx.actor)
    real = Enum.zip(Enum.map(@minting, &elem(&1, 0)), answers())

    assert real == Enum.take(answered, length(@minting))
    refute Enum.any?(real, fn {_name, answer} -> answer =~ Tools.not_done() end)
  end

  defp spent(rows, purpose) do
    case Enum.find(rows, &(&1.key == purpose)) do
      nil -> {0, 0}
      row -> {row.calls, row.cost_nanos}
    end
  end

  test "a trial bills every call, retrieval included, under regression to the run's actor, never the resident's view",
       ctx do
    script(ctx.id, [%{name: "library_search", arguments: %{q: "heron"}}])
    by_actor = Nisaba.spend(ctx.id, :witness, :actor, @since)
    resident_view = Nisaba.spend(ctx.id, :resident, :purpose, @since)
    {calls, _nanos} = spent(Nisaba.spend(ctx.id, :witness, :purpose, @since), "regression")

    assert {:ok, _, _} = Oneiroi.Brain.trial(ctx.id, "m1", @prompt, ctx.actor)

    # Two chat rounds, and three embeddings: the madeleine, the
    # character lane and the library search.
    {after_calls, _nanos} = spent(Nisaba.spend(ctx.id, :witness, :purpose, @since), "regression")
    assert after_calls == calls + 5

    witness = "witness:" <> ctx.witness.id

    for row <- Nisaba.spend(ctx.id, :witness, :actor, @since) do
      before = Enum.find(by_actor, %{calls: 0}, &(&1.key == row.key))
      if row.key != witness, do: assert(row.calls == before.calls, "#{row.key} was billed")
    end

    assert Nisaba.spend(ctx.id, :resident, :purpose, @since) == resident_view
  end

  test "the exports a trial reads through take its options: no mark, regression's bill", ctx do
    before = Seal.snapshot(ctx.id)
    slug_target = ctx.slug <> ":bookmark/1"

    assert [%{resolved: true}] = Oneiroi.Seshat.cited_by(ctx.id, slug_target, mark: false)

    assert {:ok, %{references: [%{resolved: true}]}} =
             Oneiroi.Seshat.review(ctx.id, "writing/weir.md", mark: false)

    assert {:ok, [_ | _], :exact} = Oneiroi.Seshat.search(ctx.id, "heron", ctx.actor, :regression)

    assert %{bookmark: %{number: 1}} =
             Kumbukumbu.madeleine(ctx.id, @prompt, ctx.actor, ctx.key,
               refresh: false,
               purpose: :regression
             )

    assert {:ok, %{vectors: [_]}} =
             Nisaba.embed(ctx.id, "fake/embed", ["heron"], ctx.actor, :regression)

    Seal.assert_unchanged(before, ctx.id)

    # And without them the reads mark and refresh as before.
    assert [%{resolved: true}] = Oneiroi.Seshat.cited_by(ctx.id, slug_target)

    assert_raise ExUnit.AssertionError, ~r/rows written: \["seshat_reference"\]/, fn ->
      Seal.assert_unchanged(before, ctx.id)
    end
  end

  test "every tool is classified once, read or write, and only a read runs in a trial" do
    names = Enum.map(Action.all(), & &1.key)
    reads = Tools.Runtime.reads()
    writes = Tools.Runtime.writes()

    unclassified = names -- (reads ++ writes)

    assert unclassified == [],
           "classify as read or write in Oneiroi.Brain.Tools: #{inspect(unclassified)}"

    assert MapSet.disjoint?(MapSet.new(reads), MapSet.new(writes))
    assert Enum.sort(reads ++ writes) == Enum.sort(names)

    # The whole-document read is offered and is a read, so a trial reads
    # the resident's own library rather than being told "Done.".
    assert "library_read" in names
    assert "library_read" in reads
  end
end
