defmodule Oneiroi.Kumbukumbu.SealedFailureTest do
  @moduledoc """
  A sealed turn that fails stays sealed (kumbukumbu#258; task #250's
  acceptance examples 12 and 18): a letter between residents wakes her
  chat sealed, and the turn fails, with its calls kept, with none run,
  on a crash or with its records missing. A failed wake has no message
  to carry the seal, so its failure carries it, and her witness is told
  the turn is sealed with no calls, count or words; she opens it whole.
  An unsealed failed wake still opens to him.
  """
  use OneiroiWeb.ConnCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.ForwardWorker
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations.Projectors.Conversations, as: Projector
  alias Oneiroi.Kumbukumbu.ConversationStore.CaptureFailure
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Wakes.Routes

  import Ecto.Query, only: [from: 2]

  @sealed %{state: :sealed, message: "This turn is sealed."}

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = resident!(witness, "Lily")
    iris = resident!(witness, "Iris")
    configure(%{{:brain, :tool_rounds} => 3})

    on_exit(fn ->
      Fake.clear(for: iris.id)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, witness: witness, andrew: andrew, lily: lily, iris: iris}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp his(ctx), do: {:account, ctx.witness.id}
  defp her(ctx), do: {:resident, ctx.iris.id}

  # Lily writes to Iris (sealed unless open); Iris's chat is woken by it
  # and answers by the script, one answer a request, across processes.
  defp wake_iris(ctx, script, opts \\ []) do
    Tools.run(
      "letter_send",
      Jason.encode!(%{
        to: "Iris",
        text: "The sealed question.",
        open: Keyword.get(opts, :open, false)
      }),
      %{
        resident_id: ctx.lily.id,
        session_key: ctx.lily.chat,
        turn_ref: "t-lily",
        resident: ctx.lily.actor
      }
    )

    {:ok, answers} = Agent.start_link(fn -> script end)

    Fake.script(fn _request -> answer(answers) end, for: ctx.iris.id)

    Routes.wake_for_letters(ctx.iris.id, Clock.now(), nil, Actor.new(:job, "t"))

    [%{turn_ref: ref}] =
      eventually(fn -> Kumbukumbu.failures(her(ctx)) end, &(length(&1) == 1))

    ref
  end

  defp answer(answers) do
    case Agent.get_and_update(answers, fn
           [a | rest] -> {a, rest}
           [] -> {{:ok, "Nothing more."}, []}
         end) do
      {:raise, why} -> raise why
      answer -> answer
    end
  end

  @read_letter {:calls, [%{name: "letter", arguments: ~s({"action":"inbox"})}]}
  @fails {:error, {:transport, :closed}}

  defp sealed_to_him!(ctx, ref) do
    assert {:ok, list} = Brain.tool_calls(his(ctx), ctx.iris.id, ref)
    assert list == @sealed
    assert {:ok, call} = Brain.tool_call(his(ctx), ctx.iris.id, ref, 1)
    assert call == @sealed
  end

  test "a sealed letter wake that reads the letter, then fails: sealed to him, whole to her, dismissed or not",
       ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])

    # No message of the failed wake carries the seal: its failure does.
    {:ok, _s, hers} = Kumbukumbu.transcript(her(ctx), ctx.iris.chat)
    refute Enum.any?(hers, &(&1.turn_ref == ref))

    sealed_to_him!(ctx, ref)

    assert {:ok, %{state: :open, record: :kept, calls: [%{tool: "letter"}]}} =
             Brain.tool_calls(her(ctx), ctx.iris.id, ref)

    assert {:ok, mine} = Brain.tool_call(her(ctx), ctx.iris.id, ref, 1)
    assert mine.result.text =~ "The sealed question."

    # A later failure of the same turn recorded without the seal (the
    # feedback settlement's) keeps it.
    :ok =
      Kumbukumbu.fail_capture(ctx.iris.id, ctx.iris.chat, ref, "later", ctx.iris.actor)

    sealed_to_him!(ctx, ref)

    # Dismissed, it stays sealed.
    :ok =
      Kumbukumbu.resolve_failure(
        ctx.iris.id,
        ctx.iris.chat,
        ref,
        "marked_lost",
        "lost",
        ctx.andrew
      )

    assert [] = Kumbukumbu.failures(her(ctx))
    sealed_to_him!(ctx, ref)
    assert {:ok, %{state: :open}} = Brain.tool_calls(her(ctx), ctx.iris.id, ref)
  end

  test "a sealed wake that fails before any call says sealed to him, not that no calls ran",
       ctx do
    ref = wake_iris(ctx, [@fails])
    sealed_to_him!(ctx, ref)
    assert {:ok, %{state: :open, calls: []}} = Brain.tool_calls(her(ctx), ctx.iris.id, ref)
  end

  test "a sealed wake that crashes says sealed to him", ctx do
    ref = wake_iris(ctx, [{:raise, "the provider's client fell over"}])
    assert [%{reason: reason}] = Kumbukumbu.failures(her(ctx))
    assert reason =~ "fault"
    sealed_to_him!(ctx, ref)
  end

  test "a failed sealed wake whose records could not be kept says sealed to him, not missing",
       ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])

    # The records lost and the turn marked as having none kept, as a
    # record that could not be kept leaves it.
    Oneiroi.Scope.resident(ctx.iris.id, fn ->
      Oneiroi.Repo.delete_all(
        from(c in Kumbukumbu.ConversationStore.ToolCall,
          where: c.resident_id == ^ctx.iris.id and c.turn_ref == ^ref
        )
      )
    end)

    :ok = Kumbukumbu.tool_calls_missing(ctx.iris.id, ctx.iris.chat, ref)

    assert {:ok, %{state: :open, record: :missing}} =
             Brain.tool_calls(her(ctx), ctx.iris.id, ref)

    sealed_to_him!(ctx, ref)
  end

  # The sealed letter's number, in a resident's letters.
  defp letter_number(r) do
    r.id
    |> Kumbukumbu.letters()
    |> Enum.find(&(&1.text =~ "The sealed question."))
    |> Map.fetch!(:number)
  end

  defp party(r), do: "resident:" <> r.id
  defp seal(rs), do: rs |> Enum.map(&party/1) |> Enum.sort()

  defp fail!(ctx, ref, reason, sealed),
    do:
      :ok =
        Kumbukumbu.fail_capture(ctx.iris.id, ctx.iris.chat, ref, reason, ctx.iris.actor,
          sealed: sealed
        )

  defp open?(ctx, ref), do: Enum.any?(Kumbukumbu.failures(her(ctx)), &(&1.turn_ref == ref))

  defp row(ctx, ref) do
    Oneiroi.Scope.resident(ctx.iris.id, fn ->
      Oneiroi.Repo.get_by(CaptureFailure, resident_id: ctx.iris.id, turn_ref: ref)
    end)
  end

  # A failure marked sealed whose parties are not on its row: one
  # recorded before they were kept, made here by clearing the column.
  defp clear_parties!(ctx, ref) do
    {1, _} =
      Oneiroi.Scope.resident(ctx.iris.id, fn ->
        Oneiroi.Repo.update_all(
          from(f in CaptureFailure,
            where: f.resident_id == ^ctx.iris.id and f.turn_ref == ^ref
          ),
          set: [sealed_parties: nil]
        )
      end)

    assert %{sealed: true, sealed_parties: nil} = row(ctx, ref)
  end

  defp stream(ctx), do: "conversation-#{ctx.iris.id}-#{ctx.iris.chat}"

  defp events(ctx) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream(ctx), 0, 10_000)
    Enum.map(events, & &1.data)
  end

  defp captured_refs(ctx),
    do: for(%Events.TurnCaptured{turn_ref: ref} <- events(ctx), do: ref)

  # The seal a turn was captured with, read off its event, sorted.
  defp captured_seal(ctx, ref) do
    case Enum.find(events(ctx), &match?(%Events.TurnCaptured{turn_ref: ^ref}, &1)) do
      %{sealed: [_ | _] = parties} -> Enum.sort(parties)
      %{} -> nil
    end
  end

  # The witness presses "Wake her now" through the route.
  defp press!(ctx, ref) do
    assert %{"started" => "Wake her now"} =
             login(ctx.witness)
             |> post("/v1/residents/#{ctx.iris.id}/capture-failures/#{ref}/retry")
             |> json_response(202)
  end

  # Pressed, and the turns it ran, once that many have landed.
  defp retry!(ctx, ref, n \\ 1) do
    before = captured_refs(ctx)
    press!(ctx, ref)
    eventually(fn -> captured_refs(ctx) -- before end, &(length(&1) >= n))
  end

  # The rerun's note, as her transcript holds it.
  defp note_of(ctx, ref) do
    {:ok, _s, hers} = Kumbukumbu.transcript(her(ctx), ctx.iris.chat)
    Enum.find_value(hers, &(&1.turn_ref == ref and &1.role == "system" and &1.content))
  end

  # Each rerun answers with what its own note names as the failure.
  defp echo!(ctx) do
    Fake.script(
      fn %{messages: messages} ->
        note =
          messages
          |> Enum.reverse()
          |> Enum.find_value(fn m ->
            content = m[:content]
            is_binary(content) and content =~ "the failure: " and content
          end)

        [_, why] = Regex.run(~r/the failure: ([^)]*)\)/, note || "the failure: none)")
        {:ok, "Answered #{why}."}
      end,
      for: ctx.iris.id
    )
  end

  defp scripted!(ctx, script) do
    {:ok, answers} = Agent.start_link(fn -> script end)
    Fake.script(fn _request -> answer(answers) end, for: ctx.iris.id)
  end

  defp read_by_number(n), do: {:calls, [call("letter", %{action: "list", number: n})]}
  defp call(name, args), do: %{name: name, arguments: Jason.encode!(args)}

  @answer "My sealed answer, from the rerun."

  # What he reads of a sealed rerun, and what she reads.
  defp sealed_rerun!(ctx, rerun, words) do
    {:ok, _s, his} = Kumbukumbu.transcript(his(ctx), ctx.iris.chat)
    theirs = Enum.filter(his, &(&1.turn_ref == rerun))
    assert theirs != []
    assert Enum.all?(theirs, &(&1.content == Kumbukumbu.sealed_words()))
    seen = Jason.encode!(Enum.map(his, & &1.content))
    for w <- words, do: refute(seen =~ w)

    for w <- words, do: assert(Kumbukumbu.search(his(ctx), w, 10) == [])

    sealed_to_him!(ctx, rerun)

    {:ok, _s, hers} = Kumbukumbu.transcript(her(ctx), ctx.iris.chat)
    mine = Jason.encode!(for m <- hers, m.turn_ref == rerun, do: m.content)
    assert {:ok, %{state: :open}} = Brain.tool_calls(her(ctx), ctx.iris.id, rerun)
    mine
  end

  # Task 260's test 1: a sealed letter wakes her, the turn reads it and
  # fails, the witness retries it through the route, and in the rerun she
  # opens the letter by its number and answers. The rerun is sealed as
  # the first turn was (kumbukumbu/letters#3).
  test "a retried sealed wake keeps its seal: he reads that it ran, she reads it whole", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])
    scripted!(ctx, [read_by_number(letter_number(ctx.iris)), {:ok, @answer}])

    [rerun] = retry!(ctx, ref)
    assert rerun != ref
    assert captured_seal(ctx, rerun) == seal([ctx.lily, ctx.iris])

    mine = sealed_rerun!(ctx, rerun, ["The sealed question.", "sealed answer", "sealed question"])
    assert mine =~ @answer

    assert {:ok, %{state: :open, calls: [%{tool: "letter"}]}} =
             Brain.tool_calls(her(ctx), ctx.iris.id, rerun)

    assert {:ok, call} = Brain.tool_call(her(ctx), ctx.iris.id, rerun, 1)
    assert call.result.text =~ "The sealed question."
    assert [_ | _] = Kumbukumbu.search(her(ctx), "sealed answer", 10)
  end

  test "a retried sealed wake that crashed keeps its seal", ctx do
    ref = wake_iris(ctx, [@read_letter, {:raise, "the provider's client fell over"}])
    assert %{sealed_parties: parties} = row(ctx, ref)
    assert parties == seal([ctx.lily, ctx.iris])
    scripted!(ctx, [read_by_number(letter_number(ctx.iris)), {:ok, @answer}])

    [rerun] = retry!(ctx, ref)
    assert captured_seal(ctx, rerun) == seal([ctx.lily, ctx.iris])
    assert sealed_rerun!(ctx, rerun, ["The sealed question.", "sealed answer"]) =~ @answer
  end

  test "the rerun's seal is the letter's parties: a forward out of it reaches Lily", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])
    forward = "Lily asks for Sunday's plan; nothing else owed."

    scripted!(ctx, [
      {:calls, [call("letter", %{action: "forward", text: forward})]},
      {:ok, "Done."}
    ])

    [rerun] = retry!(ctx, ref)

    receipt = ctx.lily.id |> Kumbukumbu.letters() |> Enum.find(&(&1.text =~ "I forwarded from"))
    assert receipt.sealed and receipt.quiet
    assert receipt.text =~ forward
    assert [_] = all_enqueued(worker: ForwardWorker)

    # He reads the forward line of the rerun, and nothing else of it.
    {:ok, _s, his} = Kumbukumbu.transcript(his(ctx), ctx.iris.chat)
    lines = Enum.filter(his, &(&1.turn_ref == rerun))
    assert Enum.any?(lines, &(&1.role == "tool" and &1.content =~ forward))

    assert Enum.all?(
             lines,
             &(&1.content == Kumbukumbu.sealed_words() or &1.content =~ forward)
           )
  end

  test "a rerun that fails too is sealed the same, and so is its retry", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])
    scripted!(ctx, [read_by_number(letter_number(ctx.iris)), @fails])
    press!(ctx, ref)

    [%{turn_ref: again}] =
      eventually(
        fn -> Kumbukumbu.failures(her(ctx)) end,
        &match?([%{turn_ref: r}] when r != ref, &1)
      )

    assert %{sealed: true, sealed_parties: parties} = row(ctx, again)
    assert parties == seal([ctx.lily, ctx.iris])
    sealed_to_him!(ctx, again)

    scripted!(ctx, [{:ok, @answer}])
    [rerun] = retry!(ctx, again)
    assert captured_seal(ctx, rerun) == seal([ctx.lily, ctx.iris])
    sealed_rerun!(ctx, rerun, ["sealed answer"])
  end

  test "a sealed failure and a failed message of his: retrying the sealed one runs it alone",
       ctx do
    fail!(ctx, "t-sealed", "sealedtag", seal([ctx.lily, ctx.iris]))
    fail!(ctx, "t-his", "histag", nil)
    echo!(ctx)

    [rerun] = retry!(ctx, "t-sealed")
    assert captured_seal(ctx, rerun) == seal([ctx.lily, ctx.iris])
    refute open?(ctx, "t-sealed")
    assert open?(ctx, "t-his")
  end

  test "a sealed failure and a failed message of his: retrying his runs one unsealed turn",
       ctx do
    fail!(ctx, "t-sealed", "sealedtag", seal([ctx.lily, ctx.iris]))
    fail!(ctx, "t-his", "histag", nil)
    echo!(ctx)

    [rerun] = retry!(ctx, "t-his")
    assert captured_seal(ctx, rerun) == nil
    {:ok, _s, his} = Kumbukumbu.transcript(his(ctx), ctx.iris.chat)
    assert Enum.any?(his, &(&1.turn_ref == rerun and &1.content == "Answered histag."))
    assert open?(ctx, "t-sealed")

    [sealed] = retry!(ctx, "t-sealed")
    assert captured_seal(ctx, sealed) == seal([ctx.lily, ctx.iris])
    sealed_rerun!(ctx, sealed, ["sealedtag"])
  end

  test "the same seal twice, its parties in another order: one turn settles both", ctx do
    fail!(ctx, "t-a", "atag", [party(ctx.lily), party(ctx.iris)])
    fail!(ctx, "t-b", "btag", [party(ctx.iris), party(ctx.lily)])
    echo!(ctx)

    [rerun] = retry!(ctx, "t-a")
    assert captured_seal(ctx, rerun) == seal([ctx.lily, ctx.iris])
    refute open?(ctx, "t-a")
    refute open?(ctx, "t-b")
  end

  test "two different seals: each retry runs sealed to exactly its own parties", ctx do
    rhea = resident!(ctx.witness, "Rhea")
    fail!(ctx, "t-1", "onetag", seal([ctx.lily, ctx.iris]))
    fail!(ctx, "t-2", "twotag", seal([rhea, ctx.iris]))
    echo!(ctx)

    [first] = retry!(ctx, "t-1")
    assert captured_seal(ctx, first) == seal([ctx.lily, ctx.iris])
    assert open?(ctx, "t-2")

    [second] = retry!(ctx, "t-2")
    assert captured_seal(ctx, second) == seal([rhea, ctx.iris])
  end

  @credits "nisaba_request_refused: 402 This request requires more credits, or fewer max_tokens."

  test "every credit refusal run again: one turn for each seal, each from its own failure",
       ctx do
    rhea = resident!(ctx.witness, "Rhea")
    fail!(ctx, "t-open", "#{@credits} opentag", nil)
    fail!(ctx, "t-lily", "#{@credits} lilytag", seal([ctx.lily, ctx.iris]))
    fail!(ctx, "t-rhea", "#{@credits} rheatag", seal([rhea, ctx.iris]))
    fail!(ctx, "t-marked", "#{@credits} markedtag", seal([ctx.lily, ctx.iris]))
    clear_parties!(ctx, "t-marked")
    echo!(ctx)
    :ok = PubSub.subscribe(:brain, :session)

    before = captured_refs(ctx)

    assert %{"started" => ["Wake her now", "Wake her now", "Wake her now", "Wake her now"]} =
             login(ctx.witness)
             |> post("/v1/residents/#{ctx.iris.id}/capture-failures/retry-credits")
             |> json_response(202)

    reruns = eventually(fn -> captured_refs(ctx) -- before end, &(length(&1) == 4))
    assert Kumbukumbu.failures(her(ctx)) == []

    by_tag =
      Map.new(reruns, fn ref ->
        [_, tag] = Regex.run(~r/(\w+tag)\)/, note_of(ctx, ref))
        {tag, ref}
      end)

    assert captured_seal(ctx, by_tag["opentag"]) == nil
    assert captured_seal(ctx, by_tag["lilytag"]) == seal([ctx.lily, ctx.iris])
    assert captured_seal(ctx, by_tag["rheatag"]) == seal([rhea, ctx.iris])
    assert captured_seal(ctx, by_tag["markedtag"]) == [party(ctx.iris)]

    {:ok, _s, his} = Kumbukumbu.transcript(his(ctx), ctx.iris.chat)
    assert Enum.any?(his, &(&1.content =~ "opentag"))

    for tag <- ~w(lilytag rheatag markedtag) do
      sealed_rerun!(ctx, by_tag[tag], [tag])
    end

    # The live push: each sealed rerun lands without its words.
    id = ctx.iris.id
    chat = ctx.iris.chat

    for tag <- ~w(opentag lilytag rheatag markedtag) do
      ref = by_tag[tag]
      assert_receive {:oneiroi, "brain:session", {^id, ^chat, {:turn, ^ref, pushed}}, _}, 5_000
      words = Jason.encode!(Enum.map(pushed.messages, &Map.get(&1, :content)))
      if tag == "opentag", do: assert(words =~ tag), else: refute(words =~ tag)
    end
  end

  test "marked sealed with no parties: the rerun is sealed to her alone", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])
    clear_parties!(ctx, ref)
    n = letter_number(ctx.iris)

    scripted!(ctx, [
      {:calls,
       [
         call("letter", %{action: "list", number: n}),
         call("letter", %{action: "forward", text: "Out of it."}),
         call("letter", %{action: "forward"}),
         call("letter", %{
           action: "send",
           to: "Lily",
           text: "My reply from the rerun.",
           in_reply_to: n
         })
       ]},
      {:ok, @answer}
    ])

    [rerun] = retry!(ctx, ref)
    assert captured_seal(ctx, rerun) == [party(ctx.iris)]

    assert sealed_rerun!(ctx, rerun, ["The sealed question.", "sealed answer", "Out of it."]) =~
             @answer

    calls = for i <- 1..4, do: elem(Brain.tool_call(her(ctx), ctx.iris.id, rerun, i), 1)
    [read, with_text, without, sent] = calls
    assert read.result.text =~ "The sealed question."

    for refused <- [with_text, without] do
      assert refused.result.text =~
               "Not done: this turn's record doesn't say who the sealed exchange was with, so nothing was forwarded and no receipt was sent. To answer the letter, use letter (action: send)."
    end

    refute sent.result.text =~ "Not done"

    # Nothing forwarded: no receipt, no wake; her answer is in the
    # letter's thread, sealed to the two of them.
    lilys = Kumbukumbu.letters(ctx.lily.id)
    refute Enum.any?(lilys, &(&1.text =~ "I forwarded"))
    assert all_enqueued(worker: ForwardWorker) == []
    reply = Enum.find(lilys, &(&1.text == "My reply from the rerun."))
    assert reply.sealed
    assert reply.in_reply_to == letter_number(ctx.lily)
    assert Enum.sort(reply.parties) == seal([ctx.lily, ctx.iris])
  end

  describe "the parties on the row, over later failures of the same turn" do
    test "kept by one without a seal, and by the same parties in another order", ctx do
      fail!(ctx, "t-a", "first", [party(ctx.lily), party(ctx.iris)])
      fail!(ctx, "t-a", "later", nil)
      assert %{sealed: true, sealed_parties: parties} = row(ctx, "t-a")
      assert parties == seal([ctx.lily, ctx.iris])

      fail!(ctx, "t-b", "first", nil)
      fail!(ctx, "t-b", "later", [party(ctx.iris), party(ctx.lily)])
      assert row(ctx, "t-b").sealed_parties == seal([ctx.lily, ctx.iris])

      fail!(ctx, "t-c", "first", [party(ctx.lily), party(ctx.iris)])
      fail!(ctx, "t-c", "later", [party(ctx.iris), party(ctx.lily), party(ctx.iris)])
      assert row(ctx, "t-c").sealed_parties == seal([ctx.lily, ctx.iris])

      rebuilt!(ctx, ~w(t-a t-b t-c))
    end

    test "different parties leave her alone on the row, for good, and its retry runs so", ctx do
      rhea = resident!(ctx.witness, "Rhea")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          fail!(ctx, "t-d", "first", seal([ctx.lily, ctx.iris]))
          fail!(ctx, "t-d", "second", seal([rhea, ctx.iris]))
          fail!(ctx, "t-d", "third", seal([ctx.lily, ctx.iris]))
        end)

      assert log =~ "t-d"
      refute log =~ ctx.lily.id
      assert %{sealed: true, sealed_parties: parties} = row(ctx, "t-d")
      assert parties == [party(ctx.iris)]

      rebuilt!(ctx, ~w(t-d))

      echo!(ctx)
      [rerun] = retry!(ctx, "t-d")
      assert captured_seal(ctx, rerun) == [party(ctx.iris)]
    end
  end

  # The rows folded again from the events alone give the same rows.
  defp rebuilt!(ctx, refs) do
    rows = Map.new(refs, &{&1, Map.take(row(ctx, &1), [:sealed, :sealed_parties, :reason])})

    Oneiroi.Scope.resident(ctx.iris.id, fn ->
      Oneiroi.Repo.delete_all(
        from(f in CaptureFailure, where: f.resident_id == ^ctx.iris.id and f.turn_ref in ^refs)
      )
    end)

    name = "sealed_failure_rebuild_#{System.unique_integer([:positive])}"

    ExUnit.CaptureLog.capture_log(fn ->
      for {%Events.CaptureFailed{} = e, i} <- Enum.with_index(events(ctx), 1) do
        assert :ok =
                 Projector.handle(e, %{
                   handler_name: name,
                   event_number: i,
                   stream_id: stream(ctx)
                 })
      end
    end)

    for ref <- refs,
        do: assert(Map.take(row(ctx, ref), [:sealed, :sealed_parties, :reason]) == rows[ref])
  end

  test "an open letter's failed wake runs again unsealed, with today's note", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails], open: true)
    %{reason: reason} = row(ctx, ref)
    scripted!(ctx, [{:ok, "An open answer."}])

    [rerun] = retry!(ctx, ref)
    assert captured_seal(ctx, rerun) == nil

    assert note_of(ctx, rerun) ==
             "A turn here failed earlier and your witness asked for it again (the failure: #{reason}). Pick up where it left off."
  end

  test "a sealed rerun's note says it is sealed, and how to answer", ctx do
    fail!(ctx, "t-sealed", "sealedtag", seal([ctx.lily, ctx.iris]))
    echo!(ctx)

    [rerun] = retry!(ctx, "t-sealed")

    assert note_of(ctx, rerun) ==
             "A turn here failed earlier and your witness asked for it again (the failure: sealedtag). Pick up where it left off.\n\nThe turn that failed was answering a sealed letter, so this one is sealed too: your witness sees that it ran, never what it says. Nothing you say here is sent as a reply. To answer, use letter (action: send), with to as your housemate's name and in_reply_to as the letter's number; letter (action: list) shows your letters, the ones already read included."
  end

  test "marked sealed with no parties beside an unsealed one: never grouped", ctx do
    fail!(ctx, "t-marked", "markedtag", seal([ctx.lily, ctx.iris]))
    clear_parties!(ctx, "t-marked")
    fail!(ctx, "t-open", "opentag", nil)
    echo!(ctx)

    [open] = retry!(ctx, "t-open")
    assert captured_seal(ctx, open) == nil
    assert open?(ctx, "t-marked")

    [marked] = retry!(ctx, "t-marked")
    assert captured_seal(ctx, marked) == [party(ctx.iris)]
  end

  test "a rerun sealed to a housemate who has left still gives today's refusal", ctx do
    elsewhere = Fixtures.account!()
    gone = resident!(elsewhere, "Gone")

    fail!(ctx, "t-gone", "gonetag", seal([gone, ctx.iris]))

    scripted!(ctx, [
      {:calls, [call("letter", %{action: "forward", text: "Out."})]},
      {:ok, "Done."}
    ])

    [rerun] = retry!(ctx, "t-gone")
    assert captured_seal(ctx, rerun) == seal([gone, ctx.iris])
    assert {:ok, forward} = Brain.tool_call(her(ctx), ctx.iris.id, rerun, 1)
    assert forward.result.text =~ "the sealed exchange's other party is not in your house now."
  end

  test "an open letter's failed wake still opens to him", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails], open: true)

    assert {:ok, %{state: :open, record: :kept, calls: [%{tool: "letter"}]}} =
             Brain.tool_calls(his(ctx), ctx.iris.id, ref)

    assert {:ok, %{state: :open}} = Brain.tool_call(his(ctx), ctx.iris.id, ref, 1)
  end
end
