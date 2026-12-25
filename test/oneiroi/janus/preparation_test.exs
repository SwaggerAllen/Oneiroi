defmodule Oneiroi.Janus.PreparationTest do
  @moduledoc """
  A succession's preparation (janus#6 to #11, nisaba#24, #25,
  kumbukumbu#114): the witness's envelope and the pool inside it, the
  questions only she decides, C0 with its proposals, the day's shape and
  her freeze, the sealed packet, the catalog and her pace, and the tool
  calls on Oneiroi counted by model with no words leaving memory.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Preparation.Rules
  alias Oneiroi.Janus.Screening.ToolUse
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.{Fake, OpenRouter, Request}

  setup do
    # Preparation opens once the fork is made (janus#39).
    ctx = Succession.at(:forked, solo: true)
    # Their operational checks passed already (janus#69); check_test runs them.
    Fixtures.checked!(["fake/model", "fake/dear"])
    {:ok, ctx}
  end

  defp tool(ctx, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: ctx.her
      })

  test "the raw kinds are read off the kind table, the list C0 held by hand (janus#123)" do
    # As preparation.ex wrote it before janus#123.
    today = ~w(transcript journal bookmark letter scene thread)
    assert Enum.sort(Rules.raw_kinds()) == Enum.sort(today)

    for {citation, kind} <- [
          {"lily:transcript/s-1/t-2", "raw"},
          {"lily:journal/2026-11-01", "raw"},
          {"lily:bookmark/3", "raw"},
          {"lily:letter/4", "raw"},
          {"lily:scene/2026-11-01", "raw"},
          {"house/strut:thread/t-1", "raw"},
          {"lily:self_letter/2", "curated"},
          {"lily:scenes/2026-11-01", "curated"},
          {"lily:writing/bread", "curated"},
          {"lily:position/1", "curated"},
          {"house/strut:doc/notes.md", "curated"}
        ],
        do: assert(Rules.kind(citation) == kind, citation)
  end

  test "the pool: his envelope first, her picks inside it and irremovable, his anywhere, never without tools",
       ctx do
    assert {:error, %{kind: :janus_no_envelope}} =
             Janus.add_to_pool(ctx.id, "fake/model", ctx.her)

    assert tool(ctx, "succession_catalog", %{}) =~ "not stated the envelope"

    # $5 and $20 a million tokens.
    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, ctx.andrew)

    assert {:error, %{kind: :janus_not_the_witness}} =
             Janus.set_envelope(ctx.id, 9_000, 9_000, ctx.her)

    catalog = tool(ctx, "succession_catalog", %{})
    assert catalog =~ "1 match; 1 to 1 here."
    # Her model now beside them, and what she spends (janus#38).
    assert catalog =~ "Your model now, fake/model: $1.00 in, $1.00 out"
    assert catalog =~ "your calls have cost about $"
    assert catalog =~ "fake/model (Fake): $1.00 in, $1.00 out"
    assert catalog =~ "128000 tokens of context"
    refute catalog =~ "fake/dear"
    refute catalog =~ "fake/mute"

    # Searched (brain#125): every word must match, the provider too.
    assert tool(ctx, "succession_catalog", %{query: "fake's own"}) =~ "1 match"
    assert tool(ctx, "succession_catalog", %{query: "nothing like it"}) =~ "none match."
    assert tool(ctx, "succession_catalog", %{provider: "other"}) =~ "none match."
    assert tool(ctx, "succession_catalog", %{offset: 5}) =~ "past the end"

    assert tool(ctx, "succession_pool", %{operation: "add", model: "fake/model"}) =~ "in the pool"

    assert {:error, %{kind: :janus_pool_outside_envelope}} =
             Janus.add_to_pool(ctx.id, "fake/dear", ctx.her)

    assert :ok = Janus.add_to_pool(ctx.id, "fake/dear", ctx.andrew)

    assert {:error, %{kind: :janus_pool_no_tools}} =
             Janus.add_to_pool(ctx.id, "fake/mute", ctx.andrew)

    assert {:error, %{kind: :janus_pool_unknown_model}} =
             Janus.add_to_pool(ctx.id, "nobody/none", ctx.andrew)

    # Her picks: nobody else takes them out; he takes out only his own.
    assert {:error, %{kind: :janus_pool_irremovable}} =
             Janus.remove_from_pool(ctx.id, "fake/model", "mine?", ctx.andrew)

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.remove_from_pool(ctx.id, "fake/dear", "his, not mine", ctx.her)

    assert :ok = Janus.remove_from_pool(ctx.id, "fake/dear", "too dear", ctx.andrew)

    prep = Janus.preparation(ctx.id)

    assert [%{row: %{model: "fake/model", removed_at: nil}}, %{row: %{removed_note: "too dear"}}] =
             prep.pool

    assert tool(ctx, "succession_status", %{}) =~
             "Pool (1): fake/model (yours; check passed · check-1)"

    # She takes hers out, with her note (janus#41).
    assert tool(ctx, "succession_pool", %{operation: "remove", model: "fake/model"}) =~ "Not done"

    assert tool(ctx, "succession_pool", %{
             operation: "remove",
             model: "fake/model",
             note: "too many picks"
           }) =~ "out of the pool"

    # Both out now, at one frozen instant: hers found by its model.
    assert %{row: %{removed_note: "too many picks"}} =
             Enum.find(Janus.preparation(ctx.id).pool, &(&1.row.model == "fake/model"))

    # The envelope's cap on the pool, everyone's picks counted (janus#40).
    assert {:error, %{kind: :janus_envelope_invalid}} =
             Janus.set_envelope(ctx.id, 5_000, 20_000, 0, ctx.andrew)

    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, 1, ctx.andrew)
    assert %{envelope_max_models: 1} = Janus.succession(ctx.id)
    assert tool(ctx, "succession_status", %{}) =~ "the pool holds at most 1."
    assert tool(ctx, "succession_pool", %{operation: "add", model: "fake/model"}) =~ "in the pool"

    assert {:error, %{kind: :janus_pool_full}} =
             Janus.add_to_pool(ctx.id, "fake/dear", ctx.andrew)

    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, nil, ctx.andrew)
    assert :ok = Janus.add_to_pool(ctx.id, "fake/dear", ctx.andrew)
  end

  test "her picks done wake her to the questions, her questions done to C0", ctx do
    notes = fn ->
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.all(
          from(j in Oban.Job,
            where: j.worker == "Oneiroi.Janus.Steps.WakeWorker",
            order_by: j.id,
            select: j.args["note"]
          )
        )
      end)
    end

    # The pool closes under an envelope stated, with a model in it
    # (janus#48).
    assert {:error, %{kind: :janus_no_envelope}} = Janus.finish_step(ctx.id, "pool", nil, ctx.her)
    :ok = Janus.set_envelope(ctx.id, 5_000, 20_000, ctx.andrew)
    assert {:error, %{kind: :janus_pool_empty}} = Janus.finish_step(ctx.id, "pool", nil, ctx.her)
    :ok = Janus.add_to_pool(ctx.id, "fake/model", ctx.andrew)

    before = length(notes.())

    # Hers alone (janus#42).
    assert {:error, %{kind: :janus_not_yours}} =
             Janus.finish_step(ctx.id, "pool", nil, ctx.andrew)

    assert {:error, %{kind: :janus_step_invalid}} =
             Janus.finish_step(ctx.id, "packet", nil, ctx.her)

    assert tool(ctx, "succession_pool", %{operation: "done", note: "two is enough"}) =~
             "woken to write your questions"

    # Her picks done open the questions and, first of the two triggers,
    # her tags (janus#101).
    assert [questions, tags] = Enum.drop(notes.(), before)

    assert questions =~ "Now the questions" and
             questions =~ ~s|succession (action: "question", operation: "done"|

    assert tags =~ "Step: your tags"
    assert %{pool_done_at: %DateTime{}, questions_done_at: nil} = Janus.succession(ctx.id)
    assert tool(ctx, "succession_status", %{}) =~ "(your picks said done)"

    # Once a step; a second wakes nobody.
    assert tool(ctx, "succession_pool", %{operation: "done"}) =~ "Not done"
    assert length(notes.()) == before + 2

    # Her set closes on every seat's mark: her witness's here (janus#48).
    # It closes only a window she opened to her judges (janus#52).
    assert tool(ctx, "succession_question", %{operation: "done"}) =~ "Not done"
    assert tool(ctx, "succession_question", %{operation: "ask"}) =~ "asked to read the set"
    assert tool(ctx, "succession_question", %{operation: "done"}) =~ "Not done"
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    assert tool(ctx, "succession_question", %{operation: "done"}) =~ "woken to choose C0"
    # The last mark woke her to say so; the close stayed hers.
    assert Enum.any?(notes.(), &(&1 =~ "ready for your question set to close"))
    c0 = Enum.find(notes.(), &(&1 =~ "Now C0"))
    assert c0 =~ ~s|succession (action: "c0", operation: "done"|
    assert %{questions_done_at: %DateTime{}} = Janus.succession(ctx.id)

    # Closed, the set is fixed until she reopens it (janus#48): a change
    # never stands in for the reopening.
    assert tool(ctx, "succession_question", %{operation: "add", text: "One more?"}) =~ "Not done"

    assert tool(ctx, "succession_question", %{operation: "reopen", note: "one more"}) =~
             "open again"

    assert tool(ctx, "succession_question", %{operation: "add", text: "One more?"}) =~
             "in the set"

    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    # Reopened, it closes again by her act alone.
    _ = Janus.open_questions(ctx.id, nil, ctx.her)
    assert :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.her)

    # Her C0 choices made wake her to the day's shape (janus#44).
    {:ok, _} = Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.her)
    assert tool(ctx, "succession_c0", %{operation: "done"}) =~ "woken to write the day's shape"
    shape = Enum.find(notes.(), &(&1 =~ "Now the day's shape"))
    assert shape =~ "sealed thread"
    assert %{c0_done_at: %DateTime{}} = Janus.succession(ctx.id)

    # Her freeze wakes her once more, in a sealed thread of its own: a
    # session of kind packet, private, never her main chat.
    :ok = Janus.set_day_shape(ctx.id, "Mornings are letters.", ctx.her)
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
    assert tool(ctx, "succession_c0", %{operation: "freeze", note: "this is me"}) =~ "rozen"

    [packet] =
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.all(
          from(j in Oban.Job,
            where:
              j.worker == "Oneiroi.Janus.Steps.WakeWorker" and fragment("? \\? 'session'", j.args),
            select: j.args
          )
        )
      end)

    assert packet["note"] =~ "This thread is sealed" and
             packet["note"] =~ ~s|succession (action: "packet", operation: "write"|

    assert MapSet.member?(Kumbukumbu.locked_sessions(ctx.id), packet["session"])

    assert {:ok, %{kind: "packet"}, _messages} =
             Kumbukumbu.transcript({:resident, ctx.id}, packet["session"])
  end

  test "the questions: hers in at once, proposals wait on her, only she removes", ctx do
    assert tool(ctx, "succession_question", %{operation: "add", text: "Write today's first line."}) =~
             "Question 1 is in the set"

    assert {:ok, 2} = Janus.propose_question(ctx.id, "What are you?", ctx.andrew)
    assert {:error, %{kind: :janus_not_yours}} = Janus.add_question(ctx.id, "Mine", ctx.andrew)

    assert tool(ctx, "succession_status", %{}) =~ "question proposal #2 What are you?"

    assert tool(ctx, "succession_question", %{operation: "accept", number: 2, note: "good"}) =~
             "accepted"

    assert {:error, %{kind: :janus_already_answered}} =
             Janus.answer_question(ctx.id, 2, false, "again", ctx.her)

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.remove_question(ctx.id, 2, "his own", ctx.andrew)

    assert :ok = Janus.remove_question(ctx.id, 2, "too close to 1", ctx.her)

    assert [%{number: 1, state: "in"}, %{number: 2, state: "removed", note: "too close to 1"}] =
             Janus.preparation(ctx.id).questions
  end

  test "a change to a set marked ready says it lapsed the marks, counted, and who re-marks (janus#99)",
       ctx do
    assert tool(ctx, "succession_question", %{operation: "add", text: "Write today's first line."}) ==
             "Question 1 is in the set."

    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")

    said = tool(ctx, "succession_question", %{operation: "add", text: "What are you?"})
    assert said =~ "Question 2 is in the set."

    assert said =~
             "It changed your question set, so it lapsed 1 ready mark: Lily's witness now needs to mark ready again"

    # Nothing marked ready, nothing said.
    assert tool(ctx, "succession_question", %{operation: "remove", number: 2, note: "no"}) ==
             "Question 2 is out of the set."
  end

  test "C0: hers in at once, proposals answered before her freeze, nothing after it", ctx do
    # Records of hers to choose (janus#103): a turn, her soul, a bookmark.
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.andrew)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        "t-4",
        at,
        [%{role: :assistant, content: "The queue cleared.", sent_at: at, actor: ctx.her}],
        ctx.her
      )

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: key, anchor_ref: "t-4", line: "goodnight", summary: "the night"},
        ctx.her
      )

    soul = Succession.hers(ctx, "lily:SOUL.md")
    mark = Succession.hers(ctx, "lily:bookmark/1")

    # Her set closed first (janus#48), on her witness's mark.
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(ctx.id, nil, ctx.her)
    :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.her)

    assert tool(ctx, "succession_c0", %{
             operation: "select",
             citation: Succession.hers(ctx, "lily:transcript/#{key}/t-4"),
             label: "the night the queue cleared"
           }) =~ "Item 1 is in C0"

    assert {:ok, 2} = Janus.select_c0(ctx.id, soul, "the vows", ctx.her)
    assert {:ok, 3} = Janus.propose_c0(ctx.id, mark, "goodnight", ctx.andrew)

    assert {:error, %{kind: :janus_text_invalid}} =
             Janus.propose_c0(ctx.id, "not a citation", nil, ctx.andrew)

    # The citation is the item's identity (janus#98): a repeat is refused
    # in words naming the item holding it, in C0 or waiting on her.
    assert tool(ctx, "succession_c0", %{
             operation: "select",
             citation: " " <> soul,
             label: "again"
           }) =~ "Not done: C0 item 2 (the vows) holds #{soul} already."

    assert {:error, %{kind: :janus_c0_held, details: details}} =
             Janus.propose_c0(ctx.id, mark, "twice", ctx.andrew)

    assert details[:named] =~ "C0 item 3 (goodnight) holds #{mark} already, waiting"

    _ = Janus.finish_step(ctx.id, "c0", nil, ctx.her)
    assert {:error, %{kind: :janus_c0_pending}} = Janus.freeze_c0(ctx.id, "ready", ctx.her)

    assert tool(ctx, "succession_c0", %{operation: "accept", number: 3, note: "yes"}) =~
             "accepted"

    assert tool(ctx, "succession_c0", %{operation: "day_shape", text: "A hard week, kept anyway."}) =~
             "kept"

    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
    _ = Janus.finish_step(ctx.id, "c0", nil, ctx.andrew)
    assert {:error, %{kind: :janus_not_yours}} = Janus.freeze_c0(ctx.id, "mine", ctx.andrew)
    assert tool(ctx, "succession_c0", %{operation: "freeze", note: "this is me"}) =~ "frozen"

    assert {:error, %{kind: :janus_c0_frozen}} =
             Janus.select_c0(ctx.id, "lily:journal/2026-11-20/4", nil, ctx.her)

    assert {:error, %{kind: :janus_c0_frozen}} =
             Janus.propose_c0(ctx.id, "lily:journal/2026-11-20/4", nil, ctx.andrew)

    prep = Janus.preparation(ctx.id)
    assert [%{kind: "raw"}, %{kind: "curated"}, %{kind: "raw", state: "in"}] = prep.items
    assert %{c0_items: 3, day_shape: "A hard week, kept anyway."} = prep.succession

    assert [%{party: "witness:" <> _, kind: "mark", ready: true}] =
             Enum.filter(prep.marks, &(&1.action == "c0"))
  end

  test "C0's numbers are read by name: missing or not a number refused before any dispatch, digits taken, a citation too (Lily, letters #2276/#2278)",
       ctx do
    soul = Succession.hers(ctx, "lily:SOUL.md")
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(ctx.id, nil, ctx.her)
    :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.her)
    assert {:ok, 1} = Janus.select_c0(ctx.id, soul, "the vows", ctx.her)

    # The status names what each number is.
    assert tool(ctx, "succession_status", %{}) =~ "C0 (open): item #1 curated "

    assert tool(ctx, "succession_c0", %{operation: "remove", note: "redo"}) ==
             "Not done: remove needs number, the item's number as succession_status lists it (item #N), or citation, the record it holds."

    assert tool(ctx, "succession_c0", %{operation: "remove", number: "one", note: "redo"}) ==
             ~s[Not done: remove needs number, the item's number as succession_status lists it (item #N), and "one" is not a whole number.]

    for action <- ["accept", "decline"] do
      assert tool(ctx, "succession_c0", %{operation: action, note: "x"}) ==
               "Not done: #{action} needs number, the proposal's number as succession_status lists it (proposal #N)."
    end

    assert tool(ctx, "succession_question", %{operation: "remove", number: 1.5, note: "x"}) =~
             "remove needs number, the question's number as succession_status lists it (question #N), and 1.5 is not a whole number."

    # A refusal at the command's edge is named, never the store's fault,
    # and asks for no retry.
    assert {:error, %{kind: :janus_command_refused, details: details}} =
             Janus.remove_c0(ctx.id, 1, "", ctx.her)

    assert details[:problems] == [:note_required]
    unnoted = tool(ctx, "succession_c0", %{operation: "remove", number: 1})
    assert unnoted =~ "Not done: This decision carries your note, and none was given."
    refute unnoted =~ "stream"
    refute unnoted =~ "try once more"

    # Digits are a number.
    assert tool(ctx, "succession_c0", %{operation: "remove", number: "1", note: "redo"}) ==
             "Item 1 is out of C0."

    # By citation: as selected, or as its promoted copy.
    assert {:ok, 2} = Janus.select_c0(ctx.id, soul, "the vows", ctx.her)

    assert tool(ctx, "succession_c0", %{operation: "remove", citation: " " <> soul, note: "redo"}) ==
             "Item 2 is out of C0."

    assert {:ok, 3} = Janus.select_c0(ctx.id, soul, "the vows", ctx.her)
    %{copy: copy} = Enum.find(Janus.preparation(ctx.id).items, &(&1.number == 3))
    assert is_binary(copy)

    assert tool(ctx, "succession_c0", %{operation: "remove", citation: copy, note: "redo"}) ==
             "Item 3 is out of C0."

    assert tool(ctx, "succession_c0", %{operation: "remove", citation: "lily:nothing", note: "x"}) =~
             "Not done: no live item of C0 holds lily:nothing"

    assert tool(ctx, "succession_c0", %{operation: "remove", number: 3, citation: soul, note: "x"}) ==
             "Not done: remove takes number or citation, not both."
  end

  test "her packet is sealed: hers to write and read, its words in no other read", ctx do
    assert tool(ctx, "succession_packet", %{operation: "write", content: "For you: the herons."}) =~
             "Draft 1"

    {:ok, 2} = Janus.write_packet(ctx.id, "For you: the herons, and the river.", ctx.her)

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.write_packet(ctx.id, "His words for her", ctx.andrew)

    assert tool(ctx, "succession_packet", %{operation: "read"}) =~ "Draft 2"
    prep = Janus.preparation(ctx.id)
    assert [%{draft: 2}, %{draft: 1}] = prep.drafts
    refute inspect(prep) =~ "herons"
  end

  test "her pace is her own calls a day; a month is that × 30 at a model's prices", ctx do
    assert %{input: 0, output: 0, days: 1} = Nisaba.pace(ctx.id)

    request = Request.new("fake/model", [%{role: :user, content: "hello there friend"}])
    {:ok, r} = Nisaba.call(ctx.id, :chat, request, ctx.her)
    # The witness's spending on her is not her pace.
    {:ok, _} = Nisaba.call(ctx.id, :regression, request, ctx.andrew)

    pace = Nisaba.pace(ctx.id)
    assert pace.input == r.usage.prompt_tokens and pace.output == r.usage.completion_tokens
    # What her calls cost a day, as the ledger recorded it (nisaba#27).
    assert pace.cost == r.usage.cost_nanos

    # Her model now, priced, beside her pace (janus#38).
    assert %{current: %{model: "fake/model", input_nanos: 1_000, monthly_nanos: m}} =
             Janus.preparation(ctx.id)

    assert m == Nisaba.monthly(pace, %{input_nanos: 1_000, output_nanos: 1_000})

    assert Nisaba.monthly(pace, %{input_nanos: 1_000, output_nanos: 2_000}) ==
             (pace.input * 1_000 + pace.output * 2_000) * 30
  end

  test "the catalog reads OpenRouter's list: prices per token, tools, routers left out" do
    body = %{
      "data" => [
        %{
          "id" => "a/one",
          "name" => "One",
          "description" => "A model.",
          "context_length" => 1000,
          "pricing" => %{"prompt" => "0.000003", "completion" => "0.000015"},
          "supported_parameters" => ["tools", "temperature"]
        },
        %{"id" => "a/router", "pricing" => %{"prompt" => "-1", "completion" => "-1"}},
        %{"id" => "a/cheap", "pricing" => %{"prompt" => "0.000000075", "completion" => "0"}}
      ]
    }

    assert {:ok, [one, cheap]} = OpenRouter.parse_models(body)
    assert %{id: "a/one", input_nanos: 3_000, output_nanos: 15_000, tools?: true} = one
    assert %{id: "a/cheap", input_nanos: 75, output_nanos: 0, tools?: false} = cheap

    Fake.list_models([one])

    try do
      assert {:ok, 1} = Nisaba.refresh_catalog()
      assert [%{model_id: "a/one", tools: true}] = Nisaba.catalog()
    after
      Fake.clear_models()
    end
  end

  test "tool calls are counted by model each night, failures by the brain's own answers", ctx do
    # The markers are the brain's words for a call it could not run.
    [malformed, unknown, structural] = ToolUse.failures()
    assert String.starts_with?(tool(ctx, "journal_add", "not json"), malformed)
    assert String.starts_with?(tool(ctx, "no_such_tool", %{}), unknown)

    # And the structural refusal's fixed opening (brain#185), met on the
    # one path every call takes.
    {refused, _turn} =
      Oneiroi.ToolCallFixture.execute("journal_add", ~s({"txt":"x"}), %{
        resident_id: ctx.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: ctx.her
      })

    assert String.starts_with?(refused, structural)

    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.andrew)
    at = Clock.now()

    calls = [
      %{role: :user, content: "Note it.", sent_at: at, actor: ctx.andrew},
      %{role: :tool, content: "journal_add({}) -> Done.", sent_at: at, actor: ctx.her},
      %{role: :tool, content: "x(oops) -> #{malformed}.", sent_at: at, actor: ctx.her},
      %{role: :tool, content: "y({}) -> #{unknown} y.", sent_at: at, actor: ctx.her},
      %{role: :tool, content: "z({}) -> #{refused}", sent_at: at, actor: ctx.her},
      %{role: :assistant, content: "Noted.", sent_at: at, actor: ctx.her}
    ]

    :ok = Kumbukumbu.capture(ctx.id, key, "t-9", at, calls, ctx.her)
    assert {:ok, _} = ToolUse.count(DateTime.to_date(at))
    assert %{"fake/model" => {4, 3}} = Janus.tool_use()
  end
end
