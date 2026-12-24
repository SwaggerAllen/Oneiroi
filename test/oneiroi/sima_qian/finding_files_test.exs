defmodule Oneiroi.SimaQian.FindingFilesTest do
  @moduledoc """
  The finding in her repository (sima-qian#99, kumbukumbu#253, #256;
  task #250's acceptance examples 22, 24, 29, 30, 32 and 33 on the files'
  side): the rendered files, which serve her and her witness both, print
  a finding only while it is open to both, and a finding that moved is
  rendered again at the next backup though its day had nothing new; the
  raw event lines keep the whole finding throughout (a limitation until
  F80, not a protection).
  """
  # Sync: the backup reads the event store across streams, one log for
  # every test, and example 30 swaps the node's published-draft check.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Findings
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.FindingRenders
  alias Oneiroi.SimaQian.RecordFiles
  alias Oneiroi.SimaQian.Repos

  @reasons "names the meeting (her words: «the meeting»)"

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    witness = Actor.new(:witness, a.id)
    Fixtures.agreed!(r.id, a.id)
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    on_exit(fn -> File.rm_rf!(Backup.dir(r.id)) end)

    previous = :persistent_term.get({Findings, :published}, nil)
    :persistent_term.put({__MODULE__, :readable}, {true, true})

    on_exit(fn ->
      if previous, do: :persistent_term.put({Findings, :published}, previous)
    end)

    Findings.register(:published, fn %Actor{kind: kind}, _cite ->
      {resident, witness} = :persistent_term.get({__MODULE__, :readable})
      if kind == :resident, do: resident, else: witness
    end)

    {:ok,
     id: r.id,
     key: key,
     a: a,
     witness: witness,
     lily: Actor.new(:resident, r.id, "fake/model"),
     repo: {:resident, r.id}}
  end

  defp refusal(decision),
    do:
      "Not done: withheld by policy (decision #{decision}): it draws on recovery, and the policies hold it from household:h. " <>
        "The disclosure judge read these words against it and found they carry it: #{@reasons} " <>
        "Nothing was delivered, and the audience learns nothing of it. Say it where the policies allow " <>
        "(here, or to an audience they grant), or let the turn's context move on; the policies are yours " <>
        "and your witness's to change by agreement."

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
          reasons: @reasons,
          candidate_sha: String.duplicate("a", 64),
          fragment_refs: [],
          sources: sources,
          model: "fake/judge"
        },
        ctx.lily
      )

    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "post it", sent_at: at, actor: ctx.witness},
          %{
            role: :tool,
            content: "household({}) -> " <> refusal(decision),
            sent_at: at,
            actor: ctx.lily
          },
          %{role: :assistant, content: "It was held.", sent_at: at, actor: ctx.lily}
        ],
        ctx.lily,
        opts
      )

    decision
  end

  defp own(ctx), do: "resident:" <> ctx.id

  # Every case of example 32 on her stream: 21 open to both, 22 a
  # bookmark from a private session, 29 another resident's record, 30 a
  # sibling's file both can read until the test closes it.
  defp cases!(ctx) do
    {:ok, free} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.a.id], ctx.lily, private: true)

    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        free,
        "t-free",
        at,
        [%{role: :assistant, content: "alone", sent_at: at, actor: ctx.lily}],
        ctx.lily
      )

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: free, anchor_ref: "t-free", line: "x"},
        ctx.lily
      )

    other = Ecto.UUID.generate()

    %{
      open:
        refused!(ctx, ctx.key, "t-21", [
          %{
            "owner" => own(ctx),
            "kind" => "message",
            "session_key" => ctx.key,
            "sequence" => 1,
            "position" => 0,
            "turn_ref" => "t-21"
          }
        ]),
      him:
        refused!(ctx, ctx.key, "t-22", [
          %{"owner" => own(ctx), "kind" => "bookmark", "number" => n}
        ]),
      both:
        refused!(ctx, ctx.key, "t-29", [
          %{
            "owner" => "resident:" <> other,
            "kind" => "record",
            "target" => "letter/9",
            "private" => true
          }
        ]),
      later:
        refused!(ctx, ctx.key, "t-30", [
          %{"owner" => "resident:sib", "kind" => "published", "cite" => "sib:file/notes.md"}
        ])
    }
  end

  defp backup!(ctx) do
    Clock.Fake.advance(120)
    assert {:ok, _} = Backup.run(ctx.id, ctx.witness)
    Oban.drain_queue(queue: :sima_qian_records)
    :ok
  end

  defp day, do: Clock.now() |> DateTime.to_date() |> Date.to_iso8601()
  defp read(ctx, path), do: Repos.text(ctx.repo, path)
  defp day_copy(ctx), do: read(ctx, "records/conversations/#{day()}.md")
  defp events(ctx), do: read(ctx, "records/events/#{day()}.jsonl")

  defp turn_file(ctx, ref) do
    :ok = RecordFiles.write(ctx.id, "turn", %{"key" => ctx.key, "turn" => ref})
    read(ctx, RecordFiles.path(:turn, {ctx.key, ref}))
  end

  # The part of a file about one decision: from its id to the next refusal.
  defp about(text, decision) do
    [_, after_id] = String.split(text, decision, parts: 2)
    after_id |> String.split("Not done:", parts: 2) |> hd()
  end

  defp finding?(text, decision), do: about(text, decision) =~ "names the meeting"

  defp closed?(text, decision) do
    part = about(text, decision)

    not (part =~ "names the meeting") and part =~ "reasons aren't shown" and
      not String.contains?(part, ["bookmark", "letter/9", "sib:file", "private", "sealed"])
  end

  test "example 32 file by file after the backup: rendered files print the finding only open to both; raw lines keep it whole",
       ctx do
    d = cases!(ctx)
    backup!(ctx)

    copy = day_copy(ctx)
    raw = events(ctx)

    # Rendered: the day's copy, the turn's and the session's files.
    session = read(ctx, RecordFiles.path(:transcript, ctx.key))

    for text <- [copy, session] do
      assert finding?(text, d.open)
      assert closed?(text, d.him)
      assert closed?(text, d.both)
      assert finding?(text, d.later)
    end

    assert finding?(turn_file(ctx, "t-21"), d.open)
    assert closed?(turn_file(ctx, "t-22"), d.him)
    assert closed?(turn_file(ctx, "t-29"), d.both)

    # Raw: the whole finding in every case, reasons and sources.
    for decision <- Map.values(d) do
      [line] =
        raw
        |> String.split("\n", trim: true)
        |> Enum.filter(&(&1 =~ decision and &1 =~ "DisclosureJudged"))

      assert line =~ "names the meeting"
      assert line =~ ~s("sources")
    end

    assert raw =~ "letter/9"
    assert raw =~ "sib:file/notes.md"
  end

  test "example 22 closed to her witness: the rendered files give the closed answer and no source's name",
       ctx do
    d = cases!(ctx)
    backup!(ctx)
    assert closed?(day_copy(ctx), d.him)
    assert closed?(turn_file(ctx, "t-22"), d.him)
    assert events(ctx) =~ d.him
  end

  test "example 24 a sealed turn: the day's copy reads the finding as a closed reader does; its turn file says only sealed",
       ctx do
    decision =
      refused!(
        ctx,
        ctx.key,
        "t-24",
        [
          %{
            "owner" => own(ctx),
            "kind" => "message",
            "session_key" => ctx.key,
            "sequence" => 1,
            "position" => 0,
            "turn_ref" => "t-24"
          }
        ],
        sealed: ["resident:#{ctx.id}"]
      )

    backup!(ctx)
    assert closed?(day_copy(ctx), decision)
    turn = turn_file(ctx, "t-24")
    refute turn =~ decision
    refute turn =~ "names the meeting"
    assert turn =~ "sealed"
  end

  test "example 29 another resident's sealed source: closed in the rendered files; the raw line keeps reasons and names",
       ctx do
    d = cases!(ctx)
    backup!(ctx)
    assert closed?(day_copy(ctx), d.both)
    assert closed?(turn_file(ctx, "t-29"), d.both)
    assert events(ctx) =~ "letter/9"
  end

  test "example 30 closed later: the next backup renders the day again with nothing new on it; earlier commits keep the finding",
       ctx do
    d = cases!(ctx)
    backup!(ctx)
    assert finding?(day_copy(ctx), d.later)
    raw = events(ctx)

    # Closed to him alone: the files serve both, so they lose it.
    :persistent_term.put({__MODULE__, :readable}, {true, false})
    assert [%{decision: decision}] = FindingRenders.moved(ctx.id)
    assert decision == d.later
    assert MapSet.member?(FindingRenders.days(FindingRenders.moved(ctx.id)), day())
    backup!(ctx)
    assert FindingRenders.moved(ctx.id) == []
    assert closed?(day_copy(ctx), d.later)
    assert closed?(turn_file(ctx, "t-30"), d.later)
    # The raw line does not change.
    assert events(ctx) == raw

    # The earlier commit keeps the finding as it was.
    path = "records/conversations/#{day()}.md"

    shas =
      Backup.dir(ctx.id)
      |> Fixtures.git!(["log", "--format=%H", "--", path])
      |> String.split("\n", trim: true)

    assert length(shas) >= 2

    assert finding?(
             Fixtures.git!(Backup.dir(ctx.id), ["show", "#{List.last(shas)}:#{path}"]),
             d.later
           )

    # Opened again, it returns.
    :persistent_term.put({__MODULE__, :readable}, {true, true})
    backup!(ctx)
    assert finding?(day_copy(ctx), d.later)
  end

  test "example 33 a rebuild from the raw record keeps the verdict whole; a source untraceable there closes the files",
       ctx do
    d = cases!(ctx)
    backup!(ctx)

    [line] =
      events(ctx)
      |> String.split("\n", trim: true)
      |> Enum.map(&Jason.decode!/1)
      |> Enum.filter(&(&1["type"] =~ "DisclosureJudged" and &1["data"]["decision"] == d.open))

    assert line["data"]["reasons"] == @reasons
    assert [%{"kind" => "message"}] = line["data"]["sources"]
    # The same line read for another resident (her rebuilt self, whose
    # sessions are not these) traces nothing, and closes.
    refute Findings.line_open?(Ecto.UUID.generate(), line["data"])
    assert Findings.line_open?(ctx.id, line["data"])
  end
end
