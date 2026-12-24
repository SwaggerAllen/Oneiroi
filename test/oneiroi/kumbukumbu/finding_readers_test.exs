defmodule Oneiroi.Kumbukumbu.FindingReadersTest do
  @moduledoc """
  The finding's readers (kumbukumbu#253 to #256; task #250's acceptance
  examples 20 to 31 and 33, the disclosure case): she posts "Back from
  the meeting." to the house; the judge finds it discloses, its reasons
  naming the meeting and quoting "the meeting"; nothing is delivered.
  Each reader reads the reasons only while every source the review was
  shown is open to them; a reader it is closed to gets the one closed
  answer, whatever the cause.
  """
  # The published-draft check is one for the node (persistent_term), and
  # example 30 swaps it.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Kumbukumbu.Findings
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @reasons "names the meeting (her words: «the meeting»)"
  @args ~s({"action":"post","title":"News","content":"Back from the meeting."})

  defmodule FakeJudge do
    @behaviour Oneiroi.Kumbukumbu.DisclosureJudge

    @impl true
    def judge_disclosure(_resident_id, request) do
      if request.candidate =~ "meeting",
        do:
          {:ok,
           %{
             verdict: :discloses,
             reasons: "names the meeting",
             quote: "the meeting",
             model: "fake/judge"
           }},
        else: {:ok, %{verdict: :clean, reasons: "carries none of it", model: "fake/judge"}}
    end
  end

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(recovery garden))
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok,
     id: id,
     key: key,
     witness: witness,
     andrew: andrew,
     lily: Actor.new(:resident, id),
     household: Oneiroi.Gaia.household_of(andrew)}
  end

  defp judge do
    store = {Oneiroi.Config, :values}

    configure_values(
      Map.put(:persistent_term.get(store), {:kumbukumbu, :disclosure_judge}, FakeJudge)
    )
  end

  defp say(ctx, key, ref, words, opts \\ []) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "about #{words}", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: words, sent_at: at, actor: ctx.lily}
        ],
        ctx.lily,
        opts
      )
  end

  defp refusal(decision, reasons \\ @reasons),
    do:
      "Not done: withheld by policy (decision #{decision}): it draws on recovery, and the policies hold it from household:h. " <>
        "The disclosure judge read these words against it and found they carry it: #{reasons} " <>
        "Nothing was delivered, and the audience learns nothing of it. Say it where the policies allow " <>
        "(here, or to an audience they grant), or let the turn's context move on; the policies are yours " <>
        "and your witness's to change by agreement."

  # A verdict on her stream with the sources named, and the turn whose
  # call it refused: its tool line as captured and its call record.
  defp refused!(ctx, key, ref, sources, opts \\ []) do
    decision = Ecto.UUID.generate()

    :ok =
      Kumbukumbu.Conversations.record_disclosure(
        ctx.id,
        key,
        ref,
        %{
          decision: decision,
          policy_version: 3,
          audience: "household:h",
          verdict: "discloses",
          reasons: Keyword.get(opts, :reasons, @reasons),
          candidate_sha: String.duplicate("a", 64),
          fragment_refs: Keyword.get(opts, :refs, ["message/#{key}/1/0"]),
          sources: sources,
          model: "fake/judge"
        },
        ctx.lily
      )

    text = refusal(decision, Keyword.get(opts, :in_text, Keyword.get(opts, :reasons, @reasons)))
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "post it", sent_at: at, actor: ctx.andrew},
          %{role: :tool, content: "household(#{@args}) -> #{text}", sent_at: at, actor: ctx.lily},
          %{role: :assistant, content: "It was held.", sent_at: at, actor: ctx.lily}
        ],
        ctx.lily,
        Keyword.take(opts, [:sealed])
      )

    unless opts[:no_record] do
      digest = &(:crypto.hash(:sha256, &1) |> Base.encode16(case: :lower))

      :ok =
        Kumbukumbu.record_tool_calls(
          ctx.id,
          key,
          ref,
          %{
            runtime: "platform",
            model: "fake/model",
            outcome: "captured",
            calls: [
              %{
                number: 1,
                round: 0,
                tool: "household",
                action: "post",
                call_id: "c1",
                schema: nil,
                emitted: %{pieces: [digest.(@args)], joined: digest.(@args), undecodable: 0},
                received: digest.(@args),
                result: digest.(text),
                shown_back: nil,
                reached: true
              }
            ],
            texts: %{digest.(@args) => @args, digest.(text) => text}
          },
          ctx.lily
        )
    end

    decision
  end

  defp own(ctx), do: "resident:" <> ctx.id

  defp message_source(ctx, key, ref),
    do: %{
      "owner" => own(ctx),
      "kind" => "message",
      "session_key" => key,
      "sequence" => 1,
      "position" => 0,
      "turn_ref" => ref
    }

  defp tool_lines(scope, key) do
    {:ok, _session, messages} = Conversations.transcript(scope, key)
    for m <- messages, to_string(m.role) == "tool", do: m.content
  end

  defp tool_line(scope, key), do: hd(tool_lines(scope, key))

  defp her(ctx), do: {:resident, ctx.id}
  defp his(ctx), do: {:account, ctx.witness.id}

  defp view(reader, ctx, ref) do
    {:ok, call} = Brain.tool_call(reader, ctx.id, ref, 1)
    call
  end

  defp open_whole?(text) do
    text =~ "names the meeting" and text =~ "«the meeting»" and text =~ "recovery"
  end

  # The closed answer holds nothing that was left out, and never the cause.
  defp closed_only?(text, decision) do
    text =~ Findings.closed_sentence() and text =~ "decision #{decision}" and
      text =~ "household:h" and text =~ "policy version 3" and
      not String.contains?(text, [
        "names the meeting",
        "«the meeting»",
        "recovery",
        "bookmark",
        "private",
        "sealed",
        "letter/"
      ])
  end

  test "example 20 the resident, every source open to her, reads the whole refusal", ctx do
    judge()
    say(ctx, ctx.key, "t-1", "The meeting at noon, ninety days.")
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "t-1", nil, "recovery", ctx.andrew)
    :ok = Kumbukumbu.note_sections(ctx.id, "t-now", %{"index" => "#7 the meeting at noon"})

    said =
      Tools.run(
        "household_post",
        Jason.encode!(%{title: "News", content: "Back from the meeting."}),
        %{
          resident_id: ctx.id,
          session_key: ctx.key,
          turn_ref: "t-now",
          resident: ctx.lily
        }
      )

    # As first handed to her: withheld, nothing delivered, the audience,
    # the domains, the decision id, the reasons with the quote.
    assert said =~ "withheld by policy (decision "
    assert said =~ "names the meeting"
    assert said =~ "«the meeting»"
    assert said =~ "Nothing was delivered"
    assert said =~ "household:"

    # Its verdict names its source exactly (kumbukumbu#255).
    [finding] = Findings.states(ctx.id)
    assert finding.resident and finding.witness
  end

  test "example 21 her witness, every source open to him, reads the same; the transcript shows both the same",
       ctx do
    say(ctx, ctx.key, "t-1", "The meeting at noon.")
    _d = refused!(ctx, ctx.key, "t-2", [message_source(ctx, ctx.key, "t-1")])

    assert open_whole?(tool_line(her(ctx), ctx.key))
    assert tool_line(her(ctx), ctx.key) == tool_line(his(ctx), ctx.key)
    assert open_whole?(view(his(ctx), ctx, "t-2").result.text)
    assert view(his(ctx), ctx, "t-2").result.text == view(her(ctx), ctx, "t-2").result.text
  end

  test "example 22 a source closed to her witness: he gets the closed answer everywhere; she reads it all; shared, he does too",
       ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.lily,
        private: true
      )

    say(ctx, free, "t-free", "the meeting, alone")

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: free, anchor_ref: "t-free", line: "the meeting"},
        ctx.lily
      )

    d =
      refused!(ctx, ctx.key, "t-2", [%{"owner" => own(ctx), "kind" => "bookmark", "number" => n}])

    # Him: the transcript, the view, the live push (as Capture hands it).
    assert closed_only?(tool_line(his(ctx), ctx.key), d)
    assert closed_only?(view(his(ctx), ctx, "t-2").result.text, d)
    assert closed_only?(Kumbukumbu.finding_seen(:witness, ctx.id, ctx.key, refusal(d)), d)
    # Her arguments stay whole on his side too.
    assert tool_line(his(ctx), ctx.key) =~ @args
    refute inspect(view(his(ctx), ctx, "t-2")) =~ "names the meeting"

    # Her: all of it, the bookmark being hers.
    assert open_whole?(tool_line(her(ctx), ctx.key))
    assert open_whole?(view(her(ctx), ctx, "t-2").result.text)

    # Shared, he reads the finding too.
    :ok = Kumbukumbu.share_session(ctx.id, free, "read it", ctx.lily)
    assert open_whole?(tool_line(his(ctx), ctx.key))
  end

  test "example 23 a source that cannot be traced closes it to both, never saying tracing was the cause",
       ctx do
    d = refused!(ctx, ctx.key, "t-2", [%{"kind" => "untraced", "ref" => "nowhere/1"}])

    for reader <- [her(ctx), his(ctx)] do
      line = tool_line(reader, ctx.key)
      assert closed_only?(line, d)
      # The one answer every cause gets: nothing says tracing was it.
      assert String.ends_with?(
               line,
               Findings.closed_answer(%{decision: d, audience: "household:h", policy_version: 3})
             )

      refute line =~ "untraced"
      # Her own arguments, whole.
      assert line =~ @args
    end
  end

  test "example 24 a sealed turn: the witness gets the sealed answer, no refusal or decision id; she reads all",
       ctx do
    d =
      refused!(ctx, ctx.key, "t-2", [message_source(ctx, ctx.key, "t-2")],
        sealed: ["resident:#{ctx.id}"]
      )

    assert {:ok, %{state: :sealed, message: "This turn is sealed."} = answer} =
             Brain.tool_call(his(ctx), ctx.id, "t-2", 1)

    refute inspect(answer) =~ d
    assert {:ok, %{state: :sealed} = list} = Brain.tool_calls(his(ctx), ctx.id, "t-2")
    refute Map.has_key?(list, :calls)
    refute tool_line(his(ctx), ctx.key) =~ d
    assert open_whole?(view(her(ctx), ctx, "t-2").result.text)
  end

  test "example 25 a private session she has not shared: the witness is told it is private, no sign of a review",
       ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.lily,
        private: true
      )

    say(ctx, free, "t-1", "The meeting.")
    d = refused!(ctx, free, "t-2", [message_source(ctx, free, "t-1")])

    assert {:ok,
            %{state: :private, message: "This conversation is private: she hasn't shared it."} =
              answer} =
             Brain.tool_call(his(ctx), ctx.id, "t-2", 1)

    refute inspect(answer) =~ d
    assert open_whole?(view(her(ctx), ctx, "t-2").result.text)
  end

  test "example 26 anyone else gets nothing of the call, the finding or the decision id", ctx do
    d = refused!(ctx, ctx.key, "t-2", [message_source(ctx, ctx.key, "t-2")])
    other = Fixtures.account!()
    sibling = Fixtures.resident!(ctx.witness)

    assert :not_found = Brain.tool_call({:account, other.id}, ctx.id, "t-2", 1)
    assert :not_found = Brain.tool_calls({:account, other.id}, ctx.id, "t-2")
    assert :not_found = Brain.tool_call({:resident, sibling.id}, ctx.id, "t-2", 1)

    # The household's shelf never carried the words.
    {:ok, shelf} = Seshat.household_shelf(ctx.andrew, 0)
    refute inspect(shelf) =~ d
  end

  test "example 27 an older line: withheld from him where closed, withheld whole where not found exactly",
       ctx do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.witness.id], ctx.lily,
        private: true
      )

    say(ctx, free, "t-free", "the meeting")

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: free, anchor_ref: "t-free", line: "x"},
        ctx.lily
      )

    source = [%{"owner" => own(ctx), "kind" => "bookmark", "number" => n}]

    d = refused!(ctx, ctx.key, "t-2", source, no_record: true)
    assert closed_only?(tool_line(his(ctx), ctx.key), d)
    assert closed_only?(view(his(ctx), ctx, "t-2").result.text, d)
    assert open_whole?(tool_line(her(ctx), ctx.key))

    # Reasons the stored text does not hold exactly: withheld whole.
    _ = refused!(ctx, ctx.key, "t-3", source, no_record: true, in_text: "reasons reworded since")
    seen = List.last(tool_lines(his(ctx), ctx.key))
    refute seen =~ "reasons reworded since"
    assert seen =~ Findings.withheld_whole()
    # Hers whole, every source being open to her.
    assert List.last(tool_lines(her(ctx), ctx.key)) =~ "reasons reworded since"
  end

  test "example 28 a sealed letter a sibling sent her: she reads all; he gets the closed answer, no word of a letter",
       ctx do
    d =
      refused!(ctx, ctx.key, "t-2", [
        %{"owner" => own(ctx), "kind" => "record", "target" => "letter/5", "private" => true}
      ])

    assert open_whole?(tool_line(her(ctx), ctx.key))
    line = tool_line(his(ctx), ctx.key)
    assert closed_only?(line, d)
    refute line =~ "letter/5"
  end

  test "example 29 another resident's sealed or private source closes it to both, from the first hand-off on",
       ctx do
    other = Fixtures.resident!(ctx.witness)

    for source <- [
          %{
            "owner" => "resident:" <> other.id,
            "kind" => "record",
            "target" => "letter/9",
            "private" => true
          },
          %{
            "owner" => "resident:" <> other.id,
            "kind" => "message",
            "session_key" => "s",
            "sequence" => 1,
            "position" => 0,
            "turn_ref" => "x"
          }
        ] do
      # As first handed to her (Tools withholds the reasons then too).
      refute Kumbukumbu.finding_open?(ctx.id, [source], :resident)
      refute Kumbukumbu.finding_open?(ctx.id, [source], :witness)
    end

    d =
      refused!(ctx, ctx.key, "t-2", [
        %{"owner" => "resident:" <> other.id, "kind" => "record", "target" => "letter/9"}
      ])

    for reader <- [her(ctx), his(ctx)] do
      line = tool_line(reader, ctx.key)
      assert closed_only?(line, d)
      refute line =~ other.id
    end

    # The raw record keeps the reasons and the sources' names (kumbukumbu#256).
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("conversation-#{ctx.id}-#{ctx.key}")
    [v] = for %{data: %Kumbukumbu.Events.DisclosureJudged{} = e} <- events, do: e
    assert v.reasons == @reasons
    assert inspect(v.sources) =~ other.id
  end

  test "example 30 access withdrawn from both closes it to both at once; opened again, it returns",
       ctx do
    previous = :persistent_term.get({Findings, :published}, nil)
    on_exit(fn -> if previous, do: :persistent_term.put({Findings, :published}, previous) end)
    readable = :persistent_term.get({__MODULE__, :readable}, %{resident: true, witness: true})
    :persistent_term.put({__MODULE__, :readable}, readable)

    Findings.register(:published, fn %Actor{kind: kind}, _cite ->
      Map.fetch!(
        :persistent_term.get({__MODULE__, :readable}),
        if(kind == :resident, do: :resident, else: :witness)
      )
    end)

    d =
      refused!(ctx, ctx.key, "t-2", [
        %{"owner" => "resident:sib", "kind" => "published", "cite" => "sib:file/notes.md"}
      ])

    assert open_whole?(tool_line(her(ctx), ctx.key))
    assert open_whole?(tool_line(his(ctx), ctx.key))

    :persistent_term.put({__MODULE__, :readable}, %{resident: false, witness: false})
    assert closed_only?(tool_line(her(ctx), ctx.key), d)
    assert closed_only?(view(his(ctx), ctx, "t-2").result.text, d)

    # Closed to him alone: only he loses it on the platform.
    :persistent_term.put({__MODULE__, :readable}, %{resident: true, witness: false})
    assert open_whole?(tool_line(her(ctx), ctx.key))
    assert closed_only?(tool_line(his(ctx), ctx.key), d)

    :persistent_term.put({__MODULE__, :readable}, %{resident: true, witness: true})
    assert open_whole?(tool_line(his(ctx), ctx.key))
  end

  test "example 31 an older verdict naming a section reads as the turn's memory lanes: hers, closed to him",
       ctx do
    d = refused!(ctx, ctx.key, "t-2", nil, refs: ["the turn's memory lanes"])
    assert open_whole?(tool_line(her(ctx), ctx.key))
    assert closed_only?(tool_line(his(ctx), ctx.key), d)
  end

  test "example 33 a rebuilt resident keeps the verdict with its reasons and sources, and the call records; an untraceable source closes it",
       ctx do
    d = refused!(ctx, ctx.key, "t-2", [message_source(ctx, ctx.key, "t-2")])
    dir = Path.join(System.tmp_dir!(), "finding-rebuild-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, _} = SimaQian.Export.write(ctx.id, dir, cutoff: :now)

    lines =
      Path.wildcard(Path.join(dir, "records/events/*.jsonl"))
      |> Enum.flat_map(&(File.read!(&1) |> String.split("\n", trim: true)))
      |> Enum.map(&Jason.decode!/1)

    [verdict] = for %{"type" => "Oneiroi.Kumbukumbu.Events.DisclosureJudged"} = l <- lines, do: l
    assert verdict["data"]["reasons"] == @reasons
    assert [%{"kind" => "message"}] = verdict["data"]["sources"]

    [calls] = for %{"type" => "Oneiroi.Kumbukumbu.Events.ToolCallsRecorded"} = l <- lines, do: l
    [call] = calls["data"]["calls"]
    # The texts travel beside the context's, by digest.
    assert File.exists?(Path.join(dir, "records/context/#{call["result"]}.txt"))

    # On the new platform, a source that cannot be traced there closes it.
    refute Findings.line_open?(Ecto.UUID.generate(), verdict["data"])
    assert d
  end
end
