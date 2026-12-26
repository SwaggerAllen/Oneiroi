defmodule Oneiroi.Kumbukumbu.ReportEffectsTest do
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.Assembly
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRefold
  alias Oneiroi.Kumbukumbu.Retrieval.Madeleine
  alias Oneiroi.Kumbukumbu.RetrievalStore.{ReportAct, RetrievalUse}
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker
  alias Oneiroi.Seshat.MemoryReports.MemoryReportsRouter
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos.Local

  @face "lunar marigold"
  @path "design/plan.md"
  @words "We sailed on Monday."

  setup context do
    head = Notices.head()
    w = Fixtures.account!()
    witness = Actor.new(:witness, w.id)

    if context[:house] do
      {:ok, _} =
        Seshat.household_propose_contract(witness, "Our house.", "founding", [
          %{"setting" => "conversation", "value" => "round_robin"}
        ])

      on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(w.id)) end)
    end

    r = Fixtures.resident!(w)
    if context[:house], do: Fixtures.agreed!(r.id, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", witness)
    Fixtures.declare_domains!(r.id, w.id, ~w(duet))
    {:ok, key} = Kumbukumbu.main_session(r.id, w.id, witness)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    configure(%{
      {:kumbukumbu, :report_face_similarity} => 0.9,
      {:kumbukumbu, :index_min_similarity_percent} => 50,
      {:kumbukumbu, :explore_lines} => 0
    })

    {:ok,
     head: head,
     id: r.id,
     key: key,
     witness: witness,
     me: Actor.new(:resident, r.id, "fake/model"),
     slug: r.slug,
     dir: dir}
  end

  defp turn(c, ref),
    do: %{
      resident: c.me,
      resident_id: c.id,
      session_key: c.key,
      turn_ref: ref,
      slug: c.slug,
      audience: c[:audience]
    }

  defp say(c, ref) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        c.id,
        c.key,
        ref,
        at,
        [%{role: :assistant, content: @words, sent_at: at, actor: c.me}],
        c.me
      )
  end

  defp book(c) do
    say(c, "anchor")

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{
          session_key: c.key,
          anchor_ref: "anchor",
          line: "sailing",
          summary: "aboard",
          turns_back: 1,
          anchor_at: Clock.now()
        },
        c.me
      )

    {:ok, _} = Kumbukumbu.refresh_madeleine(c.id, c.me)
  end

  defp file(c, attrs) do
    args = Map.put(attrs, :account, "I missed a detail.")
    t = turn(c, "filing")
    {:ok, %{preview: p}} = Seshat.memory_report(c.id, args, c.me, t)
    {:ok, %{filing: f}} = Seshat.memory_report(c.id, Map.put(args, :confirm, p.confirm), c.me, t)
    f
  end

  defp face(c, target, what \\ @face),
    do:
      file(c, %{
        kind: "not_found",
        reason: "found_later",
        what: what,
        looked_named: ["tried the shelf"],
        found: target
      })

  defp move(c, move) do
    {:ok, _} = Seshat.memory_move(c.id, %{"number" => 1, "move" => move}, c.me, turn(c, move))
  end

  defp read(c, n \\ 1) do
    {:ok, r} = Seshat.memory_filing(c.id, n, c.me)
    r.effect
  end

  defp rank(c, ref, q \\ @face) do
    vector = Madeleine.query(c.id, q, c.me)
    index = Kumbukumbu.ranked_index(c.id, c.key, vector, nil, c[:audience])

    uses =
      Index.sections(turn(c, ref), %{index: index})
      |> Enum.map(&Map.put(&1.injection, :label, &1.label))
      |> Uses.from_injections()

    :ok = Kumbukumbu.record_retrieval(c.id, c.key, ref, uses, c.me)
    index
  end

  defp search(c, kind, q, ref, opts \\ %{}) do
    args = Jason.encode!(Map.merge(%{action: "search", q: q}, opts))
    {out, _} = Tools.execute(kind, args, turn(c, ref), uses: :record)
    refute out =~ "Not done", out
    out
  end

  defp document(c) do
    {:ok, _} = Seshat.write(c.id, @path, "# Plan\n\nShip tomorrow.", c.me)
    {:ok, _} = Seshat.index(c.id, c.me)
    face(c, @path)
  end

  defp transcript(c) do
    args = Jason.encode!(%{session: c.key, message: "original"})
    assert Tools.run("transcript_read", args, turn(c, "filing")) =~ @words

    file(c, %{
      kind: "correction",
      subject: "transcript/#{c.key}#original",
      old: "Monday",
      new: "Tuesday",
      reason: "date"
    })
  end

  defp journal(c) do
    {:ok, _} = Seshat.journal_add(c.id, nil, "note", "Lunch with Marta.", c.me)
    day = Oneiroi.Sunna.today(c.id).day
    assert Tools.run("journal_read", Jason.encode!(%{day: day}), turn(c, "filing")) =~ "Marta"

    file(c, %{
      kind: "correction",
      subject: "journal/#{day}#1",
      old: "Marta",
      new: "Martha",
      reason: "name"
    })

    {:ok, _} = Seshat.index(c.id, c.me)
    "journal/#{day}.md"
  end

  # The edge reader is eventual. Replay this fixture's actual events as in LearningFromUseTest.
  defp refold(c) do
    configure(%{{:kumbukumbu, :edges_rebuild_pace_ms} => 0})

    for r <- Oneiroi.EventStore.stream_all_forward(c.head + 1) do
      meta = %{
        handler_name: "kumbukumbu_edges_4",
        event_number: r.event_number,
        stream_id: r.stream_uuid,
        stream_version: r.stream_version
      }

      :ok = EdgesRefold.handle(Upcaster.upcast(r.data, meta), meta)
    end

    Process.delete(:oneiroi_scope)
  end

  test "R6 legacy faces count only after activation", c do
    book(c)

    legacy = %Seshat.MemoryReports.Commands.FileMemory{
      id: c.id,
      actor: c.me,
      at: Clock.now(),
      key: "legacy",
      kind: "not_found",
      reason: "found_later",
      record_kind: "bookmark",
      found: "bookmark/1",
      what: @face,
      report: %{}
    }

    {:ok, _} = MemoryReportsRouter.dispatch_sited(legacy)
    assert rank(c, "before").included == []
    assert read(c).state == "inactive"
    args = %{"number" => 1, "move" => "activate"}
    {:ok, %{confirm: code}} = Seshat.memory_move(c.id, args, c.me, turn(c, "activate"))
    {:ok, _} = Seshat.memory_move(c.id, Map.put(args, "confirm", code), c.me, turn(c, "activate"))
    assert read(c).count == 0
    assert rank(c, "after").included == [1]
    assert read(c).count == 1
  end

  test "R7 a bookmark face wins the ranked index with an empty path", c do
    book(c)
    assert rank(c, "before").included == []
    face(c, "bookmark/1")

    assert [%{filing: 1}] =
             Seshat.bookmark_faces(c.id, nil, Madeleine.query(c.id, @face, c.me), 0.9)

    assert rank(c, "after").included == [1]

    refold(c)
    assert {:ok, learning} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "after")
    assert learning.returned["bookmark/1"] == "report"
    assert learning.changes == []

    assert [
             %{
               turn_ref: "after",
               records: [%{origin: "report", paths: [], filing: 1, target: "bookmark/1"}]
             }
           ] = Kumbukumbu.report_acts(c.id, 1)

    assert read(c).count == 1
  end

  test "common recall credits only the winning face and never a direct citation", c do
    book(c)
    face(c, "bookmark/1")
    vector = Madeleine.query(c.id, @face, c.me)
    t = turn(c, "common")
    index = Recall.assemble(t, c.slug, @face, vector, [])
    assert index.reports == %{"bookmark/1" => 1}

    uses =
      Index.sections(t, %{index: index})
      |> Enum.map(&Map.put(&1.injection, :label, &1.label))
      |> Uses.from_injections()

    assert [%{paths: [], reports: [%{"filing" => 1}]}] =
             Enum.filter(uses, &(&1.stage == "returned" and &1.target == "bookmark/1"))

    :ok = Kumbukumbu.record_retrieval(c.id, c.key, t.turn_ref, uses, c.me)
    assert read(c).count == 1

    cited = Recall.assemble(t, c.slug, "#{c.slug}:bookmark/1", vector, [])
    assert cited.reports == %{}
    assert Enum.any?(cited.common, &(&1.target == "bookmark/1"))
  end

  test "a later paragraph credits its face only when it places the bookmark", c do
    book(c)
    face(c, "bookmark/1")
    t = turn(c, "paragraphs")
    other = Madeleine.query(c.id, "unrelated", c.me)
    vector = Madeleine.query(c.id, @face, c.me)
    queries = [{"unrelated", other}, {@face, vector}]
    index = Recall.assemble(t, c.slug, "", %{queries: queries}, [])
    assert index.reports == %{"bookmark/1" => 1}
    assert [%{paragraph: 2, target: "bookmark/1"}] = index.retrieval_run.placed

    cited = [{"#{c.slug}:bookmark/1", other}, {@face, vector}]
    index = Recall.assemble(t, c.slug, "", %{queries: cited}, [])
    assert index.reports == %{}
    assert [%{paragraph: 1}] = index.retrieval_run.placed
  end

  test "R7 a face changes neither seeds nor the traversal record", c do
    book(c)

    {:ok, 2} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{session_key: c.key, anchor_ref: "anchor", line: "lunar garden"},
        c.me
      )

    {:ok, _} = Kumbukumbu.refresh_madeleine(c.id, c.me)
    configure(%{{:kumbukumbu, :index_seeds} => 1, {:kumbukumbu, :index_considered} => 1})
    before = rank(c, "plain")
    assert before.seeds == [2]
    assert before.traversal.record
    face(c, "bookmark/1")
    after_face = rank(c, "with-face")
    assert after_face.reports == %{"bookmark/1" => 1}
    assert after_face.seeds == before.seeds
    assert after_face.traversal == before.traversal
  end

  test "trial and preview only use cached faces", c do
    book(c)
    face(c, "bookmark/1")
    vector = Madeleine.query(c.id, @face, c.me)

    for mode <- [:trial, :preview] do
      assert Kumbukumbu.ranked_index(c.id, c.key, vector, nil, nil, mode).reports == %{}
    end

    assert [%{face_vector: nil}] = Seshat.memory_filings(c.id)
    assert rank(c, "live").reports == %{"bookmark/1" => 1}

    for mode <- [:trial, :preview] do
      assert Kumbukumbu.ranked_index(c.id, c.key, vector, nil, nil, mode).reports == %{
               "bookmark/1" => 1
             }
    end
  end

  test "an unset floor disables both face surfaces", c do
    book(c)
    face(c, "bookmark/1")
    document(c)
    configure(%{{:kumbukumbu, :report_face_similarity} => nil})
    assert rank(c, "off").included == []
    refute search(c, "library", @face, "off") =~ @face
    assert read(c).count == 0
    assert read(c, 2).count == 0
  end

  test "R8 a budget cut and a better own match never count", c do
    book(c)
    face(c, "bookmark/1")
    configure(%{{:kumbukumbu, :index_lines} => 0})
    assert %{included: [], considered: 1} = rank(c, "cut")
    configure(%{{:kumbukumbu, :index_lines} => 3, {:kumbukumbu, :report_face_similarity} => 0.0})
    assert %{included: [1], reports: reports, paths: paths} = rank(c, "own", "sailing aboard")
    refold(c)
    assert {:ok, learning} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "own")
    assert learning.returned["bookmark/1"] == "similar"
    assert reports == %{} and paths == %{}
    assert read(c).count == 0
  end

  test "R9 a document face returns its library passage", c do
    document(c)
    out = search(c, "library", @face, "search")
    assert out =~ @path
    assert out =~ @face

    assert read(c).last.records == [
             %{filing: 1, target: @path, origin: "report", how: "returned", paths: []}
           ]
  end

  defp report_list(c, number) do
    Tools.run("memory_report_list", Jason.encode!(%{number: number}), turn(c, "list"))
  end

  test "dyad searches credit two filings on one unclassified document in the same turn", c do
    document(c)
    assert search(c, "library", @face, "dyad") =~ @face

    # Unclassified, the document is still read and its use kept
    # (kumbukumbu/domains#3).
    Scope.resident(c.id, fn ->
      assert Enum.all?(Repo.all(RetrievalUse), &(&1.turn_ref == "dyad"))
      assert [%{filing: 1, turn_ref: "dyad", record: record}] = Repo.all(ReportAct)
      assert record == %{"target" => @path, "how" => "returned"}
    end)

    assert report_list(c, 1) =~ "Acted in 1 turn(s). Last turn dyad: #{@path} returned"

    second = "winter orchard"
    assert %{number: 2} = face(c, @path, second)
    assert read(c, 2).count == 0
    assert search(c, "library", second, "dyad") =~ second

    for n <- [1, 2] do
      assert [%{turn_ref: "dyad", records: [%{filing: ^n, target: @path}]}] =
               Kumbukumbu.report_acts(c.id, n)

      assert report_list(c, n) =~ "Acted in 1 turn(s). Last turn dyad: #{@path} returned"
    end

    {:ok, _} = Seshat.classify(c.id, @path, nil, nil, "common", c.me)
    assert search(c, "library", second, "later") =~ second

    Scope.resident(c.id, fn ->
      assert Enum.any?(Repo.all_by(RetrievalUse, stage: "returned"), &(&1.turn_ref == "later"))
    end)
  end

  test "R10 the corrected journal day is searchable without a filing number", c do
    path = journal(c)
    out = search(c, "library", "Martha", "search")
    assert out =~ path
    assert out =~ "Martha"
    refute out =~ "Correction 1"
    assert %{state: "applied", count: nil} = read(c)
  end

  test "R11 both transcript legs show the correction and count once", c do
    say(c, "original")
    transcript(c)
    {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.me)
    assert [_] = Seshat.transcript_corrections(turn(c, "search"))

    for {by, q} <- [{"phrase", "Tuesday"}, {"meaning", "sailed"}] do
      out = search(c, "transcript", q, "search", %{by: by})
      assert out =~ @words
      assert out =~ "“Monday” should read “Tuesday”"
    end

    assert %{count: 1, last: %{turn_ref: "search", records: [%{how: "shown beside"}]}} = read(c)
  end

  test "a corrected transcript paragraph records the displayed note alongside its run", c do
    say(c, "original")
    transcript(c)
    {:ok, _} = Kumbukumbu.refresh_passages(c.id, c.me)
    t = %{turn(c, "paragraphs") | session_key: "receiving"}
    %{whole: vector} = Kumbukumbu.memory_query(c.id, @words, c.me, paragraphs: true)
    index = Recall.assemble(t, c.slug, "sailed", vector, [])
    assert index.text =~ "“Monday” should read “Tuesday”"
    [section] = Index.sections(t, %{index: index})
    injection = Assembly.record_injection(section, c.slug)
    uses = Uses.from_injections([injection])
    :ok = Kumbukumbu.record_context(c.id, c.key, t.turn_ref, [injection], c.me)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, t.turn_ref, uses, c.me)
    assert %{count: 1, last: %{records: [%{how: "shown beside"}]}} = read(c)

    assert {:ok, %{retrieval_run: %{"query_count" => 1}}} =
             Kumbukumbu.turn_learning({:resident, c.id}, c.id, t.turn_ref)

    move(c, "withdraw")
    after_move = Recall.assemble(t, c.slug, "sailed", vector, [])
    assert after_move.text =~ @words
    refute after_move.text =~ "Tuesday"
    assert after_move.reports == %{}
  end

  test "R12 three searches count one turn and one returned document", c do
    document(c)
    for _ <- 1..3, do: assert(search(c, "library", @face, "same") =~ @face)
    assert %{count: 1, last: %{records: [%{target: @path, how: "returned"}]}} = read(c)
  end

  test "R13 withdrawal freezes the count and restoration starts another active period", c do
    book(c)
    f = face(c, "bookmark/1")
    assert rank(c, "first").included == [1]
    move(c, "withdraw")
    assert %{included: [], reports: reports} = rank(c, "second")
    assert reports == %{}
    assert read(c).count == 1
    move(c, "restore")
    assert rank(c, "third").included == [1]
    assert read(c).count == 2
    assert length(String.split(read(c).periods, "\n")) == 2
    [afterwards] = Seshat.memory_filings(c.id)
    fields = ~w(number report found what looked reason account)a
    assert Map.take(f, fields) == Map.take(afterwards, fields)
  end

  test "R14 withdrawn search correction remains in transcript reads", c do
    say(c, "original")
    transcript(c)
    move(c, "withdraw")
    refute search(c, "transcript", "Tuesday", "new", %{by: "phrase"}) =~ @words
    hit = search(c, "transcript", "Monday", "old", %{by: "phrase"})
    assert hit =~ @words
    refute hit =~ "Tuesday"

    assert Tools.run(
             "transcript_read",
             Jason.encode!(%{session: c.key, message: "original"}),
             turn(c, "read")
           ) =~ "Tuesday"

    assert read(c).count == 0
  end

  test "R16 a duet bookmark keeps its door and its face private", c do
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "anchor", nil, "duet", c.witness)
    book(c)
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "common", nil, nil, c.witness)
    before = rank(c, "before")
    face(c, "bookmark/1")
    assert [%{"domain" => "duet"}] = read(c).domains
    after_face = rank(c, "after")
    assert after_face.text == before.text
    assert after_face.reports == %{}
    assert after_face.doors == before.doors
    assert read(c).count == 0
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "private", nil, "duet", c.witness)
    assert rank(c, "duet").reports == %{"bookmark/1" => 1}
    assert report_list(c, 1) =~ "Acted in 1 turn(s). Last turn duet"
    outside = Map.put(c, :audience, %{kind: "household", id: "outside"})
    refute report_list(outside, 1) =~ "Acted in"
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "back", nil, nil, c.witness)
    refute report_list(c, 1) =~ "Acted in"
    refute report_list(c, 1) =~ "Last turn duet"
    assert {:ok, %{effect: %{count: 1}}} = Seshat.memory_filing(c.id, 1, c.witness)
  end

  test "R17 a duet correction of common words stays out of common searches and day passages", c do
    say(c, "original")
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "filing", nil, "duet", c.witness)
    transcript(c)
    path = journal(c)
    text = File.read!(Path.join(c.dir, path))
    assert text =~ "Martha"
    assert Seshat.day_passage(turn(c, "duet"), path, text) =~ "Martha"
    assert search(c, "library", "Martha", "duet") =~ "Martha"
    assert search(c, "transcript", "Tuesday", "duet", %{by: "phrase"}) =~ "Tuesday"
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "common", nil, nil, c.witness)
    hit = search(c, "transcript", "Monday", "plain", %{by: "phrase"})
    assert hit =~ @words
    refute hit =~ "Tuesday"
    refute search(c, "transcript", "Tuesday", "plain", %{by: "phrase"}) =~ @words
    refute Seshat.day_passage(turn(c, "plain"), path, text) =~ "Martha"
    refute search(c, "library", "Martha", "plain") =~ "Martha"
  end

  test "R19 a legacy annotation follows the row through deploy and private reads", c do
    label = %{"domain" => "duet", "person" => "account:" <> c.witness.id}

    {:ok, _} =
      Seshat.journal_add(c.id, nil, "note", "Lunch with Marta.", nil, nil, c.me, %{
        labels: [label]
      })

    day = Oneiroi.Sunna.today(c.id).day
    path = "journal/#{day}.md"

    legacy = %Seshat.MemoryReports.Commands.FileMemory{
      id: c.id,
      actor: c.me,
      at: Clock.now(),
      key: "journal",
      kind: "correction",
      reason: "name",
      record_kind: "journal_row",
      subject: "journal/#{day}#1",
      how: "annotation",
      old: "Marta",
      new: "Martha\nLopez",
      report: %{}
    }

    {:ok, _} = MemoryReportsRouter.dispatch_sited(legacy)
    [f] = Seshat.memory_filings(c.id)
    numbered = "  - _Annotated: #{Seshat.Annotations.line(f)}_"
    old = File.read!(Path.join(c.dir, path)) <> numbered <> "\n"

    {:ok, _} =
      SimaQian.Repos.write(
        {:resident, c.id},
        [{:put, path, old, :any}],
        "legacy day",
        SimaQian.Repos.platform()
      )

    assert Seshat.Annotations.strip(c.id, path, numbered) == ""
    refute Seshat.day_passage(turn(c, "common"), path, old) =~ "Lopez"

    args = %{"resident_id" => c.id}
    assert :ok = perform_job(AnnotationRefreshWorker, args)
    text = File.read!(Path.join(c.dir, path))
    assert text =~ "Correction [duet]"
    refute text =~ "Correction 1"
    refute Seshat.day_passage(turn(c, "common"), path, text) =~ "Lopez"
    refute search(c, "library", "Lopez", "common") =~ "Lopez"
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "private", nil, "duet", c.witness)
    assert Seshat.day_passage(turn(c, "private"), path, text) =~ "Martha\nLopez"
    assert search(c, "library", "Lopez", "private") =~ "Lopez"
    runs = Seshat.index_runs(c.id, 10)
    assert [%{outcome: "ok", embedded: 1} | _] = runs
    assert :ok = perform_job(AnnotationRefreshWorker, args)
    assert Seshat.index_runs(c.id, 10) == runs
  end

  test "R19 legacy scene corrections take the classification of their day", c do
    day = Oneiroi.Sunna.today(c.id).day
    path = "scenes/#{day}.md"

    args = %{
      "day" => day,
      "title" => "Morning",
      "summary" => "Lunch with Marta.",
      "from_turn" => "aaaaaaaaaaaaaaaa",
      "to_turn" => "bbbbbbbbbbbbbbbb",
      "from_time" => "08:00",
      "to_time" => "08:40",
      "mood" => "quiet"
    }

    {:ok, _} = Seshat.scene_write(c.id, args, c.me)
    {:ok, _} = Seshat.classify(c.id, path, "account:" <> c.witness.id, "duet", "Private", c.me)

    legacy = %Seshat.MemoryReports.Commands.FileMemory{
      id: c.id,
      actor: c.me,
      at: Clock.now(),
      key: "scene",
      kind: "correction",
      reason: "name",
      record_kind: "scene",
      subject: "scenes/#{day}#1",
      how: "annotation",
      old: "Marta",
      new: "Martha",
      report: %{}
    }

    {:ok, _} = MemoryReportsRouter.dispatch_sited(legacy)

    assert :ok =
             perform_job(AnnotationRefreshWorker, %{"resident_id" => c.id})

    text = File.read!(Path.join(c.dir, path))
    assert text =~ "Correction [duet]"
    refute Seshat.day_passage(turn(c, "common"), path, text) =~ "Martha"
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "private", nil, "duet", c.witness)
    assert Seshat.day_passage(turn(c, "private"), path, text) =~ "Martha"
  end

  defp succession(c, mate) do
    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: Gaia.household_id(c.witness.id),
          resident_id: c.id,
          episode: 3,
          dry_run: true
        },
        "the succession opened",
        Actor.platform()
      )

    for actor <- [c.me, mate] do
      :ok = Gaia.admit(id, {:resident, actor.id}, "on the roster", Actor.platform())
    end

    on_exit(fn -> File.rm_rf!(Local.dir({:workspace, id})) end)
    [space: {:succession, id}]
  end

  defp shared_citation(c, mate, opts) do
    citation = "#{c.slug}:bookmark/1"

    {:ok, %{path: thread}} =
      Seshat.household_post(
        c.me,
        %{"title" => "The voyage", "content" => "See #{citation}."},
        opts
      )

    {:ok, post} = Seshat.household_read(mate, thread, opts)
    assert inspect(post) =~ citation
    refute inspect(post) =~ @face
    refute inspect(post) =~ "filing:"
    assert {:ok, %{results: []}} = Seshat.household_search(mate, @face, "everything", opts)
    assert {:unresolved, %{reason: :not_published}} = Seshat.follow(mate, citation, [])
  end

  @tag :house
  test "R18 housemate, house thread, promoted copy and workspace receive no effect metadata", c do
    book(c)
    face(c, "bookmark/1")
    document(c)

    mate = Fixtures.resident!(c.witness)
    Fixtures.agreed!(mate.id, c.witness.id)
    {:ok, dir} = SimaQian.repository_dir(mate.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, %{path: copy}} = Seshat.household_promote(c.me, @path, %{})
    {:ok, %{content: mirror}} = Seshat.household_read(Actor.new(:resident, mate.id), copy)
    assert mirror =~ "Ship tomorrow."
    refute mirror =~ @face
    refute mirror =~ "filing"

    reader = Actor.new(:resident, mate.id)
    path = journal(c)
    assert File.read!(Path.join(c.dir, path)) =~ "Martha"
    {:ok, %{path: promoted}} = Seshat.household_promote(c.me, path, %{})
    {:ok, %{content: day}} = Seshat.household_read(reader, promoted)
    assert day =~ "Marta"
    refute day =~ "Martha"
    refute day =~ "Correction"
    shared_citation(c, reader, [])
    shared_citation(c, reader, succession(c, reader))

    # Her own bookmark opens whole whatever the turn's audience
    # (kumbukumbu/domains#3): publication needs a grant only for what
    # leaves, and the effect metadata stays out either way.
    public = Map.put(c, :audience, %{kind: "publication", id: "outside"})
    opened = Tools.run("bookmark_open", Jason.encode!(%{number: 1}), turn(public, "before"))
    assert opened =~ "sailing"
    refute opened =~ @face

    policy = %{
      "domain" => %{"person" => "*", "domain" => "common-room"},
      "default" => "allow",
      "deny" => [],
      "allow" => []
    }

    {:ok, version} =
      Oneiroi.AgathosDaimon.propose_contract(
        c.id,
        %{"domain_policies" => [policy]},
        "",
        "Allow common records",
        c.witness
      )

    :ok = Oneiroi.AgathosDaimon.agree_contract(c.id, version, "agreed", c.me)

    for kind <- ~w(person household publication workspace) do
      other = Map.put(c, :audience, %{kind: kind, id: "outside"})
      assert Seshat.annotation_room(turn(other, kind)) == :outside
      assert rank(other, kind).included == []
      text = search(other, "library", @face, kind)
      refute text =~ @face
      refute text =~ "filing"
      opened = Tools.run("bookmark_open", Jason.encode!(%{number: 1}), turn(other, kind))
      assert opened =~ "sailing"
      refute opened =~ @face
    end

    assert read(c).count == 0
    assert read(c, 2).count == 0

    for f <- Seshat.memory_filings(c.id) do
      assert f.report["body"] == "I missed a detail."
      refute Jason.encode!(f.report) =~ @face
    end
  end
end
